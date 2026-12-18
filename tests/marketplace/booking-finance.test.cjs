'use strict';
const {test,beforeEach,after}=require('node:test');
const assert=require('node:assert/strict');
const admin=require('firebase-admin');
assert.equal(process.env.GCLOUD_PROJECT,'demo-docque-attendance');
assert.match(process.env.FIRESTORE_EMULATOR_HOST||'',/^(127\.0\.0\.1|localhost):8180$/);
admin.initializeApp({projectId:process.env.GCLOUD_PROJECT});
const db=admin.firestore(),handlers={};
class HttpsError extends Error {constructor(code,message){super(message);this.code=code;}}
const expose=(_,f)=>f,stamp=()=>admin.firestore.Timestamp.now();
const founder={uid:'founder',token:{docqueAdmin:true}},patient={uid:'patient',token:{}};
let provider,refundCalls,failRefund;
const gateway=()=>({payments:{fetch:async id=>provider[id],refund:async()=>{refundCalls++;if(failRefund)throw Error('lost acknowledgement');return {id:'rfnd_test',status:'pending'};}}});
const svc=require('../../functions/booking_finance')({exports:handlers,db,admin,onCall:expose,onDocumentWritten:expose,HttpsError,paymentOptions:{},gateway,recoverAttempt:async()=>({status:'pending'})});
const call=(name,data,auth=founder)=>handlers[name]({auth,data});
const api=(action,data={},auth=founder)=>call('adminClinicBookings',{action,...data},auth);
const deny=(p,code)=>assert.rejects(p,e=>e.code===code);
const entry=async()=> (await svc.refs('c1','b1').ledger.get()).data();
async function paid(legacy=false){
 const refs=svc.refs('c1','b1');
 const b={name:'Synthetic patient',date:'2026-11-23',token:1,status:'waiting',bookingFee:19,consultationFee:500,paymentMethod:'online',paymentStatus:'paid',razorpayPaymentId:'pay_1',razorpayOrderId:'order_1',createdAt:stamp()};
 await refs.booking.set(b);
 if(!legacy)await refs.attempt.set({name:b.name,date:b.date,uid:'patient',bookingId:'b1',amount:1900,consultationFee:500,state:'confirmed',paymentId:'pay_1',orderId:'order_1',paymentCapturedAt:stamp(),createdAt:stamp()});
 provider.pay_1={id:'pay_1',order_id:'order_1',status:'captured',amount:1900,currency:'INR',amount_refunded:0};
 await svc.sync('c1','b1');return refs;
}
beforeEach(async()=>{
 await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`,{method:'DELETE'});
 provider={};refundCalls=0;failRefund=false;await db.doc('clinic/c1').set({name:'Test clinic',doctor:'Test doctor',consultationFee:500});
});
after(()=>admin.app().delete());
test('founder-only reads, fee writes, reconciliation and refunds',async()=>{
 for(const action of ['clinics','bookings','booking_refunds','payment_help','save_fee'])await deny(api(action,{},patient),'permission-denied');
 await deny(api('bookings',{},null),'unauthenticated');
 await deny(call('refundClinicBooking',{clinicId:'c1',bookingId:'b1'},patient),'permission-denied');
 await deny(call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'},patient),'permission-denied');
});
test('default fee is 19, custom fees change future prices without touching paid snapshots',async()=>{
 const refs=await paid();assert.equal((await api('clinics')).items[0].bookingFee,19);
 await api('save_fee',{clinicId:'c1',bookingFee:29,expectedFee:19,expectedVersion:0});
 assert.equal((await db.doc('clinic/c1').get()).data().bookingFee,29);
 assert.equal((await refs.attempt.get()).data().amount,1900);assert.equal((await refs.booking.get()).data().bookingFee,19);
 await svc.sync('c1','b1');assert.equal((await entry()).capturedPaise,1900);
 await api('save_fee',{clinicId:'c1',bookingFee:null,expectedFee:29,expectedVersion:1});
 assert.equal((await api('clinics')).items[0].bookingFee,19);
});
test('invalid fees and stale edits fail without modifying price',async()=>{
 for(const fee of [0,-1,19.5,'19',10001])await deny(api('save_fee',{clinicId:'c1',bookingFee:fee,expectedFee:19,expectedVersion:0}),'invalid-argument');
 await deny(api('save_fee',{clinicId:'c1',bookingFee:25,expectedFee:18,expectedVersion:0}),'failed-precondition');
 const results=await Promise.allSettled([25,29].map(bookingFee=>api('save_fee',{clinicId:'c1',bookingFee,expectedFee:19,expectedVersion:0})));
 assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
});
test('booking and attempt triggers converge on one ledger and never create wallet earnings',async()=>{
 await paid();await Promise.all([svc.sync('c1','b1'),svc.sync('c1','b1')]);
 assert.equal((await db.collection('clinicBookingPayments').get()).size,1);
 assert.equal((await db.collection('doctorEarnings').get()).size,0);
 const e=await entry();assert.equal(e.capturedPaise,1900);assert.equal(e.consultationFeePaise,50000);assert.equal(e.doctorWalletPaise,0);
});
test('unpaid attempts are excluded from collected totals',async()=>{
 await svc.refs('c1','b1').attempt.set({amount:1900,name:'Synthetic',state:'pending',bookingId:'b1',orderId:'order_1'});
 await svc.sync('c1','b1');const e=await entry();assert.equal(e.capturedPaise,0);assert.equal(e.netCollectedPaise,0);assert.equal(e.paymentState,'awaiting_payment');
});
test('legacy paid rows stay unverified until an exact provider match',async()=>{
 await paid(true);assert.equal((await entry()).paymentState,'legacy_unverified');assert.equal((await entry()).netCollectedPaise,0);
 provider.pay_1.amount=999;await deny(call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'}),'failed-precondition');assert.equal((await entry()).verified,false);
 provider.pay_1.amount=1900;await call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'});assert.equal((await entry()).netCollectedPaise,1900);
});
test('out-of-order booking writes cannot erase provider-confirmed refunds',async()=>{
 const refs=await paid();provider.pay_1.status='refunded';provider.pay_1.amount_refunded=1900;
 await call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'});await refs.booking.update({paymentStatus:'paid'});await svc.sync('c1','b1');
 assert.equal((await entry()).paymentState,'refunded');assert.equal((await entry()).netCollectedPaise,0);
});
test('appointment cancellation alone does not invent a refund',async()=>{
 const refs=await paid();await refs.booking.update({status:'cancelled'});await svc.sync('c1','b1');
 assert.equal((await entry()).bookingStatus,'cancelled');assert.equal((await entry()).paymentState,'paid');assert.equal((await entry()).refundedPaise,0);
});
test('simultaneous refund submissions dispatch once, preserve token history and confirm later',async()=>{
 const refs=await paid(),d={clinicId:'c1',bookingId:'b1',reason:'Clinic cancelled the visit'};
 const result=await Promise.allSettled([call('refundClinicBooking',d),call('refundClinicBooking',d)]);
 assert.equal(result.filter(r=>r.status==='fulfilled').length,1);assert.equal(refundCalls,1);
 assert.equal((await refs.booking.get()).data().status,'cancelled');assert.equal((await refs.booking.get()).data().token,1);
 assert.equal((await entry()).refundedPaise,0);assert.equal((await entry()).paymentState,'refund_pending');
 provider.pay_1.status='refunded';provider.pay_1.amount_refunded=1900;
 await call('reconcileClinicBooking',d);assert.equal((await entry()).netCollectedPaise,0);assert.equal((await refs.refund.get()).data().status,'refunded');
 assert.equal((await refs.booking.get()).data().refundStatus,'refunded');
});
test('lost refund acknowledgement never causes another dispatch',async()=>{
 await paid();failRefund=true;const d={clinicId:'c1',bookingId:'b1',reason:'Provider timeout test'};
 await call('refundClinicBooking',d);await deny(call('refundClinicBooking',d),'already-exists');assert.equal(refundCalls,1);
 assert.equal((await svc.refs('c1','b1').refund.get()).data().status,'needs_reconciliation');
});
test('partial provider refunds show exact net and block the one-click full-refund action',async()=>{
 await paid();provider.pay_1.amount_refunded=900;
 await call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'});assert.equal((await entry()).netCollectedPaise,1000);
 await deny(call('refundClinicBooking',{clinicId:'c1',bookingId:'b1',reason:'Partial already refunded'}),'failed-precondition');assert.equal(refundCalls,0);
});
test('clinic import is bounded and paginated and does not verify old receipts',async()=>{
 const batch=db.batch();for(let i=0;i<52;i++)batch.set(db.doc('clinic/c1/bookings/old'+String(i).padStart(3,'0')),{bookingFee:19,status:'completed',paymentStatus:'paid',razorpayPaymentId:'old_'+i});await batch.commit();
 const first=await api('import',{clinicId:'c1',source:'bookings'});assert.equal(first.count,50);assert(first.nextCursor);
 const next=await api('import',{clinicId:'c1',source:'bookings',cursor:first.nextCursor});assert.equal(next.count,2);assert.equal(next.nextCursor,null);
 const page=await api('bookings');assert.equal(page.items.length,50);assert(page.nextCursor);assert(page.items.every(e=>e.capturedPaise===0));
});
test('support replies are founder-only and never alter payment state',async()=>{
 const refs=await paid();await db.doc('paymentHelpCases/h1').set({sourceKind:'booking',sourceId:'b1',ownerUid:'patient',clinicId:'c1',category:'refund',status:'requested'});
 const data={caseId:'h1',status:'in_review',response:'We are checking your booking fee.'};
 await deny(api('reply_help',data,patient),'permission-denied');await api('reply_help',data);
 assert.equal((await db.doc('paymentHelpCases/h1').get()).data().response,data.response);assert.equal((await refs.booking.get()).data().paymentStatus,'paid');assert.equal(refundCalls,0);
});

test('the same legacy provider payment cannot be counted under two bookings',async()=>{
 const refs=await paid(true);await call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b1'});
 await svc.refs('c1','b2').booking.set((await refs.booking.get()).data());await svc.sync('c1','b2');
 await deny(call('reconcileClinicBooking',{clinicId:'c1',bookingId:'b2'}),'failed-precondition');
 const all=await api('bookings');assert.equal(all.items.reduce((s,e)=>s+e.capturedPaise,0),1900);
});
