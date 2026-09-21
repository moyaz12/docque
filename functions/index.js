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

// Call this from Flutter before opening checkout.
// data: { clinicId, bookingId }
//
// NOTE: `amount` is intentionally NOT accepted from the client anymore.
// The order amount is derived server-side from the clinic doc's
// authoritative `bookingFee`, so a manipulated/direct call to this
// function can't request a discounted order.
//
// IMPORTANT: bookingId is generated CLIENT-SIDE and the booking document
// does NOT exist in Firestore yet at this point — the app only creates
// the real booking doc AFTER payment is verified (this avoids a booking
// being created for a payment the user cancels). So this function must
// not assume the doc exists.
exports.createRazorpayOrder = onCall(
  { region: "asia-south1", secrets: [razorpayKeyId, razorpayKeySecret] },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Sign in required");
    }

    const { clinicId, bookingId } = request.data;
    if (!clinicId || !bookingId) {
      throw new HttpsError(
        "invalid-argument",
        "clinicId and bookingId are required"
      );
    }

    const clinicSnap = await db.collection("clinic").doc(clinicId).get();
    if (!clinicSnap.exists) {
      throw new HttpsError("not-found", "Clinic not found");
    }

    // Authoritative fee — never trust a client-supplied amount for a
    // payment order.
    const bookingFee = clinicSnap.data()?.bookingFee;
    if (!(bookingFee > 0)) {
      throw new HttpsError(
        "failed-precondition",
        "Clinic has no valid bookingFee configured"
      );
    }

    const razorpay = new Razorpay({
      key_id: razorpayKeyId.value(),
      key_secret: razorpayKeySecret.value(),
    });

    const order = await razorpay.orders.create({
      amount: Math.round(bookingFee * 100), // paise
      currency: "INR",
      receipt: bookingId,
    });

    // .set(..., { merge: true }) instead of .update() — the booking doc
    // may not exist yet (it's created by the client only after payment
    // is verified). merge:true creates it if missing, or merges these
    // fields in if it already exists, without erroring either way.
    await db
      .collection("clinic")
      .doc(clinicId)
      .collection("bookings")
      .doc(bookingId)
      .set(
        {
          razorpayOrderId: order.id,
          paymentStatus: "pending",
          // Stamped from the verified auth token, never from client
          // input. This is what the security rule's
          // isPaidUnclaimedStub() checks, so only the phone that
          // actually reserved (and will pay for) this stub can later
          // claim it in _createVerifiedBooking's finalize update.
          reservedPhone: request.auth.token.phone_number,
        },
        { merge: true }
      );

    return {
      orderId: order.id,
      amount: order.amount,
      currency: order.currency,
      keyId: razorpayKeyId.value(),
    };
  }
);

// Call this after Razorpay checkout returns a success response.
// data: { orderId, paymentId, signature, clinicId, bookingId }
//
// Same caveat as above: this can run before the real booking doc exists,
// so use set+merge rather than update.
exports.verifyRazorpayPayment = onCall(
  { region: "asia-south1", secrets: [razorpayKeySecret] },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Sign in required");
    }

    const { orderId, paymentId, signature, clinicId, bookingId } = request.data;

    if (!orderId || !paymentId || !signature || !clinicId || !bookingId) {
      throw new HttpsError(
        "invalid-argument",
        "orderId, paymentId, signature, clinicId and bookingId are required"
      );
    }

    const bookingRef = db
      .collection("clinic")
      .doc(clinicId)
      .collection("bookings")
      .doc(bookingId);

    const snap = await bookingRef.get();
    if (!snap.exists) {
      throw new HttpsError("not-found", "Booking not found");
    }

    const data = snap.data();

    if (data.reservedPhone !== request.auth.token.phone_number) {
      throw new HttpsError("permission-denied", "Not your booking");
    }

    // Binds this specific signature to the order actually created for
    // THIS booking. Without this check, a valid signature for a cheap
    // or unrelated order could be replayed against any bookingId to
    // mark it "paid" without ever paying its real price.
    if (data.razorpayOrderId !== orderId) {
      throw new HttpsError("failed-precondition", "Order mismatch");
    }

    const body = orderId + "|" + paymentId;
    const expectedSignature = crypto
      .createHmac("sha256", razorpayKeySecret.value())
      .update(body)
      .digest("hex");

    const isValid = expectedSignature === signature;

    if (isValid) {
      await bookingRef.set(
        {
          paymentStatus: "paid",
          razorpayPaymentId: paymentId,
          paidAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    } else {
      await bookingRef.set({ paymentStatus: "failed" }, { merge: true });
    }

    return { verified: isValid };
  }
);

// ---- Appointment notification helpers ----

async function cancelTask(taskName) {
  if (!taskName) return;
  try {
    await tasksClient.deleteTask({ name: taskName });
  } catch (e) {
    // already ran or already gone — safe to ignore
  }
}

async function scheduleTask({ clinicId, bookingId, reminderType, sendAtMillis }) {
  const queuePath = tasksClient.queuePath(PROJECT_ID, REGION, QUEUE);
  const [response] = await tasksClient.createTask({
    parent: queuePath,
    task: {
      httpRequest: {
        httpMethod: "POST",
        url: REMINDER_FN_URL,
        headers: { "Content-Type": "application/json" },
        body: Buffer.from(
          JSON.stringify({ clinicId, bookingId, reminderType })
        ).toString("base64"),
      },
      scheduleTime: { seconds: Math.floor(sendAtMillis / 1000) },
    },
  });
  return response.name;
}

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
      clinicId, bookingId, reminderType: "1hr", sendAtMillis: at1hr,
    });
  } else {
    updates.reminder1hrTaskName = admin.firestore.FieldValue.delete();
  }

  if (at5min > Date.now() && !data.reminder5minSent) {
    updates.reminder5minTaskName = await scheduleTask({
      clinicId, bookingId, reminderType: "5min", sendAtMillis: at5min,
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
    if (!after) return null;

    const bookingRef = event.data.after.ref;
    const clinicDoc = await db.collection("clinic").doc(clinicId).get();
    const doctorName = clinicDoc.data()?.doctor ?? "your doctor";
    const isNew = !before;

    // 1. Booking confirmed.
    //
    // The app no longer has a "cash" payment method or a pending->paid
    // transition on an existing doc — every booking is now created for
    // the FIRST time already fully paid (paymentStatus: 'paid' from the
    // moment the doc is written, via booking_screen.dart's
    // _createVerifiedBooking, which only runs after payment succeeds).
    // So the old checks below can never fire under the current flow:
    //   - justConfirmedCash: paymentMethod is always "online" now
    //   - justPaid: requires `before` to exist, but a first-ever write
    //     always has before === null
    // justConfirmedOnlinePaid covers that new-document-already-paid case.
    // The old checks are kept (rather than removed outright) in case an
    // older, in-flight partial document from createRazorpayOrder's
    // set-merge (paymentStatus: 'pending') later transitions to 'paid'
    // via a genuine update — covered by justPaid.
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

    if (isNew && after.status === "waiting") {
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
      await cancelTask(after.reminder1hrTaskName);
      await cancelTask(after.reminder5minTaskName);

      if (after.fcmToken) {
        let body = `Your appointment with Dr. ${doctorName} on ${after.date} has been cancelled.`;
        if (after.paymentMethod === "online" && after.paymentStatus === "paid") {
          body += " Your booking fee will be refunded within 5-7 business days.";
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
      await rescheduleAllWaitingForDate(clinicId, after.date);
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
  const { clinicId, bookingId, reminderType } = req.body;
  const bookingRef = db.collection("clinic").doc(clinicId).collection("bookings").doc(bookingId);
  const doc = await bookingRef.get();
  if (!doc.exists) return res.status(200).send("gone");

  const data = doc.data();
  if (data.status !== "waiting") return res.status(200).send("no longer waiting");

  const flagField = reminderType === "1hr" ? "reminder1hrSent" : "reminder5minSent";
  if (data[flagField]) return res.status(200).send("already sent");
  if (!data.fcmToken) return res.status(200).send("no token");

  const clinicDoc = await db.collection("clinic").doc(clinicId).get();
  const doctorName = clinicDoc.data()?.doctor ?? "your doctor";

  const title = reminderType === "1hr" ? "⏰ Appointment Reminder" : "🔔 Appointment Starting Soon";
  const body = reminderType === "1hr"
    ? `Your appointment with Dr. ${doctorName} is in 1 hour.`
    : `Your appointment with Dr. ${doctorName} starts in 5 minutes. Please get ready.`;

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