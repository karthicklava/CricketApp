export interface FirebaseIdentity {
  uid?: string;
  phone_number?: string;
  firebase?: { sign_in_provider?: string };
}

export interface FirebaseUserRecord {
  uid: string;
  phoneNumber?: string;
  disabled?: boolean;
  customClaims?: Record<string, unknown>;
}

export interface FirebaseAdminAuth {
  verifyIdToken(
    token: string,
    checkRevoked?: boolean,
  ): Promise<FirebaseIdentity>;
  getUser(uid: string): Promise<FirebaseUserRecord>;
  setCustomUserClaims(
    uid: string,
    claims: Record<string, unknown>,
  ): Promise<void>;
}

export type IdentityAccessCheck = (
  firebaseUid: string,
  firebaseToken: string,
  publishableKey: string,
) => Promise<boolean>;

export class RoleClaimError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code);
  }
}

export async function ensureAuthenticatedRoleClaim(
  auth: FirebaseAdminAuth,
  token: string,
  accessCheck?: IdentityAccessCheck,
  publishableKey?: string,
): Promise<{ updated: boolean }> {
  let identity: FirebaseIdentity;
  try {
    identity = await auth.verifyIdToken(token, true);
  } catch {
    throw new RoleClaimError(401, "invalid_firebase_token");
  }

  const uid = identity.uid?.trim();
  if (
    !uid || !identity.phone_number ||
    identity.firebase?.sign_in_provider !== "phone"
  ) {
    throw new RoleClaimError(403, "verified_phone_sign_in_required");
  }

  let user: FirebaseUserRecord;
  try {
    user = await auth.getUser(uid);
  } catch {
    throw new RoleClaimError(401, "firebase_user_unavailable");
  }
  if (user.uid !== uid || user.disabled || !user.phoneNumber) {
    throw new RoleClaimError(403, "verified_phone_sign_in_required");
  }

  if (accessCheck) {
    if (!publishableKey) {
      throw new RoleClaimError(401, "supabase_client_key_required");
    }
    let active: boolean;
    try {
      active = await accessCheck(uid, token, publishableKey);
    } catch {
      throw new RoleClaimError(503, "account_access_check_unavailable");
    }
    if (!active) {
      throw new RoleClaimError(403, "account_pending_deletion_or_inactive");
    }
  }

  const claims = user.customClaims ?? {};
  if (claims.role === "authenticated") return { updated: false };
  if (Object.prototype.hasOwnProperty.call(claims, "role")) {
    throw new RoleClaimError(409, "role_claim_conflict");
  }

  try {
    await auth.setCustomUserClaims(uid, { ...claims, role: "authenticated" });
  } catch {
    throw new RoleClaimError(503, "role_claim_update_failed");
  }
  return { updated: true };
}

export function createRoleClaimHandler(
  auth: FirebaseAdminAuth,
  accessCheck: IdentityAccessCheck,
) {
  return async (request: Request): Promise<Response> => {
    const headers = {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    };
    if (request.method !== "POST") {
      return new Response(JSON.stringify({ error: "method_not_allowed" }), {
        status: 405,
        headers,
      });
    }

    const token = /^Bearer ([^\s]+)$/i.exec(
      request.headers.get("Authorization") ?? "",
    )?.[1];
    if (!token) {
      return new Response(
        JSON.stringify({ error: "firebase_authorization_required" }),
        { status: 401, headers },
      );
    }
    const publishableKey = request.headers.get("apikey")?.trim() ?? "";
    if (!publishableKey) {
      return new Response(
        JSON.stringify({ error: "supabase_client_key_required" }),
        { status: 401, headers },
      );
    }

    try {
      const result = await ensureAuthenticatedRoleClaim(
        auth,
        token,
        accessCheck,
        publishableKey,
      );
      return new Response(JSON.stringify({ status: "ready", ...result }), {
        status: 200,
        headers,
      });
    } catch (error) {
      if (error instanceof RoleClaimError) {
        return new Response(JSON.stringify({ error: error.code }), {
          status: error.status,
          headers,
        });
      }
      return new Response(
        JSON.stringify({ error: "role_claim_update_failed" }),
        { status: 503, headers },
      );
    }
  };
}
