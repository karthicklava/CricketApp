import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const allowedOrigins = new Set(
  (Deno.env.get("ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((origin) => origin.trim())
    .filter((origin) => origin && origin !== "*" && origin !== "null"),
);

interface IdentitySyncRequest {
  firebaseToken?: string;
  rawPhone?: string;
  displayName?: string;
}

serve(async (req) => {
  const origin = req.headers.get("Origin");
  const corsHeaders: Record<string, string> = { Vary: "Origin" };

  if (origin !== null) {
    if (!allowedOrigins.has(origin)) {
      return new Response("Origin not allowed", { status: 403, headers: corsHeaders });
    }
    corsHeaders["Access-Control-Allow-Origin"] = origin;
    corsHeaders["Access-Control-Allow-Headers"] =
      "authorization, x-client-info, apikey, content-type";
    corsHeaders["Access-Control-Allow-Methods"] = "POST, OPTIONS";
  }

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    const body: IdentitySyncRequest = await req.json().catch(() => ({}));

    const token = authHeader?.replace("Bearer ", "") || body.firebaseToken;
    if (!token) {
      return new Response(
        JSON.stringify({ error: "Missing Firebase Authorization token" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // Decode and verify Firebase ID Token (Header.Payload.Signature)
    const tokenParts = token.split(".");
    if (tokenParts.length !== 3) {
      return new Response(
        JSON.stringify({ error: "Invalid Firebase ID Token format" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const payloadJson = atob(tokenParts[1].replace(/-/g, "+").replace(/_/g, "/"));
    const payload = JSON.parse(payloadJson);

    const firebaseUid = payload.sub || payload.user_id;
    const phone = payload.phone_number;

    if (!firebaseUid) {
      return new Response(
        JSON.stringify({ error: "Firebase token does not contain a valid user identity (sub)" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    if (!phone) {
      return new Response(
        JSON.stringify({ error: "Verified phone number is missing from auth identity" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // Normalize Phone Number (E.164)
    const digitsOnly = phone.replace(/\D/g, "");
    const normalizedPhone = phone.startsWith("+") ? `+${digitsOnly}` : `+91${digitsOnly.slice(-10)}`;

    // Create Supabase Client using Service Role for secure database operations
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    const caller = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: 'Bearer ' + token } }
    });
    const checked = await caller.rpc("current_firebase_uid");
    if (payload.role !== "authenticated" || checked.error || !checked.data || checked.data !== firebaseUid) {
      return new Response(null, {status:403,headers:corsHeaders});
    }
    // Invoke PostgreSQL RPC function for atomic profile upsert & player claiming
    const { data, error } = await supabase.rpc("sync_user_identity_rpc", {
      p_firebase_uid: firebaseUid,
      p_phone_normalized: normalizedPhone,
      p_display_name: body.displayName || payload.name || "TurfScore Player",
    });

    if (error) {
      return new Response(
        JSON.stringify({ error: error.message }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    return new Response(
      JSON.stringify({ success: true, identity: data }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (err: any) {
    return new Response(
      JSON.stringify({ error: err.message || "Internal Server Error" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
});
