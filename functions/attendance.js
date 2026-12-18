// Patient arrival requests and clinic-approved missed-token recovery.
module.exports = function installAttendance({exports, db, admin, onCall, HttpsError, indiaDate}) {
  const stamp = () => admin.firestore.FieldValue.serverTimestamp();
  function id(value) {
    if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
      throw new HttpsError('invalid-argument', 'Invalid appointment reference.');
    }
    return value;
  }
  function auth(request) {
    if (!request.auth) throw new HttpsError('unauthenticated', 'Please sign in.');
    return request.auth;
  }
  function owns(booking, user) {
    if (booking.ownerUid) return booking.ownerUid === user.uid;
    return /^\+91\d{10}$/.test(user.token.phone_number || '') &&
      '+91' + booking.phone === user.token.phone_number;
  }
  function today(booking) {
    if (booking.date !== indiaDate()) {
      throw new HttpsError('failed-precondition', 'This action is available for today’s appointments.');
    }
  }
  function references(data) {
    const clinic = db.collection('clinic').doc(id(data?.clinicId));
    return {clinic, booking: clinic.collection('bookings').doc(id(data?.bookingId))};
  }

  exports.requestAppointmentAttendance = onCall({region: 'asia-south1'}, async request => {
    const user = auth(request);
    const {booking} = references(request.data);
    const action = request.data.action;
    if (!['check_in', 'request_rejoin', 'cancel_rejoin'].includes(action)) {
      throw new HttpsError('invalid-argument', 'Choose a valid appointment action.');
    }
    return db.runTransaction(async tx => {
      const data = (await tx.get(booking)).data();
      if (!data || !owns(data, user)) throw new HttpsError('permission-denied', 'This appointment belongs to another account.');
      if (['refunded','partially_refunded'].includes(data.paymentStatus) || data.refundStatus) throw new HttpsError('failed-precondition', 'This booking has a refund record. Contact the clinic before rejoining the queue.');
      today(data);
      if (action === 'check_in') {
        if (data.status !== 'waiting') throw new HttpsError('failed-precondition', 'Only a waiting appointment can check in.');
        if (['requested', 'confirmed'].includes(data.checkInStatus)) return {status: data.checkInStatus};
        tx.update(booking, {checkInStatus: 'requested', checkInRequestedAt: stamp()});
        return {status: 'requested'};
      }
      if (data.status !== 'noshow') throw new HttpsError('failed-precondition', 'Only a missed token can request to rejoin.');
      if (action === 'cancel_rejoin') {
        if (data.rejoinStatus === 'requested') tx.update(booking, {rejoinStatus: 'withdrawn', rejoinUpdatedAt: stamp()});
        return {status: data.rejoinStatus === 'requested' ? 'withdrawn' : data.rejoinStatus || 'none'};
      }
      if (data.rejoinStatus === 'requested') return {status: 'requested'};
      if (data.rejoinStatus === 'declined') throw new HttpsError('failed-precondition', 'The clinic declined this request. Please contact reception.');
      const version = Number.isInteger(data.rejoinRequestVersion) ? data.rejoinRequestVersion + 1 : 1;
      tx.update(booking, {rejoinStatus: 'requested', rejoinRequestedAt: stamp(), rejoinUpdatedAt: stamp(), rejoinRequestVersion: version});
      return {status: 'requested'};
    });
  });

  exports.reviewAppointmentAttendance = onCall({region: 'asia-south1'}, async request => {
    const user = auth(request);
    const {clinic, booking} = references(request.data);
    const action = request.data.action;
    if (!['confirm_arrival', 'approve_rejoin', 'decline_rejoin'].includes(action)) {
      throw new HttpsError('invalid-argument', 'Choose a valid clinic action.');
    }
    return db.runTransaction(async tx => {
      const [staff, appointment] = await Promise.all([
        tx.get(db.collection('users').doc(user.uid)), tx.get(booking),
      ]);
      if (staff.data()?.role !== 'staff' || staff.data()?.clinicId !== clinic.id) {
        throw new HttpsError('permission-denied', 'Only this clinic’s staff can confirm attendance.');
      }
      const data = appointment.data();
      if (!data) throw new HttpsError('not-found', 'Appointment not found.');
      if (['refunded','partially_refunded'].includes(data.paymentStatus) || data.refundStatus) throw new HttpsError('failed-precondition', 'This booking has a refund record. Check payment details before confirming attendance.');
      today(data);
      if (action === 'confirm_arrival') {
        if (data.status !== 'waiting') throw new HttpsError('failed-precondition', 'The appointment is no longer waiting.');
        if (data.checkInStatus === 'confirmed') return {status: 'confirmed', token: data.token};
        tx.update(booking, {checkInStatus: 'confirmed', checkedInAt: stamp(), checkedInBy: user.uid});
        return {status: 'confirmed', token: data.token};
      }
      // The version ties an approval to the request the staff member actually saw.
      if (!Number.isInteger(request.data.requestVersion) || request.data.requestVersion !== data.rejoinRequestVersion) {
        throw new HttpsError('failed-precondition', 'This request has changed. Refresh the appointment.');
      }
      if (action === 'approve_rejoin' && data.status === 'waiting' && data.rejoinStatus === 'approved') {
        return {status: 'approved', token: data.token};
      }
      if (action === 'decline_rejoin' && data.rejoinStatus === 'declined') return {status: 'declined'};
      if (data.status !== 'noshow' || data.rejoinStatus !== 'requested') {
        throw new HttpsError('failed-precondition', 'There is no pending request to rejoin.');
      }
      if (action === 'decline_rejoin') {
        tx.update(booking, {rejoinStatus: 'declined', rejoinUpdatedAt: stamp(), rejoinReviewedBy: user.uid});
        return {status: 'declined'};
      }
      const [profile, dayBookings] = await Promise.all([
        tx.get(clinic), tx.get(clinic.collection('bookings').where('date', '==', data.date)),
      ]);
      if (!profile.exists) throw new HttpsError('not-found', 'Clinic not found.');
      const largestToken = dayBookings.docs.reduce((largest, doc) => {
        const token = doc.data().token;
        return Number.isSafeInteger(token) ? Math.max(largest, token) : largest;
      }, 0);
      const settings = profile.data();
      const next = settings.lastTokenDate === data.date && Number.isSafeInteger(settings.nextToken)
        ? settings.nextToken : 1;
      const token = Math.max(largestToken + 1, next);
      if (!Number.isSafeInteger(token) || token < 1) throw new HttpsError('failed-precondition', 'The clinic token counter needs attention.');
      tx.update(clinic, {nextToken: token + 1, lastTokenDate: data.date});
      tx.update(booking, {
        status: 'waiting', token, previousToken: data.token,
        rejoinStatus: 'approved', rejoinUpdatedAt: stamp(), rejoinReviewedBy: user.uid,
        rejoinCount: (Number.isInteger(data.rejoinCount) ? data.rejoinCount : 0) + 1,
        checkInStatus: 'none', checkedInAt: null, checkedInBy: null,
        checkInRequestedAt: null, noShowAt: null, travelReminderEnabled: false,
        reminder1hrSent: false, reminder5minSent: false,
      });
      return {status: 'approved', token};
    });
  });
};
