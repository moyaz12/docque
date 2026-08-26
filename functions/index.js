const Razorpay = require("razorpay");
const crypto = require("crypto");
const { onDocumentUpdated, onDocumentWritten } = require("firebase-functions/v2/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");

admin.initializeApp();

const db = admin.firestore();
const messaging = admin.messaging();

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

    if (after.status === "cancelled" && after.fcmToken) {
      await messaging.send({
        token: after.fcmToken,
        notification: {
          title: "Booking Cancelled",
          body: `Your appointment at ${clinicName} has been cancelled.`,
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
// data: { amount: <rupees>, clinicId, bookingId }
exports.createRazorpayOrder = onCall(
  { region: "asia-south1", secrets: [razorpayKeyId, razorpayKeySecret] },
  async (request) => {
    const { amount, clinicId, bookingId } = request.data;

    if (!amount || !clinicId || !bookingId) {
      throw new HttpsError(
        "invalid-argument",
        "amount, clinicId and bookingId are required"
      );
    }

    const razorpay = new Razorpay({
      key_id: razorpayKeyId.value(),
      key_secret: razorpayKeySecret.value(),
    });

    const order = await razorpay.orders.create({
      amount: Math.round(amount * 100), // paise
      currency: "INR",
      receipt: bookingId,
    });

    await db
      .collection("clinic")
      .doc(clinicId)
      .collection("bookings")
      .doc(bookingId)
      .update({ razorpayOrderId: order.id, paymentStatus: "pending" });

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
exports.verifyRazorpayPayment = onCall(
  { region: "asia-south1", secrets: [razorpayKeySecret] },
  async (request) => {
    const { orderId, paymentId, signature, clinicId, bookingId } = request.data;

    if (!orderId || !paymentId || !signature || !clinicId || !bookingId) {
      throw new HttpsError(
        "invalid-argument",
        "orderId, paymentId, signature, clinicId and bookingId are required"
      );
    }

    const body = orderId + "|" + paymentId;
    const expectedSignature = crypto
      .createHmac("sha256", razorpayKeySecret.value())
      .update(body)
      .digest("hex");

    const isValid = expectedSignature === signature;

    const bookingRef = db
      .collection("clinic")
      .doc(clinicId)
      .collection("bookings")
      .doc(bookingId);

    if (isValid) {
      await bookingRef.update({
        paymentStatus: "paid",
        razorpayPaymentId: paymentId,
        paidAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    } else {
      await bookingRef.update({ paymentStatus: "failed" });
    }

    return { verified: isValid };
  }
);