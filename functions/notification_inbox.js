// Private persistent updates. Clients access these through authenticated callables.
module.exports = function installNotificationInbox({exports, db, admin, onCall, HttpsError, onDocumentWritten, crypto}) {
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  const items = uid => db.collection('notificationInboxes').doc(uid).collection('items');
  const hash = value => crypto.createHash('sha256').update(value).digest('hex');
  function user(request) {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Please sign in.');
    return request.auth.uid;
  }
  function validId(value) {
    if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
      throw new HttpsError('invalid-argument', 'Invalid notification reference.');
    }
    return value;
  }
  async function write(uid, eventKey, title, body, target) {
    if (!uid) return;
    const ref = items(uid).doc(hash(eventKey));
    await db.runTransaction(async tx => {
      if ((await tx.get(ref)).exists) return;
      tx.create(ref, {title, body, target, createdAt: stamp(), readAt: null});
    });
  }
  async function bookingOwner(data) {
    if (typeof data.ownerUid === 'string' && data.ownerUid) return data.ownerUid;
    if (!/^\d{10}$/.test(data.phone || '')) return null;
    try { return (await admin.auth().getUserByPhoneNumber('+91' + data.phone)).uid; }
    catch (error) { if (error.code === 'auth/user-not-found') return null; throw error; }
  }
  function eventKey(event, suffix) {
    const identity = event.id || event.data.after.updateTime?.toMillis?.();
    if (!identity) throw new Error('Notification event has no stable identity');
    return `${identity}:${suffix}`;
  }

  exports.getNotificationInbox = onCall({region: 'asia-south1'}, async request => {
    const collection = items(user(request));
    let query = collection.orderBy('createdAt', 'desc').limit(31);
    if (request.data?.cursor) {
      const cursor = await collection.doc(validId(request.data.cursor)).get();
      if (!cursor.exists) throw new HttpsError('invalid-argument', 'Refresh the notification list.');
      query = query.startAfter(cursor);
    }
    const snapshot = await query.get();
    const page = snapshot.docs.slice(0, 30);
    return {
      items: page.map(doc => {
        const value = doc.data();
        return {id: doc.id, title: value.title, body: value.body, target: value.target,
          createdAtMillis: value.createdAt?.toMillis?.() || null, read: value.readAt != null};
      }),
      nextCursor: snapshot.docs.length > 30 ? page[page.length - 1].id : null,
    };
  });

  exports.markNotificationsRead = onCall({region: 'asia-south1'}, async request => {
    const collection = items(user(request));
    const ids = request.data?.ids;
    if (!Array.isArray(ids) || ids.length < 1 || ids.length > 30) throw new HttpsError('invalid-argument', 'Choose up to 30 notifications.');
    const refs = [...new Set(ids.map(validId))].map(id => collection.doc(id));
    await db.runTransaction(async tx => {
      const snapshots = await Promise.all(refs.map(ref => tx.get(ref)));
      for (const snapshot of snapshots) {
        if (snapshot.exists && snapshot.data().readAt == null) tx.update(snapshot.ref, {readAt: stamp()});
      }
    });
    return {ok: true};
  });

  exports.saveBookingInboxUpdate = onDocumentWritten('clinic/{clinicId}/bookings/{bookingId}', async event => {
    const before = event.data.before.data();
    const after = event.data.after.data();
    if (!after) return;
    const {clinicId, bookingId} = event.params;
    const target = {kind: 'booking', clinicId, bookingId};
    const updates = [];
    if (!before && after.status === 'waiting') updates.push(['confirmed', 'Appointment booked', `Your token is #${after.token}. Open your appointment for details.`]);
    if (before && before.status !== after.status) {
      const labels = {done: ['Visit completed', 'Your appointment has been marked complete.'],
        noshow: ['Token missed', 'Open your appointment to request to rejoin today’s queue.'],
        cancelled: ['Appointment cancelled', 'Open your appointment for details and payment help.'],
        waiting: ['You’re back in the queue', `Your current token is #${after.token}. Check the updated queue before travelling.`]};
      if (labels[after.status]) updates.push(['status', ...labels[after.status]]);
    }
    if (before?.checkInStatus !== 'confirmed' && after.checkInStatus === 'confirmed') updates.push(['arrival', 'Arrival confirmed', 'Reception has confirmed your arrival. Please wait for your turn.']);
    if (before?.rejoinStatus !== 'declined' && after.rejoinStatus === 'declined') updates.push(['rejoin_declined', 'Rejoin request declined', 'Please contact reception to arrange your next visit.']);
    if (before && before.paymentStatus !== 'paid' && after.paymentStatus === 'paid') updates.push(['payment', 'Payment confirmed', 'Your appointment payment has been confirmed.']);
    if (!before?.prescriptionUrl && after.prescriptionUrl) updates.push(['prescription', 'Prescription available', 'Your prescription is ready in appointment history.']);
    if (before && !before.reminder1hrSent && after.reminder1hrSent) updates.push(['reminder_1hr', 'Appointment reminder', 'Your estimated turn is approaching. Check the current queue before travelling.']);
    if (before && !before.reminder5minSent && after.reminder5minSent) updates.push(['reminder_5min', 'Your turn is approaching', 'Open your appointment to check the latest queue and arrival status.']);
    if (!updates.length) return;
    const owner = await bookingOwner(after);
    for (const [kind, title, body] of updates) await write(owner, eventKey(event, kind), title, body, target);
  });

  exports.saveConsultationInboxUpdate = onDocumentWritten('consultations/{consultationId}', async event => {
    const before = event.data.before.data();
    const after = event.data.after.data();
    if (!after || before?.status === after.status) return;
    const target = {kind: 'consultation', consultationId: event.params.consultationId};
    const status = String(after.status || '').replaceAll('_', ' ');
    for (const uid of new Set([after.patientUid, after.doctorUid])) {
      await write(uid, eventKey(event, 'consultation'), 'Consultation updated', `Your consultation is ${status}. Open it for the next step.`, target);
    }
  });

  exports.saveMessageInboxUpdate = onDocumentWritten('consultations/{consultationId}/messages/{messageId}', async event => {
    if (event.data.before.exists || !event.data.after.exists) return;
    const consultation = (await db.collection('consultations').doc(event.params.consultationId).get()).data();
    if (!consultation) return;
    const sender = event.data.after.data().senderUid;
    if (![consultation.patientUid, consultation.doctorUid].includes(sender)) return;
    const recipient = sender === consultation.patientUid ? consultation.doctorUid : consultation.patientUid;
    await write(recipient, eventKey(event, 'message'), 'New consultation message', 'Open your private consultation to read or listen to the message.',
      {kind: 'consultation', consultationId: event.params.consultationId});
  });

  exports.savePaymentHelpInboxUpdate = onDocumentWritten('paymentHelpCases/{caseId}', async event => {
    const before = event.data.before.data();
    const after = event.data.after.data();
    if (!after || (before?.status === after.status && before?.response === after.response)) return;
    const target = {kind: 'payment', sourceKind: after.sourceKind, sourceId: after.sourceId,
      ...(after.clinicId ? {clinicId: after.clinicId} : {})};
    await write(after.ownerUid, eventKey(event, 'payment_help'), 'Payment help updated', 'Open your payment details to view your support request.', target);
  });

  return {write, bookingOwner};
};
