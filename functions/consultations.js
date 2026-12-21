// Private, server-controlled consultations with text and photo messages. No prescription generation.
module.exports = function install({exports, db, admin, onCall, HttpsError, paymentOptions,
  gateway, sameSignature, razorpayKeySecret, razorpayKeyId, onDocumentWritten}) {
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  const ts = ms => admin.firestore.Timestamp.fromMillis(ms);
  function uid(r) {if (!r.auth) throw new HttpsError('unauthenticated','Please sign in.');return r.auth.uid;}
  function id(v) {if(typeof v!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(v)) throw new HttpsError('invalid-argument','Invalid reference.');return v;}
  function text(v,min,max) {if(typeof v!=='string'||v.trim().length<min||v.trim().length>max) throw new HttpsError('invalid-argument',`Enter ${min}–${max} characters.`);return v.trim();}
  const ref = v => db.collection('consultations').doc(id(v));
  const participant = (c,u) => c.patientUid===u || c.doctorUid===u;
  const millis = t => t?.toMillis?.() || 0;
  const freeTest = c => c?.isFreeTest===true && c.feePaise===0 && c.paymentStatus==='not_required';
  function publicDoctor(d) {
    if(!d || d.verified!==true || d.enabled!==true || !Number.isSafeInteger(d.feePaise) || d.feePaise<100 || d.feePaise>1000000 || !d.name || !d.qualification || !d.registrationNumber || !d.systemOfMedicine) {
      throw new HttpsError('failed-precondition','This doctor is not available for chat.');
    }
    return d;
  }
  exports.requestConsultation = onCall({region:'asia-south1'}, async r => {
    const patientUid=uid(r),doctorUid=id(r.data.doctorUid),requestId=id(r.data.requestId);
    const concern=text(r.data.concern,10,1500);
    if(r.data.consent!==true || doctorUid===patientUid) throw new HttpsError('invalid-argument','Confirm the consultation terms.');
    const cr=ref(requestId);
    return db.runTransaction(async tx=>{
      const [profile,existing,finance]=await Promise.all([tx.get(db.collection('chatDoctors').doc(doctorUid)),tx.get(cr),tx.get(db.doc('marketplaceConfig/finance'))]);
      if(existing.exists) {
        if(existing.data().patientUid!==patientUid || existing.data().doctorUid!==doctorUid)throw new HttpsError('permission-denied','Not your consultation.');
        return {consultationId:cr.id};
      }
      const d=publicDoctor(profile.data());
      const currentFee=d.freeChatTest===true?0:d.feePaise;
      if(r.data.expectedFeePaise!==undefined && r.data.expectedFeePaise!==currentFee)
        throw new HttpsError('failed-precondition','The fee changed. Reopen the profile to review it before requesting a chat.');
      if(d.acceptingRequests!==true || millis(d.onlineUntil)<Date.now())throw new HttpsError('failed-precondition','This doctor is not online and accepting new requests. Existing chats remain available.');
      // Test sessions do not replace or modify a patient's existing paid request.
      const guard=db.collection('consultationReservations').doc(`${patientUid}_${doctorUid}${d.freeChatTest===true?'_free_test':''}`);
      const previous=await tx.get(guard);
      if(previous.exists) {
        const open=await tx.get(ref(previous.data().consultationId));
        if(open.exists && ['requested','accepted','active','refund_requested'].includes(open.data().status)) {
          if((open.data().status==='requested' && millis(open.data().requestExpiresAt)<Date.now()) ||
            (open.data().status==='accepted'&&!open.data().orderId&&!open.data().orderPreparing&&millis(open.data().payBy)<Date.now()) ||
            (open.data().status==='active'&&millis(open.data().expiresAt)<Date.now()&&(freeTest(open.data())||open.data().firstDoctorReplyAt))) tx.update(open.ref,{status:'expired',updatedAt:stamp()});
          else return {consultationId:open.id};
        }
      }
      tx.create(cr,{patientUid,doctorUid,doctorName:d.name,doctorSpecialty:d.specialty||'',systemOfMedicine:d.systemOfMedicine,
        concern,feePaise:d.freeChatTest===true?0:d.feePaise,isFreeTest:d.freeChatTest===true,
        financePolicy:{commissionBps:finance.data()?.commissionBps??null,version:finance.data()?.version||0,holdDays:7},
        status:'requested',paymentStatus:d.freeChatTest===true?'not_required':'unpaid',consentVersion:'text-chat-v1',
        createdAt:stamp(),updatedAt:stamp(),requestExpiresAt:ts(Date.now()+24*3600000),
        durationHours:24,firstReplyHours:2,patientUnread:0,doctorUnread:1});
      tx.set(guard,{consultationId:cr.id});
      return {consultationId:cr.id};
    });
  });
  exports.respondConsultation = onCall({region:'asia-south1'},async r=>{
    const u=uid(r),cr=ref(r.data.consultationId);
    if(!['accept','decline'].includes(r.data.action))throw new HttpsError('invalid-argument','Invalid response.');
    return db.runTransaction(async tx=>{
      const [snap,profile]=await Promise.all([tx.get(cr),tx.get(db.collection('chatDoctors').doc(u))]);
      const c=snap.data();
      if(!c||c.doctorUid!==u)throw new HttpsError('permission-denied','Not your consultation.');
      publicDoctor(profile.data());
      if(c.status!=='requested')throw new HttpsError('failed-precondition','Request has already been handled.');
      if(r.data.action==='accept' && millis(c.requestExpiresAt)<Date.now())throw new HttpsError('deadline-exceeded','Request expired.');
      const accept=r.data.action==='accept',test=freeTest(c),now=Date.now();
      if(accept){
        const open=await tx.get(db.collection('consultations').where('doctorUid','==',u).where('status','in',['accepted','active']));
        const occupied=open.docs.filter(doc=>{const v=doc.data();return v.status==='active'?millis(v.expiresAt)>now:!!v.orderId||!!v.orderPreparing||millis(v.payBy)>now;}).length;
        const capacity=Math.max(1,Math.min(20,Number.isInteger(profile.data().maxConcurrent)?profile.data().maxConcurrent:5));
        if(occupied>=capacity)throw new HttpsError('resource-exhausted','Your consultation capacity is full. Finish an existing consultation before accepting another.');
        // Serialize concurrent acceptance transactions for this doctor.
        tx.update(profile.ref,{capacityUpdatedAt:stamp()});
      }
      tx.update(cr,{status:accept?(test?'active':'accepted'):'declined',updatedAt:stamp(),
        acceptedAt:accept?stamp():null,payBy:accept&&!test?ts(now+15*60000):null,
        ...(accept&&test?{activatedAt:stamp(),expiresAt:ts(now+24*3600000)}:{}),patientUnread:1});
      return {ok:true};
    });
  });
  async function activate(cr,payment) {
    return db.runTransaction(async tx=>{
      const snap=await tx.get(cr),c=snap.data();
      if(!c)throw new HttpsError('not-found','Consultation not found.');
      if(freeTest(c))throw new HttpsError('failed-precondition','Free test chats do not accept payments.');
      if(!payment.id||!c.orderId||payment.amount_refunded>0||payment.status!=='captured'||payment.order_id!==c.orderId||payment.amount!==c.feePaise||payment.currency!=='INR')throw new HttpsError('failed-precondition','Payment does not match.');
      if(c.paymentStatus==='paid') {
        if(c.paymentId!==payment.id)throw new HttpsError('already-exists','Payment already recorded.');
        return {status:c.status};
      }
      if(c.status!=='accepted')throw new HttpsError('failed-precondition','Consultation cannot be activated. Contact support.');
      const now=Date.now();
      tx.update(cr,{status:'active',paymentStatus:'paid',paymentId:payment.id,paidAt:stamp(),
        expiresAt:ts(now+c.durationHours*3600000),firstReplyBy:ts(now+c.firstReplyHours*3600000),
        updatedAt:stamp(),patientUnread:1,doctorUnread:1});
      return {status:'active'};
    });
  }
  exports.createConsultationOrder = onCall(paymentOptions,async r=>{
    const u=uid(r),cr=ref(r.data.consultationId);
    const c=await db.runTransaction(async tx=>{
      const snap=await tx.get(cr),c=snap.data();
      if(!c||c.patientUid!==u)throw new HttpsError('permission-denied','Not your consultation.');
      if(c.paymentStatus==='paid'||freeTest(c))return c;
      if(c.status!=='accepted')throw new HttpsError('failed-precondition','Wait for the doctor to accept.');
      const profile=await tx.get(db.collection('chatDoctors').doc(c.doctorUid));
      publicDoctor(profile.data());
      if(c.orderId)return c;
      if(millis(c.payBy)<=Date.now())throw new HttpsError('deadline-exceeded','Payment window expired. Cancel this request and request again.');
      if(c.orderPreparing)throw new HttpsError('failed-precondition','Order is being checked. Contact support before paying again.');
      tx.update(cr,{orderPreparing:true});return c;
    });
    if(c.paymentStatus==='paid'||freeTest(c))return {status:c.status};
    if(c.orderId){
      // Keep the original order. Resolve provider state before re-opening checkout.
      const list=await gateway().orders.fetchPayments(c.orderId);
      const captured=list.items.find(p=>p.status==='captured');
      if(captured)return activate(cr,captured);
      if(list.items.some(p=>p.status!=='failed'))
        throw new HttpsError('failed-precondition','Payment is being checked. Do not pay again.');
      if(millis(c.payBy)<=Date.now())throw new HttpsError('deadline-exceeded','Payment window ended. Check payment status or contact support.');
      return {orderId:c.orderId,amount:c.feePaise,keyId:razorpayKeyId.value()};
    }
    const order=await gateway().orders.create({amount:c.feePaise,currency:'INR',receipt:cr.id,notes:{consultationId:cr.id}});
    if(!order?.id||order.currency!=='INR'||order.amount!==c.feePaise)
      throw new HttpsError('failed-precondition','Order needs review. Contact support before paying.');
    await cr.update({orderId:order.id,orderPreparing:false});
    return {orderId:order.id,amount:c.feePaise,keyId:razorpayKeyId.value()};
  });
  exports.checkConsultationPayment = onCall(paymentOptions,async r=>{
    const u=uid(r),cr=ref(r.data.consultationId),snap=await cr.get(),c=snap.data();
    if(!c||c.patientUid!==u)throw new HttpsError('permission-denied','Not your consultation.');
    if(c.paymentStatus==='paid'||freeTest(c))return {status:c.status};
    if(!c.orderId)return {status:c.status};
    if(r.data.paymentId) {
      if(r.data.orderId!==c.orderId||!sameSignature(`${c.orderId}|${r.data.paymentId}`,r.data.signature,razorpayKeySecret.value()))throw new HttpsError('permission-denied','Invalid payment signature.');
      const p=await gateway().payments.fetch(r.data.paymentId);
      return p.status==='captured'?activate(cr,p):{status:'pending'};
    }
    const list=await gateway().orders.fetchPayments(c.orderId);
    const captured=list.items.find(p=>p.status==='captured');
    if(captured)return activate(cr,captured);
    return {status:'pending',retryAllowed:list.items.every(p=>p.status==='failed')&&millis(c.payBy)>Date.now()};
  });
  exports.sendConsultationMessage = onCall({region:'asia-south1'},async r=>{
    const u=uid(r),cr=ref(r.data.consultationId),messageId=id(r.data.messageId),mr=cr.collection('messages').doc(messageId);
    const imagePath=r.data.imagePath==null?null:r.data.imagePath;
    if(imagePath!==null&&imagePath!==`consultationImages/${cr.id}/${u}/${messageId}`)
      throw new HttpsError('invalid-argument','Invalid image reference.');
    const voicePath=r.data.voicePath??null;
    if(voicePath!==null&&(imagePath!==null||voicePath!==`consultationVoice/${cr.id}/${u}/${messageId}`))
      throw new HttpsError('invalid-argument','Invalid voice note reference.');
    const reportPath=r.data.reportPath??null;
    if(reportPath!==null&&(imagePath!==null||voicePath!==null||reportPath!==`consultationReports/${cr.id}/${u}/${messageId}`))
      throw new HttpsError('invalid-argument','Invalid report reference.');
    const replyId=r.data.replyTo==null?null:id(r.data.replyTo);
    if(replyId&&(replyId===messageId||voicePath||imagePath||reportPath))
      throw new HttpsError('invalid-argument','Reply with a new text message.');
    const body=text(r.data.text??'',imagePath||voicePath||reportPath?0:1,3000);
    function canSend(c) {
      if(!c||!participant(c,u))throw new HttpsError('permission-denied','Not your consultation.');
      if(c.status!=='active'||(c.paymentStatus!=='paid'&&!freeTest(c))||millis(c.expiresAt)<=Date.now()||(!freeTest(c)&&!c.firstDoctorReplyAt&&millis(c.firstReplyBy)<=Date.now()))
        throw new HttpsError('failed-precondition','This chat is closed or awaiting support.');
    }
    function duplicate(c,old) {
      if(!c||!participant(c,u))throw new HttpsError('permission-denied','Not your consultation.');
      if(!old.exists)return false;
      if(old.data().senderUid!==u||(old.data().reply?.id??null)!==replyId||old.data().text!==body||(old.data().image?.path??null)!==imagePath||(old.data().voice?.path??null)!==voicePath||(old.data().report?.path??null)!==reportPath)
        throw new HttpsError('already-exists','Message reference already used.');
      return true;
    }
    let report=null;
    if(reportPath) {
      const [snapshot,old]=await Promise.all([cr.get(),mr.get()]);
      if(duplicate(snapshot.data(),old))return {ok:true};
      canSend(snapshot.data());
      const file=admin.storage().bucket().file(reportPath);
      const [metadata]=await file.getMetadata();
      const size=Number(metadata.size);
      if(metadata.contentType!=='application/pdf'||!Number.isSafeInteger(size)||size<12||size>5*1024*1024)
        throw new HttpsError('invalid-argument','Choose a PDF up to 5 MB.');
      const [bytes]=await file.download();
      if(bytes.length!==size||bytes.subarray(0,5).toString()!=='%PDF-'||!bytes.subarray(-1024).includes('%%EOF'))
        throw new HttpsError('invalid-argument','This file does not appear to be a PDF.');
      report={path:reportPath,size,contentType:'application/pdf'};
    }
    let image=null;
    if(imagePath) {
      const [c,old]=await Promise.all([cr.get(),mr.get()]);
      if(duplicate(c.data(),old))return {ok:true};
      canSend(c.data());
      const bucket=admin.storage().bucket(),file=bucket.file(imagePath);
      let metadata,header;
      try { [metadata]=await file.getMetadata(); [header]=await file.download({start:0,end:23}); }
      catch(e) {if(e.code===404)throw new HttpsError('failed-precondition','Upload the image before sending.');throw e;}
      const size=Number(metadata.size);
      if(metadata.contentType!=='image/png'||!Number.isSafeInteger(size)||size<24||size>5*1024*1024||
        header.length<24||header.subarray(0,8).toString('hex')!=='89504e470d0a1a0a'||header.subarray(12,16).toString()!=='IHDR')
        throw new HttpsError('invalid-argument','Choose a valid image under 5 MB.');
      const width=header.readUInt32BE(16),height=header.readUInt32BE(20);
      if(width<1||height<1||width>4096||height>4096)throw new HttpsError('invalid-argument','Image dimensions are too large.');
      image={path:imagePath,bucket:bucket.name,contentType:'image/png',size,width,height};
    }
    let voice=null;
    if(voicePath) {
      const [snapshot,old]=await Promise.all([cr.get(),mr.get()]);
      if(duplicate(snapshot.data(),old))return {ok:true};
      canSend(snapshot.data());
      const bucket=admin.storage().bucket(),file=bucket.file(voicePath);
      let metadata,header;
      try { [metadata]=await file.getMetadata(); [header]=await file.download({start:0,end:15}); }
      catch(error) {
        if(error.code===404)throw new HttpsError('failed-precondition','Upload the voice note before sending.');
        throw error;
      }
      const size=Number(metadata.size);
      if(metadata.contentType!=='audio/mp4'||!Number.isSafeInteger(size)||size<16||size>4*1024*1024||
        header.subarray(4,8).toString()!=='ftyp')
        throw new HttpsError('invalid-argument','Choose a valid voice note under 4 MB.');
      const levels=r.data.voiceLevels;
      if(levels!=null&&(!Array.isArray(levels)||levels.length>300||levels.some(n=>!Number.isInteger(n)||n<0||n>100)))
        throw new HttpsError('invalid-argument','Invalid voice levels.');
      voice={path:voicePath,size,contentType:'audio/mp4',...(levels?.length?{levels}:{})};
    }
    return db.runTransaction(async tx=>{
      const [snap,old]=await Promise.all([tx.get(cr),tx.get(mr)]);const c=snap.data();
      if(duplicate(c,old))return {ok:true};
      canSend(c);
      const last=c[u===c.patientUid?'lastPatientMessageAt':'lastDoctorMessageAt'];
      if(millis(last)>Date.now()-1000)throw new HttpsError('resource-exhausted','Please wait a moment before sending again.');
      let reply;
      if(replyId){
        const source=(await tx.get(cr.collection('messages').doc(replyId))).data();
        if(!source||![c.patientUid,c.doctorUid].includes(source.senderUid))
          throw new HttpsError('failed-precondition','Original message unavailable.');
        const preview=source.voice?'Voice note':source.image?'Photo':source.report?'PDF report':
          Array.from(String(source.text||'')).slice(0,100).join('');
        reply={id:replyId,preview};
      }
      tx.create(mr,{senderUid:u,text:body,...(reply?{reply}:{}),...(image?{image}:{}),...(voice?{voice}:{}),...(report?{report}:{}),createdAt:stamp()});
      const updates={updatedAt:stamp(),lastMessageId:messageId,
        lastMessageKind:voice?'voice':image?'image':report?'report':'text',
        lastMessageAt:stamp(),[u===c.patientUid?'lastPatientMessageId':'lastDoctorMessageId']:messageId,
        [u===c.patientUid?'doctorUnread':'patientUnread']:admin.firestore.FieldValue.increment(1),[u===c.patientUid?'lastPatientMessageAt':'lastDoctorMessageAt']:stamp()};
      if(u===c.doctorUid&&!c.firstDoctorReplyAt)updates.firstDoctorReplyAt=stamp();
      tx.update(cr,updates);return {ok:true};
    });
  });
  // Ephemeral typing leases and message watermarks are isolated from payment,
  // earnings and notification triggers. Neither client supplies a timestamp.
  exports.chatSignal = onCall({region:'asia-south1'},async r=>{
    const u=uid(r),cr=ref(r.data.consultationId),sr=cr.collection('signals').doc('live');
    const action=r.data.action;
    return db.runTransaction(async tx=>{
      const [room,live]=await Promise.all([tx.get(cr),tx.get(sr)]);
      const c=room.data(),previous=live.data()||{};
      if(!c||!participant(c,u))throw new HttpsError('permission-denied','Not your consultation.');
      const patient=c.patientUid===u,role=patient?'patient':'doctor';
      const patch={};
      if(action==='typing') {
        if(c.status!=='active'||millis(c.expiresAt)<=Date.now()||(!freeTest(c)&&(c.paymentStatus!=='paid'||(!c.firstDoctorReplyAt&&millis(c.firstReplyBy)<=Date.now()))))
          throw new HttpsError('failed-precondition','Chat closed.');
        const field=role+'TypingUntil';
        if(r.data.active===true&&millis(previous[field])>Date.now()+4000)return {ok:true};
        patch[field]=r.data.active===true?ts(Date.now()+6500):null;
      } else if(action==='read'||action==='delivered') {
        const messageId=id(r.data.messageId);
        const m=(await tx.get(cr.collection('messages').doc(messageId))).data();
        if(!m||m.senderUid!==(patient?c.doctorUid:c.patientUid)||!millis(m.createdAt))
          throw new HttpsError('invalid-argument','Expected an incoming message.');
        for(const field of action==='read'?['Delivered','Read']:['Delivered']) {
          const key=role+field;
          if(millis(previous[key])<millis(m.createdAt))patch[key]=m.createdAt;
        }
        const last=c[patient?'lastDoctorMessageId':'lastPatientMessageId'];
        const lastAt=c[patient?'lastDoctorMessageAt':'lastPatientMessageAt'];
        if(action==='read'&&(last===messageId||(!last&&millis(lastAt)<=millis(m.createdAt)))&&c[role+'Unread']>0)
          tx.update(cr,{[role+'Unread']:0});
      } else throw new HttpsError('invalid-argument','Unknown chat signal.');
      if(Object.keys(patch).length)tx.set(sr,{...previous,...patch});
      return {ok:true};
    });
  });
  exports.updateConsultation = onCall({region:'asia-south1'},async r=>{
    const u=uid(r),cr=ref(r.data.consultationId);
    return db.runTransaction(async tx=>{
      const snap=await tx.get(cr),c=snap.data();
      if(!c||!participant(c,u))throw new HttpsError('permission-denied','Not your consultation.');
      const a=r.data.action;
      if(a==='read') {
        if(r.data.statusOnly===true&&(r.data.expectedStatus!==c.status||c[u===c.patientUid?'lastDoctorMessageAt':'lastPatientMessageAt']))return {ok:false};
        tx.update(cr,{[u===c.patientUid?'patientUnread':'doctorUnread']:0});return {ok:true};}
      if(a==='refund'&&u===c.patientUid&&c.paymentStatus==='paid'&&!c.firstDoctorReplyAt&&millis(c.firstReplyBy)<=Date.now()&&c.status==='active') {
        tx.update(cr,{status:'refund_requested',refundRequestedAt:stamp(),updatedAt:stamp()});return {ok:true};
      }
      if(a==='cancel'&&u===c.patientUid&&(c.status==='requested'||(c.status==='accepted'&&!c.orderPreparing&&!c.orderId))) {
        tx.update(cr,{status:'cancelled',updatedAt:stamp()});return {ok:true};
      }
      if(a==='close'&&c.status==='active'&&(c.firstDoctorReplyAt||freeTest(c))) {
        if(!freeTest(c)&&u===c.doctorUid&&millis(c.expiresAt)>Date.now())throw new HttpsError('failed-precondition','The paid consultation window is still open. Only the patient can confirm early completion.');
        tx.update(cr,{status:'completed',completedAt:stamp(),updatedAt:stamp()});return {ok:true};
      }
      throw new HttpsError('failed-precondition','This action is unavailable.');
    });
  });
  const deviceKey = token => require('node:crypto').createHash('sha256').update(token).digest('hex');
  exports.registerConsultationDevice = onCall({region:'asia-south1'},async r=>{
    const u=uid(r),dr=db.collection('consultationDevices').doc(u);
    const removing=r.data.token===null;
    // Old clients' unscoped sign-out must not erase another device's registration.
    if(removing&&!r.data.removeToken)return {ok:true};
    const token=text(removing?r.data.removeToken:r.data.token,10,4096),key=deviceKey(token);
    await db.runTransaction(async tx=>{
      const snapshot=await tx.get(dr),d=snapshot.data()||{},devices={...(d.devices||{})};
      if(d.token)devices[deviceKey(d.token)]={token:d.token,updatedAt:d.updatedAt||stamp()};
      if(removing)delete devices[key];else devices[key]={token,updatedAt:ts(Date.now())};
      const entries=Object.entries(devices).sort((a,b)=>a[0]===key?-1:b[0]===key?1:millis(b[1].updatedAt)-millis(a[1].updatedAt)).slice(0,10);
      tx.set(dr,{devices:Object.fromEntries(entries),updatedAt:stamp()});
    });
    return {ok:true};
  });
  async function notify(recipientUid,consultationId) {
    const dr=db.collection('consultationDevices').doc(recipientUid),device=await dr.get(),d=device.data()||{};
    const tokens=[...new Set([d.token,...Object.values(d.devices||{}).map(v=>v.token)].filter(t=>typeof t==='string'&&t.length>0))].slice(0,10);
    if(!tokens.length)return;
    const c=(await ref(consultationId).get()).data();
    if(!c||!participant(c,recipientUid))return;
    const invalid=[];
    const results=await Promise.allSettled(tokens.map(async token=>{
      try {
        await admin.messaging().send({token,
          notification:{title:'DocQue consultation update',body:'Open DocQue to view your private consultation.'},
          data:{type:'consultation_update',consultationId,recipientUid,recipientType:c.doctorUid===recipientUid?'doctor':'patient'},
          android:{priority:'high',notification:{channelId:'appointment_updates'}},
          apns:{payload:{aps:{sound:'default'}}}});
      } catch(error) {
        if(['messaging/registration-token-not-registered','messaging/invalid-registration-token'].includes(error.code))invalid.push(token);
        else throw error;
      }
    }));
    if(invalid.length)await db.runTransaction(async tx=>{
      const latest=(await tx.get(dr)).data()||{},devices={...(latest.devices||{})};
      for(const token of invalid)delete devices[deviceKey(token)];
      if(latest.token&&!invalid.includes(latest.token))devices[deviceKey(latest.token)]={token:latest.token,updatedAt:latest.updatedAt||stamp()};
      tx.set(dr,{devices,updatedAt:stamp()});
    });
    const failed=results.find(r=>r.status==='rejected');if(failed)throw failed.reason;
  }
  exports.onConsultationChanged = onDocumentWritten('consultations/{consultationId}',async event=>{
    const before=event.data.before.exists?event.data.before.data():null;
    const after=event.data.after.exists?event.data.after.data():null;
    if(!after || before?.status===after.status)return;
    const recipient=!before || after.status==='refund_requested'?after.doctorUid:after.patientUid;
    await notify(recipient,event.params.consultationId);
  });
  exports.onConsultationMessage = onDocumentWritten('consultations/{consultationId}/messages/{messageId}',async event=>{
    if(event.data.before.exists||!event.data.after.exists)return;
    const c=(await ref(event.params.consultationId).get()).data();
    const sender=event.data.after.data().senderUid;
    if(c)await notify(sender===c.patientUid?c.doctorUid:c.patientUid,event.params.consultationId);
  });
  return {
    async webhook(order,payment) {
      const cr=ref(order.notes.consultationId),snap=await cr.get();
      if(!snap.exists)throw new Error('Consultation not found');
      if(!snap.data().orderId)await db.runTransaction(async tx=>{
        const current=await tx.get(cr);
        if(!current.data().orderId)tx.update(cr,{orderId:order.id});
      });
      return activate(cr,payment);
    }
  };
};
