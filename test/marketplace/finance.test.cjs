const {test,beforeEach,after}=require('node:test');
const assert=require('node:assert/strict');
const admin=require('firebase-admin');
assert.equal(process.env.GCLOUD_PROJECT,'demo-docque-attendance');
assert.match(process.env.FIRESTORE_EMULATOR_HOST||'',/^(127\.0\.0\.1|localhost):8180$/);
admin.initializeApp({projectId:process.env.GCLOUD_PROJECT});
const db=admin.firestore(),handlers={};
class HttpsError extends Error{constructor(code,message){super(message);this.code=code;}}
const expose=(_,f)=>f,now=Date.now(),day=86400000,ts=ms=>admin.firestore.Timestamp.fromMillis(ms);
const founder={uid:'founder',token:{docqueAdmin:true}},doctor={uid:'d1',token:{}},stranger={uid:'d2',token:{}};
let payments,transfers,dispatches,refundCalls,failTransfer;
const gateway=()=>({payments:{fetch:async id=>payments[id],transfer:async(id,d)=>{dispatches++;const t={id:'trf_'+id,source:id,recipient:d.transfers[0].account,amount:d.transfers[0].amount,currency:'INR',notes:d.transfers[0].notes,settlement_status:'pending'};transfers[id]=t;if(failTransfer)throw Error('connection lost');return {items:[t]};},fetchTransfer:async id=>({items:transfers[id]?[transfers[id]]:[]}),refund:async(id,d)=>{refundCalls++;return {id:'rf_1',status:'pending'};}},transfers:{fetch:async id=>Object.values(transfers).find(t=>t.id===id)}});
const finance=require('../../functions/marketplace')({exports:handlers,db,admin,onCall:expose,HttpsError,onDocumentWritten:expose,paymentOptions:{},gateway});
require('../../functions/doctor_availability')({exports:handlers,db,admin,onCall:expose,HttpsError});
require('../../functions/consultations')({exports:handlers,db,admin,onCall:expose,HttpsError,onDocumentWritten:expose,paymentOptions:{},gateway});
const call=(action,data={},auth=founder)=>handlers.adminMarketplace({auth,data:{action,...data}});
const invoke=(name,data={},auth=founder)=>handlers[name]({auth,data});
const deny=(promise,code)=>assert.rejects(promise,e=>e.code===code);
const entry=async id=>(await db.doc('doctorEarnings/'+id).get()).data();
async function consultation(id,patch={}){
 const c={doctorUid:'d1',doctorName:'Dr Demo',patientUid:'p1',feePaise:19900,paymentId:'pay_'+id,orderId:'order_'+id,paymentStatus:'paid',status:'completed',paidAt:ts(now-10*day),completedAt:ts(now-8*day),expiresAt:ts(now-8*day),firstDoctorReplyAt:ts(now-9*day),financePolicy:{commissionBps:1000,version:1},...patch};
 await db.doc('consultations/'+id).set(c);payments[c.paymentId]={id:c.paymentId,order_id:c.orderId,status:'captured',amount:c.feePaise,currency:'INR'};await finance.syncEntry(id);return c;
}
beforeEach(async()=>{
 await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`,{method:'DELETE'});
 payments={};transfers={};dispatches=0;refundCalls=0;failTransfer=false;
 await db.doc('marketplaceConfig/finance').set({commissionBps:1000,version:1,payoutMode:'disabled'});
 await db.doc('chatDoctors/d1').set({enabled:true,verified:true,name:'Dr Demo',qualification:'MBBS',registrationNumber:'TEST',systemOfMedicine:'Modern medicine',feePaise:19900,acceptingRequests:true,onlineUntil:ts(now+900000)});
});
after(()=>admin.app().delete());
test('split is integer paise, conserves gross and rejects missing policy',()=>{
 const {split}=require('../../functions/marketplace');assert.deepEqual(split(19901,1000),{grossPaise:19901,platformPaise:1990,doctorPaise:17911,commissionBps:1000});assert.equal(split(19900,null),null);assert.equal(split(-1,1000),null);
});
test('finance API rejects patients, doctors and missing auth',async()=>{
 await deny(call('earnings',{},doctor),'permission-denied');await deny(call('save_settings',{commissionBps:0},stranger),'permission-denied');await deny(call('earnings',{},null),'unauthenticated');
});
test('duplicate and out-of-order triggers produce one current earnings record',async()=>{
 await consultation('c1');await Promise.all([finance.syncEntry('c1'),finance.syncEntry('c1')]);assert.equal((await db.collection('doctorEarnings').get()).size,1);assert.equal((await entry('c1')).doctorPaise,17910);
 await db.doc('consultations/c1').update({status:'refund_requested'});await finance.syncEntry('c1');assert.equal((await entry('c1')).blocked,true);
});
test('free test chats do not generate payable earnings',async()=>{await consultation('free',{feePaise:0,isFreeTest:true,paymentStatus:'not_required'});assert.equal(await entry('free'),undefined);});
test('missing commission creates needs-policy record, never invents a deduction',async()=>{await consultation('c1',{financePolicy:{commissionBps:null}});assert.equal((await call('earnings')).items[0].state,'needs_policy');await call('apply_legacy_policy',{consultationId:'c1'});assert.equal((await entry('c1')).doctorPaise,17910);});
test('each consultation is locked seven full days after the later of completion and service window',async()=>{
 await consultation('c1',{completedAt:ts(now-9*day),expiresAt:ts(now-6*day)});const e=await entry('c1');assert.equal(e.unlockAt.toMillis(),now+day);assert.equal((await call('earnings')).items[0].state,'pending');
 await deny(call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']}),'failed-precondition');
});
test('wallet is owner-only and cannot be redirected by supplying a doctor ID',async()=>{await consultation('c1');assert.equal((await invoke('getDoctorWallet',{},doctor)).items.length,1);assert.equal((await invoke('getDoctorWallet',{doctorUid:'d1'},stranger)).items.length,0);});
test('concurrent payout batches cannot reserve the same earnings twice',async()=>{
 await consultation('c1');const rs=await Promise.allSettled(['b1','b2'].map(batchId=>call('prepare_payout',{doctorUid:'d1',batchId,entryIds:['c1']})));assert.equal(rs.filter(r=>r.status==='fulfilled').length,1);assert.equal((await db.collection('doctorPayoutBatches').get()).size,1);
});
test('batch retry is idempotent; wrong doctor and repeated entry IDs rejected',async()=>{
 await consultation('c1');await deny(call('prepare_payout',{doctorUid:'d2',batchId:'wrong',entryIds:['c1']}),'failed-precondition');await deny(call('prepare_payout',{doctorUid:'d1',batchId:'dup',entryIds:['c1','c1']}),'invalid-argument');
 await call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']});await call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']});assert.equal((await db.collection('doctorPayoutBatches').get()).size,1);
});
test('refund request racing a payout reservation has one winner',async()=>{
 await consultation('c1');const results=await Promise.allSettled([call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']}),invoke('refundConsultationFinance',{consultationId:'c1',reason:'Doctor unable to consult'})]);assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
});
test('cancel draft releases earnings; payout disabled by default',async()=>{
 await consultation('c1');await call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']});await deny(invoke('submitDoctorPayout',{batchId:'b1'}),'failed-precondition');assert.equal(dispatches,0);await call('cancel_payout',{batchId:'b1'});assert.equal((await call('earnings')).items[0].state,'available');
});
async function payoutReady(){await consultation('c1');await call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']});await db.doc('marketplaceConfig/finance').update({payoutMode:'route'});await db.doc('doctorSettlementAccounts/d1').set({verified:true,routeAccountId:'acc_demo'});}
test('provider transfer is dispatched once even with repeated submission',async()=>{await payoutReady();await invoke('submitDoctorPayout',{batchId:'b1'});await invoke('submitDoctorPayout',{batchId:'b1'});assert.equal(dispatches,1);await deny(call('cancel_payout',{batchId:'b1'}),'failed-precondition');});
test('a submitted payout cannot be redirected to a changed settlement account',async()=>{
 await payoutReady();await invoke('submitDoctorPayout',{batchId:'b1'});await db.doc('doctorSettlementAccounts/d1').update({routeAccountId:'acc_changed'});
 await deny(invoke('submitDoctorPayout',{batchId:'b1'}),'failed-precondition');assert.equal(dispatches,1);assert.equal((await db.doc('doctorPayoutBatches/b1').get()).data().routeAccountId,'acc_demo');
 transfers.pay_c1.settlement_status='settled';transfers.pay_c1.recipient_settlement_id='setl_original';assert.equal((await invoke('checkDoctorPayout',{batchId:'b1'})).status,'paid');
});
test('provider reconciliation holds partial refunds, recognises full refunds and imports legacy earnings',async()=>{
 await consultation('c1');await db.doc('doctorEarnings/c1').delete();await invoke('reconcileConsultationFinance',{consultationId:'c1'});assert.equal((await entry('c1')).doctorPaise,17910);
 payments.pay_c1.amount_refunded=100;await invoke('reconcileConsultationFinance',{consultationId:'c1'});await call('hold',{entryId:'c1',hold:false,reason:'Investigate partial refund'});assert.equal((await call('earnings')).items[0].state,'on_hold');
 await deny(call('prepare_payout',{doctorUid:'d1',batchId:'b1',entryIds:['c1']}),'failed-precondition');
 payments.pay_c1.status='refunded';payments.pay_c1.amount_refunded=19900;await invoke('reconcileConsultationFinance',{consultationId:'c1'});assert.equal((await call('earnings')).items[0].state,'refunded');assert.equal((await db.doc('consultations/c1').get()).data().paymentStatus,'refunded');
});
test('unknown provider outcome is reconciled without creating another transfer',async()=>{
 await payoutReady();failTransfer=true;await invoke('submitDoctorPayout',{batchId:'b1'});assert.equal((await entry('c1')).providerStatus,'needs_reconciliation');await invoke('submitDoctorPayout',{batchId:'b1'});assert.equal(dispatches,1);
 transfers.pay_c1.settlement_status='settled';transfers.pay_c1.recipient_settlement_id='setl_1';assert.equal((await invoke('checkDoctorPayout',{batchId:'b1'})).status,'paid');assert.equal((await call('earnings')).items[0].state,'paid');
});
test('a created transfer or wrong recipient is never reported as paid',async()=>{await payoutReady();await invoke('submitDoctorPayout',{batchId:'b1'});assert.equal((await invoke('checkDoctorPayout',{batchId:'b1'})).status,'needs_reconciliation');transfers.pay_c1.settlement_status='settled';transfers.pay_c1.recipient_settlement_id='setl_1';transfers.pay_c1.recipient='acc_wrong';assert.equal((await invoke('checkDoctorPayout',{batchId:'b1'})).status,'needs_reconciliation');});
test('provider refund detected at transfer time blocks outgoing money',async()=>{await payoutReady();payments.pay_c1.status='refunded';payments.pay_c1.amount_refunded=19900;await invoke('submitDoctorPayout',{batchId:'b1'});assert.equal(dispatches,0);});
test('full refund stays processing until provider confirms full amount; duplicate request blocked',async()=>{await consultation('c1');await invoke('refundConsultationFinance',{consultationId:'c1',reason:'Missed doctor response'});await deny(invoke('refundConsultationFinance',{consultationId:'c1',reason:'Missed doctor response'}),'already-exists');assert.equal(refundCalls,1);assert.equal((await invoke('checkConsultationRefund',{consultationId:'c1'})).status,'needs_reconciliation');payments.pay_c1.status='refunded';payments.pay_c1.amount_refunded=19900;assert.equal((await invoke('checkConsultationRefund',{consultationId:'c1'})).status,'refunded');assert.equal((await call('earnings')).items[0].state,'refunded');});
test('manual hold cannot be released over an unresolved consultation refund',async()=>{await consultation('c1',{status:'refund_requested'});await call('hold',{entryId:'c1',hold:false,reason:'Check existing case'});assert.equal((await call('earnings')).items[0].state,'on_hold');});
test('heartbeat lease and availability are doctor-only; no cancellation of commitments',async()=>{await deny(invoke('doctorHeartbeat',{},stranger),'permission-denied');await invoke('doctorHeartbeat',{},doctor);await invoke('setDoctorAvailability',{accepting:false},doctor);const d=(await db.doc('chatDoctors/d1').get()).data();assert.equal(d.acceptingRequests,false);assert(d.onlineUntil.toMillis()>Date.now());});
test('requests snapshot commission and reject offline doctors',async()=>{
 const data={doctorUid:'d1',requestId:'request1',concern:'Synthetic test concern',consent:true},patient={uid:'p2',token:{}};
 await invoke('requestConsultation',data,patient);assert.equal((await db.doc('consultations/request1').get()).data().financePolicy.commissionBps,1000);
 await db.doc('chatDoctors/d1').update({onlineUntil:ts(now-day)});await deny(invoke('requestConsultation',{...data,requestId:'request2'},patient),'failed-precondition');
});
test('capacity serializes simultaneous acceptances and permits multiple patients up to limit',async()=>{
 await db.doc('chatDoctors/d1').update({maxConcurrent:2});
 for(let i=1;i<=3;i++)await db.doc('consultations/r'+i).set({doctorUid:'d1',patientUid:'p'+i,status:'requested',requestExpiresAt:ts(now+day),feePaise:19900});
 const results=await Promise.allSettled([1,2,3].map(i=>invoke('respondConsultation',{consultationId:'r'+i,action:'accept'},doctor)));assert.equal(results.filter(r=>r.status==='fulfilled').length,2);
});
test('doctor cannot close paid chat early to accelerate earnings; patient can confirm completion',async()=>{await consultation('c1',{status:'active',expiresAt:ts(now+day)});await deny(invoke('updateConsultation',{consultationId:'c1',action:'close'},doctor),'failed-precondition');await invoke('updateConsultation',{consultationId:'c1',action:'close'},{uid:'p1'});assert.equal((await db.doc('consultations/c1').get()).data().status,'completed');});
