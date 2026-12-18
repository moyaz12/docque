'use strict';
// Local administration only; never bundle service-account credentials with the app.
async function grantFounder({auth,uid,revoke=false}) {
  if(!uid)throw new Error('Set DOCQUE_FOUNDER_UID to an existing Firebase Auth user UID.');
  const user=await auth.getUser(uid);
  if(!revoke&&(!user.email||user.disabled))throw new Error('Choose an enabled account with an email login.');
  const claims={...(user.customClaims||{})};
  if(revoke)delete claims.docqueAdmin;else claims.docqueAdmin=true;
  await auth.setCustomUserClaims(uid,claims);
  if(revoke)await auth.revokeRefreshTokens(uid);
}
module.exports={grantFounder};
if(require.main===module)(async()=>{
  const admin=require('firebase-admin');
  const projectId=process.env.GOOGLE_CLOUD_PROJECT;if(!projectId)throw new Error('Set GOOGLE_CLOUD_PROJECT.');
  admin.initializeApp({projectId,credential:admin.credential.applicationDefault()});
  await grantFounder({auth:admin.auth(),uid:process.env.DOCQUE_FOUNDER_UID,revoke:process.argv.includes('--revoke')});
  console.log('Founder access updated. Sign out and sign in again to refresh claims.');
})().catch(e=>{console.error(e.message);process.exitCode=1;});
