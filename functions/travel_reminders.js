module.exports = function installTravelReminders({
  exports, db, onCall, HttpsError, onDocumentWritten, identity, documentId,
  indiaDate, scheduleTask, cancelTask, messaging, crypto, region,
}) {
  const travelRef = (clinicId, bookingId) => db.collection('appointmentTravel').doc(
    crypto.createHash('sha256').update(JSON.stringify([clinicId, bookingId])).digest('hex'),
  );
  const clinicRef = clinicId => db.collection('clinic').doc(clinicId);
  const bookingRef = (clinicId, bookingId) => clinicRef(clinicId).collection('bookings').doc(bookingId);
  const waiting = (clinicId, date) => clinicRef(clinicId).collection('bookings')
    .where('date', '==', date).where('status', '==', 'waiting').orderBy('token', 'asc').get();

  async function clear(clinicId, bookingId) {
    const ref = travelRef(clinicId, bookingId);
    const oldTask = await db.runTransaction(async tx => {
      const [snapshot, appointment] = await Promise.all([tx.get(ref), tx.get(bookingRef(clinicId, bookingId))]);
      if (!snapshot.exists || appointment.data()?.status === 'waiting') return null;
      const config = snapshot.data();
      tx.update(ref, {enabled: false, key: null, taskName: null, leaveAt: null});
      return config.taskName;
    });
    await cancelTask(oldTask);
  }

  async function schedule(clinicId, bookingId, ahead) {
    const ref = travelRef(clinicId, bookingId);
    const clinic = clinicRef(clinicId);
    const [profile, alert] = await Promise.all([clinic.get(), clinic.collection('alerts').doc('delay').get()]);
    const configured = profile.data()?.avgConsultationMinutes;
    const average = Number.isFinite(configured) && configured > 0 ? Math.min(120, configured) : 10;
    const delay = alert.data();
    const extra = delay?.active === true && delay.date === indiaDate() && Number.isFinite(delay.delayMinutes)
      ? Math.min(180, Math.max(0, delay.delayMinutes)) : 0;
    const plan = await db.runTransaction(async tx => {
      const [configSnapshot, bookingSnapshot] = await Promise.all([tx.get(ref), tx.get(bookingRef(clinicId, bookingId))]);
      const config = configSnapshot.data();
      const booking = bookingSnapshot.data();
      if (!config?.enabled || config.sent || booking?.status !== 'waiting' || booking.date !== indiaDate() ||
          booking.travelReminderEnabled !== true ||
          (config.queueToken != null && config.queueToken !== booking.token) ||
          (config.queueToken == null && (booking.rejoinCount || 0) > 0)) return null;
      const leaveAt = Date.now() + Math.max(0, ahead * average + extra - config.leadMinutes) * 60000;
      const key = crypto.randomUUID();
      tx.update(ref, {key, leaveAt, taskName: null});
      return {key, leaveAt, oldTask: config.taskName};
    });
    if (!plan) return null;
    await cancelTask(plan.oldTask);
    let taskName;
    try {
      taskName = await scheduleTask({
        clinicId, bookingId, reminderType: 'leave', reminderKey: plan.key,
        sendAtMillis: Math.max(Date.now() + 5000, plan.leaveAt),
      });
    } catch (error) {
      // A failed enqueue must not leave a misleading enabled alert behind.
      // The nonce also prevents a late/ambiguous task from sending this plan.
      await db.runTransaction(async tx => {
        const current = (await tx.get(ref)).data();
        if (current?.key !== plan.key) return;
        tx.update(ref, {enabled: false, key: null, taskName: null, leaveAt: null});
        tx.update(bookingRef(clinicId, bookingId), {travelReminderEnabled: false});
      });
      throw error;
    }
    const kept = await db.runTransaction(async tx => {
      const current = (await tx.get(ref)).data();
      if (current?.key !== plan.key) return false;
      tx.update(ref, {taskName});
      return true;
    });
    if (!kept) await cancelTask(taskName);
    return kept ? plan.leaveAt : null;
  }

  exports.configureTravelReminder = onCall({region}, async request => {
    const owner = identity(request);
    const clinicId = documentId(request.data?.clinicId);
    const bookingId = documentId(request.data?.bookingId);
    const lead = request.data?.leadMinutes;
    const deviceToken = request.data?.deviceToken;
    if (deviceToken != null && (typeof deviceToken !== 'string' || deviceToken.length < 10 || deviceToken.length > 4096)) {
      throw new HttpsError('invalid-argument', 'Invalid notification registration.');
    }
    if (lead !== null && (!Number.isInteger(lead) || lead < 1 || lead > 180)) {
      throw new HttpsError('invalid-argument', 'Travel time plus arrival buffer must be between 1 and 180 minutes.');
    }
    const ref = travelRef(clinicId, bookingId);
    const booking = bookingRef(clinicId, bookingId);
    const old = await db.runTransaction(async tx => {
      const [snap, config] = await Promise.all([tx.get(booking), tx.get(ref)]);
      const data = snap.data();
      if (!data || (data.ownerUid ? data.ownerUid !== owner.uid : data.phone !== owner.phone)) {
        throw new HttpsError('permission-denied', 'This appointment belongs to another account.');
      }
      if (lead !== null && (data.status !== 'waiting' || data.date !== indiaDate() || !(deviceToken || data.fcmToken))) {
        throw new HttpsError('failed-precondition', 'Leave alerts require a waiting appointment today with notifications enabled.');
      }
      const previous = config.data();
      const sameToken = previous?.queueToken == null ? !(data.rejoinCount > 0) : previous.queueToken === data.token;
      const sent = sameToken && previous?.sent === true;
      tx.set(ref, {enabled: lead !== null, leadMinutes: lead, deviceToken: lead === null ? null : (deviceToken || data.fcmToken), sent, queueToken: data.token, key: null, taskName: null});
      tx.update(booking, {travelReminderEnabled: lead !== null});
      return {taskName: previous?.taskName, sent};
    });
    await cancelTask(old.taskName);
    if (lead === null) return {enabled: false};
    if (old.sent) return {enabled: true, sent: true};
    const queue = await waiting(clinicId, indiaDate());
    const ahead = queue.docs.findIndex(doc => doc.id === bookingId);
    try {
      const leaveAt = ahead >= 0 ? await schedule(clinicId, bookingId, ahead) : null;
      if (leaveAt === null) return {enabled: false, leaveAt: null};
      return {enabled: true, leaveAt};
    } catch (error) {
      console.error('Travel reminder setup failed', error.code || error.message);
      throw new HttpsError('unavailable', 'Could not schedule the leave alert. Please retry. Check the queue directly until it is confirmed.');
    }
  });

  exports.onTravelDelayChanged = onDocumentWritten('clinic/{clinicId}/alerts/delay', async event => {
    const clinicId = event.params.clinicId;
    const queue = await waiting(clinicId, indiaDate());
    for (const [index, doc] of queue.docs.entries()) {
      if (doc.data().travelReminderEnabled) await schedule(clinicId, doc.id, index);
    }
  });

  async function deliver(clinicId, bookingId, key) {
    const ref = travelRef(clinicId, bookingId);
    const token = await db.runTransaction(async tx => {
      const [configSnapshot, bookingSnapshot] = await Promise.all([tx.get(ref), tx.get(bookingRef(clinicId, bookingId))]);
      const config = configSnapshot.data();
      const booking = bookingSnapshot.data();
      if (!config?.enabled || config.sent || typeof key !== 'string' || key !== config.key ||
          config.leaveAt > Date.now() || booking?.status !== 'waiting' || booking.date !== indiaDate() ||
          booking.travelReminderEnabled !== true ||
          (config.queueToken != null && config.queueToken !== booking.token) ||
          (config.queueToken == null && (booking.rejoinCount || 0) > 0) ||
          !(config.deviceToken || booking.fcmToken)) return null;
      tx.update(ref, {sent: true});
      return config.deviceToken || booking.fcmToken;
    });
    if (!token) return;
    try {
      await messaging.send({
        token,
        notification: {title: 'Time to check your trip', body: 'Your estimated leave time is here. Open DocQue to check the latest queue and directions.'},
        data: {type: 'leave_reminder', clinicId, bookingId},
        android: {priority: 'high', notification: {channelId: 'appointment_updates'}},
        apns: {payload: {aps: {sound: 'default'}}},
      });
    } catch (error) {
      await db.runTransaction(async tx => {
        const current = (await tx.get(ref)).data();
        if (current?.key === key) tx.update(ref, {sent: false});
      });
      throw error;
    }
  }

  return {schedule, clear, deliver};
};
