/**
 * TurfScore Firebase Admin Tool
 * Assigns and verifies custom claim `{ role: 'authenticated' }` for Supabase Third-Party Auth.
 *
 * Usage:
 *   1. Download Service Account Key JSON from Firebase Console:
 *      Project Settings -> Service accounts -> Firebase Admin SDK -> Generate new private key
 *   2. Set environment variable pointing to the downloaded JSON file:
 *      export GOOGLE_APPLICATION_CREDENTIALS="/absolute/path/to/downloaded-service-account.json"
 *   3. Run:
 *      cd firebase_admin_tools
 *      npm install
 *      node set_existing_user_claims.js noenqo3ZGcSX8nbIj9C0jZzKJMk2
 */

const admin = require('firebase-admin');
const fs = require('fs');
const path = require('path');

// 1. Verify GOOGLE_APPLICATION_CREDENTIALS or local fallback
let credPath = process.env.GOOGLE_APPLICATION_CREDENTIALS;
if (!credPath && fs.existsSync(path.join(__dirname, 'serviceAccountKey.json'))) {
  credPath = path.join(__dirname, 'serviceAccountKey.json');
}

if (!credPath) {
  console.error(`[TurfScore][CLAIM_AUDIT][CREDENTIAL_ERROR]`);
  console.error(`Missing GOOGLE_APPLICATION_CREDENTIALS environment variable.`);
  console.error(`\nPlease set the environment variable pointing to your downloaded Firebase Service Account JSON:`);
  console.error(`  export GOOGLE_APPLICATION_CREDENTIALS="/path/to/downloaded-key.json"`);
  console.error(`  node set_existing_user_claims.js [uid]\n`);
  process.exit(1);
}

if (!fs.existsSync(credPath)) {
  console.error(`[TurfScore][CLAIM_AUDIT][CREDENTIAL_ERROR]`);
  console.error(`Credential file does not exist at the specified path.`);
  process.exit(1);
}

try {
  // Initialize with applicationDefault credentials
  admin.initializeApp({
    credential: admin.credential.applicationDefault(),
    projectId: 'turfscore-d4c04'
  });
  console.log(`[TurfScore][CLAIM_AUDIT][CREDENTIAL]`);
  console.log(`credentialsConfigured=true`);
} catch (initErr) {
  console.error(`[TurfScore][CLAIM_AUDIT][CREDENTIAL_ERROR]`);
  console.error(`Initialization failed: ${initErr.message}`);
  process.exit(1);
}

async function setClaimsForUser(uid) {
  try {
    // 1. Read existing user & custom claims BEFORE
    const beforeUser = await admin.auth().getUser(uid);
    const beforeClaims = beforeUser.customClaims || {};

    console.log(`\n[TurfScore][CLAIM_AUDIT][BEFORE]`);
    console.log(`uid=${uid}`);
    console.log(`claims=${JSON.stringify(beforeClaims)}`);

    // 2. Set role: authenticated
    console.log(`\n[TurfScore][CLAIM_AUDIT][SET]`);
    console.log(`role=authenticated`);

    const updatedClaims = {
      ...beforeClaims,
      role: 'authenticated'
    };
    await admin.auth().setCustomUserClaims(uid, updatedClaims);

    // 3. Read user again AFTER modification
    const afterUser = await admin.auth().getUser(uid);
    const afterClaims = afterUser.customClaims || {};

    const isVerified = afterClaims.role === 'authenticated';

    console.log(`\n[TurfScore][CLAIM_AUDIT][AFTER]`);
    console.log(`uid=${uid}`);
    console.log(`role=${afterClaims.role || 'NONE'}`);
    console.log(`claimsVerified=${isVerified}`);

    if (!isVerified) {
      console.error(`\n❌ Claim verification failed: expected role 'authenticated', got '${afterClaims.role}'`);
      process.exit(1);
    }

    console.log(`\nIMPORTANT: Existing Firebase ID tokens will not automatically change. The mobile client must obtain a newly issued token (via force refresh getIdToken(true)).`);
  } catch (error) {
    console.error(`\n[TurfScore][CLAIM_AUDIT][ERROR]`);
    console.error(`uid=${uid}`);
    console.error(`error=${error.message}`);
    process.exit(1);
  }
}

async function main() {
  const targetUid = process.argv[2] || 'noenqo3ZGcSX8nbIj9C0jZzKJMk2';
  await setClaimsForUser(targetUid);
}

main().then(() => {
  process.exit(0);
}).catch((err) => {
  console.error('Fatal error:', err);
  process.exit(1);
});
