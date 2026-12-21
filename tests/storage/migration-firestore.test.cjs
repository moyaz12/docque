const {test,before,after}=require('node:test');
const {initializeTestEnvironment,assertSucceeds,assertFails}=require('@firebase/rules-unit-testing');
const fs=require('node:fs');
const path=require('node:path');

let env;

before(async()=>{
  env=await initializeTestEnvironment({
    projectId:'demo-docque-photos',
    firestore:{
      host:'127.0.0.1',
      port:8180,
      rules:fs.readFileSync(
        path.join(__dirname,'../../firestore.rules'),'utf8'
      )
    }
  });

  await env.clearFirestore();

  await env.withSecurityRulesDisabled(async c=>{
    const db=c.firestore();

    await db.doc('clinic/a').set({
      nextToken:5,
      lastTokenDate:'2026-12-21'
    });

    await db.doc('clinic/a/bookings/one').set({
      phone:'9999999999',
      status:'waiting'
    });

    await db.doc('clinic/a/bookings/two').set({
      phone:'8888888888',
      status:'waiting'
    });

    await db.doc('clinic/a/bookings/paid').set({
      paymentStatus:'paid',
      reservedPhone:'+919999999999'
    });

    await db.doc('clinic/a/queue/today').set({
      waiting:[1,2]
    });

    await db.doc('users/staff').set({
      role:'staff',
      clinicId:'a'
    });

    await db.doc('consultations/room').set({
      patientUid:'patient',
      doctorUid:'doctor'
    });

    await db.doc('consultations/room/signals/live').set({
      patientRead:new Date()
    });

    await db.doc('app_config/android').set({
      minVersionCode:1
    });
  });
});

after(async()=>{await env?.cleanup()});

function patient(){
  return env.authenticatedContext('patient',{
    phone_number:'+919999999999'
  }).firestore();
}

test('Legacy booking queries remain compatible',async()=>{
  await assertSucceeds(
    patient().collection('clinic/a/bookings').get()
  );
});

test('Legacy token allocation remains compatible',async()=>{
  const clinic=patient().doc('clinic/a');

  await assertSucceeds(clinic.update({nextToken:6}));
  await assertFails(clinic.update({nextToken:100}));
  await assertFails(clinic.update({name:'Unauthorized'}));
});

test('Staff can create walk-in bookings',async()=>{
  const db=env.authenticatedContext('staff').firestore();

  await assertSucceeds(db.doc('clinic/a/bookings/walkin').set({
    name:'Walk-in',
    phone:'Walk-in',
    token:7,
    status:'waiting',
    date:'2026-12-21'
  }));
});

test('Paid booking claim remains compatible',async()=>{
  const booking=patient().doc('clinic/a/bookings/paid');

  const details={
    name:'Test Patient',
    phone:'9999999999',
    token:8,
    date:'2026-12-21',
    status:'waiting',
    paymentStatus:'paid',
    paymentMethod:'online',
    consultationFee:200,
    bookingFee:10
  };

  const outsider=env.authenticatedContext('outsider',{
    phone_number:'+918888888888'
  }).firestore();

  await assertFails(
    outsider.doc('clinic/a/bookings/paid').update({
      ...details,
      phone:'8888888888'
    })
  );

  await assertSucceeds(booking.update(details));
});

test('Patients can cancel their own bookings',async()=>{
  await assertSucceeds(
    patient().doc('clinic/a/bookings/one').update({
      status:'cancelled'
    })
  );

  await assertFails(
    patient().doc('clinic/a/bookings/two').update({
      status:'cancelled'
    })
  );
});

test('V4 queue permissions work',async()=>{
  const db=patient();
  const guest=env.unauthenticatedContext().firestore();

  await assertSucceeds(db.doc('clinic/a/queue/today').get());
  await assertFails(guest.doc('clinic/a/queue/today').get());
  await assertFails(db.collection('clinic/a/queue').get());
  await assertFails(db.doc('clinic/a/queue/today').set({
    waiting:[99]
  }));
});

test('V4 chat signals remain private',async()=>{
  for(const uid of ['patient','doctor','outsider']){
    const db=env.authenticatedContext(uid).firestore();
    const signal=db.doc('consultations/room/signals/live');

    if(uid==='outsider'){
      await assertFails(signal.get());
    }else{
      await assertSucceeds(signal.get());
    }

    await assertFails(signal.set({patientRead:new Date()}));
    await assertFails(
      db.collection('consultations/room/signals').get()
    );
  }

  await assertFails(
    env.unauthenticatedContext().firestore()
      .doc('consultations/room/signals/live').get()
  );
});

test('Force-update configuration remains accessible',async()=>{
  const guest=env.unauthenticatedContext().firestore();

  await assertSucceeds(guest.doc('app_config/android').get());

  await assertFails(
    patient().doc('app_config/android').update({
      minVersionCode:999
    })
  );
});
