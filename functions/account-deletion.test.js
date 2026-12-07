const { test } = require("node:test");
const assert = require("node:assert/strict");
const {
  DeletionAuthenticationError,
  createAccountDeletionService,
  createSupabaseAccountDeletionService,
  processAccountDeletion,
  requestAccountDeletion,
} = require("./account-deletion");

const claims = {
  auth_time: 900,
  uid: "verified-user",
  phone_number: "+15550000001",
  firebase: { sign_in_provider: "phone" },
};

function options(identity = claims) {
  return {
    authorization: "Bearer example",
    auth: { verifyIdToken: async (token, checkRevoked) => {
      assert.equal(token, "example");
      assert.equal(checkRevoked, true);
      return identity;
    } },
    enqueue: async uid => {
      assert.equal(uid, "verified-user");
      return "job-id";
    },
    now: () => 1000000,
  };
}

test("queues deletion for the freshly verified Firebase UID", async () => {
  assert.equal(await requestAccountDeletion(options()), "job-id");
});

test("rejects missing or revoked tokens, stale or future auth, and non-phone sign-in", async () => {
  for (const input of [
    { ...options(), authorization: undefined },
    options({ ...claims, auth_time: 699, iat: 999 }),
    options({ ...claims, auth_time: 1001 }),
    options({ ...claims, firebase: { sign_in_provider: "password" } }),
    options({ ...claims, phone_number: undefined }),
    { ...options(), auth: { verifyIdToken: async () => {
      throw Object.assign(new Error("revoked"), { code: "auth/id-token-revoked" });
    } } },
  ]) {
    input.enqueue = () => assert.fail("Rejected requests must not be queued");
    await assert.rejects(requestAccountDeletion(input), DeletionAuthenticationError);
  }
});


test("resumes after a Firebase outage and finalizes when Firebase user is already gone", async () => {
  const calls = [];
  const job = { id: "job-id", firebase_uid: "verified-user", stage: "requested" };
  const worker = {
    job,
    cleanDatabase: async () => {
      calls.push("cleanup");
      job.stage = "database_cleaned";
      return true;
    },
    auth: {
      revokeRefreshTokens: async () => calls.push("revoke"),
      deleteUser: async () => { throw new Error("Firebase unavailable"); },
    },
    finish: async () => { calls.push("finish"); return true; },
  };
  await assert.rejects(processAccountDeletion(worker), /Firebase unavailable/);
  assert.deepEqual(calls, ["cleanup", "revoke"]);
  worker.auth.revokeRefreshTokens = async () => {
    throw Object.assign(new Error("Already deleted"), { code: "auth/user-not-found" });
  };
  await processAccountDeletion(worker);
  assert.deepEqual(calls, ["cleanup", "revoke", "finish"]);
});

test("keeps Firebase intact if database cleanup fails", async () => {
  await assert.rejects(processAccountDeletion({
    job: { id: "job-id", firebase_uid: "verified-user", stage: "requested" },
    cleanDatabase: async () => { throw new Error("Database unavailable"); },
    auth: { revokeRefreshTokens: async () => assert.fail("Firebase must remain intact") },
    finish: async () => assert.fail("Failed cleanup cannot be finalized"),
  }), /Database unavailable/);
});

test("keeps Firebase intact when cleanup returns no confirmation", async () => {
  await assert.rejects(processAccountDeletion({
    job: { id: "missing-job", firebase_uid: "verified-user", stage: "requested" },
    cleanDatabase: async () => false,
    auth: { revokeRefreshTokens: async () => assert.fail("Unconfirmed cleanup must not revoke tokens") },
    finish: async () => assert.fail("Unconfirmed cleanup cannot be finalized"),
  }), /cleanup was not confirmed/);
});

test("runs one leased job through database cleanup and Firebase deletion", async () => {
  const calls = [];
  let leased = false;
  const service = createAccountDeletionService({
    rpc: async (name, args) => {
      calls.push(name);
      if (name === "lease_account_deletion_job") {
        assert.deepEqual(args, {});
        if (leased) return [];
        leased = true;
        return [{ id: "job-id", firebase_uid: "verified-user", stage: "requested" }];
      }
      assert.deepEqual(args, { p_job_id: "job-id" });
      return true;
    },
    auth: {
      revokeRefreshTokens: async uid => { assert.equal(uid, "verified-user"); calls.push("revoke"); },
      deleteUser: async uid => { assert.equal(uid, "verified-user"); calls.push("delete"); },
    },
  });
  assert.equal(await service.runNext(), true);
  assert.equal(await service.runNext(), false);
  assert.deepEqual(calls, [
    "lease_account_deletion_job", "clean_account_deletion_job", "revoke", "delete",
    "finish_account_deletion_job", "lease_account_deletion_job",
  ]);
});

test("Supabase-backed scheduled service exposes marker cleanup and worker methods", async () => {
  const calls = [];
  const service = createSupabaseAccountDeletionService({
    auth: { revokeRefreshTokens: async () => {}, deleteUser: async () => {} },
    rpc: async (name, args) => {
      calls.push([name, args]);
      if (name === "purge_expired_account_deletion_markers") return 2;
      if (name === "lease_account_deletion_job") return [];
      assert.fail(`Unexpected RPC: ${name}`);
    },
  });
  assert.equal(await service.purgeExpiredMarkers(), 2);
  assert.equal(await service.runNext(), false);
  assert.deepEqual(calls, [
    ["purge_expired_account_deletion_markers", {}],
    ["lease_account_deletion_job", {}],
  ]);
});

const { createSupabaseRpc } = require("./account-deletion-runtime");

test("Supabase RPC client sends a service request and rejects backend failures", async () => {
  let request;
  const rpc = createSupabaseRpc({
    url: "https://staging.example",
    serviceRoleKey: "test-only",
    fetchImpl: async (url, options) => {
      request = { url: url.toString(), options };
      return { ok: true, json: async () => "accepted" };
    },
  });
  assert.equal(await rpc("request_account_deletion_job", { p_verified_uid: "uid" }), "accepted");
  assert.equal(request.url, "https://staging.example/rest/v1/rpc/request_account_deletion_job");
  assert.equal(request.options.method, "POST");
  assert.equal(request.options.headers.apikey, "test-only");
  await assert.rejects(createSupabaseRpc({
    url: "https://staging.example",
    serviceRoleKey: "test-only",
    fetchImpl: async () => ({ ok: false, status: 500 }),
  })("lease_account_deletion_job", {}), /database request failed/);
});
