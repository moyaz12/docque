// Optional migration for today's bookings that existed before the mirror trigger.
// Requires trusted Application Default Credentials. Defaults to dry run.
const admin = require('firebase-admin');
const crypto = require('crypto');
const at = process.argv.indexOf('--project');
const projectId = at >= 0 ? process.argv[at + 1] : '';
if (!projectId || !/^[a-z][a-z0-9-]+$/.test(projectId)) throw new Error('Pass --project YOUR_PROJECT_ID explicitly.');
admin.initializeApp({projectId});
const db = admin.firestore();
const parts = new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());
const val=t=>parts.find(p=>p.type===t).value;
const today=`${val('year')}-${val('month')}-${val('day')}`;
(async()=>{
 let count=0,batch=db.batch(),pending=0;
 const apply=process.argv.includes('--apply');
 for(const clinic of (await db.collection('clinic').get()).docs) {
  const bookings=await clinic.ref.collection('bookings').where('date','==',today).get();
  for(const doc of bookings.docs) {
   const b=doc.data();if(!/^\d{10}$/.test(b.phone||''))continue;
   count++;
   if(apply) {
    const key=crypto.createHash('sha256').update(`${clinic.id}/${doc.id}`).digest('hex');
    batch.set(db.collection('patientAppointmentIndex').doc(key),{phone:b.phone,date:b.date,status:b.status||'',clinicId:clinic.id,bookingId:doc.id,createdAt:b.createdAt||null});
    if(++pending===400){await batch.commit();batch=db.batch();pending=0;}
   }
  }
 }
 if(apply&&pending)await batch.commit();
 console.log(`${apply?'Indexed':'Would index'} ${count} booking records for ${today} in ${projectId}.`);
})().catch(error=>{console.error(error.message);process.exitCode=1;});
