// Run only against local Firestore/Storage emulators; never production.
const {test,after,before}=require('node:test');
const fs=require('node:fs');
const path=require('node:path');
const {initializeTestEnvironment,assertSucceeds,assertFails}=require('@firebase/rules-unit-testing');
let env;
const location='consultationImages/chat1/patient/photo1';
const png=new Uint8Array([137,80,78,71,13,10,26,10]);
const participant=uid=>env.authenticatedContext(uid).storage().ref(location);
async function seed(extra={}) {
 await env.clearFirestore();
 // Clear nested prefixes too; clearStorage in some SDK releases lists only root items.
 await env.withSecurityRulesDisabled(async c=>{
  async function clean(ref) {const listing=await ref.listAll();await Promise.all(listing.items.map(f=>f.delete()));await Promise.all(listing.prefixes.map(clean));}
  await clean(c.storage().ref());
 });
 await env.withSecurityRulesDisabled(async c=>{
  await c.firestore().doc('consultations/chat1').set({patientUid:'patient',doctorUid:'doctor',status:'active',paymentStatus:'paid',feePaise:19900,
   firstReplyBy:new Date(Date.now()+3600000),expiresAt:new Date(Date.now()+86400000),...extra});
 });
}
async function post() {
 await env.withSecurityRulesDisabled(c=>c.firestore().doc('consultations/chat1/messages/photo1').set({senderUid:'patient',image:{path:location}}));
}
before(async()=>{
 env=await initializeTestEnvironment({projectId:'demo-docque-photos',
  firestore:{host:'127.0.0.1',port:8180,rules:'rules_version = "2"; service cloud.firestore { match /databases/{d}/documents { match /{p=**} { allow read, write: if false; } } }'},
  storage:{host:'127.0.0.1',port:9299,rules:fs.readFileSync(path.join(__dirname,'../../storage.rules'),'utf8')}});
});
after(async()=>{if(env)await env.cleanup();});
test('draft images are uploader-only, posted images are participant-only, including closed history',async()=>{
 await seed();await assertSucceeds(participant('patient').put(png,{contentType:'image/png'}));
 await assertSucceeds(participant('patient').getMetadata());
 await assertFails(participant('doctor').getMetadata());await post();
 await assertSucceeds(participant('doctor').getMetadata());await assertFails(participant('outsider').getMetadata());
 await assertFails(env.unauthenticatedContext().storage().ref(location).getMetadata());
 await env.withSecurityRulesDisabled(c=>c.firestore().doc('consultations/chat1').update({status:'completed'}));
 await assertSucceeds(participant('doctor').getMetadata());
 await assertFails(participant('patient').delete());
});
test('uploads reject outsiders, impersonation, pending/expired chats, incorrect MIME and size',async()=>{
 await seed();await assertFails(participant('outsider').put(png,{contentType:'image/png'}));
 await assertFails(participant('doctor').put(png,{contentType:'image/png'}));
 await assertFails(participant('patient').put(png,{contentType:'image/svg+xml'}));
 await assertFails(participant('patient').put(new Uint8Array(5*1024*1024+1),{contentType:'image/png'}));
 await seed({status:'accepted'});await assertFails(participant('patient').put(png,{contentType:'image/png'}));
 await seed({expiresAt:new Date(Date.now()-60000)});await assertFails(participant('patient').put(png,{contentType:'image/png'}));
 await seed({firstReplyBy:new Date(Date.now()-60000)});await assertFails(participant('patient').put(png,{contentType:'image/png'}));
});
test('images are immutable, unattached drafts can be deleted, and listing is disallowed',async()=>{
 await seed();await assertSucceeds(participant('patient').put(png,{contentType:'image/png'}));
 await assertFails(participant('patient').put(png,{contentType:'image/png'}));
 await assertFails(participant('patient').updateMetadata({contentType:'image/jpeg'}));
 await assertFails(env.authenticatedContext('patient').storage().ref('consultationImages/chat1/patient').listAll());
 await assertSucceeds(participant('patient').delete());
});
test('free tests can upload while unpaid ordinary consultations cannot',async()=>{
 await seed({paymentStatus:'unpaid'});await assertFails(participant('patient').put(png,{contentType:'image/png'}));
 await seed({paymentStatus:'not_required',feePaise:0,isFreeTest:true});
 await assertSucceeds(participant('patient').put(png,{contentType:'image/png'}));
});
test('existing clinic prescription restrictions remain in effect',async()=>{
 await seed();
 await env.withSecurityRulesDisabled(c=>c.firestore().doc('users/staff').set({role:'staff',clinicId:'c1'}));
 const staff=env.authenticatedContext('staff').storage();
 await assertSucceeds(staff.ref('prescriptions/c1/photo.png').put(png,{contentType:'image/png'}));
 await assertFails(staff.ref('prescriptions/c2/photo.png').put(png,{contentType:'image/png'}));
 await assertSucceeds(staff.ref('prescriptions/c1/photo.png').delete());
});

test('voice uploads follow the same draft and participant privacy as photos', async () => {
 await seed();
 const key='consultationVoice/chat1/patient/voice1';
 const audio=new Uint8Array(32);
 const from=uid=>env.authenticatedContext(uid).storage().ref(key);
 await assertFails(from('doctor').put(audio,{contentType:'audio/mp4'}));
 await assertFails(from('patient').put(audio,{contentType:'image/png'}));
 await assertSucceeds(from('patient').put(audio,{contentType:'audio/mp4'}));
 await assertFails(from('doctor').getMetadata());
 await env.withSecurityRulesDisabled(c=>c.firestore().doc('consultations/chat1/messages/voice1')
  .set({senderUid:'patient',voice:{path:key}}));
 await assertSucceeds(from('doctor').getMetadata());
 await assertFails(from('outsider').getMetadata());
 await assertFails(from('patient').put(audio,{contentType:'audio/mp4'}));
 await assertFails(from('patient').delete());
});

test('PDF reports are private drafts until posted and cannot be overwritten',async()=>{
 await seed();
 const path='consultationReports/chat1/patient/report1';
 const file=uid=>env.authenticatedContext(uid).storage().ref(path);
 const pdf=new TextEncoder().encode('%PDF-1.4\nfixture\n%%EOF');
 const meta={contentType:'application/pdf'};
 await assertFails(file('doctor').put(pdf,meta));
 await assertFails(file('patient').put(pdf,{contentType:'image/png'}));
 await assertFails(file('patient').put(new Uint8Array(5*1024*1024+1),meta));
 await assertSucceeds(file('patient').put(pdf,meta));
 await assertFails(file('doctor').getMetadata());
 await env.withSecurityRulesDisabled(c=>c.firestore().doc('consultations/chat1/messages/report1').set({senderUid:'patient',report:{path}}));
 await assertSucceeds(file('doctor').getMetadata());
 await assertFails(file('outsider').getMetadata());
 await assertFails(file('patient').put(pdf,meta));
 await assertFails(file('patient').delete());
});
