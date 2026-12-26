import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Content-Type": "application/json" };
const allowed = new Set(["admin_only", "housemates", "viewers", "everyone"]);
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers: cors });
  const url = Deno.env.get("SUPABASE_URL"), anon = Deno.env.get("SUPABASE_ANON_KEY"), service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return new Response(JSON.stringify({ error: "Server configuration missing" }), { status: 500, headers: cors });
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return new Response(JSON.stringify({ error: "Authentication required" }), { status: 401, headers: cors });
  const caller = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return new Response(JSON.stringify({ error: "Invalid session" }), { status: 401, headers: cors });
  const body = await req.json().catch(() => null);
  if (!body?.season_id || !body?.event_type || !allowed.has(body.visibility)) return new Response(JSON.stringify({ error: "Invalid event payload" }), { status: 400, headers: cors });
  const admin = user.app_metadata?.role === "admin";
  const viewer = user.app_metadata?.role === "viewer";
  if (viewer) return new Response(JSON.stringify({ error: "Viewers cannot create house events" }), { status: 403, headers: cors });
  if (!admin) {
    const { data: membership } = await caller.from("housemates").select("id").eq("season_id", body.season_id).eq("user_id", user.id).eq("status", "active").maybeSingle();
    if (!membership) return new Response(JSON.stringify({ error: "Active housemate required" }), { status: 403, headers: cors });
    const ownDiaryEntry = body.event_type === "diary_room_entry" && body.visibility === "admin_only" && (body.subject_id == null || body.subject_id === user.id);
    if ((body.visibility === "admin_only" && !ownDiaryEntry) || (body.visibility === "viewers" && body.event_type !== "private_chat")) return new Response(JSON.stringify({ error: "Housemates cannot create this visibility level except their own private diary entry or private chat events" }), { status: 403, headers: cors });
    if (["diary_room_aired", "eviction_show_reveal", "nomination_reveal", "hoh_rating_reveal"].includes(body.event_type)) return new Response(JSON.stringify({ error: "Only admins can publish these events" }), { status: 403, headers: cors });
    if (body.event_type === "private_chat" && body.visibility !== "viewers") return new Response(JSON.stringify({ error: "Private chat events must be viewer-visible" }), { status: 400, headers: cors });
    if (body.event_type === "housemates_only_message" && !["housemates", "admin_only"].includes(body.visibility)) return new Response(JSON.stringify({ error: "Housemates-only messages cannot be shown to viewers" }), { status: 400, headers: cors });
  }
  if (["diary_room_entry", "nomination", "hoh_rating_move"].includes(body.event_type) && body.visibility !== "admin_only") return new Response(JSON.stringify({ error: "This event must begin admin-only" }), { status: 400, headers: cors });
  if (body.event_type === "private_chat" && body.visibility !== "viewers") return new Response(JSON.stringify({ error: "Private chat events must be viewer-visible" }), { status: 400, headers: cors });
  const db = createClient(url, service);
  const { data, error } = await db.rpc("record_house_event", {
    p_season_id: body.season_id, p_week_number: body.week_number ?? null, p_event_type: body.event_type,
    p_visibility: body.visibility, p_actor_id: user.id, p_actor_label: admin ? "admin" : "housemate",
    p_subject_id: body.subject_id ?? null, p_payload: body.payload ?? {}
  });
  if (error) return new Response(JSON.stringify({ error: error.message }), { status: 400, headers: cors });
  return new Response(JSON.stringify({ event_id: data }), { status: 201, headers: cors });
});
