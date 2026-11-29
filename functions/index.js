const functions = require("firebase-functions/v1");
const admin = require("firebase-admin");

admin.initializeApp();

exports.assignSupabaseRoleOnCreate = functions
  .runWith({
    serviceAccount: "turfscore-signup@turfscore-d4c04.iam.gserviceaccount.com",
  })
  .auth.user().onCreate(async (user) => {
    const auth = admin.auth();
    const currentUser = await auth.getUser(user.uid);
    if (currentUser.disabled || !currentUser.phoneNumber) return;

    const claims = currentUser.customClaims || {};
    if (Object.prototype.hasOwnProperty.call(claims, "role")) return;

    await auth.setCustomUserClaims(user.uid, {
      ...claims,
      role: "authenticated",
    });
  });
