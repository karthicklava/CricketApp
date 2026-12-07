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

const { createSupabaseRpc } = require("./account-deletion-runtime");
const {
  createSupabaseAccountDeletionService,
} = require("./account-deletion");
const {
  createAccountDeletionRequestHandler,
} = require("./account-deletion-http");

function accountDeletionService() {
  return createSupabaseAccountDeletionService({
    auth: admin.auth(),
    rpc: createSupabaseRpc({
      url: process.env.SUPABASE_URL,
      serviceRoleKey: process.env.SUPABASE_SERVICE_ROLE_KEY,
    }),
  });
}

exports.requestAccountDeletion = functions
  .runWith({ secrets: ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"] })
  .https.onRequest((request, response) =>
    createAccountDeletionRequestHandler(accountDeletionService())(request, response));

exports.processAccountDeletion = functions
  .runWith({ secrets: ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"] })
  .pubsub.schedule("every 5 minutes")
  .onRun(async () => {
    const service = accountDeletionService();
    await service.purgeExpiredMarkers();
    await service.runNext();
    return null;
  });
