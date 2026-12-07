import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { createClient } from "@supabase/supabase-js";
import { createRoleClaimHandler } from "./role_claim.ts";

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function adminAuth() {
  let serviceAccount: {
    project_id?: string;
    client_email?: string;
    private_key?: string;
  };
  try {
    serviceAccount = JSON.parse(requiredEnv("FIREBASE_SERVICE_ACCOUNT_JSON"));
  } catch (error) {
    if (
      error instanceof Error && error.message.startsWith("Missing required")
    ) throw error;
    throw new Error(
      "FIREBASE_SERVICE_ACCOUNT_JSON must contain valid service-account JSON",
    );
  }
  const projectId = requiredEnv("FIREBASE_PROJECT_ID");
  if (
    !serviceAccount.project_id || !serviceAccount.client_email ||
    !serviceAccount.private_key
  ) {
    throw new Error(
      "FIREBASE_SERVICE_ACCOUNT_JSON is missing required service-account fields",
    );
  }
  if (serviceAccount.project_id !== projectId) {
    throw new Error(
      "Firebase service account does not match FIREBASE_PROJECT_ID",
    );
  }

  const app =
    getApps().find((candidate) => candidate.name === "turfscore-role-claim") ??
      initializeApp({
        credential: cert(serviceAccount as Parameters<typeof cert>[0]),
        projectId,
      }, "turfscore-role-claim");
  return getAuth(app);
}

async function identityIsActive(
  firebaseUid: string,
  token: string,
  publishableKey: string,
) {
  const client = createClient(requiredEnv("SUPABASE_URL"), publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data, error } = await client.rpc("current_firebase_uid");
  if (error) throw new Error("Could not confirm Firebase identity status");
  return data === firebaseUid;
}

const handleRequest = createRoleClaimHandler(adminAuth(), identityIsActive);
Deno.serve(handleRequest);
