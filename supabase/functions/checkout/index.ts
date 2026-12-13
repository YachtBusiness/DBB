// The Dark Blue Book: paying for membership (0.5, D 5 Dec 2026). Stripe Managed Payments: Stripe is the merchant of
// record and handles tax, receipts, fraud and disputes. Card details never reach the app or this function.
//  - action "checkout", plan "yearly" (USD 49.99 a year) or "founding" (USD 199 once): opens a Stripe Checkout page
//    for a signed-in, accepted member. The member's tier is set later by stripe-webhook, not here.
//  - action "portal": opens Stripe's page where a yearly member updates their card or cancels.
// Secret: STRIPE_SECRET_KEY (restricted key; test key on the sandbox project, live key on live). Signed-in check as in notify; the caller can only ever pay for their own account.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const firstKey = (json: string | undefined) => {
  try { const o = JSON.parse(json || "{}"); return (Object.values(o)[0] as string) || ""; } catch { return ""; }
};
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || firstKey(Deno.env.get("SUPABASE_SECRET_KEYS"));
const PUBLIC = Deno.env.get("SUPABASE_ANON_KEY") || firstKey(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"));
const STRIPE = Deno.env.get("STRIPE_SECRET_KEY") || "";
// Price IDs aren't secret. The sandbox project uses Stripe test mode, live uses live mode (Antipodeon account);
// STRIPE_PRICE_YEARLY / STRIPE_PRICE_FOUNDING override them if set.
const SANDBOX = URL_.includes("kttiojuuynaznqrcwbyy");
const PRICES: Record<string, string> = {
  yearly: Deno.env.get("STRIPE_PRICE_YEARLY") || (SANDBOX ? "price_1UjGSs9VLFa69uLRLiuYH11P" : "price_1UjGQT9VLFa69uLR1yrz0RrV"),
  founding: Deno.env.get("STRIPE_PRICE_FOUNDING") || (SANDBOX ? "price_1UjGSt9VLFa69uLR3vTxgnGQ" : "price_1UjGQU9VLFa69uLRB37AH6Jz"),
  // D, 6 Dec 2026: a yearly member upgrading to Founding pays USD 149.01 (199 less the 49.99 already paid); the
  // webhook ends the yearly subscription once Founding is paid, so everyone pays 199 in total
  founding_upgrade: Deno.env.get("STRIPE_PRICE_FOUNDING_UPGRADE") || (SANDBOX ? "price_1UjZtK9VLFa69uLRGZoIWVGO" : "price_1UjZtL9VLFa69uLRaHQdWNcv"),
};
const STRIPE_VERSION = "2025-03-31.basil";

const ALLOWED = [/^https:\/\/(app|preview|sandbox)\.darkbluebook\.com$/, /^https:\/\/([a-z0-9-]+\.)?dbb-2k3\.pages\.dev$/];
const okOrigin = (o: string) => ALLOWED.some((r) => r.test(o));
const cors = (origin: string) => ({
  "Access-Control-Allow-Origin": okOrigin(origin) ? origin : "https://app.darkbluebook.com",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
});
const svc = (path: string, init: RequestInit = {}) =>
  fetch(`${URL_}${path}`, { ...init, headers: { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json", ...(init.headers || {}) } });

// Stripe's API takes form encoding with brackets for nested fields.
function form(o: Record<string, unknown>, prefix = "", out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined || v === null) continue;
    const key = prefix ? `${prefix}[${k}]` : k;
    if (Array.isArray(v)) v.forEach((x, i) => typeof x === "object" ? form(x as Record<string, unknown>, `${key}[${i}]`, out) : out.append(`${key}[${i}]`, String(x)));
    else if (typeof v === "object") form(v as Record<string, unknown>, key, out);
    else out.append(key, String(v));
  }
  return out;
}
async function stripe(path: string, body: Record<string, unknown>) {
  const r = await fetch(`https://api.stripe.com/v1/${path}`, {
    method: "POST",
    headers: { Authorization: `Bearer ${STRIPE}`, "Stripe-Version": STRIPE_VERSION, "Content-Type": "application/x-www-form-urlencoded" },
    body: form(body),
  });
  const j = await r.json();
  if (!r.ok) console.error("stripe", path, r.status, j?.error?.message);
  return { ok: r.ok, j };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const h = { ...cors(origin), "Content-Type": "application/json" };
  const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: h });
  if (req.method === "OPTIONS") return new Response("ok", { headers: h });
  if (req.method !== "POST") return reply(405, { error: "method" });
  if (!STRIPE) return reply(503, { error: "not_configured" });

  const tok = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!tok) return reply(401, { error: "not_signed_in" });
  const u = await fetch(`${URL_}/auth/v1/user`, { headers: { apikey: PUBLIC, Authorization: `Bearer ${tok}` } });
  if (!u.ok) return reply(401, { error: "not_signed_in" });
  const user = await u.json();
  const uid = user.id as string;

  let b: { action?: string; plan?: string };
  try { b = await req.json(); } catch { return reply(400, { error: "bad_request" }); }

  const mr = await svc(`/rest/v1/members?user_id=eq.${uid}&select=status,name,email`);
  const m = (await mr.json())?.[0];
  if (!m || m.status !== "member") return reply(403, { error: "not_member" });
  const br = await svc(`/rest/v1/billing?user_id=eq.${uid}&select=*`);
  const bill = (await br.json())?.[0] || null;

  const back = okOrigin(origin) ? origin : "https://app.darkbluebook.com";

  if (b.action === "portal") {
    if (!bill?.stripe_customer) return reply(404, { error: "no_billing" });
    const s = await stripe("billing_portal/sessions", { customer: bill.stripe_customer, return_url: `${back}/#account` });
    return s.ok ? reply(200, { url: s.j.url }) : reply(502, { error: "stripe" });
  }

  if (b.action !== "checkout") return reply(400, { error: "bad_request" });
  const plan = b.plan === "founding" ? "founding" : b.plan === "yearly" ? "yearly" : "";
  if (!plan || !PRICES[plan]) return reply(400, { error: "bad_plan" });
  if (bill?.plan === "founding" && bill.status === "paid") return reply(409, { error: "already_founding" });
  if (plan === "yearly" && bill?.plan === "yearly" && ["active", "trialing", "past_due"].includes(bill.status)) {
    return reply(409, { error: "already_yearly" });
  }

  const upgrade = plan === "founding" && bill?.plan === "yearly" && ["active", "trialing", "past_due"].includes(bill.status);
  const meta: Record<string, string> = { user_id: uid, plan };
  if (upgrade) meta.upgrade = "from_yearly";
  const params: Record<string, unknown> = {
    mode: plan === "yearly" ? "subscription" : "payment",
    "line_items": [{ price: upgrade ? PRICES.founding_upgrade : PRICES[plan], quantity: 1 }],
    managed_payments: { enabled: true },
    allow_promotion_codes: true, // D, 6 Dec 2026: promotion codes set up in Stripe can be entered at checkout
    client_reference_id: uid,
    metadata: meta,
    success_url: `${back}/?paid=${plan}#account`,
    cancel_url: `${back}/#account`,
  };
  if (bill?.stripe_customer) params.customer = bill.stripe_customer;
  else {
    params.customer_email = m.email || user.email;
    if (plan === "founding") params.customer_creation = "always";
  }
  if (plan === "yearly") params.subscription_data = { metadata: meta };
  else params.payment_intent_data = { metadata: meta };

  const s = await stripe("checkout/sessions", params);
  return s.ok ? reply(200, { url: s.j.url }) : reply(502, { error: "stripe" });
});
