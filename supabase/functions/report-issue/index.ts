import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const VALID_REASONS = new Set([
  "wrong_location",
  "wrong_name",
  "duplicate",
  "damaged_headstone",
  "privacy_request",
]);

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { short_code, reason, description, suggested_lat, suggested_lng } = await req.json();

    if (!short_code || !VALID_REASONS.has(reason)) {
      return new Response(JSON.stringify({ error: "Invalid short_code or reason" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    );

    const { data: grave, error: graveErr } = await supabaseAdmin
      .from("graves")
      .select("id")
      .eq("short_code", short_code)
      .single();

    if (graveErr || !grave) {
      return new Response(JSON.stringify({ error: "Grave not found" }), {
        status: 404,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const clientIp = req.headers.get("x-forwarded-for") ?? "unknown";
    const hashBuf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(clientIp));
    const ipHash = Array.from(new Uint8Array(hashBuf)).slice(0, 8).map((b) => b.toString(16).padStart(2, "0")).join("");

    // Basic per-IP rate limit: max 10 open reports in last hour
    const oneHourAgo = new Date(Date.now() - 60 * 60 * 1000).toISOString();
    const { count } = await supabaseAdmin
      .from("issue_reports")
      .select("id", { count: "exact", head: true })
      .eq("reporter_ip_hash", ipHash)
      .gte("created_at", oneHourAgo);

    if ((count ?? 0) >= 10) {
      return new Response(JSON.stringify({ error: "Rate limit exceeded. Try again later." }), {
        status: 429,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const suggestedPoint =
      typeof suggested_lat === "number" && typeof suggested_lng === "number"
        ? `POINT(${suggested_lng} ${suggested_lat})`
        : null;

    const { error: insertErr } = await supabaseAdmin.from("issue_reports").insert({
      grave_id: grave.id,
      reason,
      description: typeof description === "string" ? description.slice(0, 500) : null,
      suggested_point: suggestedPoint,
      reporter_ip_hash: ipHash,
    });

    if (insertErr) throw insertErr;

    return new Response(JSON.stringify({ status: "submitted" }), {
      status: 201,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
