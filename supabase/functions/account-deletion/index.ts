import { createClient } from "npm:@supabase/supabase-js@2";
import { cert, getApps, initializeApp } from "npm:firebase-admin@12.7.0/app";
import { getAuth } from "npm:firebase-admin@12.7.0/auth";

const MAX_AUTH_AGE_SECONDS = 300;

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function firebaseAuth() {
  const serviceAccountJson = requiredEnv("FIREBASE_SERVICE_ACCOUNT_JSON");
  let serviceAccount: { project_id?: string; client_email?: string; private_key?: string };
  try {
    serviceAccount = JSON.parse(serviceAccountJson);
  } catch {
    throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON must contain valid service-account JSON");
  }
  if (!serviceAccount.project_id || !serviceAccount.client_email || !serviceAccount.private_key) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON is missing required service-account fields");
  }
  if (serviceAccount.project_id !== requiredEnv("FIREBASE_PROJECT_ID")) {
    throw new Error("Firebase service account does not match FIREBASE_PROJECT_ID");
  }

  const app = getApps().find((candidate) => candidate.name === "turfscore-account-deletion") ??
    initializeApp({
      credential: cert(serviceAccount as Parameters<typeof cert>[0]),
      projectId: serviceAccount.project_id,
    }, "turfscore-account-deletion");
  return getAuth(app);
}

function supabaseClient() {
  return createClient(
    requiredEnv("SUPABASE_URL"),
    requiredEnv("SUPABASE_SERVICE_ROLE_KEY"),
    { auth: { persistSession: false, autoRefreshToken: false } },
  );
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

export function hasWorkerSecret(request: Request): boolean {
  const expected = Deno.env.get("ACCOUNT_DELETION_WORKER_SECRET") ?? "";
  const received = request.headers.get("x-account-deletion-worker-secret") ?? "";
  if (!expected || expected.length < 32 || received.length !== expected.length) return false;
  let mismatch = 0;
  for (let i = 0; i < expected.length; i++) mismatch |= expected.charCodeAt(i) ^ received.charCodeAt(i);
  return mismatch === 0;
}

export async function runWorkerOnce(auth: ReturnType<typeof getAuth>, supabase: any) {
  const { error: purgeError } = await supabase.rpc("purge_expired_account_deletion_markers");
  if (purgeError) throw new Error("Deletion marker cleanup failed");

  const { data: jobs, error: leaseError } = await supabase.rpc("lease_account_deletion_job");
  if (leaseError) throw new Error("Deletion job lease failed");
  const job: { id: string; firebase_uid: string; stage: string } | null =
    Array.isArray(jobs) ? jobs[0] ?? null : null;
  if (!job) return false;

  if (job.stage === "requested") {
    const { data: cleaned, error: cleanError } = await supabase.rpc("clean_account_deletion_job", {
      p_job_id: job.id,
    });
    if (cleanError || cleaned !== true) throw new Error("Account database cleanup was not confirmed");
  } else if (job.stage !== "database_cleaned") {
    throw new Error("Unexpected account deletion stage");
  }

  try {
    await auth.revokeRefreshTokens(job.firebase_uid);
    await auth.deleteUser(job.firebase_uid);
  } catch (error) {
    if ((error as { code?: string }).code !== "auth/user-not-found") {
      throw new Error("Firebase account deletion did not complete");
    }
  }

  const { data: finished, error: finishError } = await supabase.rpc("finish_account_deletion_job", {
    p_job_id: job.id,
  });
  if (finishError || finished !== true) throw new Error("Deletion job finalization was not confirmed");
  return true;
}

async function handleRequest(request: Request): Promise<Response> {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const auth = firebaseAuth();
    const supabase = supabaseClient();

    if (hasWorkerSecret(request)) {
      const processed = await runWorkerOnce(auth, supabase);
      return json({ status: processed ? "processed" : "idle" });
    }

    const token = /^Bearer ([^\s]+)$/i.exec(request.headers.get("Authorization") ?? "")?.[1];
    if (!token) return json({ error: "fresh_phone_authentication_required" }, 401);

    let identity;
    try {
      identity = await auth.verifyIdToken(token, true);
    } catch {
      return json({ error: "fresh_phone_authentication_required" }, 401);
    }
    const authAge = Math.floor(Date.now() / 1000) - identity.auth_time;
    if (!Number.isInteger(identity.auth_time) || authAge < 0 || authAge > MAX_AUTH_AGE_SECONDS ||
        identity.firebase?.sign_in_provider !== "phone" || !identity.phone_number || !identity.uid) {
      return json({ error: "fresh_phone_authentication_required" }, 401);
    }

    const { data: jobId, error } = await supabase.rpc("request_account_deletion_job", {
      p_verified_uid: identity.uid,
    });
    if (error || typeof jobId !== "string" || jobId.length === 0) {
      return json({ error: "deletion_request_unavailable" }, 503);
    }
    return json({ job_id: jobId, status: "accepted" }, 202);
  } catch {
    return json({ error: "deletion_service_unavailable" }, 503);
  }
}

export async function withDeletionCors(
  request: Request,
  handler: (request: Request) => Promise<Response>,
  allowedOrigins = Deno.env.get("ACCOUNT_DELETION_ALLOWED_ORIGINS") ?? "",
): Promise<Response> {
  const origin = request.headers.get("Origin");
  if (origin === null) return handler(request);

  const headers = new Headers({ "Vary": "Origin", "Cache-Control": "no-store" });
  const allowed = allowedOrigins.split(",").map((value) => value.trim());
  if (!allowed.includes(origin) || !origin.startsWith("https://")) {
    return new Response(null, { status: 403, headers });
  }
  headers.set("Access-Control-Allow-Origin", origin);
  headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  headers.set("Access-Control-Allow-Headers", "authorization, content-type, apikey");

  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.headers.has("x-account-deletion-worker-secret")) {
    return new Response(null, { status: 403, headers });
  }
  const response = await handler(request);
  const responseHeaders = new Headers(response.headers);
  headers.forEach((value, key) => responseHeaders.set(key, value));
  return new Response(response.body, { status: response.status, headers: responseHeaders });
}

export default {
  fetch(request: Request) {
    return withDeletionCors(request, handleRequest);
  },
};
