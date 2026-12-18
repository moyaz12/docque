'use strict';
module.exports = function({exports,db,admin,onCall,HttpsError}) {
  const stamp=()=>admin.firestore.FieldValue.serverTimestamp();
  const ts=n=>admin.firestore.Timestamp.fromMillis(n);
  const fail=(c,m)=>{throw new HttpsError(c,m);};
  exports.setDoctorAvailability=onCall({region:'asia-south1'},async r=>{
    if(!r.auth)fail('unauthenticated','Please sign in.');
    if(typeof r.data?.accepting!=='boolean')fail('invalid-argument','Choose availability.');
    const dr=db.doc(`chatDoctors/${r.auth.uid}`);
    await db.runTransaction(async tx=>{
      const d=(await tx.get(dr)).data();
      if(!d||!d.enabled||!d.verified)fail('permission-denied','Approved doctor access required.');
      tx.update(dr,{acceptingRequests:r.data.accepting,availabilityVersion:1,lastSeenAt:stamp(),onlineUntil:ts(Date.now()+90000)});
    });return {ok:true};
  });
  exports.doctorHeartbeat=onCall({region:'asia-south1'},async r=>{
    if(!r.auth)fail('unauthenticated','Please sign in.');
    const dr=db.doc(`chatDoctors/${r.auth.uid}`);
    await db.runTransaction(async tx=>{
      const d=(await tx.get(dr)).data();if(!d||!d.enabled||!d.verified)fail('permission-denied','Approved doctor access required.');
      tx.update(dr,{lastSeenAt:stamp(),onlineUntil:ts(Date.now()+90000)});
    });return {ok:true};
  });
};
