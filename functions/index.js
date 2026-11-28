/**
 * TurfScore Firebase Cloud Functions
 * Automatically assigns `{ role: 'authenticated' }` custom claim to all new Firebase Auth users
 * so Supabase Third-Party Auth / PostgREST executes under `authenticated` role.
 */

const functions = require("firebase-functions");
const admin = require("firebase-admin");

admin.initializeApp();

// 1. Firebase Identity Platform Blocking Function (2nd Gen - Preferred)
// This synchronously injects { role: 'authenticated' } into the initial ID token on first sign-in.
try {
  const { beforeUserSignedIn } = require("firebase-functions/v2/identity");
  exports.beforeUserSignedIn = beforeUserSignedIn((event) => {
    return {
      customClaims: {
        role: "authenticated",
      },
    };
  });
} catch (_) {
  // If 2nd Gen identity package is not available, 1st Gen onCreate below handles it.
}

// 2. Firebase Auth onCreate Trigger (1st Gen fallback)
// Fires immediately when a user record is created in Firebase Auth.
exports.assignSupabaseRoleOnCreate = functions.auth.user().onCreate(async (user) => {
  try {
    const existingClaims = user.customClaims || {};
    await admin.auth().setCustomUserClaims(user.uid, {
      ...existingClaims,
      role: "authenticated",
    });
    console.log(`Successfully assigned { role: 'authenticated' } to new user ${user.uid}`);
  } catch (error) {
    console.error(`Error setting custom claims for user ${user.uid}:`, error);
  }
});
