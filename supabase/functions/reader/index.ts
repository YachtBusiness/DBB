// The Dark Blue Book: reader sign-up (0.3.59, D, 5 Dec 2026).
// Readers get access without a place on the map, and with no editor step. Two actions:
//   signup  {name, email, news, website (bot trap), redirect}: creates the sign-in account (or reuses one), stores the
//           reader (public.reader_signup) and emails a confirm link app#reader=<token> through Resend.
//           Already a member, applicant or reader: emails an ordinary sign-in link instead.
//           Without RESEND_API_KEY (the sandbox) or if Resend fails: a one-hour sign-in link from Supabase Auth; signing in
//           confirms too (public.reader_confirm_self, called by the app).
//   confirm {token}: confirms the reader (public.reader_confirm_token, single use, 7 days) and signs them in: a one-time
//           magic-link token is generated for their email and verified here, and the session goes back to the app.
//   google  {credential, intent: 'join'|'signin', news, agreed} (0.7.1): a Google ID token from Google's button on the page.
//           Checked with Google (our client ID, verified email). Anyone with an account (reader, member, applicant, editor)
//           is signed in. Otherwise intent 'signin' answers no_account; intent 'join' (with the 18+/privacy tick) makes the
//           account and the reader, already confirmed, and signs them in. Nothing is emailed.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const firstKey = (json: string | undefined) => {
  try { const o = JSON.parse(json || "{}"); return (Object.values(o)[0] as string) || ""; } catch { return ""; }
};
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || firstKey(Deno.env.get("SUPABASE_SECRET_KEYS"));
const PUBLIC = Deno.env.get("SUPABASE_ANON_KEY") || firstKey(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"));
const RESEND = Deno.env.get("RESEND_API_KEY") || "";
const FROM = Deno.env.get("WELCOME_FROM") || "Dave at The Dark Blue Book <no-reply@darkbluebook.com>";
const REPLY_TO = Deno.env.get("WELCOME_REPLY_TO") || "editor@darkbluebook.com";

// the Google OAuth client (Web application). Not a secret: it's in every Google sign-in on the page.
const GOOGLE_CID = Deno.env.get("GOOGLE_CLIENT_ID") || "769766068263-fkhet4o1k1428p37gbqeh2c06qnmra7g.apps.googleusercontent.com";

async function googleUser(credential: string) {
  if (!GOOGLE_CID || !credential || credential.length > 4000) return null;
  const r = await fetch(`https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(credential)}`);
  if (!r.ok) return null;
  const t = await r.json().catch(() => null);
  if (!t || t.aud !== GOOGLE_CID) return null;
  if (!["accounts.google.com", "https://accounts.google.com"].includes(t.iss)) return null;
  if (String(t.email_verified) !== "true" || !t.email) return null;
  if (+t.exp * 1000 < Date.now()) return null;
  const name = String(t.name || [t.given_name, t.family_name].filter(Boolean).join(" ") || "").trim();
  return { email: String(t.email).trim().toLowerCase(), name };
}

const ALLOWED = [/^https:\/\/(app|preview|sandbox)\.darkbluebook\.com$/, /^https:\/\/([a-z0-9-]+\.)?dbb-2k3\.pages\.dev$/];
const cors = (origin: string) => ({
  "Access-Control-Allow-Origin": ALLOWED.some((r) => r.test(origin)) ? origin : "https://app.darkbluebook.com",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
});

const svc = (path: string, init: RequestInit = {}) =>
  fetch(`${URL_}${path}`, {
    ...init,
    headers: { apikey: SERVICE, Authorization: `Bearer ${SERVICE}`, "Content-Type": "application/json", ...(init.headers || {}) },
  });

async function rpc(name: string, args: unknown) {
  const r = await svc(`/rest/v1/rpc/${name}`, { method: "POST", body: JSON.stringify(args) });
  const t = await r.text();
  if (!r.ok) {
    let m = t;
    try { m = JSON.parse(t).message || t; } catch { /* keep text */ }
    throw new Error(m);
  }
  return t ? JSON.parse(t) : null;
}

async function sendLink(email: string, redirect: string) {
  const r = await fetch(`${URL_}/auth/v1/otp?redirect_to=${encodeURIComponent(redirect)}`, {
    method: "POST",
    headers: { apikey: PUBLIC, "Content-Type": "application/json" },
    body: JSON.stringify({ email, create_user: false }),
  });
  return r.ok ? "sent" : r.status === 429 ? "rate_limited" : "failed";
}

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
function readerEmail(name: string, link: string, cardName = "", cardNote = false) {
  const first = name.trim().split(/\s+/)[0] || "there";
  const paras = [
    `Hi ${first},`,
    cardName
      ? `Thanks for signing up to read The Dark Blue Book. Open the link below to confirm your email; it signs you in as well, and ${cardName} will be waiting in your bookmarks${cardNote ? ", with your note" : ""}.`
      : `Thanks for signing up to read The Dark Blue Book. Open the link below to confirm your email; it signs you in as well, so you can go straight to the full job ads, bookmarks and your own private notes.`,
    `LINK`,
    `The link works once, for 7 days, on any device.`,
    `In yacht racing yourself? Once you're in, you can apply to be listed in the book, with your own profile and roles on the map.`,
    `If you didn't sign up, ignore this email and nothing more will happen.`,
  ];
  const text = paras.map((p) => p === "LINK" ? `Confirm and sign in: ${link}` : p).join("\n\n") + "\n\nDave\nEditor, The Dark Blue Book";
  const p = "margin:0 0 16px";
  const html = `<!doctype html><html><body style="margin:0;padding:24px;background:#eef1f7;font-family:Georgia,'Times New Roman',serif;color:#0e1d3a">
<div style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:6px;overflow:hidden">
<div style="background:#12264d;color:#f2f5fb;padding:18px 24px;font-size:22px;font-weight:600">The Dark Blue Book</div>
<div style="padding:24px;font-size:16px;line-height:1.5">
${paras.map((x) => x === "LINK"
    ? `<p style="${p}"><a href="${esc(link)}" style="display:inline-block;background:#12264d;color:#ffffff;text-decoration:none;padding:10px 18px;border-radius:4px;font-weight:600">Confirm and sign in</a></p>`
    : `<p style="${p}">${esc(x)}</p>`).join("\n")}
<p style="margin:0">Dave<br>Editor, The Dark Blue Book</p>
</div></div></body></html>`;
  return { subject: "Confirm your email for The Dark Blue Book", text, html };
}

async function sendConfirm(userId: string, email: string, name: string, redirect: string, cardName = "", cardNote = false) {
  if (RESEND) {
    try {
      const token = await rpc("reader_token_new", { p_user: userId });
      if (token) {
        const m = readerEmail(name, `${redirect}#reader=${token}`, cardName, cardNote);
        const r = await fetch("https://api.resend.com/emails", {
          method: "POST", headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
          body: JSON.stringify({ from: FROM, to: [email], reply_to: REPLY_TO, subject: m.subject, text: m.text, html: m.html }),
        });
        if (r.ok) return "confirm_sent";
      }
    } catch { /* fall back */ }
  }
  return await sendLink(email, redirect);
}

// a session for this email, without sending anything: generate a one-time magic-link token and verify it here
async function sessionFor(email: string) {
  const g = await svc("/auth/v1/admin/generate_link", { method: "POST", body: JSON.stringify({ type: "magiclink", email }) });
  const gj = await g.json().catch(() => ({}));
  const hashed = gj.hashed_token || (gj.properties && gj.properties.hashed_token);
  if (!g.ok || !hashed) return null;
  for (const type of ["email", "magiclink"]) {
    const v = await fetch(`${URL_}/auth/v1/verify`, {
      method: "POST", headers: { apikey: PUBLIC, "Content-Type": "application/json" },
      body: JSON.stringify({ type, token_hash: hashed }),
    });
    if (v.ok) {
      const s = await v.json().catch(() => ({}));
      if (s.access_token) return { access_token: s.access_token, refresh_token: s.refresh_token, expires_in: s.expires_in || 3600 };
    }
  }
  return null;
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const h = { ...cors(origin), "Content-Type": "application/json" };
  const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: h });
  if (req.method === "OPTIONS") return new Response("ok", { headers: h });
  if (req.method !== "POST") return reply(405, { error: "method" });

  // card (0.6.6): a note written on a member's card before signing up {code, id, body}; held until the reader is signed in
  let body: { action?: string; name?: string; email?: string; news?: boolean; website?: string; redirect?: string; token?: string;
    credential?: string; intent?: string; agreed?: boolean;
    card?: { code?: string; id?: string; body?: string } };
  try { body = await req.json(); } catch { return reply(400, { error: "bad_request" }); }

  try {
    if (body.action === "confirm") {
      const c = await rpc("reader_confirm_token", { p_token: String(body.token || "") });
      if (!c || c.result !== "confirmed") return reply(200, { result: "invalid" });
      const session = await sessionFor(c.email);
      return reply(200, { result: "confirmed", first_name: c.first_name || "", session });
    }

    if (body.action === "google") {
      const g = await googleUser(String(body.credential || ""));
      if (!g) return reply(401, { error: "google" });
      const found = await rpc("apply_lookup", { p_email: g.email });
      if (found && found.user_id) {
        // already has an account (reader, member, applicant or editor): sign in. An unconfirmed reader is confirmed by the app.
        const session = await sessionFor(g.email);
        return session ? reply(200, { result: "signed_in", session }) : reply(500, { error: "session" });
      }
      if (body.intent !== "join") return reply(200, { result: "no_account", email: g.email });
      if (!body.agreed) return reply(400, { error: "agreed" });
      const name = g.name.length >= 2 ? g.name.slice(0, 120) : g.email.split("@")[0];
      const r = await svc("/auth/v1/admin/users", { method: "POST", body: JSON.stringify({ email: g.email, email_confirm: true, user_metadata: { full_name: name, via: "google" } }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.id) return reply(500, { error: "account", detail: j.msg || j.message || r.status });
      const userId: string = j.id;
      try {
        await rpc("reader_signup", { p_user: userId, p_name: name, p_news: !!body.news });
        // Google has confirmed the email, so the reader is confirmed straight away
        const token = await rpc("reader_token_new", { p_user: userId });
        await rpc("reader_confirm_token", { p_token: token });
      } catch (e) {
        await svc(`/auth/v1/admin/users/${userId}`, { method: "DELETE" }).catch(() => {});
        const m = String((e as Error).message || "");
        const code = (m.match(/(readers_rate_limit|readers_name_check|reader_[a-z_]+)/) || [""])[0];
        return reply(code === "readers_rate_limit" ? 429 : 400, { error: code || "invalid", detail: m.slice(0, 300) });
      }
      const session = await sessionFor(g.email);
      return reply(200, { result: "joined", session });
    }

    if (body.action !== "signup") return reply(400, { error: "action" });
    if (body.website) return reply(200, { result: "sent", link: "sent" }); // bots fill the hidden field

    const email = String(body.email || "").trim().toLowerCase();
    if (email.length > 200 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return reply(400, { error: "email" });
    const name = String(body.name || "").trim();
    if (name.length < 2 || name.length > 120) return reply(400, { error: "readers_name_check" });
    let redirect = "https://app.darkbluebook.com/";
    try { const u = new URL(String(body.redirect || "")); if (ALLOWED.some((r) => r.test(u.origin))) redirect = u.origin + u.pathname; } catch { /* default */ }

    const found = await rpc("apply_lookup", { p_email: email });
    if (found && found.status) {
      // a member or applicant already: an ordinary sign-in link
      return reply(200, { result: "member_exists", link: await sendLink(email, redirect) });
    }

    let userId: string = found?.user_id || "";
    let created = false;
    if (!userId) {
      const r = await svc("/auth/v1/admin/users", { method: "POST", body: JSON.stringify({ email, email_confirm: true }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.id) return reply(500, { error: "account", detail: j.msg || j.message || r.status });
      userId = j.id;
      created = true;
    }

    let st = "";
    try {
      st = await rpc("reader_signup", { p_user: userId, p_name: name, p_news: !!body.news });
    } catch (e) {
      if (created) await svc(`/auth/v1/admin/users/${userId}`, { method: "DELETE" }).catch(() => {});
      const m = String((e as Error).message || "");
      const code = (m.match(/(readers_rate_limit|readers_name_check|reader_[a-z_]+)/) || [""])[0];
      return reply(code === "readers_rate_limit" ? 429 : 400, { error: code || "invalid", detail: m.slice(0, 300) });
    }
    if (st === "reader") return reply(200, { result: "exists", link: await sendLink(email, redirect) });

    // 0.6.6: a note from a member's card travels with the sign-up (brand-new reader sign-ups only)
    let cardName = "";
    const c = body.card;
    if (c && /^[a-z0-9]{8}$/i.test(String(c.code || "")) && /^[0-9a-f-]{36}$/i.test(String(c.id || ""))) {
      try {
        if (await rpc("card_hold", { p_user: userId, p_code: String(c.code), p_id: String(c.id), p_body: String(c.body || "").slice(0, 2000) })) {
          const v = await rpc("card_view", { p_code: String(c.code) });
          cardName = (v && v.name) || "";
        }
      } catch { /* the note stays on the device as well */ }
    }

    const how = await sendConfirm(userId, email, name, redirect, cardName, !!(c && String(c.body || "").trim()));
    return reply(200, { result: "sent", link: how === "confirm_sent" ? "sent" : how, lasts: how === "confirm_sent" ? "7d" : "1h" });
  } catch (e) {
    return reply(500, { error: "server", detail: String((e as Error).message || e).slice(0, 300) });
  }
});
