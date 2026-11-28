import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

interface PushNotificationPayload {
  notification_id?: string;
  recipient_profile_id?: string;
  title: string;
  body: string;
  data?: Record<string, string>;
  notification_type?: string;
  reference_id?: string;
  reference_type?: string;
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const fcmServerKey = Deno.env.get("FCM_SERVER_KEY") ?? "";

    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    const body: PushNotificationPayload = await req.json().catch(() => ({} as any));
    let {
      notification_id,
      recipient_profile_id,
      title,
      body: messageBody,
      data = {},
    } = body;

    // If notification_id is provided, load notification details from database
    if (notification_id && (!recipient_profile_id || !title || !messageBody)) {
      const { data: notifRecord, error: notifErr } = await supabase
        .from("notifications")
        .select("*")
        .eq("id", notification_id)
        .single();

      if (notifErr || !notifRecord) {
        return new Response(
          JSON.stringify({ error: "Notification record not found", details: notifErr }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      recipient_profile_id = notifRecord.recipient_profile_id;
      title = notifRecord.title;
      messageBody = notifRecord.body;
      data = {
        ...data,
        ...(typeof notifRecord.data === "object" ? notifRecord.data : {}),
        notification_id: notifRecord.id,
        notification_type: notifRecord.notification_type,
        reference_id: notifRecord.reference_id || "",
        reference_type: notifRecord.reference_type || "",
      };
    }

    if (!recipient_profile_id) {
      return new Response(
        JSON.stringify({ error: "Missing recipient_profile_id" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // Query active device tokens for the recipient profile
    const { data: devices, error: deviceErr } = await supabase
      .from("user_devices")
      .select("id, fcm_token, platform")
      .eq("profile_id", recipient_profile_id)
      .eq("is_active", true);

    if (deviceErr) {
      return new Response(
        JSON.stringify({ error: "Failed to fetch user devices", details: deviceErr }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    if (!devices || devices.length === 0) {
      return new Response(
        JSON.stringify({
          success: true,
          delivered_count: 0,
          message: "No active devices registered for user profile",
        }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    let sentCount = 0;
    let failedCount = 0;
    const tokensToDeactivate: string[] = [];

    // Send push notification to each registered device
    for (const device of devices) {
      if (!fcmServerKey) {
        // Mock FCM delivery mode when server key is not configured in local environment
        sentCount++;
        continue;
      }

      try {
        const response = await fetch("https://fcm.googleapis.com/fcm/send", {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Authorization: `key=${fcmServerKey}`,
          },
          body: JSON.stringify({
            to: device.fcm_token,
            notification: {
              title: title,
              body: messageBody,
              sound: "default",
            },
            data: {
              click_action: "FLUTTER_NOTIFICATION_CLICK",
              ...data,
            },
            priority: "high",
          }),
        });

        const result = await response.json();

        if (result.success === 1) {
          sentCount++;
        } else {
          failedCount++;
          const errorMsg = result.results?.[0]?.error;
          // Deactivate stale or unregistered device tokens
          if (
            errorMsg === "NotRegistered" ||
            errorMsg === "InvalidRegistration" ||
            errorMsg === "MismatchSenderId"
          ) {
            tokensToDeactivate.push(device.fcm_token);
          }
        }
      } catch (err) {
        failedCount++;
      }
    }

    // Deactivate stale tokens in background
    if (tokensToDeactivate.length > 0) {
      await supabase
        .from("user_devices")
        .update({ is_active: false, updated_at: new Date().toISOString() })
        .in("fcm_token", tokensToDeactivate);
    }

    return new Response(
      JSON.stringify({
        success: true,
        recipient_profile_id,
        total_devices: devices.length,
        sent_count: sentCount,
        failed_count: failedCount,
        deactivated_tokens_count: tokensToDeactivate.length,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (error: any) {
    return new Response(
      JSON.stringify({ error: error.message || "Internal server error" }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  }
});

