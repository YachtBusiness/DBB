// The Dark Blue Book: Stripe webhook (0.5, D 5 Dec 2026). The only thing that changes a member's paid status from
// payments. Every call is checked against STRIPE_WEBHOOK_SECRET (Stripe's signature); anything else is refused.
// Events used:
//  - checkout.session.completed: Founding paid (mode payment), or a yearly subscription started (mode subscription).
//    Buying Founding while on yearly cancels the yearly subscription straight away (Founding replaces it).
//  - customer.subscription.created / updated / deleted: yearly status, renewal date, cancel at period end, lapse.
//  - charge.refunded: a fully refunded Founding payment switches Founding off.
// public.billing_record() stores the change, ignores events already handled and recomputes members.tier.
// No JWT check (Stripe calls it): deploy with verify_jwt off.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const firstKey = (json: string | undefined) => {
  try { const o = JSON.parse(json || "{}"); return (Object.values(o)[0] as string) || ""; } catch { return ""; }
};
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || firstKey(Deno.env.get("SUPABASE_SECRET_KEYS"));
const STRIPE = Deno.env.get("STRIPE_SECRET_KEY") || "";
const WHSEC = Deno.env.get("STRIPE_WEBHOOK_SECRET") || "";
const STRIPE_VERSION = "2025-03-31.basil";
const TOLERANCE = 300; // seconds

const svc = (path: string, init: RequestInit = {}) =>
  fetch(`${URL_}${path}`, { ...init, headers: { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json", ...(init.headers || {}) } });
const enc = new TextEncoder();
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
function same(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
async function verify(raw: string, header: string) {
  if (!WHSEC || !header) return false;
  const parts = header.split(",").map((p) => p.split("="));
  const t = parts.find(([k]) => k === "t")?.[1];
  const sigs = parts.filter(([k]) => k === "v1").map(([, v]) => v);
  if (!t || !sigs.length || Math.abs(Date.now() / 1000 - Number(t)) > TOLERANCE) return false;
  const key = await crypto.subtle.importKey("raw", enc.encode(WHSEC), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const want = hex(await crypto.subtle.sign("HMAC", key, enc.encode(`${t}.${raw}`)));
  return sigs.some((s) => same(s, want));
}
async function stripe(method: string, path: string) {
  const r = await fetch(`https://api.stripe.com/v1/${path}`, {
    method, headers: { Authorization: `Bearer ${STRIPE}`, "Stripe-Version": STRIPE_VERSION },
  });
  const j = await r.json();
  if (!r.ok) console.error("stripe", method, path, r.status, j?.error?.message);
  return r.ok ? j : null;
}
const iso = (s: number | null | undefined) => (s ? new Date(s * 1000).toISOString() : null);
const isUuid = (s: unknown) => typeof s === "string" && /^[0-9a-f-]{36}$/i.test(s);

async function userForCustomer(customer: string | null) {
  if (!customer) return null;
  const r = await svc(`/rest/v1/billing?stripe_customer=eq.${encodeURIComponent(customer)}&select=user_id`);
  return (await r.json())?.[0]?.user_id || null;
}
async function record(p: Record<string, unknown>) {
  const r = await svc("/rest/v1/rpc/billing_record", { method: "POST", body: JSON.stringify({ p }) });
  if (!r.ok) throw new Error(`billing_record ${r.status} ${await r.text()}`);
}
// deno-lint-ignore no-explicit-any
function subFields(s: any) {
  const end = s.current_period_end ?? s.items?.data?.[0]?.current_period_end;
  return {
    plan: "yearly", status: s.status, subscription_id: s.id, customer: s.customer,
    current_period_end: iso(end), cancel_at_period_end: !!(s.cancel_at_period_end || s.cancel_at),
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("method", { status: 405 });
  const raw = await req.text();
  if (!(await verify(raw, req.headers.get("stripe-signature") || ""))) return new Response("bad signature", { status: 400 });
  // deno-lint-ignore no-explicit-any
  let ev: any;
  try { ev = JSON.parse(raw); } catch { return new Response("bad json", { status: 400 }); }
  const o = ev.data?.object || {};
  const base = { event_id: ev.id, event_type: ev.type };

  try {
    if (ev.type === "checkout.session.completed") {
      const uid = isUuid(o.metadata?.user_id) ? o.metadata.user_id : isUuid(o.client_reference_id) ? o.client_reference_id : null;
      if (o.mode === "payment" && o.metadata?.plan === "founding") {
        // a 100% promotion code completes with no payment required: that's still Founding
        if (o.payment_status !== "paid" && o.payment_status !== "no_payment_required") return new Response("ok");
        // Founding replaces yearly: stop any yearly subscription now
        const prev = uid ? (await (await svc(`/rest/v1/billing?user_id=eq.${uid}&select=plan,status,subscription_id`)).json())?.[0] : null;
        if (prev?.plan === "yearly" && prev.subscription_id && ["active", "trialing", "past_due"].includes(prev.status)) {
          await stripe("DELETE", `subscriptions/${prev.subscription_id}`);
        }
        await record({ ...base, user_id: uid, customer: o.customer, plan: "founding", status: "paid", founding_paid_at: iso(o.created) || new Date().toISOString() });
      } else if (o.mode === "subscription" && o.subscription) {
        const s = await stripe("GET", `subscriptions/${o.subscription}`);
        await record({ ...base, user_id: uid, ...(s ? subFields(s) : { plan: "yearly", status: "active", subscription_id: o.subscription, customer: o.customer }) });
      } else {
        await record({ ...base, user_id: null });
      }
    } else if (ev.type.startsWith("customer.subscription.")) {
      const uid = isUuid(o.metadata?.user_id) ? o.metadata.user_id : await userForCustomer(o.customer);
      // events can arrive out of order: use the subscription as it is now
      const now = ev.type === "customer.subscription.deleted" ? null : await stripe("GET", `subscriptions/${o.id}`);
      await record({ ...base, user_id: uid, ...subFields(now || o) });
    } else if (ev.type === "charge.refunded") {
      // A charge carries no subscription: if it's a full refund for a Founding member's customer, Founding is off.
      // (Yearly refunds don't change access by themselves; cancelling the subscription does.)
      const uid = isUuid(o.metadata?.user_id) ? o.metadata.user_id : await userForCustomer(o.customer);
      const cur = uid ? (await (await svc(`/rest/v1/billing?user_id=eq.${uid}&select=plan,status`)).json())?.[0] : null;
      if (o.refunded && cur?.plan === "founding" && cur.status === "paid") {
        await record({ ...base, user_id: uid, plan: "founding", status: "refunded" });
      } else await record({ ...base, user_id: null });
    } else {
      await record({ ...base, user_id: null });
    }
  } catch (e) {
    console.error(String(e));
    return new Response("error", { status: 500 }); // Stripe retries
  }
  return new Response("ok");
});
