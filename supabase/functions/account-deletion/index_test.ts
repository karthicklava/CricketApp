import assert from "node:assert/strict";
import { hasWorkerSecret, runWorkerOnce, withDeletionCors } from "./index.ts";

Deno.test("worker secret is required and compared without an early byte exit", () => {
  Deno.env.set("ACCOUNT_DELETION_WORKER_SECRET", "a".repeat(48));
  assert.equal(hasWorkerSecret(new Request("https://example.test", { method: "POST" })), false);
  assert.equal(hasWorkerSecret(new Request("https://example.test", {
    method: "POST",
    headers: { "x-account-deletion-worker-secret": "b".repeat(48) },
  })), false);
  assert.equal(hasWorkerSecret(new Request("https://example.test", {
    method: "POST",
    headers: { "x-account-deletion-worker-secret": "a".repeat(48) },
  })), true);
  Deno.env.delete("ACCOUNT_DELETION_WORKER_SECRET");
});

Deno.test("worker completes database cleanup before Firebase deletion and finalization", async () => {
  const events: string[] = [];
  const auth = {
    revokeRefreshTokens: async () => events.push("revoke"),
    deleteUser: async () => events.push("delete"),
  };
  const supabase = {
    rpc: async (name: string) => {
      events.push(name);
      if (name === "lease_account_deletion_job") {
        return { data: [{ id: "job", firebase_uid: "synthetic-uid", stage: "requested" }], error: null };
      }
      if (name === "clean_account_deletion_job") return { data: true, error: null };
      if (name === "finish_account_deletion_job") return { data: true, error: null };
      return { data: 0, error: null };
    },
  };

  assert.equal(await runWorkerOnce(auth as never, supabase), true);
  assert.deepEqual(events, [
    "purge_expired_account_deletion_markers",
    "lease_account_deletion_job",
    "clean_account_deletion_job",
    "revoke",
    "delete",
    "finish_account_deletion_job",
  ]);
});

Deno.test("worker never deletes Firebase identity when SQL cleanup fails", async () => {
  let firebaseDeleted = false;
  const auth = {
    revokeRefreshTokens: async () => {},
    deleteUser: async () => { firebaseDeleted = true; },
  };
  const supabase = {
    rpc: async (name: string) => {
      if (name === "lease_account_deletion_job") {
        return { data: [{ id: "job", firebase_uid: "synthetic-uid", stage: "requested" }], error: null };
      }
      if (name === "clean_account_deletion_job") return { data: false, error: null };
      return { data: null, error: null };
    },
  };

  await assert.rejects(() => runWorkerOnce(auth as never, supabase), Error);
  assert.equal(firebaseDeleted, false);
});

Deno.test("web deletion origin allowlist preserves token protection", async () => {
  const allowed = "https://staging.example.test";
  const url = "https://api.example.test/delete";
  let called = 0;
  const handler = async () => {
    called++;
    return Response.json({ error: "fresh_phone_authentication_required" }, { status: 401 });
  };
  const preflight = await withDeletionCors(new Request(url, {
    method: "OPTIONS", headers: { Origin: allowed },
  }), handler, allowed);
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get("Access-Control-Allow-Origin"), allowed);
  const rejected = await withDeletionCors(new Request(url, {
    method: "POST", headers: { Origin: "https://untrusted.example.test" },
  }), handler, allowed);
  assert.equal(rejected.status, 403);
  assert.equal(rejected.headers.get("Access-Control-Allow-Origin"), null);
  const worker = await withDeletionCors(new Request(url, {
    method: "POST", headers: { Origin: allowed, "x-account-deletion-worker-secret": "test" },
  }), handler, allowed);
  assert.equal(worker.status, 403);
  assert.equal(called, 0);
  const missingToken = await withDeletionCors(new Request(url, {
    method: "POST", headers: { Origin: allowed },
  }), handler, allowed);
  assert.equal(missingToken.status, 401);
  assert.equal(missingToken.headers.get("Access-Control-Allow-Origin"), allowed);
  assert.equal((await withDeletionCors(new Request(url, { method: "POST" }), handler, "")).status, 401);
  assert.equal(called, 2);
});
