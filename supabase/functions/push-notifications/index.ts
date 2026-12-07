import { timingSafeEqual } from "node:crypto";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const encoder = new TextEncoder();

const tokenEndpoint = "https://oauth2.googleapis.com/token";

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

async function fcmAccessToken(email: string, pem: string): Promise<string> {
  // Remove the PEM envelope before importing the key supplied by the runtime.
  const keyBytes = Uint8Array.from(
    atob(pem.replace(/-----BEGIN PRIVATE[ ]KEY-----|-----END PRIVATE[ ]KEY-----|\s/g, "")),
    (char) => char.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8", keyBytes, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const now = Math.floor(Date.now() / 1000);
  const header = base64url(encoder.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claims = base64url(encoder.encode(JSON.stringify({
    iss: email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: tokenEndpoint,
    iat: now,
    exp: now + 3600,
  })));
  const unsigned = `${header}.${claims}`;
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encoder.encode(unsigned));
  const response = await fetch(tokenEndpoint, {
    method: "POST",
    signal: AbortSignal.timeout(10_000),
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${base64url(new Uint8Array(signature))}`,
    }),
  });
  if (!response.ok) {
    console.error("Google OAuth rejected the FCM credential", { status: response.status });
    throw new Error("FCM OAuth exchange failed");
  }
  const result = await response.json();
  if (typeof result.access_token !== "string" || !result.access_token) {
    throw new Error("FCM access token unavailable");
  }
  return result.access_token;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return Response.json({ error: "Method not allowed" }, { status: 405 });
  }

  const secret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (!secret || secret.length < 32) {
    return Response.json({ error: "Webhook authentication is not configured" }, { status: 503 });
  }
  const expected = encoder.encode(secret);
  const supplied = encoder.encode(request.headers.get("x-push-webhook-secret") ?? "");
  if (supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }

  const payload = await request.json().catch(() => null);
  const notificationId = payload?.type === "INSERT" &&
      payload.schema === "public" && payload.table === "notifications"
    ? payload.record?.id
    : payload?.notification_id;
  if (typeof notificationId !== "string" || !uuidPattern.test(notificationId)) {
    return Response.json({ error: "A valid notification ID is required" }, { status: 400 });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );
    const { data: notification, error: notificationError } = await supabase
      .from("notifications")
      .select("id, recipient_profile_id, title, body, notification_type, reference_id, reference_type")
      .eq("id", notificationId)
      .maybeSingle();

    if (notificationError) throw new Error("Notification lookup failed");
    if (!notification) {
      return Response.json({ error: "Notification not found" }, { status: 404 });
    }

    const { data: devices, error: devicesError } = await supabase
      .from("user_devices")
      .select("id, fcm_token")
      .eq("profile_id", notification.recipient_profile_id)
      .eq("is_active", true);

    if (devicesError) throw new Error("Device lookup failed");
    if (!devices.length) {
      return Response.json({ accepted: 0, failed: 0, deactivated: 0 });
    }

    const projectId = Deno.env.get("FCM_PROJECT_ID");
    const email = Deno.env.get("FCM_CLIENT_EMAIL");
    const key = Deno.env.get("FCM_PRIVATE_KEY")?.replaceAll("\\n", "\n");
    if (!projectId || !email || !key) {
      return Response.json({ error: "FCM sender is not configured" }, { status: 503 });
    }
    let token: string;
    try {
      token = await fcmAccessToken(email, key);
    } catch {
      console.error("FCM OAuth credential exchange failed");
      return Response.json({ error: "FCM OAuth credential exchange failed" }, { status: 502 });
    }

    const endpoint = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/messages:send`;
    const data = {
      notification_id: notification.id,
      notification_type: notification.notification_type,
      ...(notification.reference_id == null ? {} : { reference_id: notification.reference_id }),
      ...(notification.reference_type == null ? {} : { reference_type: notification.reference_type }),
    };

    let accepted = 0;
    let failed = 0;
    let deactivated = 0;
    for (const device of devices) {
      let counted = false;
      try {
        const response = await fetch(endpoint, {
          method: "POST",
          headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
          signal: AbortSignal.timeout(10_000),
          body: JSON.stringify({
            message: {
              token: device.fcm_token,
              notification: { title: notification.title, body: notification.body },
              data,
              android: { priority: "HIGH", notification: { sound: "default" } },
              apns: { payload: { aps: { sound: "default" } } },
            },
          }),
        });

        if (response.ok) {
          accepted++;
          continue;
        }

        failed++;
        counted = true;
        const result = await response.json().catch(() => null);
        const details = result?.error?.details;
        const unregistered = response.status === 404 && Array.isArray(details) &&
          details.some((detail) =>
            detail?.["@type"] === "type.googleapis.com/google.firebase.fcm.v1.FcmError" &&
            detail.errorCode === "UNREGISTERED"
          );
        if (unregistered) {
          const { data: updated, error } = await supabase.from("user_devices")
            .update({ is_active: false, updated_at: new Date().toISOString() })
            .eq("id", device.id)
            .eq("profile_id", notification.recipient_profile_id)
            .eq("fcm_token", device.fcm_token)
            .eq("is_active", true)
            .select("id");
          if (error) console.error("Push sender could not deactivate an unregistered token");
          else deactivated += updated.length;
        }
        console.warn("FCM rejected a push", { status: response.status, unregistered });
      } catch {
        console.error("Push sender could not complete a device request");
        if (!counted) failed++;
      }
    }

    return Response.json({ accepted, failed, deactivated }, {
      status: accepted === 0 && failed > deactivated ? 502 : 200,
    });
  } catch {
    console.error("Push sender setup or database lookup failed");
    return Response.json({ error: "Push sender failed" }, { status: 500 });
  }
});
