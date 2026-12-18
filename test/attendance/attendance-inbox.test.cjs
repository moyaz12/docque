const {test, beforeEach, after} = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const admin = require('firebase-admin');

// Refuse to run against a live project, even if the caller has Admin credentials.
const projectId = process.env.GCLOUD_PROJECT;
assert.equal(projectId, 'demo-docque-attendance');
assert.match(process.env.FIRESTORE_EMULATOR_HOST || '', /^(127\.0\.0\.1|localhost):8180$/);
assert.match(process.env.FIREBASE_AUTH_EMULATOR_HOST || '', /^(127\.0\.0\.1|localhost):9199$/);
admin.initializeApp({projectId});
const db = admin.firestore();
const handlers = {};
class HttpsError extends Error { constructor(code, message) { super(message); this.code = code; } }
const expose = (_, fn) => fn;
const today = '2026-11-19';
require('../../functions/attendance')({exports: handlers, db, admin,
  onCall: expose, HttpsError, indiaDate: () => today});
require('../../functions/notification_inbox')({exports: handlers, db, admin,
  onCall: expose, HttpsError, onDocumentWritten: expose, crypto});
const {linkPatientLogin} = require('../../functions/scripts/link-review-login');
const patient = {uid: 'patient-a', token: {phone_number: '+919999990001'}};
const other = {uid: 'patient-b', token: {phone_number: '+919999990002'}};
const staff = {uid: 'staff-a', token: {}};
const input = (action, extra = {}) => ({clinicId: 'clinic-a', bookingId: 'booking-a', action, ...extra});
const request = (action, extra, auth = patient) => handlers.requestAppointmentAttendance({auth, data: input(action, extra)});
const review = (action, extra, auth = staff) => handlers.reviewAppointmentAttendance({auth, data: input(action, extra)});
const bookingRef = db.doc('clinic/clinic-a/bookings/booking-a');
const state = async () => (await bookingRef.get()).data();
const inbox = auth => handlers.getNotificationInbox({auth, data: {}});
const denied = (promise, code) => assert.rejects(promise, error => error.code === code);

beforeEach(async () => {
  const response = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${projectId}/databases/(default)/documents`, {method: 'DELETE'});
  assert.equal(response.status, 200);
  await db.doc('clinic/clinic-a').set({lastTokenDate: today, nextToken: 12});
  await db.doc('users/staff-a').set({role: 'staff', clinicId: 'clinic-a'});
  await bookingRef.set({date: today, status: 'waiting', token: 4, ownerUid: patient.uid,
    phone: '9999990001', name: 'Synthetic Patient', paymentStatus: 'paid', paymentId: 'synthetic_payment'});
});
after(async () => admin.app().delete());

async function change(path, patch, eventId, params, handler) {
  const ref = db.doc(path);
  const before = await ref.get();
  await ref.set(patch, {merge: true});
  const after = await ref.get();
  const event = {id: eventId, params, data: {before, after}};
  await handlers[handler](event);
  return event;
}
const bookingChange = (patch, id) => change(bookingRef.path, patch, id,
  {clinicId: 'clinic-a', bookingId: 'booking-a'}, 'saveBookingInboxUpdate');

test('arrival is owner-only, idempotent and confirmed only by this clinic’s staff', async () => {
  await denied(request('check_in', {}, null), 'unauthenticated');
  await denied(request('check_in', {}, other), 'permission-denied');
  await denied(request('check_in', {}, {...other, token: patient.token}), 'permission-denied');
  await request('check_in');
  const first = await state();
  await request('check_in');
  assert.equal((await state()).checkInRequestedAt.toMillis(), first.checkInRequestedAt.toMillis());
  assert.equal((await state()).token, 4);
  await denied(review('confirm_arrival', {}, patient), 'permission-denied');
  await db.doc('users/other-staff').set({role: 'staff', clinicId: 'clinic-b'});
  await denied(review('confirm_arrival', {}, {uid: 'other-staff'}), 'permission-denied');
  await review('confirm_arrival');
  assert.equal((await state()).checkInStatus, 'confirmed');
  assert.equal((await state()).checkedInBy, staff.uid);
});

test('legacy phone-owned appointments work and past-day or completed visits cannot check in', async () => {
  await bookingRef.update({ownerUid: admin.firestore.FieldValue.delete()});
  await request('check_in');
  await bookingRef.update({date: '2026-11-18'});
  await denied(request('check_in'), 'failed-precondition');
  await bookingRef.update({date: today, status: 'done'});
  await denied(request('check_in'), 'failed-precondition');
});

test('repeated concurrent approvals issue one token and retain the original paid booking', async () => {
  await bookingRef.update({status: 'noshow', travelReminderEnabled: true});
  await request('request_rejoin');
  await request('request_rejoin');
  assert.equal((await state()).rejoinRequestVersion, 1);
  const results = await Promise.all([review('approve_rejoin', {requestVersion: 1}), review('approve_rejoin', {requestVersion: 1})]);
  assert.deepEqual(results.map(result => result.token), [12, 12]);
  const booking = await state();
  assert.equal(booking.status, 'waiting');
  assert.equal(booking.rejoinCount, 1);
  assert.equal(booking.previousToken, 4);
  assert.equal(booking.paymentId, 'synthetic_payment');
  assert.equal(booking.paymentStatus, 'paid');
  assert.equal(booking.travelReminderEnabled, false);
  assert.equal(booking.checkInStatus, 'none');
  assert.equal((await db.doc('clinic/clinic-a').get()).data().nextToken, 13);
});

test('two returning patients get distinct tokens beyond every existing token, even with a stale counter', async () => {
  await db.doc('clinic/clinic-a').update({nextToken: 3});
  await db.doc('clinic/clinic-a/bookings/later').set({date: today, token: 20, status: 'done'});
  await bookingRef.update({status: 'noshow'});
  await db.doc('clinic/clinic-a/bookings/booking-b').set({date: today, token: 6, status: 'noshow', ownerUid: other.uid});
  await request('request_rejoin');
  await request('request_rejoin', {bookingId: 'booking-b'}, other);
  const result = await Promise.all([
    review('approve_rejoin', {requestVersion: 1}),
    review('approve_rejoin', {bookingId: 'booking-b', requestVersion: 1}),
  ]);
  assert.deepEqual(result.map(item => item.token).sort((a,b) => a-b), [21,22]);
  assert.equal((await db.doc('clinic/clinic-a').get()).data().nextToken, 23);
});

test('withdrawn and stale return requests cannot be approved; declined requests need reception', async () => {
  await bookingRef.update({status: 'noshow'});
  await request('request_rejoin');
  await request('cancel_rejoin');
  await denied(review('approve_rejoin', {requestVersion: 1}), 'failed-precondition');
  await request('request_rejoin');
  await denied(review('approve_rejoin', {requestVersion: 1}), 'failed-precondition');
  await review('decline_rejoin', {requestVersion: 2});
  await denied(request('request_rejoin'), 'failed-precondition');
  assert.equal((await state()).status, 'noshow');
});

test('appointment reference traversal and unknown actions are rejected', async () => {
  await denied(request('check_in', {clinicId: '../other'}), 'invalid-argument');
  await denied(request('check_in', {bookingId: 'x/y'}), 'invalid-argument');
  await denied(request('approve_rejoin'), 'invalid-argument');
  await denied(review('skip_payment'), 'invalid-argument');
});

test('inbox persists without a push token; duplicate events do not reset read state', async () => {
  const event = await bookingChange({status: 'noshow'}, 'missed-event');
  const initial = await inbox(patient);
  assert.equal(initial.items.length, 1);
  assert.equal(initial.items[0].title, 'Token missed');
  await handlers.markNotificationsRead({auth: patient, data: {ids: [initial.items[0].id]}});
  await handlers.saveBookingInboxUpdate(event);
  const later = await inbox(patient);
  assert.equal(later.items.length, 1);
  assert.equal(later.items[0].read, true);
  assert.deepEqual(later.items[0].target, {kind: 'booking', clinicId: 'clinic-a', bookingId: 'booking-a'});
});

test('inbox reads, cursors and read markers never accept a different user’s identity', async () => {
  await bookingChange({checkInStatus: 'confirmed'}, 'arrival-event');
  const item = (await inbox(patient)).items[0];
  assert.deepEqual((await handlers.getNotificationInbox({auth: other, data: {uid: patient.uid}})).items, []);
  await denied(handlers.getNotificationInbox({auth: null, data: {}}), 'unauthenticated');
  await denied(handlers.getNotificationInbox({auth: other, data: {cursor: item.id}}), 'invalid-argument');
  await handlers.markNotificationsRead({auth: other, data: {uid: patient.uid, ids: [item.id]}});
  assert.equal((await inbox(patient)).items[0].read, false);
  await denied(handlers.markNotificationsRead({auth: patient, data: {ids: ['../private']}}), 'invalid-argument');
  await denied(handlers.markNotificationsRead({auth: patient, data: {ids: Array(31).fill(item.id)}}), 'invalid-argument');
});

test('inbox paging returns 30 updates followed by earlier records without duplicates', async () => {
  const batch = db.batch();
  for (let index = 0; index < 32; index++) batch.set(db.doc(`notificationInboxes/${patient.uid}/items/item-${index}`), {
    title: `Update ${index}`, body: 'Synthetic', target: {kind: 'booking'}, readAt: null,
    createdAt: admin.firestore.Timestamp.fromMillis(1000 + index),
  });
  await batch.commit();
  const page = await inbox(patient);
  assert.equal(page.items.length, 30);
  assert.equal(page.items[0].title, 'Update 31');
  const next = await handlers.getNotificationInbox({auth: patient, data: {cursor: page.nextCursor}});
  assert.equal(next.items.length, 2);
  assert.equal(next.nextCursor, null);
  assert.equal(new Set([...page.items, ...next.items].map(item => item.id)).size, 32);
});

test('consultation message alerts target only the counterpart and contain no clinical text', async () => {
  await db.doc('consultations/room-a').set({patientUid: patient.uid, doctorUid: 'doctor-a', status: 'active'});
  const params = {consultationId: 'room-a', messageId: 'message-a'};
  const event = await change('consultations/room-a/messages/message-a', {senderUid: patient.uid, text: 'Private clinical details'},
    'message-event', params, 'saveMessageInboxUpdate');
  await handlers.saveMessageInboxUpdate(event);
  const doctor = await inbox({uid: 'doctor-a'});
  assert.equal(doctor.items.length, 1);
  assert.equal((await inbox(patient)).items.length, 0);
  assert(!JSON.stringify(doctor).includes('Private clinical details'));
  await change('consultations/room-a/messages/forged', {senderUid: 'stranger'}, 'forged-event',
    {consultationId: 'room-a', messageId: 'forged'}, 'saveMessageInboxUpdate');
  assert.equal((await inbox({uid: 'doctor-a'})).items.length, 1);
});

test('payment support notifications point to payment details without exposing the support response', async () => {
  await change('paymentHelpCases/case-a', {ownerUid: patient.uid, sourceKind: 'booking', sourceId: 'booking-a', clinicId: 'clinic-a',
    status: 'resolved', response: 'Private response'}, 'support-event', {caseId: 'case-a'}, 'savePaymentHelpInboxUpdate');
  const item = (await inbox(patient)).items[0];
  assert.deepEqual(item.target, {kind: 'payment', sourceKind: 'booking', sourceId: 'booking-a', clinicId: 'clinic-a'});
  assert(!JSON.stringify(item).includes('Private response'));
});

test('provisioned password sign-in keeps the same UID and verified phone claim needed by booking rules', async () => {
  const auth = admin.auth();
  const uid = 'review-patient';
  await auth.createUser({uid, phoneNumber: '+919999990090'});
  const password = 'Emulator-only-Testing-9382';
  try {
    await linkPatientLogin({auth, db, uid, email: 'review@example.test', password});
    const result = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=emulator-only`, {
      method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({email: 'review@example.test', password, returnSecureToken: true}),
    });
    const body = await result.json();
    assert.equal(result.status, 200, JSON.stringify(body));
    const claims = JSON.parse(Buffer.from(body.idToken.split('.')[1], 'base64url').toString());
    assert.equal(claims.user_id, uid);
    assert.equal(claims.phone_number, '+919999990090');
    assert.equal(claims.firebase.sign_in_provider, 'password');
    await db.doc(`users/${uid}`).set({role: 'staff', clinicId: 'clinic-a'});
    await assert.rejects(linkPatientLogin({auth, db, uid, email: 'review@example.test', password}), /separate patient/);
  } finally { await auth.deleteUser(uid); }
});
