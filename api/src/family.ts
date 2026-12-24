// Accounts and families: sign-up, invites, joining, switching families, members, password resets.
// A person (users row) can belong to several families (memberships). Every request works in one
// family, carried in the token as `fam`.

import { hashPassword, randomCode, randomToken, sha256Hex, signToken, verifyPassword, type TokenClaims } from "./auth";
import { rentalsWithCycles, syncHomeAddress } from "./schedule";
import { BadRequest } from "./resources";

export interface FamilyEnv {
  DB: D1Database;
  JWT_SECRET: string;
  TURNSTILE_SECRET?: string;   // Cloudflare Turnstile (bot check); skipped when not set (local dev)
  BREVO_API_KEY?: string;      // email provider for "forgot password"; owner reset links work without it
  MAIL_FROM?: string;
}

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

type Json = Record<string, unknown>;
const now = () => new Date().toISOString().replace("T", " ").slice(0, 19);
const inHours = (h: number) => new Date(Date.now() + h * 3600_000).toISOString().replace("T", " ").slice(0, 19);

// ---------- validation ----------
const USERNAME_RE = /^[a-z0-9._-]{3,30}$/;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
function cleanUsername(v: unknown) {
  const u = String(v ?? "").trim().toLowerCase();
  if (!USERNAME_RE.test(u)) throw new BadRequest("Username: 3–30 characters, letters, numbers, . _ or -");
  return u;
}
function cleanEmail(v: unknown) {
  const e = String(v ?? "").trim().toLowerCase();
  if (!EMAIL_RE.test(e) || e.length > 120) throw new BadRequest("Please enter a valid email");
  return e;
}
function cleanPassword(v: unknown) {
  const p = String(v ?? "");
  if (p.length < 8) throw new BadRequest("Password must be at least 8 characters");
  if (p.length > 200) throw new BadRequest("Password is too long");
  return p;
}
function cleanName(v: unknown, what: string, max = 40) {
  const n = String(v ?? "").trim().replace(/\s+/g, " ");
  if (!n || n.length > max) throw new BadRequest(`${what} is required (up to ${max} characters)`);
  return n;
}

// ---------- abuse protection ----------
const clientIp = (req: Request) => req.headers.get("CF-Connecting-IP") ?? "local";

/** Allows `max` attempts of `kind` per IP per `minutes`, then refuses. */
async function rateLimit(db: D1Database, req: Request, kind: string, max: number, minutes: number) {
  const ip = clientIp(req);
  const since = new Date(Date.now() - minutes * 60_000).toISOString().replace("T", " ").slice(0, 19);
  const r = await db.prepare(`SELECT COUNT(*) n FROM auth_attempts WHERE ip = ? AND kind = ? AND at > ?`).bind(ip, kind, since).first<{ n: number }>();
  if ((r?.n ?? 0) >= max) throw new HttpError(429, "Too many attempts. Please wait a few minutes and try again.");
  await db.prepare(`INSERT INTO auth_attempts (ip, kind) VALUES (?, ?)`).bind(ip, kind).run();
  // keep the table small
  await db.prepare(`DELETE FROM auth_attempts WHERE at < datetime('now', '-2 days')`).run();
}

/** Cloudflare Turnstile check (free, mostly invisible CAPTCHA). */
async function verifyHuman(env: FamilyEnv, req: Request, token: unknown) {
  if (!env.TURNSTILE_SECRET) return;
  const form = new URLSearchParams({ secret: env.TURNSTILE_SECRET, response: String(token ?? ""), remoteip: clientIp(req) });
  const r = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", { method: "POST", body: form });
  const j = (await r.json()) as { success?: boolean };
  if (!j.success) throw new BadRequest("Please complete the 'I'm human' check and try again");
}

// ---------- email ----------
async function sendEmail(env: FamilyEnv, to: string, subject: string, html: string): Promise<boolean> {
  if (!env.BREVO_API_KEY || !env.MAIL_FROM) return false;
  const r = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: { "api-key": env.BREVO_API_KEY, "Content-Type": "application/json", accept: "application/json" },
    body: JSON.stringify({ sender: { email: env.MAIL_FROM, name: "Home expenses" }, to: [{ email: to }], subject, htmlContent: html }),
  });
  if (!r.ok) console.error("email failed", r.status, await r.text());
  return r.ok;
}
export const emailConfigured = (env: FamilyEnv) => Boolean(env.BREVO_API_KEY && env.MAIL_FROM);

// ---------- sessions ----------
export interface FamilyRef { id: number; name: string; role: string }

export async function familiesOf(db: D1Database, userId: number): Promise<FamilyRef[]> {
  const { results } = await db.prepare(`SELECT f.id, f.name, m.role FROM memberships m JOIN families f ON f.id = m.family_id
      WHERE m.user_id = ? ORDER BY m.joined_at, f.id`).bind(userId).all<FamilyRef>();
  return results;
}

/** Token + profile for a user working in `fam` (or their last / first family). */
async function session(env: FamilyEnv, userId: number, fam?: number | null) {
  const user = await env.DB.prepare(`SELECT id, username, display_name, email, last_family_id, is_admin, disabled FROM users WHERE id = ?`).bind(userId)
    .first<{ id: number; username: string; display_name: string; email: string | null; last_family_id: number | null; is_admin: number; disabled: number }>();
  if (!user || user.disabled) throw new HttpError(401, "Please sign in again");
  const families = await familiesOf(env.DB, userId);
  let current = families.find((f) => f.id === fam) ?? families.find((f) => f.id === user.last_family_id) ?? families[0] ?? null;
  // an admin can open any family (master access) without being a member
  if (fam && user.is_admin && current?.id !== fam) {
    const f = await env.DB.prepare(`SELECT id, name FROM families WHERE id = ?`).bind(fam).first<{ id: number; name: string }>();
    if (f) current = { ...f, role: "admin" };
  }
  if (current && current.id !== user.last_family_id) {
    await env.DB.prepare(`UPDATE users SET last_family_id = ? WHERE id = ?`).bind(current.id, userId).run();
  }
  const home = current ? await env.DB.prepare(`SELECT h.id, h.name, h.ownership FROM memberships m JOIN homes h ON h.id = m.home_id
      WHERE m.user_id = ? AND m.family_id = ?`).bind(userId, current.id).first<{ id: number; name: string; ownership: string }>() : null;
  const homes = current ? (await env.DB.prepare(`SELECT id, name, ownership FROM homes WHERE family_id = ? ORDER BY id`).bind(current.id).all()).results : [];
  const head = current ? await env.DB.prepare(`SELECT u.display_name AS name FROM memberships m JOIN users u ON u.id = m.user_id
      WHERE m.family_id = ? AND m.role = 'owner' ORDER BY m.joined_at LIMIT 1`).bind(current.id).first<{ name: string }>() : null;
  return {
    token: await signToken(user.id, user.display_name, current?.id ?? null, env.JWT_SECRET),
    name: user.display_name, username: user.username, email: user.email,
    family: current, families,
    home: home ?? null, homes, headOfFamily: head?.name ?? null,
    isAdmin: Boolean(user.is_admin),
    announcement: (await appConfig(env.DB)).announcement || null,
  };
}

export { session };

/** Which family this request works in (checks the person is still a member). */
export async function currentFamily(db: D1Database, claims: TokenClaims): Promise<FamilyRef | null> {
  const u = await db.prepare(`SELECT last_family_id, is_admin, disabled FROM users WHERE id = ?`).bind(claims.sub)
    .first<{ last_family_id: number | null; is_admin: number; disabled: number }>();
  if (!u || u.disabled) throw new HttpError(401, "Please sign in again");
  if (claims.fam) {
    const f = await db.prepare(`SELECT f.id, f.name, m.role FROM memberships m JOIN families f ON f.id = m.family_id
        WHERE m.user_id = ? AND m.family_id = ?`).bind(claims.sub, claims.fam).first<FamilyRef>();
    if (f) return f;
    if (u.is_admin) { // master access
      const a = await db.prepare(`SELECT id, name, 'admin' AS role FROM families WHERE id = ?`).bind(claims.fam).first<FamilyRef>();
      if (a) return a;
    }
  }
  // older tokens (no fam) or removed from that family: fall back to their last / first family
  const fams = await familiesOf(db, claims.sub);
  return fams.find((f) => f.id === u?.last_family_id) ?? fams[0] ?? null;
}

async function createUser(db: D1Database, username: string, email: string, password: string, displayName: string): Promise<number> {
  const taken = await db.prepare(`SELECT 1 FROM users WHERE username = ?`).bind(username).first();
  if (taken) throw new HttpError(409, "That username is taken – please pick another");
  const emailTaken = await db.prepare(`SELECT 1 FROM users WHERE lower(email) = ?`).bind(email).first();
  if (emailTaken) throw new HttpError(409, "An account with that email already exists – sign in or use 'Forgot password'");
  const row = await db.prepare(`INSERT INTO users (username, display_name, email, password_hash, income_share) VALUES (?, ?, ?, ?, 0) RETURNING id`)
    .bind(username, displayName, email, await hashPassword(password)).first<{ id: number }>();
  return row!.id;
}

async function inviteFor(db: D1Database, code: string) {
  const inv = await db.prepare(`SELECT i.*, f.name AS family_name, u.display_name AS invited_by,
      COALESCE(i.home_id, (SELECT MIN(id) FROM homes WHERE family_id = i.family_id)) AS home_id,
      (SELECT name FROM homes WHERE id = COALESCE(i.home_id, (SELECT MIN(id) FROM homes WHERE family_id = i.family_id))) AS home_name FROM invites i
      JOIN families f ON f.id = i.family_id JOIN users u ON u.id = i.created_by WHERE i.code = ?`).bind(code.trim().toUpperCase())
    .first<{ code: string; family_id: number; family_name: string; home_id: number | null; home_name: string | null; invited_by: string; expires_at: string; uses: number; max_uses: number; revoked: number }>();
  if (!inv || inv.revoked || inv.expires_at < now() || inv.uses >= inv.max_uses) return null;
  return inv;
}

export const LISTS = ["setup_categories", "household_categories", "bill_kinds", "setup_sources"] as const;

/** The choices this family sees: everyone's catalog plus anything approved just for this family. */
export async function listsOf(db: D1Database, familyId: number): Promise<Record<string, string[]>> {
  const { results } = await db.prepare(`SELECT list, name FROM catalog WHERE active = 1 AND (family_id IS NULL OR family_id = ?)
      ORDER BY sort, name COLLATE NOCASE`).bind(familyId).all<{ list: string; name: string }>();
  const out: Record<string, string[]> = Object.fromEntries(LISTS.map((l) => [l, [] as string[]]));
  for (const r of results) out[r.list]?.push(r.name);
  return out;
}

/** App-wide settings from the admin site. */
export async function appConfig(db: D1Database): Promise<Record<string, string>> {
  const { results } = await db.prepare(`SELECT key, value FROM app_config`).all<{ key: string; value: string }>();
  return Object.fromEntries(results.map((r) => [r.key, r.value]));
}

/** Adds someone to a family and one of its homes. The first person in a home carries 100% of its split. */
async function addMember(db: D1Database, userId: number, familyId: number, homeId: number, role: "owner" | "member") {
  const n = await db.prepare(`SELECT COUNT(*) n FROM memberships WHERE home_id = ?`).bind(homeId).first<{ n: number }>();
  const share = (n?.n ?? 0) === 0 ? 1 : 0;
  await db.prepare(`INSERT OR IGNORE INTO memberships (user_id, family_id, home_id, role, income_share, family_share) VALUES (?, ?, ?, ?, ?, 0)`)
    .bind(userId, familyId, homeId, role, share).run();
}

/** A new family with its first home; the creator is its head. */
async function createFamily(db: D1Database, userId: number, familyName: string, homeName: string) {
  const fam = await db.prepare(`INSERT INTO families (name, created_by) VALUES (?, ?) RETURNING id`).bind(familyName, userId).first<{ id: number }>();
  const home = await db.prepare(`INSERT INTO homes (family_id, name, family_share) VALUES (?, ?, 1) RETURNING id`).bind(fam!.id, homeName).first<{ id: number }>();
  await addMember(db, userId, fam!.id, home!.id, "owner");
  await db.prepare(`UPDATE memberships SET family_share = 1 WHERE user_id = ? AND family_id = ?`).bind(userId, fam!.id).run();
  return fam!.id;
}

/** One person belongs to one family. */
async function notInAFamily(db: D1Database, userId: number, except?: number) {
  const f = await db.prepare(`SELECT f.name FROM memberships m JOIN families f ON f.id = m.family_id WHERE m.user_id = ? AND f.id != ?`)
    .bind(userId, except ?? -1).first<{ name: string }>();
  if (f) throw new HttpError(409, `You're already in "${f.name}". Leave it first (Settings → Family) to join another family.`);
}

const ownerOnly = (f: FamilyRef) => { if (f.role !== "owner" && f.role !== "admin") throw new HttpError(403, "Only the head of the family can do that"); };
const HOME_TEXT = ["address_line", "area", "city", "pincode", "map_url", "notes"] as const;

const bodies = new WeakMap<Request, Promise<Json>>();
/** The JSON body (read once, cached, so a route can look at it before deciding). */
const body = (req: Request): Promise<Json> => {
  if (!bodies.has(req)) bodies.set(req, req.json().then((j) => (j ?? {}) as Json, () => { throw new BadRequest("Body must be JSON"); }));
  return bodies.get(req)!;
};
const peek = (req: Request): Promise<Json> => body(req).catch(() => ({} as Json));

// ---------- routes ----------
/** Public routes (no token). Returns null if the path isn't one of them. */
export async function publicRoutes(req: Request, env: FamilyEnv, path: string[]): Promise<Response | null> {
  const method = req.method;
  const db = env.DB;

  if (path[0] === "login" && method === "POST") {
    const b = await body(req);
    const login = String(b.username ?? "").trim().toLowerCase();
    const user = await db.prepare(`SELECT id, password_hash, disabled FROM users WHERE username = ? OR lower(email) = ?`).bind(login, login)
      .first<{ id: number; password_hash: string; disabled: number }>();
    if (!user || !(await verifyPassword(String(b.password ?? ""), user.password_hash))) {
      await rateLimit(db, req, "login_fail", 20, 15);
      throw new HttpError(401, "Wrong username or password");
    }
    if (user.disabled) throw new HttpError(403, "This account has been disabled. Contact the admin.");
    return Response.json(await session(env, user.id));
  }

  // Create an account AND a new family (the person becomes its owner with a 100% share).
  if (path[0] === "signup" && method === "POST") {
    const b = await body(req);
    const username = cleanUsername(b.username), email = cleanEmail(b.email), password = cleanPassword(b.password);
    const displayName = cleanName(b.displayName, "Your name"), familyName = cleanName(b.familyName, "Family name", 60);
    if ((await appConfig(db)).signup_open === "0") throw new HttpError(403, "New sign-ups are closed right now. Ask a family to invite you.");
    await rateLimit(db, req, "signup", 5, 60);
    await verifyHuman(env, req, b.turnstileToken);
    const homeName = b.homeName ? cleanName(b.homeName, "Home name", 60) : "Home";
    const userId = await createUser(db, username, email, password, displayName);
    const fam = await createFamily(db, userId, familyName, homeName);
    return Response.json(await session(env, userId, fam), { status: 201 });
  }

  // What an invite code is for (shown before joining).
  if (path[0] === "invites" && path[1] && path.length === 2 && method === "GET") {
    const inv = await inviteFor(db, path[1]);
    if (!inv) throw new HttpError(404, "This invite has expired or was already used. Ask for a new one.");
    return Response.json({ familyName: inv.family_name, homeName: inv.home_name, invitedBy: inv.invited_by, expiresAt: inv.expires_at });
  }

  // Create an account by accepting an invite.
  if (path[0] === "join" && method === "POST") {
    const b = await body(req);
    const username = cleanUsername(b.username), email = cleanEmail(b.email), password = cleanPassword(b.password);
    const displayName = cleanName(b.displayName, "Your name");
    await rateLimit(db, req, "join", 10, 60);
    await verifyHuman(env, req, b.turnstileToken);
    const inv = await inviteFor(db, String(b.code ?? ""));
    if (!inv) throw new HttpError(404, "This invite has expired or was already used. Ask for a new one.");
    if (inv.home_id == null) throw new HttpError(409, "That family has no home yet");
    const userId = await createUser(db, username, email, password, displayName);
    await addMember(db, userId, inv.family_id, inv.home_id, "member");
    await db.prepare(`UPDATE invites SET uses = uses + 1 WHERE code = ?`).bind(inv.code).run();
    return Response.json(await session(env, userId, inv.family_id), { status: 201 });
  }

  // Email a reset link. Always answers the same way, so it can't reveal who has an account.
  if (path[0] === "password" && path[1] === "forgot" && method === "POST") {
    const b = await body(req);
    await rateLimit(db, req, "forgot", 5, 60);
    const login = String(b.login ?? "").trim().toLowerCase();
    const sent = emailConfigured(env);
    if (sent && login) {
      const u = await db.prepare(`SELECT id, email, display_name FROM users WHERE username = ? OR lower(email) = ?`).bind(login, login)
        .first<{ id: number; email: string | null; display_name: string }>();
      if (u?.email) {
        const token = randomToken();
        await db.prepare(`INSERT INTO password_resets (token_hash, user_id, expires_at) VALUES (?, ?, ?)`).bind(await sha256Hex(token), u.id, inHours(1)).run();
        const link = `${new URL(req.url).origin}/?reset=${encodeURIComponent(token)}`;
        await sendEmail(env, u.email, "Reset your Home expenses password",
          `<p>Hi ${u.display_name},</p><p><a href="${link}">Set a new password</a> (link valid for 1 hour).</p><p>If you didn't ask for this, ignore this email.</p>`);
      }
    }
    return Response.json({ ok: true, emailEnabled: sent });
  }

  if (path[0] === "password" && path[1] === "reset" && method === "POST") {
    const b = await body(req);
    const password = cleanPassword(b.password);
    await rateLimit(db, req, "reset", 10, 60);
    const hash = await sha256Hex(String(b.token ?? ""));
    const r = await db.prepare(`SELECT user_id, expires_at, used_at FROM password_resets WHERE token_hash = ?`).bind(hash)
      .first<{ user_id: number; expires_at: string; used_at: string | null }>();
    if (!r || r.used_at || r.expires_at < now()) throw new HttpError(400, "This reset link has expired or was already used. Ask for a new one.");
    await db.batch([
      db.prepare(`UPDATE users SET password_hash = ? WHERE id = ?`).bind(await hashPassword(password), r.user_id),
      db.prepare(`UPDATE password_resets SET used_at = datetime('now') WHERE token_hash = ?`).bind(hash),
    ]);
    return Response.json(await session(env, r.user_id));
  }

  return null;
}

/** Routes for a signed-in person. Returns null if the path isn't one of them. */
export async function accountRoutes(req: Request, env: FamilyEnv, path: string[], claims: TokenClaims, fam: FamilyRef | null): Promise<Response | null> {
  const method = req.method;
  const db = env.DB;
  const origin = new URL(req.url).origin;
  const needFamily = () => { if (!fam) throw new HttpError(409, "You're not in a family yet – create one or join with an invite"); return fam; };

  if (path[0] === "me" && path.length === 1) {
    if (method === "GET") return Response.json({ ...(await session(env, claims.sub, fam?.id)), emailEnabled: emailConfigured(env) });
    if (method === "PUT") {
      const b = await body(req);
      if (b.displayName !== undefined) await db.prepare(`UPDATE users SET display_name = ? WHERE id = ?`).bind(cleanName(b.displayName, "Your name"), claims.sub).run();
      if (b.email !== undefined) {
        const email = cleanEmail(b.email);
        const other = await db.prepare(`SELECT 1 FROM users WHERE lower(email) = ? AND id != ?`).bind(email, claims.sub).first();
        if (other) throw new HttpError(409, "Another account already uses that email");
        await db.prepare(`UPDATE users SET email = ? WHERE id = ?`).bind(email, claims.sub).run();
      }
      return Response.json(await session(env, claims.sub, fam?.id));
    }
  }
  if (path[0] === "me" && path[1] === "password" && method === "POST") {
    const b = await body(req);
    const next = cleanPassword(b.new);
    const row = await db.prepare(`SELECT password_hash FROM users WHERE id = ?`).bind(claims.sub).first<{ password_hash: string }>();
    if (!row || !(await verifyPassword(String(b.current ?? ""), row.password_hash))) throw new HttpError(403, "Current password is wrong");
    await db.prepare(`UPDATE users SET password_hash = ? WHERE id = ?`).bind(await hashPassword(next), claims.sub).run();
    return Response.json({ ok: true });
  }

  // ---- families I'm in; create another; switch ----
  if (path[0] === "families" && path.length === 1) {
    if (method === "GET") return Response.json(await familiesOf(db, claims.sub));
    if (method === "POST") {
      const b = await body(req);
      await notInAFamily(db, claims.sub);
      const f = await createFamily(db, claims.sub, cleanName(b.name, "Family name", 60), b.homeName ? cleanName(b.homeName, "Home name", 60) : "Home");
      return Response.json(await session(env, claims.sub, f), { status: 201 });
    }
  }
  if (path[0] === "families" && path[2] === "switch" && method === "POST") {
    const target = Number(path[1]);
    const ok = await db.prepare(`SELECT 1 FROM memberships WHERE user_id = ? AND family_id = ?`).bind(claims.sub, target).first();
    if (!ok) throw new HttpError(404, "You're not a member of that family");
    return Response.json(await session(env, claims.sub, target));
  }

  // ---- the current family ----
  if (path[0] === "family" && path.length === 1) {
    const f = needFamily();
    if (method === "GET") {
      const row = await db.prepare(`SELECT split_mode FROM families WHERE id = ?`).bind(f.id).first<{ split_mode: string }>();
      return Response.json({ ...f, splitMode: row?.split_mode ?? "homes" });
    }
    // name, and how family-level expenses are split: { splitMode: 'homes'|'members', homeShares: {homeId: 0..1}, memberShares: {userId: 0..1} }
    if (method === "PUT") {
      ownerOnly(f);
      const b = await body(req);
      const stmts: D1PreparedStatement[] = [];
      if (b.name !== undefined) stmts.push(db.prepare(`UPDATE families SET name = ? WHERE id = ?`).bind(cleanName(b.name, "Family name", 60), f.id));
      if (b.splitMode !== undefined) {
        if (b.splitMode !== "homes" && b.splitMode !== "members") throw new BadRequest("splitMode must be 'homes' or 'members'");
        stmts.push(db.prepare(`UPDATE families SET split_mode = ? WHERE id = ?`).bind(b.splitMode, f.id));
      }
      const shares = (o: unknown, what: string) => {
        const e = Object.entries((o ?? {}) as Record<string, unknown>).map(([k, v]) => [Number(k), Number(v)] as const);
        if (e.some(([k, v]) => !Number.isInteger(k) || !Number.isFinite(v) || v < 0 || v > 1)) throw new BadRequest(`${what} shares must be between 0 and 100%`);
        if (e.length && Math.abs(e.reduce((a, [, v]) => a + v, 0) - 1) > 0.0001) throw new BadRequest(`${what} shares must add up to 100%`);
        return e;
      };
      for (const [id, v] of shares(b.homeShares, "Home")) stmts.push(db.prepare(`UPDATE homes SET family_share = ? WHERE id = ? AND family_id = ?`).bind(v, id, f.id));
      for (const [id, v] of shares(b.memberShares, "Member")) stmts.push(db.prepare(`UPDATE memberships SET family_share = ? WHERE user_id = ? AND family_id = ?`).bind(v, id, f.id));
      if (stmts.length) await db.batch(stmts);
      return Response.json(await session(env, claims.sub, f.id));
    }
  }

  if (path[0] === "family" && path[1] === "members") {
    const f = needFamily();
    if (method === "GET" && path.length === 2) {
      const { results } = await db.prepare(`SELECT u.id AS userId, u.display_name AS name, u.username, m.role, m.income_share AS share,
          m.family_share AS familyShare, m.home_id AS homeId, h.name AS homeName
          FROM memberships m JOIN users u ON u.id = m.user_id LEFT JOIN homes h ON h.id = m.home_id
          WHERE m.family_id = ? ORDER BY m.role = 'owner' DESC, m.joined_at`).bind(f.id).all();
      return Response.json(results);
    }
    const target = path[2] === "me" ? claims.sub : Number(path[2]);
    if (!Number.isInteger(target)) throw new HttpError(404, "Not found");
    const member = await db.prepare(`SELECT role FROM memberships WHERE user_id = ? AND family_id = ?`).bind(target, f.id).first<{ role: string }>();
    if (!member) throw new HttpError(404, "That person isn't in this family");

    // remove a member (owner) or leave (anyone)
    if (method === "DELETE" && path.length === 3) {
      if (target !== claims.sub) ownerOnly(f);
      if (member.role === "owner") {
        const owners = await db.prepare(`SELECT COUNT(*) n FROM memberships WHERE family_id = ? AND role = 'owner'`).bind(f.id).first<{ n: number }>();
        const others = await db.prepare(`SELECT COUNT(*) n FROM memberships WHERE family_id = ? AND user_id != ?`).bind(f.id, target).first<{ n: number }>();
        if ((owners?.n ?? 0) <= 1 && (others?.n ?? 0) > 0) throw new BadRequest("Make someone else the owner before leaving");
      }
      await db.prepare(`DELETE FROM memberships WHERE user_id = ? AND family_id = ?`).bind(target, f.id).run();
      return Response.json(target === claims.sub ? await session(env, claims.sub) : { ok: true });
    }
    // move someone to another home of the family (the head decides)
    if (method === "PUT" && path.length === 3 && (await peek(req)).homeId !== undefined) {
      ownerOnly(f);
      const homeId = Number((await body(req)).homeId);
      const ok = await db.prepare(`SELECT 1 FROM homes WHERE id = ? AND family_id = ?`).bind(homeId, f.id).first();
      if (!ok) throw new BadRequest("That home isn't in this family");
      const n = await db.prepare(`SELECT COUNT(*) n FROM memberships WHERE home_id = ?`).bind(homeId).first<{ n: number }>();
      // alone in the new home → 100% of it; otherwise 0% until the home's shares are updated
      await db.prepare(`UPDATE memberships SET home_id = ?, income_share = ? WHERE user_id = ? AND family_id = ?`)
        .bind(homeId, (n?.n ?? 0) === 0 ? 1 : 0, target, f.id).run();
      return Response.json(await session(env, claims.sub, f.id));
    }
    // make someone the head of the family (the current head becomes a member)
    if (method === "PUT" && path.length === 3) {
      ownerOnly(f);
      const b = await body(req);
      if (b.role !== "owner") throw new BadRequest("Only 'owner' can be set here");
      await db.batch([
        db.prepare(`UPDATE memberships SET role = 'owner' WHERE user_id = ? AND family_id = ?`).bind(target, f.id),
        db.prepare(`UPDATE memberships SET role = 'member' WHERE user_id = ? AND family_id = ?`).bind(claims.sub, f.id),
      ]);
      return Response.json(await session(env, claims.sub, f.id));
    }
    // one-time password reset link the owner shares with a member (works without email)
    if (method === "POST" && path[3] === "reset-link") {
      ownerOnly(f);
      const token = randomToken();
      await db.prepare(`INSERT INTO password_resets (token_hash, user_id, created_by, expires_at) VALUES (?, ?, ?, ?)`)
        .bind(await sha256Hex(token), target, claims.sub, inHours(24)).run();
      return Response.json({ link: `${origin}/?reset=${encodeURIComponent(token)}`, expiresInHours: 24 });
    }
  }

  // ---- homes of the family: everyone sees them; the head adds / removes; members edit their own ----
  if (path[0] === "homes") {
    const f = needFamily();
    const id = path[1] ? Number(path[1]) : null;
    if (method === "GET" && id === null) {
      const { results } = await db.prepare(`SELECT h.*, (SELECT COUNT(*) FROM memberships m WHERE m.home_id = h.id) AS members,
          (SELECT group_concat(u.display_name, ', ') FROM memberships m JOIN users u ON u.id = m.user_id WHERE m.home_id = h.id) AS memberNames
          FROM homes h WHERE h.family_id = ? ORDER BY h.id`).bind(f.id).all<Json>();
      // a rented home's address, landlord and pin come from its current rental (same rule as the Rent tab)
      for (const h of results) {
        if (h.ownership === "owned") continue;
        const { rentals, currentRentalId } = await rentalsWithCycles(db, Number(h.id));
        const r = rentals.find((x) => x.id === currentRentalId);
        h.rental = r ? { landlord_name: r.landlord_name, landlord_phone: r.landlord_phone } : null;
      }
      return Response.json(results);
    }
    const clean = (b: Json, creating: boolean) => {
      const out: Record<string, unknown> = {};
      if (creating || b.name !== undefined) out.name = cleanName(b.name, "Home name", 60);
      if (b.ownership !== undefined) {
        if (b.ownership !== "rented" && b.ownership !== "owned") throw new BadRequest("A home is either rented or owned");
        out.ownership = b.ownership;
      }
      for (const k of HOME_TEXT) if (b[k] !== undefined) out[k] = b[k] == null || String(b[k]).trim() === "" ? null : String(b[k]).trim().slice(0, k === "notes" || k === "map_url" ? 500 : 120);
      return out;
    };
    if (method === "POST" && id === null) {
      ownerOnly(f);
      const data = clean(await body(req), true);
      const cols = Object.keys(data);
      const row = await db.prepare(`INSERT INTO homes (family_id, ${cols.join(",")}) VALUES (?, ${cols.map(() => "?").join(",")}) RETURNING *`)
        .bind(f.id, ...cols.map((c) => data[c])).first();
      return Response.json(row, { status: 201 });
    }
    if (!Number.isInteger(id)) throw new HttpError(404, "Not found");
    const home = await db.prepare(`SELECT * FROM homes WHERE id = ? AND family_id = ?`).bind(id, f.id).first<Json>();
    if (!home) throw new HttpError(404, "That home isn't in this family");
    if (method === "GET") return Response.json(home);
    if (method === "PUT") {
      const mine = await db.prepare(`SELECT 1 FROM memberships WHERE user_id = ? AND home_id = ?`).bind(claims.sub, id).first();
      if (!mine) ownerOnly(f);
      const data = clean(await body(req), false);
      const cols = Object.keys(data);
      if (!cols.length) throw new BadRequest("Nothing to update");
      const row = await db.prepare(`UPDATE homes SET ${cols.map((c) => `${c} = ?`).join(", ")}, updated_at = datetime('now') WHERE id = ? RETURNING *`)
        .bind(...cols.map((c) => data[c]), id).first();
      await syncHomeAddress(db, Number(id), "home"); // a rented home's current rental shows the same address
      return Response.json(row);
    }
    if (method === "DELETE") {
      ownerOnly(f);
      const used = await db.prepare(`SELECT
          (SELECT COUNT(*) FROM memberships WHERE home_id = ?1) + (SELECT COUNT(*) FROM setup_items WHERE home_id = ?1) +
          (SELECT COUNT(*) FROM rental_payments WHERE home_id = ?1) + (SELECT COUNT(*) FROM bills WHERE home_id = ?1) +
          (SELECT COUNT(*) FROM household_expenses WHERE home_id = ?1) + (SELECT COUNT(*) FROM helpers WHERE home_id = ?1) AS n`).bind(id).first<{ n: number }>();
      if ((used?.n ?? 0) > 0) throw new BadRequest("Only an empty home can be deleted – move its members out first (its expenses stay as history)");
      await db.batch([
        db.prepare(`DELETE FROM rent_terms WHERE home_id = ?`).bind(id),
        db.prepare(`DELETE FROM rentals WHERE home_id = ?`).bind(id),
        db.prepare(`DELETE FROM homes WHERE id = ?`).bind(id),
      ]);
      return Response.json({ ok: true });
    }
  }

  // ---- choices (categories etc.) and requests for new ones ----
  if (path[0] === "lists" && path.length === 1 && method === "GET") return Response.json(await listsOf(db, needFamily().id));
  if (path[0] === "category-requests" && path.length === 1) {
    const f = needFamily();
    if (method === "GET") {
      const { results } = await db.prepare(`SELECT r.id, r.list, r.name, r.note, r.status, r.scope, r.admin_note AS adminNote, r.created_at AS createdAt,
          u.display_name AS requestedBy FROM category_requests r JOIN users u ON u.id = r.user_id
          WHERE r.family_id = ? ORDER BY r.id DESC LIMIT 50`).bind(f.id).all();
      return Response.json(results);
    }
    if (method === "POST") {
      const b = await body(req);
      const list = String(b.list ?? "");
      if (!(LISTS as readonly string[]).includes(list)) throw new BadRequest("Unknown list");
      const name = cleanName(b.name, "Name", 40);
      const have = await db.prepare(`SELECT 1 FROM catalog WHERE list = ? AND lower(name) = lower(?) AND active = 1 AND (family_id IS NULL OR family_id = ?)`)
        .bind(list, name, f.id).first();
      if (have) throw new HttpError(409, `"${name}" is already available`);
      const pending = await db.prepare(`SELECT 1 FROM category_requests WHERE family_id = ? AND list = ? AND lower(name) = lower(?) AND status = 'pending'`)
        .bind(f.id, list, name).first();
      if (pending) throw new HttpError(409, `"${name}" is already waiting for approval`);
      const open = await db.prepare(`SELECT COUNT(*) n FROM category_requests WHERE family_id = ? AND status = 'pending'`).bind(f.id).first<{ n: number }>();
      if ((open?.n ?? 0) >= 20) throw new BadRequest("Your family already has 20 requests waiting – please wait for the admin");
      const note = b.note == null ? null : String(b.note).trim().slice(0, 200) || null;
      const row = await db.prepare(`INSERT INTO category_requests (family_id, user_id, list, name, note) VALUES (?, ?, ?, ?, ?) RETURNING id`)
        .bind(f.id, claims.sub, list, name, note).first<{ id: number }>();
      return Response.json({ id: row!.id, status: "pending" }, { status: 201 });
    }
  }

  // ---- invites ----
  if (path[0] === "invites" && path.length === 1) {
    const f = needFamily();
    if (method === "GET") {
      const { results } = await db.prepare(`SELECT code, expires_at AS expiresAt, uses, max_uses AS maxUses,
          (SELECT name FROM homes WHERE id = invites.home_id) AS homeName FROM invites
          WHERE family_id = ? AND revoked = 0 AND expires_at > datetime('now') AND uses < max_uses ORDER BY created_at DESC`).bind(f.id).all();
      return Response.json(results);
    }
    if (method === "POST") {
      ownerOnly(f);
      const b = await peek(req);
      const own = await db.prepare(`SELECT home_id FROM memberships WHERE user_id = ? AND family_id = ?`).bind(claims.sub, f.id).first<{ home_id: number | null }>();
      const homeId = b.homeId != null ? Number(b.homeId) : own?.home_id ?? (await db.prepare(`SELECT MIN(id) id FROM homes WHERE family_id = ?`).bind(f.id).first<{ id: number }>())?.id;
      const home = await db.prepare(`SELECT id, name FROM homes WHERE id = ? AND family_id = ?`).bind(homeId ?? -1, f.id).first<{ id: number; name: string }>();
      if (!home) throw new BadRequest("Pick a home of this family for the invite");
      const cfg = await appConfig(db);
      const days = Math.min(Math.max(Number(cfg.invite_days) || 7, 1), 60), uses = Math.min(Math.max(Number(cfg.invite_max_uses) || 5, 1), 50);
      const code = randomCode(8);
      await db.prepare(`INSERT INTO invites (code, family_id, home_id, created_by, expires_at, max_uses) VALUES (?, ?, ?, ?, ?, ?)`).bind(code, f.id, home.id, claims.sub, inHours(24 * days), uses).run();
      return Response.json({ code, link: `${origin}/?invite=${code}`, expiresInDays: days, maxUses: uses, familyName: f.name, homeName: home.name }, { status: 201 });
    }
  }
  if (path[0] === "invites" && path[1] && path.length === 2 && method === "DELETE") {
    const f = needFamily();
    ownerOnly(f);
    await db.prepare(`UPDATE invites SET revoked = 1 WHERE code = ? AND family_id = ?`).bind(path[1].toUpperCase(), f.id).run();
    return Response.json({ ok: true });
  }
  // an existing account joins another family
  if (path[0] === "invites" && path[2] === "accept" && method === "POST") {
    const inv = await inviteFor(db, path[1]);
    if (!inv) throw new HttpError(404, "This invite has expired or was already used. Ask for a new one.");
    const already = await db.prepare(`SELECT 1 FROM memberships WHERE user_id = ? AND family_id = ?`).bind(claims.sub, inv.family_id).first();
    if (!already) {
      await notInAFamily(db, claims.sub);
      if (inv.home_id == null) throw new HttpError(409, "That family has no home yet");
      await addMember(db, claims.sub, inv.family_id, inv.home_id, "member");
      await db.prepare(`UPDATE invites SET uses = uses + 1 WHERE code = ?`).bind(inv.code).run();
    }
    return Response.json(await session(env, claims.sub, inv.family_id));
  }

  return null;
}
