// Run locally with Firebase Admin credentials. No credential is bundled in the app.
async function linkPatientLogin({auth, db, uid, email, password}) {
  if (!uid || !email || !password || password.length < 12) {
    throw new Error('Supply a patient UID, email and password of at least 12 characters.');
  }
  const user = await auth.getUser(uid);
  if (!/^\+91\d{10}$/.test(user.phoneNumber || '') || !user.providerData.some(provider => provider.providerId === 'phone')) {
    throw new Error('Select a dedicated patient account that has already signed in through Firebase Phone Auth.');
  }
  if (user.disabled) throw new Error('The selected account is disabled.');
  if (user.email && user.email.toLowerCase() !== email.trim().toLowerCase()) {
    throw new Error('This account already has a different email. Select the intended review account.');
  }
  const staff = await db.collection('users').doc(uid).get();
  const doctor = await db.collection('chatDoctors').doc(uid).get();
  if (staff.data()?.role === 'staff' || doctor.exists) throw new Error('Use a separate patient account, not a doctor or staff identity.');
  await auth.updateUser(uid, {email: email.trim(), password});
  const saved = await auth.getUser(uid);
  if (!saved.providerData.some(provider => provider.providerId === 'password')) throw new Error('Password sign-in was not linked. Check Firebase Authentication.');
}

async function main() {
  const admin = require('firebase-admin');
  const {GOOGLE_CLOUD_PROJECT: projectId, REVIEW_PATIENT_UID: uid,
    REVIEW_EMAIL: email, REVIEW_PASSWORD: password} = process.env;
  if (!projectId) throw new Error('Set GOOGLE_CLOUD_PROJECT to your Firebase project ID.');
  admin.initializeApp({projectId, credential: admin.credential.applicationDefault()});
  await linkPatientLogin({auth: admin.auth(), db: admin.firestore(), uid, email, password});
  console.log('Patient email sign-in linked. Test the credentials in the release build before submitting them to Apple.');
}
module.exports = {linkPatientLogin};
if (require.main === module) main().catch(error => { console.error(error.message); process.exitCode = 1; });
