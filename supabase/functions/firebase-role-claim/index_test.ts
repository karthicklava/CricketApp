import assert from "node:assert/strict";
import {
  createRoleClaimHandler,
  ensureAuthenticatedRoleClaim,
  type FirebaseAdminAuth,
  RoleClaimError,
} from "./role_claim.ts";

function fakeAuth(overrides: Partial<FirebaseAdminAuth> = {}) {
  const calls: string[] = [];
  const auth: FirebaseAdminAuth = {
    verifyIdToken: async (_token, checkRevoked) => {
      calls.push(`verify:${checkRevoked}`);
      return {
        uid: "phone-user-1",
        phone_number: "+15555550123",
        firebase: { sign_in_provider: "phone" },
      };
    },
    getUser: async (uid) => {
      calls.push(`get:${uid}`);
      return {
        uid,
        phoneNumber: "+15555550123",
        customClaims: { feature: "kept" },
      };
    },
    setCustomUserClaims: async (uid, claims) => {
      calls.push(`set:${uid}:${String(claims.role)}:${String(claims.feature)}`);
    },
    ...overrides,
  };
  return { auth, calls };
}

Deno.test("sets authenticated role only on the UID from a verified phone token and preserves claims", async () => {
  const { auth, calls } = fakeAuth();
  assert.deepEqual(await ensureAuthenticatedRoleClaim(auth, "verified-token"), {
    updated: true,
  });
  assert.deepEqual(calls, [
    "verify:true",
    "get:phone-user-1",
    "set:phone-user-1:authenticated:kept",
  ]);
});

Deno.test("is idempotent for users who already have the authenticated role", async () => {
  let setCalled = false;
  const { auth } = fakeAuth({
    getUser: async (uid) => ({
      uid,
      phoneNumber: "+15555550123",
      customClaims: { role: "authenticated" },
    }),
    setCustomUserClaims: async () => {
      setCalled = true;
    },
  });
  assert.deepEqual(await ensureAuthenticatedRoleClaim(auth, "verified-token"), {
    updated: false,
  });
  assert.equal(setCalled, false);
});

Deno.test("rejects invalid, non-phone, disabled, and conflicting identities without granting a role", async () => {
  const invalidToken = fakeAuth({
    verifyIdToken: async () => {
      throw new Error("invalid");
    },
  });
  await assert.rejects(
    () => ensureAuthenticatedRoleClaim(invalidToken.auth, "bad"),
    (error) => error instanceof RoleClaimError && error.status === 401,
  );

  const nonPhone = fakeAuth({
    verifyIdToken: async () => ({
      uid: "u",
      phone_number: "+15555550123",
      firebase: { sign_in_provider: "password" },
    }),
  });
  await assert.rejects(
    () => ensureAuthenticatedRoleClaim(nonPhone.auth, "token"),
    (error) => error instanceof RoleClaimError && error.status === 403,
  );

  const disabled = fakeAuth({
    getUser: async (uid) => ({
      uid,
      phoneNumber: "+15555550123",
      disabled: true,
    }),
  });
  await assert.rejects(
    () => ensureAuthenticatedRoleClaim(disabled.auth, "token"),
    (error) => error instanceof RoleClaimError && error.status === 403,
  );

  const conflict = fakeAuth({
    getUser: async (uid) => ({
      uid,
      phoneNumber: "+15555550123",
      customClaims: { role: "admin" },
    }),
  });
  await assert.rejects(
    () => ensureAuthenticatedRoleClaim(conflict.auth, "token"),
    (error) => error instanceof RoleClaimError && error.status === 409,
  );
});

Deno.test("HTTP handler requires POST and a Firebase bearer token", async () => {
  const { auth, calls } = fakeAuth();
  const handler = createRoleClaimHandler(auth, async () => true);
  assert.equal(
    (await handler(new Request("https://example.test", { method: "GET" })))
      .status,
    405,
  );
  assert.equal(
    (await handler(new Request("https://example.test", { method: "POST" })))
      .status,
    401,
  );
  assert.deepEqual(calls, []);
});

Deno.test("does not grant a role when the database identity fence blocks the account", async () => {
  let setCalled = false;
  const { auth } = fakeAuth({
    setCustomUserClaims: async () => {
      setCalled = true;
    },
  });
  const handler = createRoleClaimHandler(auth, async () => false);
  const response = await handler(
    new Request("https://example.test", {
      method: "POST",
      headers: {
        Authorization: "Bearer valid-firebase-token",
        apikey: "public-key",
      },
    }),
  );

  assert.equal(response.status, 403);
  assert.deepEqual(await response.json(), {
    error: "account_pending_deletion_or_inactive",
  });
  assert.equal(setCalled, false);
});
