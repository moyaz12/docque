// Local only. Never use a live project or production fixtures.
const {test,before,after}=require('node:test');
const {initializeTestEnvironment,assertSucceeds,assertFails}=require('@firebase/rules-unit-testing');
const fs=require('node:fs');
const path=require('node:path');
let env;
before(async()=>{
 env=await initializeTestEnvironment({projectId:'demo-docque-photos',firestore:{
   host:'127.0.0.1',port:8180,rules:fs.readFileSync(path.join(__dirname,'../../firestore.rules'),'utf8')}});
 await env.clearFirestore();
 await env.withSecurityRulesDisabled(async c=>{
  const room=c.firestore().doc('consultations/room');
  await room.set({patientUid:'p',doctorUid:'d',updatedAt:new Date()});
  await room.collection('messages').doc('m').set({createdAt:new Date()});
  await room.collection('signals').doc('live').set({patientRead:new Date()});
 });
});
after(async()=>{await env?.cleanup()});
test('Only participants can read private chat content and receipt state',async()=>{
 for(const uid of ['p','d','other',null]){
  const db=(uid?env.authenticatedContext(uid):env.unauthenticatedContext()).firestore();
  const check=uid==='p'||uid==='d'?assertSucceeds:assertFails;
  const room=db.doc('consultations/room');
  await check(room.get());
  await check(room.collection('messages').orderBy('createdAt','desc').limit(1).get());
  await check(room.collection('signals').doc('live').get());
  await assertFails(room.collection('signals').get());
  await assertFails(room.collection('signals').doc('live').set({patientRead:new Date()}));
  await assertFails(room.collection('messages').doc('m').set({text:'x'}));
 }
});
test('Both inboxes require matching identity',async()=>{
 for(const [uid,field] of [['p','patientUid'],['d','doctorUid']]){
  const rooms=env.authenticatedContext(uid).firestore().collection('consultations');
  await assertSucceeds(rooms.where(field,'==',uid).orderBy('updatedAt','desc').limit(100).get());
  await assertFails(rooms.where(field,'==','other').get());
  await assertFails(rooms.get());
 }
});
test('Queue is anonymous, bookings are phone scoped and staff cannot cross clinics',async()=>{
 const path='clinic/a/bookings';
 await env.withSecurityRulesDisabled(async c=>{
   const db=c.firestore();
   await db.doc(path+'/one').set({phone:'9999999999',status:'waiting'});
   await db.doc(path+'/two').set({phone:'8888888888',status:'waiting'});
   await db.doc('clinic/a/queue/today').set({waiting:[1,2]});
   for(const id of ['a','b'])await db.doc('users/'+id).set({role:'staff',clinicId:id});
 });
 const db=env.authenticatedContext('patient',{phone_number:'+919999999999'}).firestore();
 await assertSucceeds(db.doc('clinic/a/queue/today').get());
 await assertFails(db.doc('clinic/a/queue/today').set({waiting:[]}));
 await assertSucceeds(db.collection(path).where('phone','==','9999999999').get());
 await assertFails(db.collection(path).get());
 await assertFails(db.doc(path+'/two').get());
 await assertFails(env.authenticatedContext('b').firestore().doc(path+'/one').update({status:'done'}));
 await assertSucceeds(env.authenticatedContext('a').firestore().collection(path).get());
 await assertSucceeds(db.doc(path+'/one').update({status:'cancelled'}));
});
