'use strict';
// Server-only earnings ledger. Amounts are integer paise; no client wallet writes.
const DAY = 86400000;
const ms = t => t?.toMillis?.() || (typeof t === 'number' ? t : 0);
const split = (gross, bps) => {
  if (!Number.isSafeInteger(gross) || gross <= 0 || !Number.isInteger(bps) || bps < 0 || bps > 5000) return null;
  const platform = Number(BigInt(gross) * BigInt(bps) / 10000n);
  return {grossPaise: gross, platformPaise: platform, doctorPaise: gross - platform, commissionBps: bps};
};
function state(entry, now = Date.now()) {
  if (entry.refunded) return 'refunded';
  if (entry.batchId) return entry.settled ? 'paid' : 'processing';
  if (!Number.isInteger(entry.doctorPaise)) return 'needs_policy';
  if (entry.blocked) return 'on_hold';
  if (!ms(entry.unlockAt) || ms(entry.unlockAt) > now) return 'pending';
  return 'available';
}
module.exports = function install({exports, db, admin, onCall, HttpsError, onDocumentWritten, paymentOptions, gateway}) {
  const ts = n => admin.firestore.Timestamp.fromMillis(n);
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  const fail = (code, message) => { throw new HttpsError(code, message); };
  const id = s => typeof s === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(s) ? s : fail('invalid-argument', 'Invalid reference.');
  const uid = r => r.auth?.uid || fail('unauthenticated', 'Please sign in.');
  const adminUid = r => { const u = uid(r); if (r.auth.token?.docqueAdmin !== true) fail('permission-denied', 'Founder access required.'); return u; };
  const opts = {region: 'asia-south1'};
  const policyRef = db.doc('marketplaceConfig/finance');
  const publicPolicy = p => ({commissionBps: p?.commissionBps ?? null, holdDays: 7,
    payoutMode: p?.payoutMode === 'route' ? 'route' : 'disabled', schedule: 'manual_review', version: p?.version || 0});
  const serial = v => {
    if (v?.toMillis) return v.toMillis();
    if (Array.isArray(v)) return v.map(serial);
    if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k,x]) => [k,serial(x)]));
    return v;
  };
  const audit = (tx, who, action, target, details = {}) => tx.create(db.collection('financeAudit').doc(), {who, action, target, details, at: stamp()});
  function derived(c, old = {}) {
    // Re-read authoritative current state, never trust trigger delivery order.
    const completion = c.completedAt || (['completed','expired'].includes(c.status) ? c.expiresAt || c.updatedAt : null);
    const end = c.firstDoctorReplyAt && completion ? Math.max(ms(completion), ms(c.expiresAt)) : 0;
    return {consultationStatus: c.status, blocked: old.manualHold === true || old.providerBlocked === true || c.status === 'refund_requested' || c.paymentStatus === 'refunded',
      refunded: c.paymentStatus === 'refunded' || old.refunded === true,
      unlockAt: end ? ts(end + 7 * DAY) : null};
  }
  async function syncEntry(consultationId) {
    const cr = db.doc(`consultations/${id(consultationId)}`), er = db.doc(`doctorEarnings/${id(consultationId)}`);
    await db.runTransaction(async tx => {
      const [cs, es] = await Promise.all([tx.get(cr), tx.get(er)]), c = cs.data(), old = es.data();
      if (!c || c.isFreeTest === true || !c.paymentId || !['paid','refunded'].includes(c.paymentStatus) || c.feePaise <= 0) return;
      const parts = split(c.feePaise, c.financePolicy?.commissionBps);
      if (!old) tx.create(er, {doctorUid: c.doctorUid, doctorName: c.doctorName || 'Doctor', patientUid: c.patientUid,
        consultationId: cr.id, paymentId: c.paymentId, grossPaise: c.feePaise, ...(parts || {}),
        policyVersion: c.financePolicy?.version || null, createdAt: c.paidAt || stamp(), ...derived(c)});
      else tx.update(er, {...derived(c, old), updatedAt: stamp()});
    });
  }
  exports.syncDoctorEarnings = onDocumentWritten({document:'consultations/{consultationId}',region:'asia-south1'}, e => syncEntry(e.params.consultationId));

  const entryView = d => ({id: d.id, ...serial(d.data()), state: state(d.data())});
  async function page(collection, data = {}, filter) {
    let q = db.collection(collection);
    if (filter) q = q.where(filter[0], '==', filter[1]);
    q = q.orderBy(admin.firestore.FieldPath.documentId()).limit(51);
    if (data.cursor) q = q.startAfter(id(data.cursor));
    const s = await q.get(), docs = s.docs.slice(0,50);
    return {docs, nextCursor: s.size > 50 ? docs.at(-1).id : null};
  }
  exports.getDoctorWallet = onCall(opts, async r => {
    const u = uid(r);
    const p = await page('doctorEarnings',r.data || {}, ['doctorUid',u]);
    // Summary is explicitly scoped to the returned page, preventing misleading truncated totals.
    return {items:p.docs.map(entryView),nextCursor:p.nextCursor,holdDays:7,
      notice:'Each consultation unlocks 7 days after its service window and completion. Refund or dispute holds may delay payout.'};
  });
  exports.adminMarketplace = onCall(opts, async r => {
    const u = adminUid(r), d = r.data || {}, action = d.action;
    if (action === 'settings') {
      const p = (await policyRef.get()).data();
      return {policy: publicPolicy(p)};
    }
    if (action === 'save_settings') {
      if (!Number.isInteger(d.commissionBps) || d.commissionBps < 0 || d.commissionBps > 5000) fail('invalid-argument','Choose commission between 0% and 50%.');
      // Provider activation cannot be enabled from the browser: requires separate provisioning.
      await db.runTransaction(async tx => {
        const old = (await tx.get(policyRef)).data() || {};
        tx.set(policyRef,{...old,commissionBps:d.commissionBps,holdDays:7,version:(old.version||0)+1,updatedAt:stamp()});
        audit(tx,u,'commission_updated','finance',{commissionBps:d.commissionBps});
      }); return {ok:true};
    }
    const collections = {earnings:'doctorEarnings',payouts:'doctorPayoutBatches',doctors:'chatDoctors',consultations:'consultations',audit:'financeAudit',refunds:'marketplaceRefunds'};
    if (collections[action]) {
      const p = await page(collections[action], d);
      return {items:p.docs.map(doc => {
        if(action==='earnings') return entryView(doc);
        const v=serial(doc.data());
        // Admin directory deliberately excludes medical concern/messages and device tokens.
        if(action==='consultations') return {id:doc.id,doctorUid:v.doctorUid,doctorName:v.doctorName,patientUid:v.patientUid,status:v.status,paymentStatus:v.paymentStatus,feePaise:v.feePaise,paymentId:v.paymentId,updatedAt:v.updatedAt,expiresAt:v.expiresAt};
        if(action==='doctors') return {id:doc.id,name:v.name,specialty:v.specialty,qualification:v.qualification,registrationNumber:v.registrationNumber,enabled:v.enabled,verified:v.verified,feePaise:v.feePaise,acceptingRequests:v.acceptingRequests,lastSeenAt:v.lastSeenAt};
        return {id:doc.id,...v};
      }),nextCursor:p.nextCursor};
    }
    if (action==='update_doctor') {
      const dr=db.doc(`chatDoctors/${id(d.doctorUid)}`);
      if(typeof d.enabled!=='boolean'||typeof d.verified!=='boolean')fail('invalid-argument','Choose enabled and verification status.');
      await db.runTransaction(async tx=>{
        const doc=await tx.get(dr);if(!doc.exists)fail('not-found','Doctor not found.');
        tx.update(dr,{enabled:d.enabled,verified:d.verified,updatedAt:stamp()});
        audit(tx,u,'doctor_access_updated',dr.id,{enabled:d.enabled,verified:d.verified});
      });return {ok:true};
    }
    if(action==='hold') {
      const er=db.doc(`doctorEarnings/${id(d.entryId)}`);
      if(typeof d.hold!=='boolean'||typeof d.reason!=='string'||d.reason.trim().length<5||d.reason.length>500)fail('invalid-argument','Enter a reason (5–500 characters).');
      await db.runTransaction(async tx=>{
        const e=(await tx.get(er)).data();if(!e)fail('not-found','Earnings not found.');
        const c=(await tx.get(db.doc(`consultations/${e.consultationId}`))).data();
        if(e.batchId)fail('failed-precondition','Earnings are already reserved for payout. Reconcile or cancel the draft batch first.');
        tx.update(er,{manualHold:d.hold,...derived(c,{...e,manualHold:d.hold}),holdReason:d.reason.trim()});
        audit(tx,u,d.hold?'earnings_held':'earnings_released',er.id,{reason:d.reason.trim()});
      });return {ok:true};
    }
    if(action==='apply_legacy_policy') {
      const cr=db.doc(`consultations/${id(d.consultationId)}`);
      await db.runTransaction(async tx=>{
        const [cs,ps,es]=await Promise.all([tx.get(cr),tx.get(policyRef),tx.get(db.doc(`doctorEarnings/${cr.id}`))]);
        const c=cs.data(), p=ps.data();
        if(!c||Number.isInteger(c.financePolicy?.commissionBps)||es.data()?.batchId||!split(c.feePaise,p?.commissionBps))fail('failed-precondition','Policy already assigned or configuration missing.');
        const parts=split(c.feePaise,p.commissionBps);
        tx.update(cr,{financePolicy:publicPolicy(p)});
        if(es.exists)tx.update(es.ref,{...parts,policyVersion:p.version});
        audit(tx,u,'legacy_policy_assigned',cr.id,{commissionBps:p.commissionBps});
      });await syncEntry(cr.id);return {ok:true};
    }
    if(action==='prepare_payout') {
      const doctorUid=id(d.doctorUid),batchId=id(d.batchId);
      if(!Array.isArray(d.entryIds)||!d.entryIds.length||d.entryIds.length>50||new Set(d.entryIds).size!==d.entryIds.length)fail('invalid-argument','Select 1–50 unique earnings.');
      const ids=d.entryIds.map(id).sort(), br=db.doc(`doctorPayoutBatches/${batchId}`);
      return db.runTransaction(async tx=>{
        const old=await tx.get(br);
        if(old.exists){if(old.data().doctorUid!==doctorUid||JSON.stringify(old.data().entryIds)!==JSON.stringify(ids))fail('already-exists','Batch reference used.');return {batch:serial(old.data()),id:br.id};}
        const es=await Promise.all(ids.map(i=>tx.get(db.doc(`doctorEarnings/${i}`))));
        const cs=await Promise.all(es.map(e=>tx.get(db.doc(`consultations/${e.id}`))));
        let total=0;
        for(let i=0;i<es.length;i++){
          const e=es[i].data(),c=cs[i].data();
          if(!e||e.doctorUid!==doctorUid||!c||c.paymentStatus!=='paid'||state({...e,...derived(c,e)})!=='available')fail('failed-precondition','One or more earnings are held, locked, or already included in a payout. Refresh the list.');
          total+=e.doctorPaise;
        }
        if(!Number.isSafeInteger(total)||total<=0)fail('failed-precondition','No payable earnings.');
        const batch={doctorUid,entryIds:ids,amountPaise:total,status:'draft',createdBy:u,createdAt:stamp()};
        tx.create(br,batch);for(const e of es)tx.update(e.ref,{batchId:br.id});
        audit(tx,u,'payout_prepared',br.id,{amountPaise:total,count:ids.length});return {id:br.id,amountPaise:total,status:'draft'};
      });
    }
    if(action==='cancel_payout') {
      const br=db.doc(`doctorPayoutBatches/${id(d.batchId)}`);
      await db.runTransaction(async tx=>{
        const b=(await tx.get(br)).data();if(!b||b.status!=='draft')fail('failed-precondition','Only an unsubmitted draft can be cancelled.');
        const es=await Promise.all(b.entryIds.map(i=>tx.get(db.doc(`doctorEarnings/${i}`))));
        for(const e of es)if(e.data()?.batchId===br.id)tx.update(e.ref,{batchId:admin.firestore.FieldValue.delete()});
        tx.update(br,{status:'cancelled',updatedAt:stamp()});audit(tx,u,'payout_cancelled',br.id);
      });return {ok:true};
    }
    fail('invalid-argument','Unknown action.');
  });

  // A transfer with an uncertain outcome is reconciled, never blindly retried.
  exports.submitDoctorPayout = onCall(paymentOptions, async r => {
    const u=adminUid(r),br=db.doc(`doctorPayoutBatches/${id(r.data.batchId)}`);
    const batch=await db.runTransaction(async tx=>{
      const [bs,ps]=await Promise.all([tx.get(br),tx.get(policyRef)]),b=bs.data(),p=ps.data();
      if(!b)fail('not-found','Payout not found.');
      if(p?.payoutMode!=='route')fail('failed-precondition','Live payouts are disabled. Complete provider onboarding first.');
      const account=(await tx.get(db.doc(`doctorSettlementAccounts/${b.doctorUid}`))).data();
      if(!account?.verified||!/^acc_[A-Za-z0-9]+$/.test(account.routeAccountId||''))fail('failed-precondition','Doctor settlement account is not verified.');
      if(!['draft','processing','needs_reconciliation'].includes(b.status))fail('failed-precondition','Batch cannot be submitted.');
      if(b.routeAccountId && b.routeAccountId!==account.routeAccountId)fail('failed-precondition','The settlement account changed after submission. Reconcile the existing payout; its recipient cannot be changed.');
      const es=await Promise.all(b.entryIds.map(i=>tx.get(db.doc(`doctorEarnings/${i}`))));
      const cs=await Promise.all(b.entryIds.map(i=>tx.get(db.doc(`consultations/${i}`))));
      for(let i=0;i<es.length;i++){
        const e=es[i].data(),c=cs[i].data();
        if(!e||e.batchId!==br.id||!c||c.paymentStatus!=='paid'||state({...e,batchId:null,...derived(c,e)})!=='available')fail('failed-precondition','An included consultation is no longer eligible. Cancel this draft and review.');
      }
      tx.update(br,{status:'processing',routeAccountId:account.routeAccountId,submittedAt:b.submittedAt||stamp(),checkedAt:ts(0)});
      audit(tx,u,'payout_submitted',br.id);return {...b,routeAccountId:account.routeAccountId};
    });
    // Sequential operations keep failures isolated. Each entry has a durable dispatch claim.
    for(const entryId of batch.entryIds){
      const er=db.doc(`doctorEarnings/${entryId}`);
      const e=await db.runTransaction(async tx=>{
        const e=(await tx.get(er)).data();
        if(e.dispatchStartedAt)return null;
        tx.update(er,{dispatchStartedAt:stamp()});return e;
      });
      if(!e)continue;
      try{
        const payment=await gateway().payments.fetch(e.paymentId);
        if(payment.status!=='captured'||payment.currency!=='INR'||payment.amount!==e.grossPaise||(payment.amount_refunded||0)>0)throw new Error('Payment not eligible for transfer');
        const result=await gateway().payments.transfer(e.paymentId,{transfers:[{account:batch.routeAccountId,amount:e.doctorPaise,currency:'INR',notes:{docqueEntry:entryId,docqueBatch:br.id}}]});
        const transfer=result.items?.[0];if(!transfer?.id)throw new Error('Transfer acknowledgement missing');
        await er.update({transferId:transfer.id,providerStatus:transfer.status||'created'});
      }catch(_){await er.update({providerStatus:'needs_reconciliation'});await br.update({status:'needs_reconciliation'});}
    }
    return {ok:true,message:'Submitted. Check settlement to confirm bank payment.'};
  });
  async function checkPayout(batchId,u){
    const br=db.doc(`doctorPayoutBatches/${id(batchId)}`),b=(await br.get()).data();
    if(!b||!['processing','needs_reconciliation','paid'].includes(b.status))fail('failed-precondition','Batch has not been submitted.');
    let allPaid=true;
    for(const entryId of b.entryIds){
      const er=db.doc(`doctorEarnings/${entryId}`),e=(await er.get()).data();
      let transfer=e.transferId?await gateway().transfers.fetch(e.transferId):null;
      if(!transfer){
        const result=await gateway().payments.fetchTransfer(e.paymentId);
        const matches=(result.items||[]).filter(t=>t.notes?.docqueEntry===entryId&&t.notes?.docqueBatch===br.id);
        if(matches.length===1)transfer=matches[0];
      }
      const matches=transfer&&transfer.recipient===b.routeAccountId&&transfer.amount===e.doctorPaise&&transfer.currency==='INR'&&transfer.source===e.paymentId;
      const paid=!!(matches&&transfer.settlement_status==='settled'&&transfer.recipient_settlement_id&&!(transfer.amount_reversed>0));
      allPaid=allPaid&&paid;
      await er.update({settled:paid,providerStatus:matches?transfer.settlement_status||transfer.status:'needs_reconciliation',...(matches?{transferId:transfer.id,settlementId:transfer.recipient_settlement_id||null}:{}),checkedAt:stamp()});
    }
    await db.runTransaction(async tx=>{
      tx.update(br,{status:allPaid?'paid':'needs_reconciliation',checkedAt:stamp()});audit(tx,u,'payout_checked',br.id,{allPaid});
    });return {status:allPaid?'paid':'needs_reconciliation'};
  }
  exports.checkDoctorPayout=onCall(paymentOptions,r=>checkPayout(r.data.batchId,adminUid(r)));
  exports.reconcileConsultationFinance = onCall(paymentOptions,async r=>{
    const u=adminUid(r),cr=db.doc(`consultations/${id(r.data.consultationId)}`),c=(await cr.get()).data();
    if(!c?.paymentId)fail('failed-precondition','No recorded payment.');
    const p=await gateway().payments.fetch(c.paymentId);
    if(p.id!==c.paymentId||p.amount!==c.feePaise||p.currency!=='INR'||p.order_id!==c.orderId)fail('failed-precondition','Provider payment does not match. No balance was changed.');
    await syncEntry(cr.id);
    const refunded=p.status==='refunded'&&p.amount_refunded===c.feePaise;
    const providerBlocked=p.status!=='captured'||(p.amount_refunded||0)>0;
    await db.runTransaction(async tx=>{
      const er=db.doc(`doctorEarnings/${cr.id}`),e=(await tx.get(er)).data();
      const current=(await tx.get(cr)).data();
      if(e)tx.update(er,{providerBlocked,...derived(current,{...e,providerBlocked}),...(refunded?{refunded:true}:{}),providerCheckedAt:stamp()});
      if(refunded)tx.update(cr,{paymentStatus:'refunded',status:'refunded',updatedAt:stamp()});
      if(e?.batchId&&providerBlocked)tx.update(db.doc(`doctorPayoutBatches/${e.batchId}`),{status:'needs_reconciliation'});
      audit(tx,u,'payment_checked',cr.id,{providerStatus:p.status,amountRefunded:p.amount_refunded||0});
    });
    return {providerStatus:p.status,amountRefunded:p.amount_refunded||0,message:refunded?'Full refund confirmed. Earnings are no longer payable.':providerBlocked?'Provider status needs review. Earnings are blocked from new payouts.':'Captured payment verified and earnings synchronised.'};
  });
  exports.refundConsultationFinance = onCall(paymentOptions,async r=>{
    const u=adminUid(r),cr=db.doc(`consultations/${id(r.data.consultationId)}`),rr=db.doc(`marketplaceRefunds/${cr.id}`),er=db.doc(`doctorEarnings/${cr.id}`);
    const reason=typeof r.data.reason==='string'?r.data.reason.trim():'';
    if(reason.length<5||reason.length>500)fail('invalid-argument','Enter the refund reason (5–500 characters).');
    const c=await db.runTransaction(async tx=>{
      const [cs,rs,es]=await Promise.all([tx.get(cr),tx.get(rr),tx.get(er)]),c=cs.data();
      if(rs.exists)fail('already-exists','Refund already requested. Use Check refund; do not submit again.');
      if(!c||c.paymentStatus!=='paid'||!c.paymentId||c.isFreeTest||es.data()?.batchId)fail('failed-precondition','Payment is missing or reserved for payout. Cancel the draft first; submitted payouts require provider support.');
      tx.create(rr,{consultationId:cr.id,paymentId:c.paymentId,amountPaise:c.feePaise,status:'processing',reason,createdAt:stamp()});
      tx.update(cr,{status:'refund_requested',updatedAt:stamp()});
      if(es.exists)tx.update(er,{blocked:true,manualHold:true,holdReason:'Refund in progress'});
      audit(tx,u,'refund_submitted',cr.id,{reason});return c;
    });
    try{
      const result=await gateway().payments.refund(c.paymentId,{amount:c.feePaise,notes:{docqueConsultation:cr.id}});
      await rr.update({refundId:result.id,status:result.status||'pending'});
    }catch(_){await rr.update({status:'needs_reconciliation'});}
    return {ok:true,message:'Refund requested. Check refund to confirm its outcome.'};
  });
  exports.checkConsultationRefund = onCall(paymentOptions,async r=>{
    const u=adminUid(r),cr=db.doc(`consultations/${id(r.data.consultationId)}`),rr=db.doc(`marketplaceRefunds/${cr.id}`),record=(await rr.get()).data();
    if(!record)fail('not-found','Refund not found.');
    const p=await gateway().payments.fetch(record.paymentId);
    if(p.id!==record.paymentId||p.amount!==record.amountPaise||p.currency!=='INR')fail('failed-precondition','Payment mismatch.');
    const done=p.status==='refunded'&&p.amount_refunded===record.amountPaise;
    await db.runTransaction(async tx=>{
      tx.update(rr,{status:done?'refunded':'needs_reconciliation',checkedAt:stamp()});
      if(done)tx.update(cr,{paymentStatus:'refunded',status:'refunded',updatedAt:stamp()});
      audit(tx,u,'refund_checked',cr.id,{confirmed:done});
    });await syncEntry(cr.id);return {status:done?'refunded':'needs_reconciliation'};
  });
  async function reconcilePendingPayouts(){
    if((await policyRef.get()).data()?.payoutMode!=='route')return;
    const pending=await db.collection('doctorPayoutBatches').where('status','in',['processing','needs_reconciliation']).orderBy('checkedAt','asc').limit(30).get();
    for(const b of pending.docs){try{await checkPayout(b.id,'system:reconciliation');}catch(_){await b.ref.update({status:'needs_reconciliation',checkedAt:stamp()});}}
  }
  return {syncEntry,publicPolicy,reconcilePendingPayouts};
};
module.exports.split=split;
module.exports.state=state;
