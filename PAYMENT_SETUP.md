# DocQue payment recovery update

This update is prepared for your project; nothing has been deployed to Firebase or Razorpay.

## Files to copy

Copy `lib/main.dart`, `lib/booking_screen.dart`, and `lib/payment_screen.dart` over the matching files in your app. Add `lib/payment_recovery.dart`. Replace `functions/index.js` and your root `firestore.rules`. Keep the rest of your project, including your existing functions/package.json. The uploaded package(1).json belongs to a dependency and should not replace it.

`functions/payment-flow.test.js` is an optional test file; it uses Node's built-in test runner and does not deploy a function.

## What changed

- Private payment attempts hold patient information before checkout; unconfirmed attempts no longer create partial live bookings.
- Fees and patient phone numbers come from the backend's clinic record and verified Firebase phone authentication.
- Patient/date reservations prevent simultaneous checkout requests from creating separate payment orders. Reopening checkout for the same patient and day reuses the original order.
- Payment capture, order ID, amount, currency and ownership are checked before confirmation.
- One Firestore transaction creates the confirmed booking and advances the clinic token counter. Repeated callbacks and webhook deliveries do not issue another token.
- Razorpay's signed payment.captured webhook completes bookings even after the app closes. App launch also checks locally remembered payment references; a Check Booking Status button allows manual recovery.
- A payment recovered on a later date is marked review_required for clinic assistance rather than entering today's queue.
- Patient clients can no longer create bookings or advance token counters. Staff workflows retain their existing permissions.

## Setup and rollout

1. Back up your project. Test these changes in a Firebase test project and Razorpay test mode first. The functions depend on your existing RAZORPAY_KEY_ID and RAZORPAY_KEY_SECRET secret configuration (retain the exact secret names declared at the top of index.js).
2. Create a separate webhook signing secret locally, then run `firebase functions:secrets:set RAZORPAY_WEBHOOK_SECRET`. Enter the secret at the prompt. Do not put secrets in code or chat.
3. In the app project root, run `flutter pub get` and `flutter analyze`. Resolve any analyzer issues against your installed Flutter and package versions before release. No new Flutter packages are required.
4. From `functions`, run `node --test payment-flow.test.js`.
5. While public booking is paused, deploy the functions and rules together from the Firebase project root: `firebase deploy --only functions,firestore:rules`. This assumes your firebase.json points to these locations; it was not supplied here. Retain any project-specific settings.
6. Copy the deployed URL of `razorpayBookingWebhook` from Firebase. Add that exact URL in Razorpay Dashboard webhooks, subscribe to `payment.captured`, and use the same webhook signing secret. Ensure the endpoint is reachable by Razorpay; the function authenticates requests using the raw-body HMAC signature.
7. Verify your Razorpay account captures payments automatically. Authorized but uncaptured payments stay pending; this code does not perform manual capture.
8. Install the updated app and perform the checks below. Coordinate release and minimum-version enforcement before reopening booking. Old app builds do not supply the new patient metadata and must not continue booking against the new flow. Existing app_config rules were not changed by this update; verify your existing force-update mechanism works before relying on it.

## Device and integration checks still required

- Normal captured test payment creates one waiting booking, with correct token, fees, patient, date and notification.
- Close the app immediately after payment; webhook should create the booking, and History should show it on reopening.
- Block the callback or disable the device network after capture; use Check Booking Status when connection returns.
- Deliver the same valid webhook twice; token and counter must remain unchanged on replay. Invalid signatures must return 401.
- Simultaneous checkout requests for the same patient should reuse the same reservation/order. Different patients should receive distinct increasing tokens under Firestore contention.
- Cancel checkout and reopen it for the same name and date; the order should be reused.
- Test failures in Firebase/Razorpay, expired sessions, and staff walk-in bookings with the updated rules.
- Use Firebase Emulator Suite or a test project to validate rule behavior and transaction contention. The included tests use in-memory mocks, not a real Firebase emulator or Razorpay service.

## Known limits and operations

- No deployment, Flutter build, real payment, emulator run or device test has been performed here. Node syntax and seven mocked backend tests passed.
- Old partial booking documents and payments created before this update are not automatically migrated. Review and reconcile them separately before rollout. Legacy orders without new order notes are ignored by the new webhook.
- A captured payment from an earlier day needs clinic review/refund handling. Look for `state: review_required` in `clinic/{clinicId}/paymentAttempts`. This update does not issue refunds or add an admin review screen.
- If order creation stops before its ID is saved, the reservation deliberately blocks a new charge. If capture occurred, the webhook can recover the missing order ID. Otherwise, an operator must reconcile the attempt with Razorpay before clearing an abandoned reservation. Do not delete reservations blindly.
- The same patient/name cannot rebook after cancellation on the same date in this initial version; an operator must resolve that reservation. Reservation documents are private and retained; no automatic cleanup is included.
- Local launch recovery depends on remembered references; webhook recovery works independently of local storage. Offline launch leaves references for a later check.
- This is a focused payment update. Existing broad staff permissions, signed-in booking reads, notification/refund wording, and other unrelated rules and flows were preserved and still need a separate review.

References consulted: https://firebase.google.com/docs/firestore/manage-data/transactions and Razorpay's official documentation at https://github.com/razorpay/markdown-docs/blob/master/payments/third-party-validation/best-practices.md and https://github.com/razorpay/markdown-docs/blob/master/webhooks/payments.md.
