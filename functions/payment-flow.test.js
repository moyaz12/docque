const {test} = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const crypto = require('node:crypto');

function setup(orderOverride = {}) {
  const records = new Map();
  let orders = 0;
  const payments = new Map();
  const orderRecords = new Map();
  const notifications = [];
  const tasks = new Map();
  let nextTask = 0;
  const taskFailures = [];
  const messagingFailures = new Map();
  const imageFiles = new Map();
  const snapshot = ref => ({id: ref.id, exists: records.has(ref.path), data: () => records.get(ref.path), ref});
  const ref = path => ({path, id: path.split('/').at(-1),
    get parent() {return collection(path.split('/').slice(0,-1).join('/'));},
    collection: name => collection(`${path}/${name}`),
    get: async () => snapshot(ref(path)),
    set: async data => records.set(path,data),
    delete: async () => records.delete(path),
    update: async data => records.set(path, {...records.get(path), ...data})});
  const collection = path => ({path, doc: id => ref(`${path}/${id}`),
    get parent() {return ref(path.split('/').slice(0,-1).join('/'));},
    where(field, op, value) {return query(path, [[field,op,value]]);}});
  const query = (path, filters) => ({limit: () => query(path,filters), orderBy: () => query(path,filters), where: (field,op,value) => query(path,[...filters,[field,op,value]]),
    get: async () => ({docs: [...records].filter(([key,data]) => key.startsWith(path+'/') && key.split('/').length === path.split('/').length+1 && filters.every(([k,op,v])=>op==='in'?v.includes(data[k]):data[k]===v)).map(([key])=>snapshot(ref(key)))})});
  const db = {collection, doc: ref,
    runTransaction: async fn => {
      const writes = [];
      const value = await fn({get: item => item.get(),
        create: (item,data) => {assert(!records.has(item.path));writes.push([item.path,data]);},
        set: (item,data) => writes.push([item.path,data]),
        update: (item,data) => writes.push([item.path,{...records.get(item.path),...data}])});
      writes.forEach(([key,data])=>records.set(key,data));
      return value;
    }};
  function firestore() {return db;}
  firestore.Timestamp = {fromMillis: ms => ({toMillis: () => ms})};
  firestore.FieldValue = {serverTimestamp: () => ({toMillis: () => Date.now()}), delete: () => null, increment: n => n};
  const admin = {initializeApp(){}, firestore, storage: () => ({bucket: () => ({name:'test-bucket', file: path => ({getMetadata:async()=>{const f=imageFiles.get(path);if(!f)throw Object.assign(new Error('missing'),{code:404});return [f.metadata];}, download:async()=>[imageFiles.get(path).header]})})}), messaging: () => ({send: async data => {if(messagingFailures.has(data.token))throw Object.assign(new Error('provider failure'),{code:messagingFailures.get(data.token)});notifications.push(data);}})};
  class Razorpay {constructor(){this.orders={create:async data=>{const order={...data,id:`order_${++orders}`,...orderOverride};orderRecords.set(order.id,order);return order;}, fetchPayments: async id=>({items:[...payments.values()].filter(p=>p.order_id===id)}),fetch:async id=>orderRecords.get(id)};this.payments={fetch:async id=>payments.get(id)};}}
  class HttpsError extends Error {constructor(code,message){super(message);this.code=code;}}
  const expose = (options,handler) => handler;
  const exports = {};
  vm.runInNewContext(fs.readFileSync(__dirname+'/index.js','utf8'), {exports,require: name => {
    if(name==='./booking_finance')return require('./booking_finance');
    if(name==='./marketplace')return require('./marketplace');
    if(name==='./doctor_availability')return require('./doctor_availability');
    if(name==='firebase-functions/v2/scheduler')return {onSchedule:expose};
    if(name==='./consultations')return require('./consultations');
    if(name==='./travel_reminders')return require('./travel_reminders');
    if(name==='./patient_services')return require('./patient_services');
    if(name==='./attendance')return require('./attendance');
    if(name==='./notification_inbox')return require('./notification_inbox');
    if(name==='razorpay')return Razorpay;
    if(name==='crypto')return crypto;
    if(name==='firebase-admin')return admin;
    if(name==='firebase-functions/v2/https')return {onCall:expose,onRequest:expose,HttpsError};
    if(name==='firebase-functions/v2/firestore')return {onDocumentUpdated:expose,onDocumentWritten:expose};
    if(name==='firebase-functions/params')return {defineSecret:()=>({value:()=> 'secret'})};
    if(name==='@google-cloud/tasks')return {CloudTasksClient:class {
      queuePath(){return 'queue';}
      async createTask({task}){if(taskFailures.length)throw taskFailures.shift();const name='task'+(++nextTask);tasks.set(name,task);return [{name}];}
      async deleteTask({name}){tasks.delete(name);}
    }};
    throw Error(name);
  },process:{env:{}},Buffer,console});
  records.set('clinic/c1',{bookingFee:10,consultationFee:200});
  const call = (fn,data,uid='u1') => exports[fn]({auth:{uid,token:{phone_number:'+919876543210'}},data});
  const create = (bookingId='b1')=>call('createRazorpayOrder',{clinicId:'c1',bookingId,patientName:'Patient'});
  const capture = (orderId='order_1')=>payments.set('pay_1',{id:'pay_1',order_id:orderId,status:'captured',amount:1000,currency:'INR'});
  return {records,payments,notifications,tasks,taskFailures,messagingFailures,imageFiles,exports,call,create,capture,orders:()=>orders};
}
test('order retries and reopening checkout reuse the same patient order', async()=>{
 const x=setup();await x.create();await x.create();assert.equal(x.orders(),1);
 const resumed=await x.create('b2');assert.equal(resumed.bookingId,'b1');assert.equal(x.orders(),1);
});
test('capture recovery creates one booking and repeat recovery never increments token twice',async()=>{
 const x=setup();await x.create();assert(!x.records.has('clinic/c1/bookings/b1'));
 x.capture();const input={clinicId:'c1',bookingId:'b1'};
 assert.equal((await x.call('getBookingPaymentStatus',input)).token,1);
 assert.equal((await x.call('getBookingPaymentStatus',input)).token,1);
 assert.equal(x.records.get('clinic/c1').nextToken,2);
 assert.equal(x.records.get('clinic/c1/bookings/b1').paymentStatus,'paid');
});
test('pending, wrong amount and other users cannot confirm a booking',async()=>{
 const x=setup();await x.create();const input={clinicId:'c1',bookingId:'b1'};
 assert.equal((await x.call('getBookingPaymentStatus',input)).status,'pending');
 await assert.rejects(x.call('getBookingPaymentStatus',input,'attacker'),e=>e.code==='permission-denied');
 x.capture();x.payments.get('pay_1').amount=1;
 await assert.rejects(x.call('getBookingPaymentStatus',input),e=>e.code==='failed-precondition');
 assert(!x.records.has('clinic/c1/bookings/b1'));
});
test('invalid checkout signature does not change payment state',async()=>{
 const x=setup();await x.create();x.capture();
 await assert.rejects(x.call('verifyRazorpayPayment',{clinicId:'c1',bookingId:'b1',orderId:'order_1',paymentId:'pay_1',signature:'a'.repeat(64)}),e=>e.code==='permission-denied');
 assert.equal(x.records.get('clinic/c1/paymentAttempts/b1').state,'pending');
});
test('previous-day captured payment is flagged for review instead of joining today queue',async()=>{
 const x=setup();await x.create();x.records.get('clinic/c1/paymentAttempts/b1').date='2000-01-01';x.capture();
 assert.equal((await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'})).status,'review_required');
 assert(!x.records.has('clinic/c1/bookings/b1'));
});
test('valid signed checkout finalizes on backend without client writes',async()=>{
 const x=setup();await x.create();x.capture();
 const signature=crypto.createHmac('sha256','secret').update('order_1|pay_1').digest('hex');
 const result=await x.call('verifyRazorpayPayment',{clinicId:'c1',bookingId:'b1',orderId:'order_1',paymentId:'pay_1',signature});
 assert.equal(result.verified,true);assert.equal(result.token,1);
});
test('signed webhook recovers a checkout even with no client callback; replay is harmless',async()=>{
 const x=setup();await x.create();x.capture();
 const body={event:'payment.captured',payload:{payment:{entity:{id:'pay_1',order_id:'order_1'}}}};
 const rawBody=Buffer.from(JSON.stringify(body));
 const signature=crypto.createHmac('sha256','secret').update(rawBody).digest('hex');
 const codes=[];const response={sendStatus:code=>codes.push(code)};
 const req={method:'POST',body,rawBody,get:()=>signature};
 await x.exports.razorpayBookingWebhook(req,response);await x.exports.razorpayBookingWebhook(req,response);
 assert.deepEqual(codes,[200,200]);assert.equal(x.records.get('clinic/c1').nextToken,2);
 await x.exports.razorpayBookingWebhook({...req,get:()=> 'bad'},response);
 assert.equal(codes.at(-1),401);
});

function doctor(x) {
 x.records.set('chatDoctors/d1',{name:'Dr Test',qualification:'MBBS',registrationNumber:'TEST-ONLY',systemOfMedicine:'Modern medicine',specialty:'General',feePaise:1000,verified:true,enabled:true,acceptingRequests:true,onlineUntil:{toMillis:()=>Date.now()+90000}});
}
async function requestChat(x,id='chat1') {
 doctor(x); return x.call('requestConsultation',{doctorUid:'d1',requestId:id,concern:'A test-only consultation concern',consent:true});
}
async function activeChat(x) {
 await requestChat(x);
 await x.call('respondConsultation',{consultationId:'chat1',action:'accept'},'d1');
 await x.call('createConsultationOrder',{consultationId:'chat1'});
 x.capture();await x.call('checkConsultationPayment',{consultationId:'chat1'});
}
test('consultation requests require consent, credential-approved profiles and reuse an open request',async()=>{
 const x=setup();doctor(x);
 await assert.rejects(x.call('requestConsultation',{doctorUid:'d1',requestId:'chat1',concern:'Test concern text',consent:false}));
 x.records.get('chatDoctors/d1').verified=false;
 await assert.rejects(x.call('requestConsultation',{doctorUid:'d1',requestId:'chat1',concern:'Test concern text',consent:true}),e=>e.code==='failed-precondition');
 await requestChat(x);assert.equal((await requestChat(x,'chat2')).consultationId,'chat1');
 assert.equal(x.records.get('consultations/chat1').status,'requested');
});
test('consultation cannot be charged or messaged before doctor acceptance and payment',async()=>{
 const x=setup();await requestChat(x);
 await assert.rejects(x.call('createConsultationOrder',{consultationId:'chat1'}),e=>e.code==='failed-precondition');
 await assert.rejects(x.call('respondConsultation',{consultationId:'chat1',action:'accept'},'outsider'),e=>e.code==='permission-denied');
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'m1',text:'Hello'}),e=>e.code==='failed-precondition');
 assert.equal(x.orders(),0);
});
test('captured consultation order unlocks once and cannot be claimed by another patient',async()=>{
 const x=setup();await activeChat(x);
 const first=x.records.get('consultations/chat1').expiresAt.toMillis();
 await x.call('checkConsultationPayment',{consultationId:'chat1'});
 assert.equal(x.records.get('consultations/chat1').expiresAt.toMillis(),first);
 await assert.rejects(x.call('checkConsultationPayment',{consultationId:'chat1'},'outsider'),e=>e.code==='permission-denied');
 assert.equal(x.records.get('consultations/chat1').status,'active');
});
test('only participants can send; retries are idempotent; doctor first reply is recorded',async()=>{
 const x=setup();await activeChat(x);
 const msg={consultationId:'chat1',messageId:'m1',text:'Hello doctor'};
 await assert.rejects(x.call('sendConsultationMessage',msg,'outsider'),e=>e.code==='permission-denied');
 await x.call('sendConsultationMessage',msg);await x.call('sendConsultationMessage',msg);
 assert.equal([...x.records.keys()].filter(k=>k.includes('/messages/')).length,1);
 await assert.rejects(x.call('sendConsultationMessage',{...msg,text:'Different body'}),e=>e.code==='already-exists');
 await x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'m2',text:'Doctor reply'},'d1');
 assert(x.records.get('consultations/chat1').firstDoctorReplyAt);
 await assert.rejects(x.call('updateConsultation',{consultationId:'chat1',action:'close'},'d1'),e=>e.code==='failed-precondition');
 await x.call('updateConsultation',{consultationId:'chat1',action:'close'});
 assert.equal(x.records.get('consultations/chat1').status,'completed');
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'m3',text:'After close'}));
});
test('missed first reply closes messaging and allows refund review without promising refund completion',async()=>{
 const x=setup();await activeChat(x);
 x.records.get('consultations/chat1').firstReplyBy={toMillis:()=>Date.now()-1000};
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'m1',text:'Late reply'},'d1'));
 await x.call('updateConsultation',{consultationId:'chat1',action:'refund'});
 assert.equal(x.records.get('consultations/chat1').status,'refund_requested');
 assert.equal(x.records.get('consultations/chat1').paymentStatus,'paid');
});

test('consultation webhook activates a paid chat after an interrupted client callback',async()=>{
 const x=setup();await requestChat(x);await x.call('respondConsultation',{consultationId:'chat1',action:'accept'},'d1');
 await x.call('createConsultationOrder',{consultationId:'chat1'});x.capture();
 const body={event:'payment.captured',payload:{payment:{entity:{id:'pay_1',order_id:'order_1'}}}};
 const rawBody=Buffer.from(JSON.stringify(body));
 const signature=crypto.createHmac('sha256','secret').update(rawBody).digest('hex');
 const codes=[];const response={sendStatus:code=>codes.push(code)};
 await x.exports.razorpayBookingWebhook({method:'POST',body,rawBody,get:()=>signature},response);
 assert.equal(codes[0],200);assert.equal(x.records.get('consultations/chat1').status,'active');
});
test('consultation message notifications use private generic content and target the counterpart',async()=>{
 const x=setup();await activeChat(x);
 await x.call('registerConsultationDevice',{token:'doctor-device-token'},'d1');
 await x.exports.onConsultationMessage({params:{consultationId:'chat1'},data:{before:{exists:false},after:{exists:true,data:()=>({senderUid:'u1',text:'Private health concern'})}}});
 assert.equal(x.notifications[0].token,'doctor-device-token');
 assert(!JSON.stringify(x.notifications[0]).includes('Private health concern'));
 assert.equal(x.notifications[0].data.recipientUid,'d1');
});

test('payment help verifies ownership, deduplicates requests and never marks a refund paid out',async()=>{
 const x=setup();await activeChat(x);
 const input={kind:'consultation',sourceId:'chat1',category:'refund',reason:'Please review this test payment.'};
 await assert.rejects(x.call('openPaymentHelp',input,'outsider'),e=>e.code==='permission-denied');
 const a=await x.call('openPaymentHelp',input),b=await x.call('openPaymentHelp',input);
 assert.equal(a.caseId,b.caseId);
 const cases=await x.call('getPaymentHelp',{kind:'consultation',sourceId:'chat1'});
 assert.equal(cases.cases.length,1);assert.equal(cases.cases[0].status,'requested');
 assert.equal(x.records.get('consultations/chat1').paymentStatus,'paid');
 assert.equal(x.records.get('consultations/chat1').status,'active');
});
test('refund review rejects unconfirmed payments while ordinary payment support remains available',async()=>{
 const x=setup();await requestChat(x);
 const input={kind:'consultation',sourceId:'chat1',category:'refund',reason:'Payment needs review please.'};
 await assert.rejects(x.call('openPaymentHelp',input),e=>e.code==='failed-precondition');
 await x.call('openPaymentHelp',{...input,category:'payment'});
 assert.equal((await x.call('getPaymentHelp',{kind:'consultation',sourceId:'chat1'})).cases.length,1);
});
test('appointment projection and summary expose only the authenticated patient with queue counts',async()=>{
 const x=setup();await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const booking=x.records.get('clinic/c1/bookings/b1');booking.token=3;
 x.records.set('clinic/c1/bookings/other',{date:booking.date,phone:'1111111111',status:'waiting',token:1});
 x.records.set('clinic/c1/alerts/delay',{date:booking.date,active:true,delayMinutes:5});
 await x.exports.syncPatientAppointment({params:{clinicId:'c1',bookingId:'b1'},data:{after:{exists:true,data:()=>booking}}});
 const result=await x.call('getCurrentAppointment',{});
 assert.equal(result.appointment.token,3);assert.equal(result.appointment.patientsAhead,1);
 assert.equal(result.appointment.estimatedMinutes,15);assert(!JSON.stringify(result).includes('1111111111'));
 x.records.get('clinic/c1/bookings/b1').phone='2222222222';x.records.get('clinic/c1/bookings/b1').ownerUid='other';
 assert.equal((await x.call('getCurrentAppointment',{clinicId:'c1',bookingId:'b1'})).appointment,null);
});
test('booking support accepts a verified owner phone but rejects a different owner',async()=>{
 const x=setup();await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const input={kind:'booking',clinicId:'c1',sourceId:'b1',category:'payment',reason:'Please check this payment.'};
 await x.call('openPaymentHelp',input);
 const b=x.records.get('clinic/c1/bookings/b1');b.phone='1111111111';b.ownerUid='different';
 await assert.rejects(x.call('getPaymentHelp',input),e=>e.code==='permission-denied');
});

test('invalid local booking hints cannot block account-wide appointment discovery',async()=>{
 const x=setup();await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const b=x.records.get('clinic/c1/bookings/b1');
 await x.exports.syncPatientAppointment({params:{clinicId:'c1',bookingId:'b1'},data:{after:{exists:true,data:()=>b}}});
 const a=await x.call('getCurrentAppointment',{clinicId:'old/invalid',bookingId:'b1'});
 assert.equal(a.appointment.bookingId,'b1');
 x.records.set('patientAppointmentIndex/broken',{phone:b.phone,date:b.date,status:'waiting',clinicId:'bad/path',bookingId:'x'});
 assert.equal((await x.call('getCurrentAppointment',{})).appointment.bookingId,'b1');
});
test('completed appointments disappear even when the private projection is stale',async()=>{
 const x=setup();await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const b=x.records.get('clinic/c1/bookings/b1');
 await x.exports.syncPatientAppointment({params:{clinicId:'c1',bookingId:'b1'},data:{after:{exists:true,data:()=>b}}});
 x.records.set('clinic/c1/bookings/b1',{...b,status:'done'});
 assert.equal((await x.call('getCurrentAppointment',{clinicId:'c1',bookingId:'b1'})).appointment,null);
});
test('appointment summary requires authentication and treats no current booking as an empty state',async()=>{
 const x=setup();
 await assert.rejects(x.exports.getCurrentAppointment({data:{}}),e=>e.code==='unauthenticated');
 assert.equal((await x.call('getCurrentAppointment',{})).appointment,null);
 assert.equal((await x.exports.getCurrentAppointment({auth:{uid:'email-user',token:{}},data:{}})).appointment,null);
});

test('free test opens only after doctor acceptance and never creates a Razorpay order',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'free1',concern:'Trying the chat interface',consent:true});
 let c=x.records.get('consultations/free1');
 assert.equal(c.feePaise,0);assert.equal(c.paymentStatus,'not_required');assert.equal(c.status,'requested');
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m0',text:'Hello'}),e=>e.code==='failed-precondition');
 await x.call('createConsultationOrder',{consultationId:'free1'});assert.equal(x.orders(),0);
 await assert.rejects(x.call('respondConsultation',{consultationId:'free1',action:'accept'},'other'),e=>e.code==='permission-denied');
 await x.call('respondConsultation',{consultationId:'free1',action:'accept'},'d1');
 c=x.records.get('consultations/free1');assert.equal(c.status,'active');assert(c.expiresAt.toMillis()>Date.now());assert(!c.paidAt);assert(!c.paymentId);
 await x.call('createConsultationOrder',{consultationId:'free1'});await x.call('checkConsultationPayment',{consultationId:'free1'});assert.equal(x.orders(),0);
 await x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m1',text:'Hello doctor'});
 await x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m2',text:'Hello patient'},'d1');
 assert(x.records.get('consultations/free1').firstDoctorReplyAt);
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m3',text:'Not allowed'},'outsider'),e=>e.code==='permission-denied');
});
test('free chat cannot request a refund and may be ended before a first reply',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'free1',concern:'Trying the chat interface',consent:true});
 await x.call('respondConsultation',{consultationId:'free1',action:'accept'},'d1');
 await assert.rejects(x.call('updateConsultation',{consultationId:'free1',action:'refund'}),e=>e.code==='failed-precondition');
 await x.call('updateConsultation',{consultationId:'free1',action:'close'});
 assert.equal(x.records.get('consultations/free1').status,'completed');
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m1',text:'Closed'}),e=>e.code==='failed-precondition');
});
test('client cannot grant free access, and zero-priced profiles without test configuration are rejected',async()=>{
 const x=setup();doctor(x);
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'paid1',concern:'Trying the chat interface',consent:true,freeChatTest:true,feePaise:0,isFreeTest:true});
 assert.equal(x.records.get('consultations/paid1').feePaise,1000);assert.equal(x.records.get('consultations/paid1').isFreeTest,false);
 x.records.get('chatDoctors/d1').feePaise=0;
 await assert.rejects(x.call('requestConsultation',{doctorUid:'d1',requestId:'bad1',concern:'Trying the chat interface',consent:true}),e=>e.code==='failed-precondition');
});
test('disabling free testing restores the original price for a new request',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 const data={doctorUid:'d1',concern:'Trying the chat interface',consent:true};
 await x.call('requestConsultation',{...data,requestId:'free1'});
 await x.call('updateConsultation',{consultationId:'free1',action:'cancel'});
 x.records.get('chatDoctors/d1').freeChatTest=false;
 await x.call('requestConsultation',{...data,requestId:'paid1'});
 assert.equal(x.records.get('consultations/paid1').feePaise,1000);assert.equal(x.records.get('consultations/paid1').paymentStatus,'unpaid');
});
test('free test messages stop after the 24-hour expiry',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'free1',concern:'Trying the chat interface',consent:true});
 await x.call('respondConsultation',{consultationId:'free1',action:'accept'},'d1');
 x.records.get('consultations/free1').expiresAt={toMillis:()=>Date.now()-1000};
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'free1',messageId:'m1',text:'Too late'}),e=>e.code==='failed-precondition');
});
test('a free test request leaves an existing paid request and its fee unchanged',async()=>{
 const x=setup();await requestChat(x,'paid1');
 x.records.get('chatDoctors/d1').freeChatTest=true;
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'free1',concern:'Trying the chat interface',consent:true});
 assert.equal(x.records.get('consultations/paid1').feePaise,1000);
 assert.equal(x.records.get('consultations/paid1').status,'requested');
 assert.equal(x.records.get('consultations/free1').feePaise,0);
});

function photo(x,cid='chat1',uid='u1',mid='photo1',override={}) {
 const path=`consultationImages/${cid}/${uid}/${mid}`;
 const header=Buffer.alloc(24);Buffer.from('89504e470d0a1a0a','hex').copy(header);header.write('IHDR',12);header.writeUInt32BE(640,16);header.writeUInt32BE(480,20);
 x.imageFiles.set(path,{metadata:{size:'1024',contentType:'image/png',...override},header});return path;
}
test('image messages store validated private references and optional captions, with no public URL',async()=>{
 const x=setup();await activeChat(x);const path=photo(x);
 await x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',text:'Please look at this photo',imagePath:path});
 const m=x.records.get('consultations/chat1/messages/photo1');
 assert.equal(m.image.path,path);assert.equal(m.image.width,640);assert.equal(m.image.bucket,'test-bucket');
 assert(!JSON.stringify(m).includes('https:'));assert.equal(m.text,'Please look at this photo');
 x.records.get('consultations/chat1').status='completed';
 await x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',text:'Please look at this photo',imagePath:path});
 assert.equal([...x.records.keys()].filter(k=>k.includes('/messages/')).length,1);
});
test('image references cannot point at another sender, room or message',async()=>{
 const x=setup();await activeChat(x);
 for(const path of ['consultationImages/chat1/other/photo1','consultationImages/other/u1/photo1','consultationImages/chat1/u1/other'])
  await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',imagePath:path}),e=>e.code==='invalid-argument');
});
test('missing, oversized, wrong MIME, non-PNG and excessive-dimension images are rejected',async()=>{
 const x=setup();await activeChat(x);const data={consultationId:'chat1',messageId:'photo1',imagePath:'consultationImages/chat1/u1/photo1'};
 await assert.rejects(x.call('sendConsultationMessage',data),e=>e.code==='failed-precondition');
 photo(x,'chat1','u1','photo1',{size:String(6*1024*1024)});
 await assert.rejects(x.call('sendConsultationMessage',data),e=>e.code==='invalid-argument');
 photo(x,'chat1','u1','photo1',{contentType:'image/svg+xml'});
 await assert.rejects(x.call('sendConsultationMessage',data),e=>e.code==='invalid-argument');
 const path=photo(x);x.imageFiles.get(path).header.fill(0);
 await assert.rejects(x.call('sendConsultationMessage',data),e=>e.code==='invalid-argument');
 photo(x);x.imageFiles.get(path).header.writeUInt32BE(50000,16);
 await assert.rejects(x.call('sendConsultationMessage',data),e=>e.code==='invalid-argument');
 assert(!x.records.has('consultations/chat1/messages/photo1'));
});
test('photos require an open participant chat and a retry cannot change its caption',async()=>{
 const x=setup();await activeChat(x);const path=photo(x);
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',imagePath:photo(x,'chat1','outsider')},'outsider'),e=>e.code==='permission-denied');
 await x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',imagePath:path});
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo1',text:'Different',imagePath:path}),e=>e.code==='already-exists');
 x.records.get('consultations/chat1').status='completed';
 await assert.rejects(x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'photo2',imagePath:photo(x,'chat1','u1','photo2')}),e=>e.code==='failed-precondition');
});
test('a doctor photo counts as a first reply and free test photos need no payment',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 await x.call('requestConsultation',{doctorUid:'d1',requestId:'free1',concern:'Photo chat test request',consent:true});
 await x.call('respondConsultation',{consultationId:'free1',action:'accept'},'d1');
 await x.call('sendConsultationMessage',{consultationId:'free1',messageId:'photo1',imagePath:photo(x,'free1','d1')},'d1');
 assert(x.records.get('consultations/free1').firstDoctorReplyAt);assert.equal(x.orders(),0);
});

test('notification registration supports multiple devices and removes only the current device',async()=>{
 const x=setup();
 await x.call('registerConsultationDevice',{token:'patient-device-token-1'});
 await x.call('registerConsultationDevice',{token:'patient-device-token-2'});
 await x.call('registerConsultationDevice',{token:'patient-device-token-1'});
 let devices=x.records.get('consultationDevices/u1').devices;
 assert.equal(Object.keys(devices).length,2);
 await x.call('registerConsultationDevice',{token:null,removeToken:'patient-device-token-1'});
 devices=x.records.get('consultationDevices/u1').devices;
 assert.deepEqual(Object.values(devices).map(d=>d.token),['patient-device-token-2']);
 await x.call('registerConsultationDevice',{token:null});
 assert.equal(Object.keys(x.records.get('consultationDevices/u1').devices).length,1);
});
test('patient messages notify every registered doctor device, including a shared patient/doctor phone',async()=>{
 const x=setup();await activeChat(x);
 await x.call('registerConsultationDevice',{token:'shared-installation-token'},'d1');
 await x.call('registerConsultationDevice',{token:'doctor-second-phone-token'},'d1');
 await x.call('registerConsultationDevice',{token:'shared-installation-token'},'u1');
 await x.exports.onConsultationMessage({params:{consultationId:'chat1',messageId:'m1'},data:{before:{exists:false},after:{exists:true,data:()=>({senderUid:'u1',text:'Private concern'})}}});
 assert.equal(x.notifications.length,2);assert(x.notifications.every(n=>n.data.recipientUid==='d1'&&n.data.recipientType==='doctor'));
 assert(!JSON.stringify(x.notifications).includes('Private concern'));
});
test('legacy token registration migrates safely without losing another device',async()=>{
 const x=setup();x.records.set('consultationDevices/u1',{token:'legacy-patient-token'});
 await x.call('registerConsultationDevice',{token:'new-patient-device-token'});
 const d=x.records.get('consultationDevices/u1');assert(!d.token);
 assert.deepEqual(Object.values(d.devices).map(v=>v.token).sort(),['legacy-patient-token','new-patient-device-token']);
});
test('an expired free test does not prevent another test and prior messages remain intact',async()=>{
 const x=setup();doctor(x);x.records.get('chatDoctors/d1').freeChatTest=true;
 const data={doctorUid:'d1',concern:'Trying the chat interface',consent:true};
 await x.call('requestConsultation',{...data,requestId:'free1'});await x.call('respondConsultation',{consultationId:'free1',action:'accept'},'d1');
 x.records.get('consultations/free1').expiresAt={toMillis:()=>Date.now()-1000};
 await x.call('requestConsultation',{...data,requestId:'free2'});
 assert.equal(x.records.get('consultations/free1').status,'expired');assert.equal(x.records.get('consultations/free2').status,'requested');
});
test('expired unpaid acceptance can be requested again, but pending paid checkout remains protected',async()=>{
 const x=setup();await requestChat(x,'paid1');await x.call('respondConsultation',{consultationId:'paid1',action:'accept'},'d1');
 x.records.get('consultations/paid1').payBy={toMillis:()=>Date.now()-1000};
 const data={doctorUid:'d1',concern:'Trying the chat interface',consent:true};
 await x.call('requestConsultation',{...data,requestId:'paid2'});assert.equal(x.records.get('consultations/paid2').status,'requested');
 await x.call('respondConsultation',{consultationId:'paid2',action:'accept'},'d1');
 await x.call('createConsultationOrder',{consultationId:'paid2'});
 x.records.get('consultations/paid2').payBy={toMillis:()=>Date.now()-1000};
 assert.equal((await x.call('requestConsultation',{...data,requestId:'paid3'})).consultationId,'paid2');
});
test('invalid notification tokens are pruned while valid devices still receive updates',async()=>{
 const x=setup();await activeChat(x);
 await x.call('registerConsultationDevice',{token:'invalid-doctor-token'},'d1');await x.call('registerConsultationDevice',{token:'valid-doctor-token'},'d1');
 x.messagingFailures.set('invalid-doctor-token','messaging/registration-token-not-registered');
 await x.exports.onConsultationMessage({params:{consultationId:'chat1',messageId:'m1'},data:{before:{exists:false},after:{exists:true,data:()=>({senderUid:'u1'})}}});
 assert.equal(x.notifications.length,1);assert.equal(x.notifications[0].token,'valid-doctor-token');
 assert.deepEqual(Object.values(x.records.get('consultationDevices/d1').devices).map(d=>d.token),['valid-doctor-token']);
});
test('transient notification failures do not delete the device',async()=>{
 const x=setup();await activeChat(x);await x.call('registerConsultationDevice',{token:'doctor-device-token'},'d1');x.messagingFailures.set('doctor-device-token','messaging/server-unavailable');
 await assert.rejects(x.exports.onConsultationMessage({params:{consultationId:'chat1',messageId:'m1'},data:{before:{exists:false},after:{exists:true,data:()=>({senderUid:'u1'})}}}));
 assert.equal(Object.keys(x.records.get('consultationDevices/d1').devices).length,1);
});
test('notification devices are bounded and a newly registered device is retained',async()=>{
 const x=setup();for(let n=0;n<12;n++)await x.call('registerConsultationDevice',{token:`device-registration-token-${n}`});
 const tokens=Object.values(x.records.get('consultationDevices/u1').devices).map(d=>d.token);
 assert.equal(tokens.length,10);assert(tokens.includes('device-registration-token-11'));
});

test('voice notes are private references and retrying the same message is idempotent', async () => {
 const x=setup();await activeChat(x);
 const path='consultationVoice/chat1/u1/voice1';
 const header=Buffer.alloc(16);header.write('ftyp',4);
 x.imageFiles.set(path,{metadata:{size:'2048',contentType:'audio/mp4'},header});
 const request={consultationId:'chat1',messageId:'voice1',voicePath:path,voiceLevels:[0,33,100]};
 for(const voiceLevels of [[101],[-1],Array(301).fill(1),['20']])
   await assert.rejects(x.call('sendConsultationMessage',{...request,voiceLevels}),e=>e.code==='invalid-argument');
 await x.call('sendConsultationMessage',request);await x.call('sendConsultationMessage',request);
 const m=x.records.get('consultations/chat1/messages/voice1');
 assert.deepEqual(m.voice.levels,[0,33,100]);
 assert.equal(m.voice.path,path);assert.equal(m.text,'');
 assert.equal([...x.records.keys()].filter(key=>key.startsWith('consultations/chat1/messages/')).length,1);
 await assert.rejects(x.call('sendConsultationMessage',{...request,voicePath:'consultationVoice/chat1/other/voice1'}),e=>e.code==='invalid-argument');
 await assert.rejects(x.call('sendConsultationMessage',{...request,voicePath:'consultationVoice/chat1/other/voice1'},'other'),e=>e.code==='permission-denied');
});

test('voice notes reject missing files and arbitrary uploaded content',async()=>{
 const x=setup();await activeChat(x);
 const path='consultationVoice/chat1/u1/voice1';
 const request={consultationId:'chat1',messageId:'voice1',voicePath:path};
 await assert.rejects(x.call('sendConsultationMessage',request),e=>e.code==='failed-precondition');
 x.imageFiles.set(path,{metadata:{size:'2048',contentType:'audio/mp4'},header:Buffer.alloc(16)});
 await assert.rejects(x.call('sendConsultationMessage',request),e=>e.code==='invalid-argument');
 assert(!x.records.has('consultations/chat1/messages/voice1'));
});

async function travelBooking(x) {
 await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 x.records.get('clinic/c1/bookings/b1').fcmToken='patient-device-token';
 return {clinicId:'c1',bookingId:'b1',leadMinutes:25};
}
function taskPayload(task) {return JSON.parse(Buffer.from(task.httpRequest.body,'base64').toString());}
async function runReminder(x,body) {
 const response={status(code){this.code=code;return this;},send(){return this;}};
 await x.exports.sendScheduledReminder({method:'POST',body},response);
 return response.code;
}
test('travel plans are owner-only and reconfiguration replaces the previous task',async()=>{
 const x=setup();const input=await travelBooking(x);
 await assert.rejects(x.call('configureTravelReminder',input,'another'),e=>e.code==='permission-denied');
 await assert.rejects(x.call('configureTravelReminder',{...input,leadMinutes:999}),e=>e.code==='invalid-argument');
 await x.call('configureTravelReminder',input);
 const stale=taskPayload([...x.tasks.values()][0]);
 await x.call('configureTravelReminder',{...input,leadMinutes:35});
 assert.equal(x.tasks.size,1);
 assert.equal(await runReminder(x,stale),200);assert.equal(x.notifications.length,0);
 const current=taskPayload([...x.tasks.values()][0]);
 await runReminder(x,current);await runReminder(x,current);
 assert.equal(x.notifications.length,1);assert.equal(x.notifications[0].data.type,'leave_reminder');
 assert(!JSON.stringify([...x.records.values()]).includes('latitude'));
});

test('a missed token suppresses its pending travel alert',async()=>{
 const x=setup();const input=await travelBooking(x);
 await x.call('configureTravelReminder',input);
 const current=taskPayload([...x.tasks.values()][0]);
 x.records.get('clinic/c1/bookings/b1').status='noshow';
 await runReminder(x,current);
 assert.equal(x.notifications.length,0);
});


test('failed travel enqueue disables the alert and a retry can recover', async () => {
 const x=setup(); const input=await travelBooking(x);
 x.taskFailures.push(Object.assign(new Error('Queue unavailable'),{code:14}));
 await assert.rejects(x.call('configureTravelReminder',input),e=>e.code==='unavailable');
 assert.equal(x.records.get('clinic/c1/bookings/b1').travelReminderEnabled,false);
 const config=[...x.records].find(([path])=>path.startsWith('appointmentTravel/'))[1];
 assert.equal(config.enabled,false); assert.equal(config.key,null); assert.equal(config.leaveAt,null);
 const result=await x.call('configureTravelReminder',input);
 assert.equal(result.enabled,true); assert.equal(x.tasks.size,1);
});

test('turning off a leave alert invalidates a task that has already been dispatched', async () => {
 const x=setup(); const input=await travelBooking(x);
 await x.call('configureTravelReminder',input);
 const payload=taskPayload([...x.tasks.values()][0]);
 await x.call('configureTravelReminder',{...input,leadMinutes:null});
 await runReminder(x,payload);
 assert.equal(x.tasks.size,0); assert.equal(x.notifications.length,0);
 assert.equal(x.records.get('clinic/c1/bookings/b1').travelReminderEnabled,false);
});

test('transient travel notification failure permits retry without duplicate successful delivery', async () => {
 const x=setup(); const input=await travelBooking(x);
 await x.call('configureTravelReminder',input);
 const payload=taskPayload([...x.tasks.values()][0]);
 x.messagingFailures.set('patient-device-token','messaging/server-unavailable');
 await assert.rejects(runReminder(x,payload));
 x.messagingFailures.clear();
 await runReminder(x,payload); await runReminder(x,payload);
 assert.equal(x.notifications.length,1);
});

test('rejoining suppresses old travel tasks, and a new travel plan can send for the new token', async () => {
 const x=setup(); const input=await travelBooking(x);
 await x.call('configureTravelReminder',input);
 const stale=taskPayload([...x.tasks.values()][0]);
 await runReminder(x,stale);
 assert.equal(x.notifications.length,1);
 const booking=x.records.get('clinic/c1/bookings/b1');
 booking.token+=10; booking.rejoinCount=1; booking.travelReminderEnabled=false;
 await runReminder(x,stale);
 assert.equal(x.notifications.length,1);
 const result=await x.call('configureTravelReminder',input);
 assert.equal(result.enabled,true); assert.notEqual(result.sent,true);
 const fresh=taskPayload([...x.tasks.values()][0]);
 await runReminder(x,fresh);
 assert.equal(x.notifications.length,2);
});

test('a late unprocessed travel task cannot fire after staff assigns a new token', async () => {
 const x=setup(); const input=await travelBooking(x);
 await x.call('configureTravelReminder',input);
 const stale=taskPayload([...x.tasks.values()][0]);
 const booking=x.records.get('clinic/c1/bookings/b1');
 booking.token+=10; booking.rejoinCount=1;
 await runReminder(x,stale);
 assert.equal(x.notifications.length,0);
});

test('standard reminders ignore old and legacy tasks after a token change', async () => {
 const x=setup(); await travelBooking(x);
 const booking=x.records.get('clinic/c1/bookings/b1');
 const old=booking.token; booking.token+=10; booking.rejoinCount=1;
 const payload={clinicId:'c1',bookingId:'b1',reminderType:'5min'};
 await runReminder(x,{...payload,queueToken:old});
 await runReminder(x,payload);
 assert.equal(x.notifications.length,0);
 await runReminder(x,{...payload,queueToken:booking.token});
 await runReminder(x,{...payload,queueToken:booking.token});
 assert.equal(x.notifications.length,1);
});

test('staff check-in confirmation sends a patient alert and ignores a stale decision', async () => {
 const x=setup(); await travelBooking(x);
 const refPath='clinic/c1/bookings/b1';
 const before={...x.records.get(refPath),checkInStatus:'requested'};
 const after={...before,checkInStatus:'confirmed'};
 x.records.set(refPath,after);
 const event={params:{clinicId:'c1',bookingId:'b1'},data:{
   before:{exists:true,data:()=>before},
   after:{exists:true,data:()=>after,ref:{get:async()=>({data:()=>x.records.get(refPath)})}},
 }};
 await x.exports.onBookingWritten(event);
 assert.equal(x.notifications.length,1);
 assert.equal(x.notifications[0].data.type,'appointment_attendance');
 x.records.set(refPath,{...after,status:'noshow'});
 await x.exports.onBookingWritten(event);
 assert.equal(x.notifications.length,1);
});

test('clinic checkout defaults to 19 rupees and never charges the consultation fee',async()=>{
 const x=setup();x.records.set('clinic/c1',{consultationFee:1500});const result=await x.create();assert.equal(result.amount,1900);
 assert.equal(x.records.get('clinic/c1/paymentAttempts/b1').consultationFee,1500);
});
test('a changed clinic price does not change an existing order or paid receipt',async()=>{
 const x=setup();await x.create();x.records.set('clinic/c1',{bookingFee:29,consultationFee:500});
 assert.equal((await x.create()).amount,1000);x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const b=x.records.get('clinic/c1/bookings/b1');assert.equal(b.bookingFee,10);assert.equal(b.consultationFee,200);assert.equal(b.bookingFeePaise,1000);
});
test('captured payment during refund reservation cannot create a new queue token',async()=>{
 const x=setup();await x.create();x.capture();const key=require('./booking_finance').ledgerId('c1','b1');
 x.records.set('clinicBookingRefunds/'+key,{status:'processing'});
 assert.equal((await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'})).status,'refund_pending');
 assert(!x.records.has('clinic/c1/bookings/b1'));
});
test('an old cancellation cannot reopen checkout as a new appointment',async()=>{
 const x=setup();await x.create();x.capture();await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 x.records.get('clinic/c1/bookings/b1').status='cancelled';
 assert.equal((await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'})).status,'cancelled');assert.equal(x.orders(),1);
});
test('token counter behind existing bookings is repaired without duplicating a token',async()=>{
 const x=setup();await x.create();const a=x.records.get('clinic/c1/paymentAttempts/b1');
 x.records.set('clinic/c1/bookings/walkin',{date:a.date,token:7,status:'waiting',phone:'8888888888',name:'Other patient'});
 x.capture();assert.equal((await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'})).token,8);
});
test('confirmed full refund permits a fresh appointment order without altering the old order',async()=>{
 const x=setup();await x.create();const a=x.records.get('clinic/c1/paymentAttempts/b1');Object.assign(a,{state:'refunded',refundedPaise:1000,paymentId:'pay_1'});
 const result=await x.create('b2');assert.equal(result.bookingId,'b2');assert.equal(x.orders(),2);assert.equal(a.orderId,'order_1');
});

test('chat signals require membership and an incoming message; read also confirms receipt',async()=>{
 const x=setup();await activeChat(x);
 const message={consultationId:'chat1',messageId:'m1',text:'Hello'};
 await x.call('sendConsultationMessage',message);
 const data={consultationId:'chat1',messageId:'m1',action:'read'};
 await assert.rejects(x.call('chatSignal',data,'outsider'),e=>e.code==='permission-denied');
 await assert.rejects(x.call('chatSignal',data),e=>e.code==='invalid-argument');
 await x.call('chatSignal',{...data,action:'delivered'},'d1');
 const signal=()=>x.records.get('consultations/chat1/signals/live');
 assert(signal().doctorDelivered);assert(!signal().doctorRead);
 assert.equal(x.records.get('consultations/chat1').doctorUnread,1);
 await x.call('chatSignal',data,'d1');
 assert.equal(signal().doctorRead.toMillis(),signal().doctorDelivered.toMillis());
 assert.equal(x.records.get('consultations/chat1').doctorUnread,0);
});
test('old acknowledgements cannot clear newer unread messages or roll back watermarks',async()=>{
 const x=setup();await activeChat(x);
 const c=x.records.get('consultations/chat1');
 c.lastDoctorMessageId='new';c.patientUnread=2;
 for(const [id,t] of [['old',100],['new',200]]) x.records.set('consultations/chat1/messages/'+id,{senderUid:'d1',createdAt:{toMillis:()=>t}});
 const read=id=>x.call('chatSignal',{consultationId:'chat1',messageId:id,action:'read'});
 await read('old');assert.equal(x.records.get('consultations/chat1').patientUnread,2);
 await read('new');await read('old');
 assert.equal(x.records.get('consultations/chat1/signals/live').patientRead.toMillis(),200);
 assert.equal(x.records.get('consultations/chat1').patientUnread,0);
});
test('typing expires and cannot be published in an unpaid room',async()=>{
 const x=setup();await requestChat(x);
 const payload={consultationId:'chat1',action:'typing',active:true};
 await assert.rejects(x.call('chatSignal',payload),e=>e.code==='failed-precondition');
 const y=setup();await activeChat(y);await y.call('chatSignal',payload);
 const signal=()=>y.records.get('consultations/chat1/signals/live');
 const until=signal().patientTypingUntil.toMillis();assert(until>Date.now()&&until<=Date.now()+6500);
 await y.call('chatSignal',{...payload,active:false});assert.equal(signal().patientTypingUntil,null);
});
test('reports reject wrong paths, mixed attachments, corrupt PDFs and oversize files',async()=>{
 const x=setup();await activeChat(x);
 const path='consultationReports/chat1/u1/report1';
 const data={consultationId:'chat1',messageId:'report1',reportPath:path};
 const bad=e=>e.code==='invalid-argument';
 await assert.rejects(x.call('sendConsultationMessage',{...data,reportPath:'other'}),bad);
 await assert.rejects(x.call('sendConsultationMessage',{...data,voicePath:'consultationVoice/chat1/u1/report1'}),bad);
 const bytes=Buffer.from('%PDF-1.4\nfixture\n%%EOF');
 const mock={metadata:{size:bytes.length,contentType:'application/pdf'},header:Buffer.alloc(bytes.length)};
 x.imageFiles.set(path,mock);await assert.rejects(x.call('sendConsultationMessage',data),bad);
 mock.metadata.size=6*1024*1024;await assert.rejects(x.call('sendConsultationMessage',data),bad);
 mock.metadata.size=bytes.length;mock.header=bytes;
 await x.call('sendConsultationMessage',data);await x.call('sendConsultationMessage',data);
 assert.equal(x.records.get('consultations/chat1/messages/report1').report.path,path);
 assert.equal(x.records.get('consultations/chat1').lastMessageKind,'report');
});

test('charge consent is bound to the displayed fee, including free tests',async()=>{
 const x=setup();doctor(x);
 const request={doctorUid:'d1',requestId:'c',concern:'Sample concern only',consent:true,expectedFeePaise:2500};
 await assert.rejects(x.call('requestConsultation',request),e=>e.code==='failed-precondition');
 assert(!x.records.has('consultations/c'));
 x.records.get('chatDoctors/d1').feePaise=2500;
 await x.call('requestConsultation',request);
 assert.equal(x.records.get('consultations/c').feePaise,2500);
 x.records.get('chatDoctors/d1').freeChatTest=true;
 await assert.rejects(x.call('requestConsultation',{...request,requestId:'test'}),e=>e.code==='failed-precondition');
 assert.equal(x.orders(),0);
});
test('clinic checkout pauses while a payment is authorized',async()=>{
 const x=setup();await x.create();
 const check=()=>x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 assert.equal((await check()).retryAllowed,true);
 x.capture();const p=x.payments.get('pay_1');
 for(const status of ['created','authorized','unknown']){p.status=status;assert.equal((await check()).retryAllowed,false);}
 p.status='failed';assert.equal((await check()).retryAllowed,true);
 assert.equal(x.orders(),1);
});
test('chat retries reuse the order and reconcile capture before opening payment',async()=>{
 const x=setup();await requestChat(x);
 const ref={consultationId:'chat1'};
 await x.call('respondConsultation',{...ref,action:'accept'},'d1');
 const order=()=>x.call('createConsultationOrder',ref);
 const first=await order();
 x.capture();const p=x.payments.get('pay_1');
 p.status='authorized';
 assert.equal((await x.call('checkConsultationPayment',ref)).retryAllowed,false);
 await assert.rejects(order(),e=>e.code==='failed-precondition');
 p.status='failed';assert.equal((await order()).orderId,first.orderId);
 p.status='captured';assert.equal((await order()).status,'active');
 assert.equal(x.orders(),1);
});
test('expired chat orders cannot reopen checkout but can still reconcile capture',async()=>{
 const x=setup();await requestChat(x);const ref={consultationId:'chat1'};
 await x.call('respondConsultation',{...ref,action:'accept'},'d1');
 await x.call('createConsultationOrder',ref);
 x.records.get('consultations/chat1').payBy={toMillis:()=>Date.now()-1};
 await assert.rejects(x.call('createConsultationOrder',ref),e=>e.code==='deadline-exceeded');
 x.capture();assert.equal((await x.call('checkConsultationPayment',ref)).status,'active');
});

test('replies use same-room content and reject missing references or changed retries',async()=>{
 const x=setup();await activeChat(x);
 const send=(id,data)=>x.call('sendConsultationMessage',{consultationId:'chat1',messageId:id,...data});
 await send('first',{text:'Sample original'});
 const data={text:'Reply',replyTo:'first',preview:'wrong'};
 const reply=d=>x.call('sendConsultationMessage',{consultationId:'chat1',messageId:'reply',...d},'d1');
 await assert.rejects(reply({...data,replyTo:'missing'}),e=>e.code==='failed-precondition');
 await reply(data);await reply(data);
 assert.equal(x.records.get('consultations/chat1/messages/reply').reply.preview,'Sample original');
 await assert.rejects(reply({...data,replyTo:null}),e=>e.code==='already-exists');
});
test('queue rebuild exposes only token numbers, count and average',async()=>{
 const x=setup();await x.create();x.capture();
 await x.call('getBookingPaymentStatus',{clinicId:'c1',bookingId:'b1'});
 const b=x.records.get('clinic/c1/bookings/b1');
 await x.call('ensureClinicQueue',{clinicId:'c1'});
 const view=x.records.get('clinic/c1/queue/'+b.date);
 assert.deepEqual(Object.keys(view).sort(),['average','done','missed','waiting']);
 assert.equal(view.waiting[0],b.token);
});

test('clinic checkout rejects inconsistent gateway orders without another charge attempt',async()=>{
  for (const bad of [{amount:1},{currency:'USD'},{id:''}]) {
    const x=setup(bad);
    await assert.rejects(x.create(),/Order details/);
    await x.create().catch(()=>{});
    assert.equal(x.orders(),1);
  }
});
