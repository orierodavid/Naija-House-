import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Content-Type": "application/json",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "POST required" }), { status: 405, headers: cors });

  const url = Deno.env.get("SUPABASE_URL")!;
  const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
  const authorization = req.headers.get("Authorization");
  if (!authorization) return new Response(JSON.stringify({ error: "Authentication required" }), { status: 401, headers: cors });

  const db = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
  const { data: { user }, error: userError } = await db.auth.getUser();
  if (userError || !user || user.app_metadata?.role !== "housemate") {
    return new Response(JSON.stringify({ error: "Signed-in housemate account required" }), { status: 401, headers: cors });
  }

  const body = await req.json().catch(() => null);
  if (!body?.season_id || !Number.isInteger(body?.week_number) || !body?.saved_housemate_user_id) {
    return new Response(JSON.stringify({ error: "season_id, week_number and saved_housemate_user_id are required" }), { status: 400, headers: cors });
  }

  const { data, error } = await db.rpc("stage05_save_housemate", {
    p_season_id: body.season_id,
    p_week_number: body.week_number,
    p_saved_housemate_user_id: body.saved_housemate_user_id,
  });
  if (error) return new Response(JSON.stringify({ error: error.message, code: error.code }), { status: 409, headers: cors });
  return new Response(JSON.stringify(data), { status: 200, headers: cors });
});
