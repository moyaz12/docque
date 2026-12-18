'use strict';
// Clinic booking fees belong to DocQue. Never write doctorEarnings here.
const crypto = require('node:crypto');
const DEFAULT_BOOKING_FEE = 19;
const paise = value => typeof value === 'number' && Number.isFinite(value) && value >= 0 &&
  Number.isSafeInteger(Math.round(value * 100)) && Math.abs(value * 100 - Math.round(value * 100)) < 0.000001
  ? Math.round(value * 100) : null;
const fee = clinic => clinic.bookingFee == null ? DEFAULT_BOOKING_FEE : clinic.bookingFee;
const ledgerId = (clinicId, bookingId) => crypto.createHash('sha256').update(`${clinicId}/${bookingId}`).digest('hex');

module.exports = function install({exports, db, admin, onCall, onDocumentWritten, HttpsError, paymentOptions, gateway, recoverAttempt}) {
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  const fail = (code, message) => { throw new HttpsError(code, message); };
  const id = v => typeof v === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(v) ? v : fail('invalid-argument', 'Invalid reference.');
  const founder = r => {
    if (!r.auth) fail('unauthenticated', 'Please sign in.');
    if (r.auth.token?.docqueAdmin !== true) fail('permission-denied', 'Founder access required.');
    return r.auth.uid;
  };
  const serial = v => v?.toMillis ? v.toMillis() : Array.isArray(v) ? v.map(serial) :
    v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k,x]) => [k,serial(x)])) : v;
  const audit = (tx, who, action, target, details = {}) => tx.create(db.collection('financeAudit').doc(), {who, action, target, details, at:stamp()});
  function refs(clinicId, bookingId) {
    const clinic = db.doc(`clinic/${id(clinicId)}`), key = ledgerId(clinicId,id(bookingId));
    return {clinic, booking:clinic.collection('bookings').doc(bookingId), attempt:clinic.collection('paymentAttempts').doc(bookingId),
      ledger:db.doc(`clinicBookingPayments/${key}`), refund:db.doc(`clinicBookingRefunds/${key}`)};
  }
  function expected(a, b) {
    return {paymentId:a?.paymentId || b?.razorpayPaymentId || null, orderId:a?.orderId || b?.razorpayOrderId || null,
      amountPaise:a ? a.amount : paise(b?.bookingFee)};
  }
  function matches(p, e) {
    return p && e.paymentId && p.id === e.paymentId && p.order_id === e.orderId && p.currency === 'INR' &&
      Number.isSafeInteger(e.amountPaise) && e.amountPaise > 0 && p.amount === e.amountPaise;
  }
  async function sync(clinicId, bookingId) {
    const r = refs(clinicId, bookingId);
    return db.runTransaction(async tx => {
      const [as,bs,cs,ls,rs] = await Promise.all([tx.get(r.attempt),tx.get(r.booking),tx.get(r.clinic),tx.get(r.ledger),tx.get(r.refund)]);
      const a=as.data(), b=bs.data(), c=cs.data()||{}, old=ls.data()||{}, refund=rs.data();
      if (!a && !b) return;
      const e=expected(a,b), same=old.paymentId===e.paymentId && old.amountPaise===e.amountPaise && old.orderId===e.orderId;
      const verified=!!(e.paymentId && (a?.paymentCapturedAt || (same && old.verified)));
      const refundedPaise=verified ? Math.min(e.amountPaise,Math.max(a?.refundedPaise||0,same?old.refundedPaise||0:0)) : 0;
      let paymentState=verified ? refundedPaise===e.amountPaise?'refunded':refundedPaise>0?'partially_refunded':'paid' :
        e.paymentId?'legacy_unverified':a?.state || 'not_collected';
      if(refund && paymentState!=='refunded') paymentState='refund_pending';
      if(paymentState==='pending')paymentState='awaiting_payment';
      const value={clinicId,bookingId,clinicName:a?.clinicName || b?.clinicName || c.name || clinicId,
        doctorName:a?.doctorName || b?.doctorName || c.doctor || '', patientName:a?.name || b?.name || '',
        patientUid:a?.uid || b?.ownerUid || null, date:a?.date || b?.date || '', token:b?.token ?? null,
        bookingStatus:b?.status || (a?.state==='review_required'?'review_required':'not_booked'),
        paymentMethod:b?.paymentMethod || (a?'online':'unknown'), paymentState, ...e, verified,
        capturedPaise:verified?e.amountPaise:0,refundedPaise,netCollectedPaise:verified?e.amountPaise-refundedPaise:0,
        consultationFeePaise:paise(a?.consultationFee ?? b?.consultationFee), doctorWalletPaise:0,
        purpose:'clinic_booking_fee',refundStatus:refund?.status || null,refundId:refund?.refundId || null,
        createdAt:a?.createdAt || b?.createdAt || old.createdAt || stamp(), paidAt:a?.paymentCapturedAt || b?.paidAt || null,
        updatedAt:stamp(),...(same && old.providerCheckedAt?{providerCheckedAt:old.providerCheckedAt}:{})};
      tx.set(r.ledger,value);return value;
    });
  }
  const trigger = e => sync(e.params.clinicId,e.params.bookingId);
  exports.syncClinicBookingPayment = onDocumentWritten({region:'asia-south1',document:'clinic/{clinicId}/bookings/{bookingId}'},trigger);
  exports.syncClinicPaymentAttempt = onDocumentWritten({region:'asia-south1',document:'clinic/{clinicId}/paymentAttempts/{bookingId}'},trigger);
  async function page(collection, cursor) {
    let q=collection.orderBy(admin.firestore.FieldPath.documentId()).limit(51);
    if(cursor)q=q.startAfter(id(cursor));
    const result=await q.get(),docs=result.docs.slice(0,50);
    return {docs,nextCursor:result.size>50?docs.at(-1).id:null};
  }
  exports.adminClinicBookings=onCall({region:'asia-south1'},async r=>{
    const who=founder(r),d=r.data||{};
    if(d.action==='clinics'){
      const p=await page(db.collection('clinic'),d.cursor);
      return {items:p.docs.map(s=>{const c=s.data();return {id:s.id,name:c.name||s.id,doctor:c.doctor||'',specialty:c.specialty||'',
        bookingFee:fee(c),usesDefault:c.bookingFee==null,feeVersion:c.bookingFeeVersion||0,consultationFee:c.consultationFee??null};}),nextCursor:p.nextCursor,defaultBookingFee:DEFAULT_BOOKING_FEE};
    }
    if(['bookings','booking_refunds','payment_help'].includes(d.action)){
      const collections={bookings:'clinicBookingPayments',booking_refunds:'clinicBookingRefunds',payment_help:'paymentHelpCases'};
      const p=await page(db.collection(collections[d.action]),d.cursor);
      return {items:p.docs.map(s=>({id:s.id,...serial(s.data())})),nextCursor:p.nextCursor};
    }
    if(d.action==='reply_help'){
      const response=typeof d.response==='string'?d.response.trim():'';
      if(response.length<5||response.length>1500||!['in_review','resolved'].includes(d.status))fail('invalid-argument','Enter a reply (5–1500 characters) and a support status.');
      const cr=db.doc(`paymentHelpCases/${id(d.caseId)}`);
      await db.runTransaction(async tx=>{
        if(!(await tx.get(cr)).exists)fail('not-found','Support request not found.');
        tx.update(cr,{response,status:d.status,updatedAt:stamp(),respondedBy:who});
        audit(tx,who,'payment_help_replied',cr.id,{status:d.status});
      });return {ok:true};
    }
    if(d.action==='save_fee'){
      // Whole rupees matches the existing mobile fee model. No price from the client enters checkout.
      if(d.bookingFee!==null && (!Number.isInteger(d.bookingFee)||d.bookingFee<1||d.bookingFee>10000))fail('invalid-argument','Enter a whole-rupee fee from ₹1 to ₹10,000.');
      const cr=db.doc(`clinic/${id(d.clinicId)}`);
      await db.runTransaction(async tx=>{
        const c=(await tx.get(cr)).data();if(!c)fail('not-found','Clinic not found.');
        if(d.expectedVersion!==(c.bookingFeeVersion||0)||d.expectedFee!==fee(c))fail('failed-precondition','The fee changed. Refresh before saving.');
        tx.update(cr,{bookingFee:d.bookingFee===null?admin.firestore.FieldValue.delete():d.bookingFee,
          bookingFeeVersion:(c.bookingFeeVersion||0)+1,bookingFeeUpdatedAt:stamp()});
        audit(tx,who,'clinic_booking_fee_updated',cr.id,{previous:fee(c),bookingFee:d.bookingFee??DEFAULT_BOOKING_FEE});
      });return {ok:true};
    }
    if(d.action==='import'){
      // Explicit, bounded backfill. Never changes tokens, charges or original prices.
      const cr=db.doc(`clinic/${id(d.clinicId)}`);
      if(!(await cr.get()).exists)fail('not-found','Clinic not found.');
      if(!['bookings','paymentAttempts'].includes(d.source))fail('invalid-argument','Choose an import source.');
      const p=await page(cr.collection(d.source),d.cursor);
      for(const s of p.docs)await sync(cr.id,s.id);
      await db.collection('financeAudit').add({who,action:'clinic_records_imported',target:cr.id,details:{source:d.source,count:p.docs.length},at:stamp()});
      return {count:p.docs.length,nextCursor:p.nextCursor};
    }
    fail('invalid-argument','Unknown clinic action.');
  });

  async function reconcile(clinicId,bookingId,who) {
    const r=refs(clinicId,bookingId);
    let [as,bs]=await Promise.all([r.attempt.get(),r.booking.get()]);
    // Resolve interrupted checkout only when there is no known refund.
    if(as.exists && !bs.exists && !(await r.refund.get()).exists) {
      await recoverAttempt(r.attempt);
      [as,bs]=await Promise.all([r.attempt.get(),r.booking.get()]);
    }
    const a=as.data(),b=bs.data(),e=expected(a,b);
    if(!e.paymentId){await sync(clinicId,bookingId);return {status:a?.state||'pending',message:'No captured payment was found. No new payment was started.'};}
    const p=await gateway().payments.fetch(e.paymentId);
    if(!matches(p,e))fail('failed-precondition','Provider payment does not match this booking. Nothing was changed.');
    if(!['captured','refunded'].includes(p.status))fail('failed-precondition','The provider has not confirmed a captured payment.');
    const refunded=p.amount_refunded||0;
    if(!Number.isSafeInteger(refunded)||refunded<0||refunded>e.amountPaise)fail('failed-precondition','Invalid refund amount from provider.');
    await db.runTransaction(async tx=>{
      const claimRef=db.doc(`clinicBookingPaymentClaims/${id(e.paymentId)}`);
      const [currentA,currentB,ls,rs,claim]=await Promise.all([tx.get(r.attempt),tx.get(r.booking),tx.get(r.ledger),tx.get(r.refund),tx.get(claimRef)]);
      if(claim.exists && claim.data().bookingPath!==r.booking.path)fail('failed-precondition','This payment is already linked to another booking. Nothing was changed.');
      const current=expected(currentA.data(),currentB.data());
      if(!matches(p,current))fail('aborted','Payment reference changed. Refresh and check again.');
      const amountRefunded=Math.max(refunded,ls.data()?.refundedPaise||0,currentA.data()?.refundedPaise||0);
      const full=amountRefunded===e.amountPaise;
      tx.set(claimRef,{bookingPath:r.booking.path,orderId:e.orderId,amount:e.amountPaise});
      tx.set(r.ledger,{...(ls.data()||{}),clinicId,bookingId,...e,verified:true,capturedPaise:e.amountPaise,
        refundedPaise:amountRefunded,providerCheckedAt:stamp()});
      if(currentA.exists)tx.update(r.attempt,{paymentCapturedAt:currentA.data().paymentCapturedAt||stamp(),refundedPaise:amountRefunded,
        ...(full?{state:'refunded'}:amountRefunded>0?{state:'review_required'}:{})});
      if(currentB.exists)tx.update(r.booking,{paymentStatus:full?'refunded':amountRefunded>0?'partially_refunded':'paid',
        refundedPaise:amountRefunded,...(rs.exists?{refundStatus:full?'refunded':'needs_reconciliation',refundId:rs.data().refundId||null}:{}),
        ...(full && currentB.data().status==='waiting'?{status:'cancelled'}:{})});
      if(rs.exists)tx.update(r.refund,{status:full?'refunded':'needs_reconciliation',checkedAt:stamp()});
      audit(tx,who,'clinic_payment_checked',r.ledger.id,{amountRefunded});
    });
    const value=await sync(clinicId,bookingId);
    return {status:value.paymentState,message:value.paymentState==='refunded'?'Booking-fee refund confirmed.':'Provider payment checked. Clinic consultation fees are separate.'};
  }
  exports.reconcileClinicBooking=onCall(paymentOptions,async r=>{
    const who=founder(r);
    return reconcile(id(r.data?.clinicId),id(r.data?.bookingId),who);
  });
  exports.recoverClinicOrder=onCall(paymentOptions,async r=>{
    const who=founder(r),d=r.data||{},rr=refs(d.clinicId,d.bookingId);
    if(typeof d.orderId!=='string'||!/^order_[A-Za-z0-9]+$/.test(d.orderId))fail('invalid-argument','Enter the Razorpay order ID.');
    const order=await gateway().orders.fetch(d.orderId),a=(await rr.attempt.get()).data();
    if(!a || order.notes?.clinicId!==d.clinicId || order.notes?.bookingId!==d.bookingId ||
      order.currency!=='INR' || order.amount!==a.amount)fail('failed-precondition','Order does not match this saved payment attempt.');
    await db.runTransaction(async tx=>{
      const current=(await tx.get(rr.attempt)).data();
      if(!current || current.amount!==order.amount || (current.orderId && current.orderId!==order.id))fail('failed-precondition','A different order is already linked.');
      tx.update(rr.attempt,{orderId:order.id,...(current.state==='preparing'?{state:'pending'}:{})});
      audit(tx,who,'clinic_order_recovered',rr.ledger.id,{orderId:order.id});
    });
    await recoverAttempt(rr.attempt);await sync(d.clinicId,d.bookingId);
    return {ok:true,message:'The matching order was recovered. The patient can check or resume the same payment.'};
  });
  exports.refundClinicBooking=onCall(paymentOptions,async r=>{
    const who=founder(r),d=r.data||{},rr=refs(d.clinicId,d.bookingId);
    const reason=typeof d.reason==='string'?d.reason.trim():'';
    if(reason.length<5||reason.length>500)fail('invalid-argument','Enter a reason (5–500 characters).');
    await reconcile(d.clinicId,d.bookingId,who);
    const entry=(await rr.ledger.get()).data();
    if(!entry?.verified || entry.refundedPaise!==0)fail('failed-precondition','Only a verified, unrefunded booking fee can be refunded here.');
    // Re-check at the provider immediately before reserving this one refund dispatch.
    const p=await gateway().payments.fetch(entry.paymentId);
    if(!matches(p,entry)||p.status!=='captured'||(p.amount_refunded||0)!==0)fail('failed-precondition','Payment changed. Check the existing provider refund.');
    await db.runTransaction(async tx=>{
      const [ls,rs,as,bs]=await Promise.all([tx.get(rr.ledger),tx.get(rr.refund),tx.get(rr.attempt),tx.get(rr.booking)]);
      if(rs.exists)fail('already-exists','A refund was already submitted. Check its status; do not submit again.');
      if(!matches(p,expected(as.data(),bs.data()))||ls.data()?.refundedPaise!==0)fail('aborted','Payment changed. Refresh before refunding.');
      tx.create(rr.refund,{clinicId:d.clinicId,bookingId:d.bookingId,clinicName:entry.clinicName,paymentId:entry.paymentId,
        orderId:entry.orderId,amountPaise:entry.amountPaise,status:'processing',reason,createdAt:stamp(),submittedBy:who});
      if(as.exists)tx.update(rr.attempt,{state:'refund_pending'});
      if(bs.exists)tx.update(rr.booking,{refundStatus:'processing',...(bs.data().status==='waiting'?{status:'cancelled'}:{})});
      audit(tx,who,'clinic_refund_submitted',rr.ledger.id,{amountPaise:entry.amountPaise,reason});
    });
    // A timeout may mean the provider accepted it. The guard is never deleted or blindly retried.
    try{
      const result=await gateway().payments.refund(entry.paymentId,{amount:entry.amountPaise,speed:'normal',
        notes:{docqueClinic:d.clinicId,docqueBooking:d.bookingId},receipt:rr.refund.id.slice(0,40)});
      if(!result?.id)throw Error('Refund acknowledgement missing');
      await rr.refund.update({refundId:result.id,status:result.status||'pending'});
    }catch(_){await rr.refund.update({status:'needs_reconciliation'});}
    await sync(d.clinicId,d.bookingId);
    return {ok:true,message:'Booking-fee refund submitted. Check payment to confirm the final result.'};
  });
  return {sync,refs,reconcile};
};
module.exports.fee=fee;
module.exports.paise=paise;
module.exports.ledgerId=ledgerId;
module.exports.DEFAULT_BOOKING_FEE=DEFAULT_BOOKING_FEE;
