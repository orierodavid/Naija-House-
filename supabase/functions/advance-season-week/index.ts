import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Content-Type": "application/json" };
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers: cors });
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return new Response(JSON.stringify({ error: "Server configuration missing" }), { status: 500, headers: cors });
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return new Response(JSON.stringify({ error: "Authentication required" }), { status: 401, headers: cors });
  const caller = createClient(url, anon, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return new Response(JSON.stringify({ error: "Invalid session" }), { status: 401, headers: cors });
  const role = user.app_metadata?.role;
  if (role !== "admin") return new Response(JSON.stringify({ error: "Admin only" }), { status: 403, headers: cors });
  const body = await req.json().catch(() => null);
  if (!body?.season_id || !body?.idempotency_key) return new Response(JSON.stringify({ error: "season_id and idempotency_key are required" }), { status: 400, headers: cors });
  const db = createClient(url, service);
  const { data, error } = await db.rpc("advance_season_week", {
    p_season_id: body.season_id,
    p_idempotency_key: body.idempotency_key,
    p_force: body.force === true,
    p_force_reason: body.force_reason ?? null,
    p_actor_label: "admin"
  });
  if (error) return new Response(JSON.stringify({ error: error.message, code: error.code }), { status: 409, headers: cors });
  return new Response(JSON.stringify({ week: data }), { status: 200, headers: cors });
});
