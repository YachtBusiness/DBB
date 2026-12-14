// The Dark Blue Book: web push notifications (D, 14 Dec 2026). Editors only for now, for approvals.
//  - From the database (triggers push_application and push_claim, via public.push_send and pg_net):
//    header x-push-secret = Vault's push_secret (checked by public.push_key_ok); body {title, body, url, tag}.
//    Sent to every editor's devices (public.push_targets).
//  - From the app, signed in as an editor (Authorization: Bearer <session token>):
//      {action: "key"}  returns the public VAPID key, making the key pair on first use (kept in Vault).
//      {action: "test"} sends a test notification to the caller's own devices.
// Subscriptions the push service says are gone (404/410) are deleted; 5 failures in a row delete one too.
// verify_jwt is off: the function checks the database key or the caller's session itself.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import webpush from "npm:web-push@3.6.7";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const firstKey = (json: string | undefined) => {
  try { const o = JSON.parse(json || "{}"); return (Object.values(o)[0] as string) || ""; } catch { return ""; }
};
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || firstKey(Deno.env.get("SUPABASE_SECRET_KEYS"));
const PUBLIC = Deno.env.get("SUPABASE_ANON_KEY") || firstKey(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"));
const SUBJECT = "mailto:editor@darkbluebook.com";

const ALLOWED = [/^https:\/\/(app|preview|sandbox)\.darkbluebook\.com$/, /^https:\/\/([a-z0-9-]+\.)?dbb-2k3\.pages\.dev$/];
const cors = (origin: string) => ({
  "Access-Control-Allow-Origin": ALLOWED.some((r) => r.test(origin)) ? origin : "https://app.darkbluebook.com",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
});
async function rpc(name: string, args: unknown = {}, token = SERVICE) {
  const r = await fetch(`${URL_}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: token === SERVICE ? SERVICE : PUBLIC, Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`${name}: ${t.slice(0, 200)}`);
  return t ? JSON.parse(t) : null;
}

// The key pair: made once, here, and stored in Vault (push_vapid_init never overwrites).
async function keys(): Promise<{ public: string; private: string }> {
  let k = await rpc("push_vapid");
  if (!k?.public || !k?.private) {
    const g = webpush.generateVAPIDKeys();
    await rpc("push_vapid_init", { p_public: g.publicKey, p_private: g.privateKey });
    k = await rpc("push_vapid");
  }
  return k;
}

type Msg = { title: string; body: string; url: string; tag: string };
async function sendAll(msg: Msg, user: string | null) {
  const k = await keys();
  webpush.setVapidDetails(SUBJECT, k.public, k.private);
  const subs = (await rpc("push_targets", { p_user: user })) as { endpoint: string; p256dh: string; auth: string }[];
  let sent = 0;
  await Promise.all((subs || []).map(async (s) => {
    let ok = false, gone = false;
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } },
        JSON.stringify(msg), { TTL: 60 * 60 * 24, urgency: "high", topic: msg.tag.slice(0, 32) });
      ok = true; sent++;
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode || 0;
      gone = code === 404 || code === 410;
      console.log(`push failed ${code}: ${s.endpoint.slice(0, 60)}`);
    }
    await rpc("push_result", { p_endpoint: s.endpoint, p_ok: ok, p_gone: gone }).catch(() => {});
  }));
  return { devices: (subs || []).length, sent };
}

const clean = (s: unknown, n: number) => String(s ?? "").replace(/\s+/g, " ").trim().slice(0, n);

Deno.serve(async (req) => {
  const h = { ...cors(req.headers.get("origin") || ""), "Content-Type": "application/json" };
  const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: h });
  if (req.method === "OPTIONS") return new Response("ok", { headers: h });
  if (req.method !== "POST") return reply(405, { error: "method" });
  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return reply(400, { error: "bad_request" }); }

  try {
    // from the database
    const key = req.headers.get("x-push-secret");
    if (key) {
      if (!(await rpc("push_key_ok", { p_key: key }))) return reply(401, { error: "bad_key" });
      const url = clean(b.url, 200);
      const msg = { title: clean(b.title, 80) || "The Dark Blue Book", body: clean(b.body, 240),
        url: url.startsWith("/") ? url : "/#dashboard", tag: clean(b.tag, 40) || "dbb" };
      return reply(200, await sendAll(msg, null));
    }

    // from the app: a signed-in editor
    const tok = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
    if (!tok) return reply(401, { error: "not_signed_in" });
    const u = await fetch(`${URL_}/auth/v1/user`, { headers: { apikey: PUBLIC, Authorization: `Bearer ${tok}` } });
    if (!u.ok) return reply(401, { error: "not_signed_in" });
    const caller = (await u.json()).id as string;
    if (!(await rpc("is_editor", {}, tok))) return reply(403, { error: "editors_only" });

    if (b.action === "key") return reply(200, { key: (await keys()).public });
    if (b.action === "test") {
      const r = await sendAll({ title: "Notifications are on", body: "This device will be told when an application or claim needs approval.",
        url: "/#dashboard", tag: "test" }, caller);
      return reply(200, r);
    }
    return reply(400, { error: "bad_request" });
  } catch (e) {
    console.log(String(e));
    return reply(500, { error: "failed" });
  }
});
