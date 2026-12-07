const MAX_AUTH_AGE_SECONDS = 300;

class DeletionAuthenticationError extends Error {
  constructor() {
    super("Verify your phone again before deleting your account.");
    this.name = "DeletionAuthenticationError";
  }
}

async function requestAccountDeletion({ authorization, auth, enqueue, now = Date.now }) {
  const token = /^Bearer ([^\s]+)$/i.exec(authorization ?? "")?.[1];
  if (!token) throw new DeletionAuthenticationError();

  let identity;
  try {
    identity = await auth.verifyIdToken(token, true);
  } catch (error) {
    if ([
      "auth/argument-error", "auth/invalid-id-token", "auth/id-token-expired",
      "auth/id-token-revoked", "auth/user-disabled", "auth/user-not-found",
    ].includes(error.code)) {
      throw new DeletionAuthenticationError();
    }
    throw error;
  }

  const age = Math.floor(now() / 1000) - identity.auth_time;
  if (!Number.isInteger(identity.auth_time) || age < 0 || age > MAX_AUTH_AGE_SECONDS ||
      identity.firebase?.sign_in_provider !== "phone" || !identity.phone_number ||
      typeof identity.uid !== "string" || !identity.uid) {
    throw new DeletionAuthenticationError();
  }

  return enqueue(identity.uid);
}

// Run under a durable worker lease. cleanDatabase must atomically advance a
// requested job to database_cleaned before Firebase changes begin.
async function processAccountDeletion({ job, auth, cleanDatabase, finish }) {
  if (job.stage === "completed") return;
  if (job.stage === "requested") {
    if (!await cleanDatabase(job.id)) {
      throw new Error("Account database cleanup was not confirmed");
    }
  } else if (job.stage !== "database_cleaned") {
    throw new Error("Unexpected account deletion stage");
  }

  try {
    await auth.revokeRefreshTokens(job.firebase_uid);
    await auth.deleteUser(job.firebase_uid);
  } catch (error) {
    // A previous attempt may have deleted the account before finalizing.
    if (error.code !== "auth/user-not-found") throw error;
  }

  if (!await finish(job.id)) {
    throw new Error("Account deletion job could not be finalized");
  }
}

function createAccountDeletionService({ auth, rpc }) {
  return {
    request(authorization) {
      return requestAccountDeletion({
        authorization,
        auth,
        enqueue: uid => rpc("request_account_deletion_job", { p_verified_uid: uid }),
      });
    },
    purgeExpiredMarkers() {
      return rpc("purge_expired_account_deletion_markers", {});
    },
    async runNext() {
      const [job] = await rpc("lease_account_deletion_job", {});
      if (!job) return false;

      await processAccountDeletion({
        job,
        auth,
        cleanDatabase: id => rpc("clean_account_deletion_job", { p_job_id: id }),
        finish: id => rpc("finish_account_deletion_job", { p_job_id: id }),
      });
      return true;
    },
  };
}

module.exports = {
  createAccountDeletionService,
  DeletionAuthenticationError,
  requestAccountDeletion,
  processAccountDeletion,
};

function createSupabaseAccountDeletionService({ auth, rpc }) {
  return {
    request(authorization) {
      return requestAccountDeletion({
        authorization,
        auth,
        enqueue: async uid => {
          const result = await rpc("request_account_deletion_job", { p_verified_uid: uid });
          return typeof result === "string" ? result : result?.id;
        },
      });
    },
    purgeExpiredMarkers() {
      return rpc("purge_expired_account_deletion_markers", {});
    },
    async runNext() {
      const jobs = await rpc("lease_account_deletion_job", {});
      const job = Array.isArray(jobs) ? jobs[0] : null;
      if (!job) return false;
      await processAccountDeletion({
        job,
        auth,
        cleanDatabase: async id => rpc("clean_account_deletion_job", { p_job_id: id }),
        finish: async id => rpc("finish_account_deletion_job", { p_job_id: id }),
      });
      return true;
    },
  };
}
module.exports.createSupabaseAccountDeletionService = createSupabaseAccountDeletionService;
