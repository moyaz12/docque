const Razorpay = require("razorpay");
const crypto = require("crypto");
const { onDocumentUpdated, onDocumentWritten } = require("firebase-functions/v2/firestore");
const { onCall, HttpsError, onRequest } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");
const { CloudTasksClient } = require("@google-cloud/tasks");

admin.initializeApp();

const db = admin.firestore();
const messaging = admin.messaging();

const tasksClient = new CloudTasksClient();
const PROJECT_ID = process.env.GCLOUD_PROJECT;
const REGION = "asia-south1";
const QUEUE = "appointment-reminders";
const AVG_MINUTES_PER_PATIENT = 10; // matches booking_screen.dart's wait estimate
const REMINDER_FN_URL = `https://${REGION}-${PROJECT_ID}.cloudfunctions.net/sendScheduledReminder`;

// Triggered when a booking status changes
exports.onBookingStatusChanged = onDocumentUpdated(
  "clinic/{clinicId}/bookings/{bookingId}",
  async (event) => {
    const before = event.data.before.data();
    const after = event.data.after.data();

    if (before.status === after.status) return null;

    const clinicId = event.params.clinicId;

    const clinicDoc = await db.collection("clinic").doc(clinicId).get();
    const clinicName = clinicDoc.data()?.name ?? "Your clinic";

    if (after.status === "done" || after.status === "noshow") {
      const waitingSnapshot = await db
        .collection("clinic")
        .doc(clinicId)
        .collection("bookings")
        .where("date", "==", after.date)
        .where("status", "==", "waiting")
        .orderBy("token", "asc")
        .limit(2)
        .get();

      if (!waitingSnapshot.empty) {
        const nextBooking = waitingSnapshot.docs[0].data();
        const nextToken = nextBooking.fcmToken;

        if (nextToken) {
          await messaging.send({
            token: nextToken,
            notification: {
              title: "It's your turn! 🏥",
              body: `Token #${nextBooking.token} — Please head to ${clinicName} now.`,
            },
            android: {
              priority: "high",
              notification: {
                sound: "default",
                channelId: "queue_updates",
              },
            },
          });
        }

        if (waitingSnapshot.docs.length >= 2) {
          const secondBooking = waitingSnapshot.docs[1].data();
          const secondToken = secondBooking.fcmToken;

          if (secondToken) {
            await messaging.send({
              token: secondToken,
              notification: {
                title: "You're next! 🎉",
                body: `Token #${secondBooking.token} — Head to ${clinicName} soon.`,
              },
              android: {
                priority: "high",
                notification: {
                  sound: "default",
                  channelId: "queue_updates",
                },
              },
            });
          }
        }
      }
    }

    return null;
  }
);

// Triggered when a delay alert is set
exports.onDelayAlert = onDocumentWritten(
  "clinic/{clinicId}/alerts/delay",
  async (event) => {
    const after = event.data.after.data();
    if (!after || !after.active) return null;

    const clinicId = event.params.clinicId;
    const delayMinutes = after.delayMinutes ?? 0;
    const today = after.date;

    const clinicDoc = await db.collection("clinic").doc(clinicId).get();
    const clinicName = clinicDoc.data()?.name ?? "Your clinic";

    const waitingSnapshot = await db
      .collection("clinic")
      .doc(clinicId)
      .collection("bookings")
      .where("date", "==", today)
      .where("status", "==", "waiting")
      .get();

    const tokens = waitingSnapshot.docs
      .map((doc) => doc.data().fcmToken)
      .filter(Boolean);

    if (tokens.length === 0) return null;

    await messaging.sendEachForMulticast({
      tokens: tokens,
      notification: {
        title: "⚠️ Doctor Delayed",
        body: `${clinicName}: Doctor is delayed by ${delayMinutes} minutes.`,
      },
      android: {
        priority: "high",
        notification: {
          sound: "default",
          channelId: "queue_updates",
        },
      },
    });

    return null;
  }
);

// ---- Razorpay payment functions ----
const razorpayKeyId = defineSecret("RAZORPAY_KEY_ID");   // ✅ correct
const razorpayKeySecret = defineSecret("RAZORPAY_KEY_SECRET");   // ✅ correct

// Payment attempts are private server-owned records, separate from live bookings.
const razorpayWebhookSecret = defineSecret("RAZORPAY_WEBHOOK_SECRET");
const paymentOptions = { region: REGION, secrets: [razorpayKeyId, razorpayKeySecret] };
const bookingFees = require('./booking_finance');
function gateway() {
  return new Razorpay({key_id: razorpayKeyId.value(), key_secret: razorpayKeySecret.value()});
}
function indiaDate() {
  const parts = new Intl.DateTimeFormat("en-CA", {timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit"}).formatToParts(new Date());
  const value = type => parts.find(p => p.type === type).value;
  return `${value("year")}-${value("month")}-${value("day")}`;
}
function identity(request) {
  if (!request.auth || !/^\+91\d{10}$/.test(request.auth.token.phone_number || "")) {
    throw new HttpsError("unauthenticated", "Sign in with your phone number.");
  }
  return {uid: request.auth.uid, phone: request.auth.token.phone_number.slice(3)};
}
function documentId(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(value)) {
    throw new HttpsError("invalid-argument", "Invalid reference.");
  }
  return value;
}
function sameSignature(body, signature, secret) {
  if (typeof signature !== "string" || !/^[a-f0-9]{64}$/.test(signature)) return false;
  const expected = crypto.createHmac("sha256", secret).update(body).digest();
  return crypto.timingSafeEqual(expected, Buffer.from(signature, "hex"));
}
function attemptRef(clinicId, bookingId) {
  return db.collection("clinic").doc(documentId(clinicId)).collection("paymentAttempts").doc(documentId(bookingId));
}

// Safe to repeat: one captured payment creates one token, in the same transaction.
async function finalizePayment(ref, payment) {
  return db.runTransaction(async tx => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new HttpsError("not-found", "Payment attempt not found.");
    const a = snap.data();
    if (!['captured','refunded'].includes(payment.status) || payment.order_id !== a.orderId ||
        !Number.isSafeInteger(a.amount) || a.amount <= 0 ||
        !Number.isSafeInteger(payment.amount_refunded || 0) || (payment.amount_refunded || 0)<0 || (payment.amount_refunded || 0)>a.amount ||
        (payment.status==='refunded' && payment.amount_refunded!==a.amount) ||
        payment.amount !== a.amount || payment.currency !== "INR") {
      throw new HttpsError("failed-precondition", "Payment is not captured for this order.");
    }
    const clinicRef = ref.parent.parent;
    const bookingRef = clinicRef.collection("bookings").doc(a.bookingId);
    const booking = await tx.get(bookingRef);
    const refund = await tx.get(db.doc(`clinicBookingRefunds/${bookingFees.ledgerId(clinicRef.id,a.bookingId)}`));
    const paymentClaimRef=db.doc(`clinicBookingPaymentClaims/${documentId(payment.id)}`);
    const paymentClaim=await tx.get(paymentClaimRef);
    if(paymentClaim.exists && paymentClaim.data().bookingPath!==bookingRef.path)throw new HttpsError('failed-precondition','This payment is already linked to another booking.');
    const claim=()=>tx.set(paymentClaimRef,{bookingPath:bookingRef.path,orderId:a.orderId,amount:a.amount});
    const refundAmount = Math.max(a.refundedPaise || 0, payment.amount_refunded || 0);
    const proof = {paymentId:payment.id,paymentCapturedAt:a.paymentCapturedAt || admin.firestore.FieldValue.serverTimestamp(),refundedPaise:refundAmount};
    // Refund and capture may race. Never resurrect a refunded/cancelled queue place.
    if (refund.exists || refundAmount > 0 || ['refund_pending','refunded'].includes(a.state)) {
      claim();
      const state = refundAmount === a.amount ? 'refunded' : refund.exists ? 'refund_pending' : 'review_required';
      tx.update(ref,{...proof,state});
      return {status:state};
    }
    if (booking.exists) {
      if (booking.data().razorpayPaymentId !== payment.id) throw new HttpsError("already-exists", "Booking conflict.");
      claim();
      tx.update(ref,proof);
      if (booking.data().status === 'cancelled') return {status:'cancelled',bookingId:a.bookingId};
      return {status: "confirmed", token: booking.data().token, name: a.name, bookingId: a.bookingId};
    }
    if (a.state === 'confirmed') {
      claim();
      tx.update(ref,{...proof,state:'review_required'});
      return {status:'review_required'};
    }
    // A next-day recovery must not put yesterday's patient into today's queue.
    if (a.date !== indiaDate()) {
      claim();
      tx.update(ref, {...proof,state: "review_required"});
      return {status: "review_required"};
    }
    const clinic = await tx.get(clinicRef);
    if (!clinic.exists) throw new HttpsError("not-found", "Clinic not found.");
    const c = clinic.data();
    const todayBookings=await tx.get(clinicRef.collection('bookings').where('date','==',a.date).orderBy('token','desc').limit(1));
    const lastUsed=todayBookings.docs.reduce((max,doc)=>Number.isSafeInteger(doc.data().token)?Math.max(max,doc.data().token):max,0);
    const next = c.lastTokenDate === a.date ? (c.nextToken || 1) : 1;
    const token = Math.max(next,lastUsed+1);
    if(!Number.isSafeInteger(token)||token<1)throw new HttpsError('failed-precondition','Clinic queue needs a status check. Your payment is recorded; do not pay again.');
    claim();
    tx.create(bookingRef, {
      ownerUid: a.uid, name: a.name, phone: a.phone, date: a.date, token,
      status: "waiting", paymentStatus: "paid", paymentMethod: "online",
      razorpayOrderId: a.orderId, razorpayPaymentId: payment.id,
      bookingFee: a.amount / 100, consultationFee: a.consultationFee,
      bookingFeePaise:a.amount, paymentPurpose:'clinic_booking_fee', feeVersion:a.feeVersion||0,
      clinicName:a.clinicName||c.name||'',doctorName:a.doctorName||c.doctor||'',
      fcmToken: a.fcmToken || null, createdAt: admin.firestore.FieldValue.serverTimestamp(),
      paidAt: admin.firestore.FieldValue.serverTimestamp()
    });
    tx.update(clinicRef, {nextToken: token + 1, lastTokenDate: a.date});
    tx.update(ref, {...proof,state: "confirmed", token});
    return {status: "confirmed", token, name: a.name, bookingId: a.bookingId};
  });
}
async function recoverAttempt(ref) {
  const snap = await ref.get();
  if (!snap.exists) throw new HttpsError("not-found", "Payment attempt not found.");
  const a = snap.data();
  if (['refund_pending','refunded'].includes(a.state)) return {status:a.state};
  if (a.state === "confirmed") {
    const booking = (await ref.parent.parent.collection('bookings').doc(a.bookingId).get()).data();
    if (!booking) return {status:'review_required'};
    if (booking.paymentStatus === 'refunded') return {status:'refunded'};
    if (booking.status === 'cancelled') return {status:'cancelled',bookingId:a.bookingId};
    return {status: "confirmed", token: booking.token, name: a.name, bookingId: a.bookingId};
  }
  if (!a.orderId) return {status: "pending", retryAllowed:false};
  const payments = await gateway().orders.fetchPayments(a.orderId);
  const captured = payments.items.find(p => ['captured','refunded'].includes(p.status));
  if (captured) return finalizePayment(ref, captured);
  return {status: "pending", retryAllowed: a.state === "pending" && a.date === indiaDate() &&
    payments.items.every(p => p.status === "failed")};
}
exports.createRazorpayOrder = onCall(paymentOptions, async request => {
  const user = identity(request);
  const {clinicId, bookingId, patientName, fcmToken} = request.data || {};
  const ref = attemptRef(clinicId, bookingId);
  const name = typeof patientName === "string" ? patientName.trim() : "";
  if (name.length < 2 || name.length > 100) throw new HttpsError("invalid-argument", "Enter the patient name.");
  const date = indiaDate();
  const key = crypto.createHash("sha256").update(JSON.stringify([user.uid, name.toLowerCase(), date])).digest("hex");
  const guardRef = ref.parent.parent.collection("bookingReservations").doc(key);
  const existingOrder = await db.runTransaction(async tx => {
    const [attempt, guard, clinic] = await Promise.all([tx.get(ref), tx.get(guardRef), tx.get(ref.parent.parent)]);
    if (attempt.exists) {
      const a = attempt.data();
      if (a.uid !== user.uid) throw new HttpsError("permission-denied", "Not your payment.");
      if (a.name.toLowerCase() !== name.toLowerCase()) throw new HttpsError('failed-precondition','This payment reference belongs to a different patient.');
      if (a.orderId) return a;
      throw new HttpsError("failed-precondition", "Order is being prepared. Check booking status before trying again.");
    }
    if (guard.exists) {
      const reserved = await tx.get(ref.parent.doc(guard.data().bookingId));
      const previous=reserved.data();
      const fullyRefunded=previous?.uid===user.uid && previous.state==='refunded' && previous.refundedPaise===previous.amount;
      if (!fullyRefunded) {
        if (previous?.uid === user.uid && previous.orderId) return previous;
        throw new HttpsError("failed-precondition", "Your previous payment attempt needs a status check. Contact the clinic before paying again.");
      }
    }
    if (!clinic.exists) throw new HttpsError("not-found", "Clinic not found.");
    const c = clinic.data();
    const amount=bookingFees.paise(bookingFees.fee(c));
    if (amount === null || amount < 100) throw new HttpsError("failed-precondition", "The clinic booking fee needs to be configured. Please contact support.");
    // Also reject existing bookings made by the previous app or by staff.
    const previous = await tx.get(ref.parent.parent.collection("bookings").where("date", "==", date).where("phone", "==", user.phone));
    if (previous.docs.some(d => d.data().status === "waiting" && (d.data().name || "").trim().toLowerCase() === name.toLowerCase())) {
      throw new HttpsError("already-exists", "This patient already has a booking today.");
    }
    tx.create(ref, {...user, bookingId, name, date, amount,
      clinicName:c.name||clinicId,doctorName:c.doctor||'',feeVersion:c.bookingFeeVersion||0,paymentPurpose:'clinic_booking_fee',
      consultationFee: c.consultationFee || 0, fcmToken: typeof fcmToken === "string" ? fcmToken : null,
      state: "preparing", createdAt: admin.firestore.FieldValue.serverTimestamp()});
    tx.set(guardRef, {bookingId, uid: user.uid, date});
    return null;
  });
  if (existingOrder) return {orderId: existingOrder.orderId, bookingId: existingOrder.bookingId, status: existingOrder.state, amount: existingOrder.amount, currency: "INR", keyId: razorpayKeyId.value()};
  const a = (await ref.get()).data();
  // Reserve first. An ambiguous gateway error must never silently create another order.
  const order = await gateway().orders.create({amount: a.amount, currency: "INR", receipt: bookingFees.ledgerId(clinicId,bookingId).slice(0,40),
    notes: {clinicId, bookingId, purpose:'clinic_booking_fee'}});
  if (!order || typeof order.id !== 'string' || !order.id.trim() ||
      order.amount !== a.amount || order.currency !== 'INR') {
    throw new HttpsError("failed-precondition", "Order details could not be verified. Check booking status before paying.");
  }
  await db.runTransaction(async tx => {
    const current = await tx.get(ref);
    if (current.data().orderId && current.data().orderId !== order.id)
      throw new HttpsError("failed-precondition", "Order changed. Check booking status.");
    tx.update(ref, {orderId: order.id, ...(current.data().state === "preparing" ? {state: "pending"} : {})});
  });
  return {bookingId, orderId: order.id, amount: order.amount, currency: "INR", keyId: razorpayKeyId.value()};
});
exports.verifyRazorpayPayment = onCall(paymentOptions, async request => {
  const user = identity(request);
  const {clinicId, bookingId, orderId, paymentId, signature} = request.data;
  const ref = attemptRef(clinicId, bookingId);
  const snap = await ref.get();
  if (!snap.exists || snap.data().uid !== user.uid) throw new HttpsError("permission-denied", "Not your payment.");
  if (snap.data().orderId !== orderId || !sameSignature(`${orderId}|${paymentId}`, signature, razorpayKeySecret.value())) {
    throw new HttpsError("permission-denied", "Invalid payment signature.");
  }
  const payment = await gateway().payments.fetch(paymentId);
  const result = payment.status === "captured" ? await finalizePayment(ref, payment) : {status: "pending"};
  return {...result, verified: result.status === "confirmed"};
});
exports.getBookingPaymentStatus = onCall(paymentOptions, async request => {
  const user = identity(request);
  const ref = attemptRef(request.data.clinicId, request.data.bookingId);
  const snap = await ref.get();
  if (!snap.exists || snap.data().uid !== user.uid) throw new HttpsError("permission-denied", "Not your payment.");
  return recoverAttempt(ref);
});
exports.razorpayBookingWebhook = onRequest(
  {region: REGION, secrets: [razorpayKeyId, razorpayKeySecret, razorpayWebhookSecret]}, async (req, res) => {
    if (req.method !== "POST") return res.sendStatus(405);
    if (!sameSignature(req.rawBody, req.get("x-razorpay-signature"), razorpayWebhookSecret.value())) return res.sendStatus(401);
    const refundEvent=req.body.event==='refund.processed';
    if (req.body.event !== "payment.captured" && !refundEvent) return res.sendStatus(200);
    try {
      const entity = refundEvent ? await gateway().payments.fetch(req.body.payload.refund.entity.payment_id) : req.body.payload.payment.entity;
      const order = await gateway().orders.fetch(entity.order_id);
      if (order.notes?.consultationId) {
        if(!refundEvent)await consultationService.webhook(order, await gateway().payments.fetch(entity.id));
        return res.sendStatus(200);
      }
      if (!order.notes?.clinicId || !order.notes?.bookingId) return res.sendStatus(200); // other/legacy orders
      const ref = attemptRef(order.notes.clinicId, order.notes.bookingId);
      if(refundEvent){await bookingFinance.reconcile(order.notes.clinicId,order.notes.bookingId,'system:refund_webhook');return res.sendStatus(200);}
      const snap = await ref.get();
      if (!snap.exists) return res.sendStatus(500);
      // Recover the order write if the process stopped after gateway order creation.
      if (!snap.data().orderId) await db.runTransaction(async tx => {
        const current = await tx.get(ref);
        if (!current.data().orderId) tx.update(ref, {orderId: order.id});
      });
      await finalizePayment(ref, await gateway().payments.fetch(entity.id));
      return res.sendStatus(200);
    } catch (error) {
      console.error("Booking webhook failed", error);
      return res.sendStatus(500); // Ask Razorpay to redeliver.
    }
  }
);

const bookingFinance = bookingFees({exports,db,admin,onCall,onDocumentWritten,HttpsError,paymentOptions,gateway,recoverAttempt});
const consultationService = require('./consultations')({exports, db, admin, onCall, HttpsError,
  paymentOptions, gateway, sameSignature, razorpayKeySecret, razorpayKeyId, onDocumentWritten});

// ---- Appointment notification helpers ----

async function cancelTask(taskName) {
  if (!taskName) return;
  try {
    await tasksClient.deleteTask({ name: taskName });
  } catch (e) {
    // already ran or already gone — safe to ignore
  }
}

async function scheduleTask({ clinicId, bookingId, reminderType, reminderKey, queueToken, sendAtMillis }) {
  const queuePath = tasksClient.queuePath(PROJECT_ID, REGION, QUEUE);
  const [response] = await tasksClient.createTask({
    parent: queuePath,
    task: {
      httpRequest: {
        httpMethod: "POST",
        url: REMINDER_FN_URL,
        headers: { "Content-Type": "application/json" },
        body: Buffer.from(
          JSON.stringify({ clinicId, bookingId, reminderType, reminderKey, queueToken })
        ).toString("base64"),
      },
      scheduleTime: { seconds: Math.ceil(sendAtMillis / 1000) },
    },
  });
  return response.name;
}

const travelReminders = require('./travel_reminders')({
  exports, db, onCall, HttpsError, onDocumentWritten, identity, documentId,
  indiaDate, scheduleTask, cancelTask, messaging, crypto, region: REGION,
});

// Recomputes queue position and (re)schedules this booking's two reminders.
async function rescheduleRemindersForBooking(clinicId, bookingId, data, patientsAhead) {
  if (data.status !== "waiting") return;

  await cancelTask(data.reminder1hrTaskName);
  await cancelTask(data.reminder5minTaskName);

  const estimatedWaitMs = patientsAhead * AVG_MINUTES_PER_PATIENT * 60000;
  const estimatedTime = Date.now() + estimatedWaitMs;
  const at1hr = estimatedTime - 60 * 60000;
  const at5min = estimatedTime - 5 * 60000;

  const updates = {};

  if (at1hr > Date.now() && !data.reminder1hrSent) {
    updates.reminder1hrTaskName = await scheduleTask({
      clinicId, bookingId, reminderType: "1hr", queueToken: data.token, sendAtMillis: at1hr,
    });
  } else {
    updates.reminder1hrTaskName = admin.firestore.FieldValue.delete();
  }

  if (at5min > Date.now() && !data.reminder5minSent) {
    updates.reminder5minTaskName = await scheduleTask({
      clinicId, bookingId, reminderType: "5min", queueToken: data.token, sendAtMillis: at5min,
    });
  } else {
    updates.reminder5minTaskName = admin.firestore.FieldValue.delete();
  }

  await db
    .collection("clinic").doc(clinicId)
    .collection("bookings").doc(bookingId)
    .update(updates);
}

// Called whenever the queue shifts (someone marked done/noshow/cancelled) —
// recalculates every remaining waiting patient's position.
async function rescheduleAllWaitingForDate(clinicId, date) {
  const waitingSnap = await db
    .collection("clinic").doc(clinicId).collection("bookings")
    .where("date", "==", date)
    .where("status", "==", "waiting")
    .orderBy("token", "asc")
    .get();

  for (let i = 0; i < waitingSnap.docs.length; i++) {
    const doc = waitingSnap.docs[i];
    await rescheduleRemindersForBooking(clinicId, doc.id, doc.data(), i);
    if (doc.data().travelReminderEnabled) await travelReminders.schedule(clinicId, doc.id, i);
  }
}

// Single entry point for the four doc-driven notifications.
exports.onBookingWritten = onDocumentWritten(
  "clinic/{clinicId}/bookings/{bookingId}",
  async (event) => {
    const clinicId = event.params.clinicId;
    const bookingId = event.params.bookingId;
    const before = event.data.before.exists ? event.data.before.data() : null;
    const after = event.data.after.exists ? event.data.after.data() : null;
    if (!after || (before && before.status === after.status &&
        before.paymentStatus === after.paymentStatus && before.prescriptionUrl === after.prescriptionUrl &&
        before.checkInStatus === after.checkInStatus && before.rejoinStatus === after.rejoinStatus)) return null;

    const bookingRef = event.data.after.ref;
    const clinicDoc = await db.collection("clinic").doc(clinicId).get();
    const doctorName = clinicDoc.data()?.doctor ?? "your doctor";
    const isNew = !before;

    // Staff decisions remain visible in the inbox even if push delivery fails.
    if (before && after.fcmToken) {
      let attendanceNotice;
      if (before.rejoinStatus !== 'approved' && after.rejoinStatus === 'approved' && after.status === 'waiting') {
        attendanceNotice = {title: 'Your return request was approved', body: `Your new token is #${after.token}. Open DocQue to check your place in the queue.`};
      } else if (before.rejoinStatus !== 'declined' && after.rejoinStatus === 'declined') {
        attendanceNotice = {title: 'Return request declined', body: 'Please contact clinic reception to arrange your next visit.'};
      } else if (before.checkInStatus !== 'confirmed' && after.checkInStatus === 'confirmed' && after.status === 'waiting') {
        attendanceNotice = {title: 'You’re checked in', body: 'Reception confirmed your arrival. Please wait for your turn.'};
      }
      if (attendanceNotice) {
        const latest = (await bookingRef.get()).data();
        if (latest?.status === after.status && latest?.token === after.token &&
            latest?.rejoinStatus === after.rejoinStatus && latest?.checkInStatus === after.checkInStatus) {
          try {
            await messaging.send({token: after.fcmToken, notification: attendanceNotice,
              data: {type: 'appointment_attendance', clinicId, bookingId},
              android: {priority: 'high', notification: {channelId: 'appointment_updates'}},
              apns: {payload: {aps: {sound: 'default'}}}});
          } catch (error) { console.error('Attendance push failed; inbox retains update', error.code || error.message); }
        }
      }
    }

    // New online bookings are written fully confirmed by finalizePayment.
    const justConfirmedCash = isNew && after.paymentMethod === "cash";
    const justPaid = before && before.paymentStatus !== "paid" && after.paymentStatus === "paid";
    const justConfirmedOnlinePaid = isNew && after.paymentStatus === "paid";

    if ((justConfirmedCash || justPaid || justConfirmedOnlinePaid) && !after.confirmationSent && after.fcmToken) {
      await messaging.send({
        token: after.fcmToken,
        notification: {
          title: "✅ Appointment Confirmed",
          body: `Your appointment with Dr. ${doctorName} has been confirmed for ${after.date}, Token #${after.token}.`,
        },
        data: { type: "booking_confirmed", clinicId, bookingId },
        android: { priority: "high", notification: { sound: "default", channelId: "appointment_updates" } },
        apns: { payload: { aps: { sound: "default" } } },
      });
      await bookingRef.update({ confirmationSent: true });
    }

    if ((isNew || before.status !== "waiting") && after.status === "waiting") {
      // new booking joining the back of the queue doesn't shift anyone else
      const waitingSnap = await db
        .collection("clinic").doc(clinicId).collection("bookings")
        .where("date", "==", after.date).where("status", "==", "waiting")
        .orderBy("token", "asc").get();
      const patientsAhead = waitingSnap.docs.findIndex((d) => d.id === bookingId);
      await rescheduleRemindersForBooking(clinicId, bookingId, after, Math.max(patientsAhead, 0));
    }

    // 2. Cancelled
    if (before && before.status !== "cancelled" && after.status === "cancelled") {
      if (after.travelReminderEnabled) await travelReminders.clear(clinicId, bookingId);
      await cancelTask(after.reminder1hrTaskName);
      await cancelTask(after.reminder5minTaskName);

      if (after.fcmToken) {
        let body = `Your appointment with Dr. ${doctorName} on ${after.date} has been cancelled.`;
        if (after.paymentMethod === "online" && after.paymentStatus === "paid") {
          body += " Open payment details to contact the clinic about refund eligibility and status.";
        }
        await messaging.send({
          token: after.fcmToken,
          notification: { title: "❌ Appointment Cancelled", body },
          data: { type: "booking_cancelled", clinicId, bookingId },
          android: { priority: "high", notification: { sound: "default", channelId: "appointment_updates" } },
          apns: { payload: { aps: { sound: "default" } } },
        });
      }
      await rescheduleAllWaitingForDate(clinicId, after.date);
    }

    // 3. Queue shifted (done/noshow) — recompute everyone else's reminders
    if (before && before.status === "waiting" && (after.status === "done" || after.status === "noshow")) {
      if (after.travelReminderEnabled) await travelReminders.clear(clinicId, bookingId);
      await cancelTask(after.reminder1hrTaskName);
      await cancelTask(after.reminder5minTaskName);
      await rescheduleAllWaitingForDate(clinicId, after.date);
      if (after.status === "noshow" && after.fcmToken) {
        await messaging.send({
          token: after.fcmToken,
          notification: {title: "Clinic marked your token as missed", body: "Contact the clinic if you are still coming. Open DocQue for your appointment status."},
          data: {type: "booking_noshow", clinicId, bookingId},
          android: {priority: "high", notification: {channelId: "appointment_updates"}},
          apns: {payload: {aps: {sound: "default"}}},
        });
      }
    }

    // 4. Prescription available
    if (before && !before.prescriptionUrl && after.prescriptionUrl && !after.prescriptionNotifSent && after.fcmToken) {
      await messaging.send({
        token: after.fcmToken,
        notification: {
          title: "📋 Prescription Available",
          body: `Your prescription from Dr. ${doctorName} is now available in DocQue.`,
        },
        data: { type: "prescription_available", clinicId, bookingId },
        android: { priority: "high", notification: { sound: "default", channelId: "appointment_updates" } },
        apns: { payload: { aps: { sound: "default" } } },
      });
      await bookingRef.update({ prescriptionNotifSent: true });
    }

    return null;
  }
);

// Invoked by Cloud Tasks at the scheduled time.
exports.sendScheduledReminder = onRequest({ region: REGION }, async (req, res) => {
  if (req.method !== "POST") return res.status(405).send("POST required");
  const { clinicId, bookingId, reminderType, reminderKey, queueToken } = req.body || {};
  if (![clinicId, bookingId].every(id => typeof id === "string" && /^[A-Za-z0-9_-]{1,128}$/.test(id)) ||
      !["1hr", "5min", "leave"].includes(reminderType)) return res.status(400).send("invalid reminder");
  if (reminderType === "leave") {
    await travelReminders.deliver(clinicId, bookingId, reminderKey);
    return res.status(200).send("checked");
  }
  const bookingRef = db.collection("clinic").doc(clinicId).collection("bookings").doc(bookingId);
  const doc = await bookingRef.get();
  if (!doc.exists) return res.status(200).send("gone");

  const data = doc.data();
  if (data.status !== "waiting") return res.status(200).send("no longer waiting");
  if (data.date !== indiaDate()) return res.status(200).send("appointment date changed");
  // Tasks created before a missed-token recovery must never notify the new turn.
  if ((queueToken != null && queueToken !== data.token) ||
      (queueToken == null && (data.rejoinCount || 0) > 0)) {
    return res.status(200).send("token changed");
  }

  const flagField = reminderType === "1hr" ? "reminder1hrSent" : "reminder5minSent";
  if (data[flagField]) return res.status(200).send("already sent");
  if (!data.fcmToken) return res.status(200).send("no token");

  const clinicDoc = await db.collection("clinic").doc(clinicId).get();
  const doctorName = clinicDoc.data()?.doctor ?? "your doctor";

  const title = reminderType === "1hr" ? "⏰ Appointment Reminder" : "🔔 Appointment Starting Soon";
  const body = reminderType === "1hr"
    ? `Your estimated turn with Dr. ${doctorName} is in about 1 hour. Open DocQue for the latest queue.`
    : `Your estimated turn with Dr. ${doctorName} is in about 5 minutes. Check the queue and be ready.`;

  await messaging.send({
    token: data.fcmToken,
    notification: { title, body },
    data: { type: "reminder", clinicId, bookingId },
    android: { priority: "high", notification: { sound: "default", channelId: "appointment_updates" } },
    apns: { payload: { aps: { sound: "default" } } },
  });

  await bookingRef.update({ [flagField]: true });
  res.status(200).send("sent");
});
require('./patient_services')({exports, db, admin, onCall, HttpsError, onDocumentWritten, crypto});

require('./attendance')({exports, db, admin, onCall, HttpsError, indiaDate});
require('./notification_inbox')({exports, db, admin, onCall, HttpsError, onDocumentWritten, crypto});

// Marketplace finance is callable-only; no client balance writes.
const marketplaceService=require('./marketplace')({exports,db,admin,onCall,HttpsError,onDocumentWritten,paymentOptions,gateway});
require('./doctor_availability')({exports,db,admin,onCall,HttpsError});
const {onSchedule}=require('firebase-functions/v2/scheduler');
exports.expireConsultationWindows=onSchedule({schedule:'every 30 minutes',region:REGION},async()=>{
  const now=admin.firestore.Timestamp.now();
  const docs=await db.collection('consultations').where('status','==','active').where('expiresAt','<=',now).limit(200).get();
  for(const doc of docs.docs)await db.runTransaction(async tx=>{
    const current=(await tx.get(doc.ref)).data();
    if(current?.status!=='active'||current.expiresAt?.toMillis()>Date.now())return;
    tx.update(doc.ref,{status:current.firstDoctorReplyAt||current.isFreeTest?'completed':'refund_requested',
      completedAt:current.expiresAt,updatedAt:admin.firestore.FieldValue.serverTimestamp()});
  });
});

exports.reconcileDoctorSettlements=onSchedule({schedule:'every 60 minutes',region:REGION,
  secrets:[razorpayKeyId,razorpayKeySecret]},()=>marketplaceService.reconcilePendingPayouts());

// The shared queue contains no patient identifiers or booking documents.
// Recompute inside a transaction so out-of-order events cannot rewind it.
async function refreshQueue(clinicId, onlyMissing=false) {
  const day=indiaDate(), clinic=db.collection('clinic').doc(clinicId);
  const view=clinic.collection('queue').doc(day);
  return db.runTransaction(async tx=>{
    const existing=await tx.get(view);
    if(onlyMissing && existing.exists)return {ok:true};
    if(!(await tx.get(clinic)).exists)return {ok:false};
    const rows=(await tx.get(clinic.collection('bookings').where('date','==',day))).docs.map(d=>d.data());
    const waiting=rows.filter(r=>r.status==='waiting'&&Number.isSafeInteger(r.token)).map(r=>r.token).sort((a,b)=>a-b);
    const done=rows.filter(r=>r.status==='done');
    const times=done.map(r=>r.doneAt?.toMillis?.()).filter(Number.isFinite).sort((a,b)=>a-b);
    const average=times.length<2?10:Math.min(30,Math.max(5,Math.round((times.at(-1)-times[0])/60000/(times.length-1))));
    tx.set(view,{waiting,done:done.length,missed:rows.filter(r=>r.status==='noshow').length,average});
    return {ok:true};
  });
}
exports.ensureClinicQueue=onCall({region:REGION},async r=>{
  identity(r);
  return refreshQueue(documentId(r.data.clinicId),true);
});
exports.syncClinicQueue=onDocumentWritten({region:REGION,document:'clinic/{clinicId}/bookings/{bookingId}',retry:true},async e=>{
  const a=e.data?.before.data(), b=e.data?.after.data();
  if(a?.date!==indiaDate()&&b?.date!==indiaDate())return;
  if(a&&b&&a.status===b.status&&a.token===b.token&&a.date===b.date&&a.doneAt?.toMillis?.()===b.doneAt?.toMillis?.())return;
  return refreshQueue(e.params.clinicId);
});
