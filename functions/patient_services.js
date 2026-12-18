// Patient-owned appointment summaries and manual payment-help cases.
module.exports = ({exports, db, admin, onCall, HttpsError, onDocumentWritten, crypto}) => {
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  function user(r) {
    if (!r.auth) throw new HttpsError('unauthenticated','Please sign in.');
    return {uid:r.auth.uid, phone:r.auth.token.phone_number || ''};
  }
  const validId = v => typeof v==='string' && /^[A-Za-z0-9_-]{1,128}$/.test(v);
  function id(v) {if(!validId(v))throw new HttpsError('invalid-argument','Invalid reference.');return v;}
  function date() {
    const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());
    const get=t=>parts.find(p=>p.type===t).value;return `${get('year')}-${get('month')}-${get('day')}`;
  }
  const hash = value => crypto.createHash('sha256').update(value).digest('hex');
  function owns(data,u,kind) {
    return kind==='consultation'?data.patientUid===u.uid:
      data.ownerUid===u.uid || (/^\+91\d{10}$/.test(u.phone)&&data.phone===u.phone.slice(3));
  }
  function source(data) {
    const kind=data.kind;
    if(kind==='consultation')return {kind,ref:db.collection('consultations').doc(id(data.sourceId)),clinicId:''};
    if(kind==='booking')return {kind,ref:db.collection('clinic').doc(id(data.clinicId)).collection('bookings').doc(id(data.sourceId)),clinicId:data.clinicId};
    throw new HttpsError('invalid-argument','Invalid payment source.');
  }
  function caseRef(u,s,category) {
    return db.collection('paymentHelpCases').doc(hash(JSON.stringify([u.uid,s.ref.path,category])));
  }
  exports.openPaymentHelp = onCall({region:'asia-south1'},async r=>{
    const u=user(r),s=source(r.data),category=r.data.category;
    if(!['payment','refund','other'].includes(category))throw new HttpsError('invalid-argument','Choose a support category.');
    const reason=typeof r.data.reason==='string'?r.data.reason.trim():'';
    if(reason.length<10||reason.length>1500)throw new HttpsError('invalid-argument','Describe the issue in 10–1500 characters.');
    const cr=caseRef(u,s,category);
    return db.runTransaction(async tx=>{
      const [record,existing]=await Promise.all([tx.get(s.ref),tx.get(cr)]);
      const data=record.data();
      if(!data||!owns(data,u,s.kind))throw new HttpsError('permission-denied','Not your payment.');
      if(existing.exists)return {caseId:cr.id,status:existing.data().status};
      if(category==='refund'&&data.paymentStatus!=='paid')throw new HttpsError('failed-precondition','For an unconfirmed payment, choose Payment issue so support can reconcile it.');
      tx.create(cr,{ownerUid:u.uid,sourceKind:s.kind,sourceId:s.ref.id,clinicId:s.clinicId,
        category,reason,status:'requested',createdAt:stamp(),updatedAt:stamp(),
        paymentId:data.paymentId||data.razorpayPaymentId||null,
        orderId:data.orderId||data.razorpayOrderId||null});
      return {caseId:cr.id,status:'requested'};
    });
  });
  exports.getPaymentHelp = onCall({region:'asia-south1'},async r=>{
    const u=user(r),s=source(r.data),record=await s.ref.get();
    if(!record.exists||!owns(record.data(),u,s.kind))throw new HttpsError('permission-denied','Not your payment.');
    const cases=await Promise.all(['payment','refund','other'].map(async category=>{
      const snap=await caseRef(u,s,category).get();if(!snap.exists)return null;
      const d=snap.data();return {caseId:snap.id,category,status:d.status,reason:d.reason,
        createdAtMillis:d.createdAt?.toMillis?.()||null,updatedAtMillis:d.updatedAt?.toMillis?.()||null,
        response:typeof d.response==='string'?d.response:null,
        refundReference:typeof d.refundReference==='string'?d.refundReference:null};
    }));
    return {cases:cases.filter(Boolean)};
  });
  // Private projection: avoids querying every clinic or exposing other patients.
  exports.syncPatientAppointment = onDocumentWritten('clinic/{clinicId}/bookings/{bookingId}',async event=>{
    const ref=db.collection('patientAppointmentIndex').doc(hash(`${event.params.clinicId}/${event.params.bookingId}`));
    const data=event.data.after.exists?event.data.after.data():null;
    if(!data||!/^\d{10}$/.test(data.phone||'')||!data.date) {await ref.delete();return;}
    await ref.set({phone:data.phone,date:data.date,status:data.status||'',clinicId:event.params.clinicId,
      bookingId:event.params.bookingId,createdAt:data.createdAt||null});
  });
  exports.getCurrentAppointment = onCall({region:'asia-south1'},async r=>{
    const u=user(r);
    if(!/^\+91\d{10}$/.test(u.phone))return {appointment:null};
    const today=date();
    const mirrors=await db.collection('patientAppointmentIndex').where('phone','==',u.phone.slice(3)).where('date','==',today).get();
    const candidates=mirrors.docs.filter(d=>d.data().status==='waiting').map(d=>d.data());
    // Compatibility for the last locally remembered booking before index rollout.
    if(validId(r.data?.clinicId)&&validId(r.data?.bookingId))candidates.unshift({clinicId:r.data.clinicId,bookingId:r.data.bookingId});
    for(const c of candidates) {
      if(!validId(c.clinicId)||!validId(c.bookingId))continue;
      const clinicRef=db.collection('clinic').doc(c.clinicId);
      const booking=await clinicRef.collection('bookings').doc(c.bookingId).get();
      const b=booking.data();
      if(!b||!owns(b,u,'booking')||b.date!==today||b.status!=='waiting'||!Number.isInteger(b.token))continue;
      const [clinic,queue,alert]=await Promise.all([clinicRef.get(),clinicRef.collection('bookings').where('date','==',today).where('status','==','waiting').get(),clinicRef.collection('alerts').doc('delay').get()]);
      const cl=clinic.data()||{};
      const ahead=queue.docs.filter(d=>Number.isInteger(d.data().token)&&d.data().token<b.token).length;
      const avg=Number.isFinite(cl.avgConsultationMinutes)&&cl.avgConsultationMinutes>0?cl.avgConsultationMinutes:10;
      const al=alert.data()||{};
      const delay=al.active===true&&al.date===today&&Number.isFinite(al.delayMinutes)?Math.max(0,al.delayMinutes):0;
      return {appointment:{clinicId:c.clinicId,bookingId:c.bookingId,clinicName:cl.name||'Clinic',doctorName:cl.doctor||'',
        name:b.name||'',date:b.date,token:b.token,patientsAhead:ahead,estimatedMinutes:Math.round(ahead*avg+delay),
        delayMinutes:delay,updatedAtMillis:Date.now()}};
    }
    return {appointment:null};
  });
};
