// Admin API (/api/admin/*): catalog of choices, category requests from families, families and
// people, app-wide configuration, and "open this family" master access. Only users with
// users.is_admin = 1 (set in the database) can call these.

import { randomToken, sha256Hex, type TokenClaims } from "./auth";
import { appConfig, HttpError, LISTS, session, type FamilyEnv } from "./family";
import { BadRequest } from "./resources";
import { notifyOthers } from "./push";

type Json = Record<string, unknown>;
const body = async (req: Request) => { try { return (await req.json()) as Json; } catch { throw new BadRequest("Body must be JSON"); } };
const inHours = (h: number) => new Date(Date.now() + h * 3600_000).toISOString().replace("T", " ").slice(0, 19);
const int = (v: unknown) => { const n = Number(v); if (!Number.isInteger(n)) throw new HttpError(404, "Not found"); return n; };
const cleanText = (v: unknown, what: string, max = 40) => {
  const t = String(v ?? "").trim().replace(/\s+/g, " ");
  if (!t || t.length > max) throw new BadRequest(`${what} is required (up to ${max} characters)`);
  return t;
};
const checkList = (v: unknown) => {
  const l = String(v ?? "");
  if (!(LISTS as readonly string[]).includes(l)) throw new BadRequest("Unknown list");
  return l;
};

const CONFIG_KEYS: Record<string, (v: string) => string> = {
  signup_open: (v) => (v === "0" || v === "false" ? "0" : "1"),
  invite_days: (v) => String(Math.min(Math.max(Math.round(Number(v)) || 7, 1), 60)),
  invite_max_uses: (v) => String(Math.min(Math.max(Math.round(Number(v)) || 5, 1), 50)),
  max_families_per_user: (v) => String(Math.min(Math.max(Math.round(Number(v)) || 10, 1), 50)),
  announcement: (v) => v.trim().slice(0, 300),
};

export async function adminRoutes(req: Request, env: FamilyEnv & { FCM_SERVICE_ACCOUNT?: string }, ctx: ExecutionContext,
                                  path: string[], claims: TokenClaims): Promise<Response | null> {
  if (path[0] !== "admin") return null;
  const db = env.DB;
  const me = await db.prepare(`SELECT is_admin FROM users WHERE id = ?`).bind(claims.sub).first<{ is_admin: number }>();
  if (!me?.is_admin) throw new HttpError(403, "Admins only");
  const method = req.method;
  const url = new URL(req.url);
  const [, what, id, action] = path;

  // ---- dashboard numbers ----
  if (what === "overview" && method === "GET") {
    const r = await db.batch([
      db.prepare(`SELECT COUNT(*) n FROM families`), db.prepare(`SELECT COUNT(*) n FROM users`),
      db.prepare(`SELECT COUNT(*) n FROM category_requests WHERE status = 'pending'`),
      db.prepare(`SELECT COUNT(*) n FROM users WHERE created_at > datetime('now', '-7 days')`),
    ]);
    const n = (i: number) => (r[i].results[0] as { n: number }).n;
    return Response.json({ families: n(0), users: n(1), pendingRequests: n(2), newUsersThisWeek: n(3) });
  }

  // ---- catalog ----
  if (what === "catalog") {
    if (method === "GET" && !id) {
      const list = url.searchParams.get("list");
      const { results } = await db.prepare(`SELECT c.id, c.list, c.name, c.family_id AS familyId, f.name AS familyName, c.active, c.sort,
          (SELECT COUNT(*) FROM setup_items s WHERE c.list = 'setup_categories' AND s.category = c.name) +
          (SELECT COUNT(*) FROM household_expenses h WHERE c.list = 'household_categories' AND h.category = c.name) +
          (SELECT COUNT(*) FROM bills b WHERE c.list = 'bill_kinds' AND b.kind = c.name) +
          (SELECT COUNT(*) FROM setup_items s2 WHERE c.list = 'setup_sources' AND s2.bought_by = c.name) AS used
          FROM catalog c LEFT JOIN families f ON f.id = c.family_id ${list ? "WHERE c.list = ?" : ""}
          ORDER BY c.list, c.family_id IS NOT NULL, c.sort, c.name COLLATE NOCASE`).bind(...(list ? [list] : [])).all();
      return Response.json(results);
    }
    if (method === "POST" && !id) {
      const b = await body(req);
      const familyId = b.familyId == null || b.familyId === "" ? null : int(b.familyId);
      const row = await db.prepare(`INSERT INTO catalog (list, name, family_id, sort) VALUES (?, ?, ?, ?) RETURNING id`)
        .bind(checkList(b.list), cleanText(b.name, "Name"), familyId, Number(b.sort) || 100).first<{ id: number }>();
      return Response.json({ id: row!.id }, { status: 201 });
    }
    if (method === "PUT" && id) {
      const b = await body(req);
      const sets: string[] = [], vals: unknown[] = [];
      if (b.name !== undefined) { sets.push("name = ?"); vals.push(cleanText(b.name, "Name")); }
      if (b.active !== undefined) { sets.push("active = ?"); vals.push(b.active ? 1 : 0); }
      if (b.sort !== undefined) { sets.push("sort = ?"); vals.push(Number(b.sort) || 100); }
      if (b.familyId !== undefined) { sets.push("family_id = ?"); vals.push(b.familyId == null || b.familyId === "" ? null : int(b.familyId)); }
      if (!sets.length) throw new BadRequest("Nothing to update");
      const before = await db.prepare(`SELECT list, name FROM catalog WHERE id = ?`).bind(int(id)).first<{ list: string; name: string }>();
      if (!before) throw new HttpError(404, "Not found");
      await db.prepare(`UPDATE catalog SET ${sets.join(", ")} WHERE id = ?`).bind(...vals, int(id)).run();
      // renaming a choice renames it everywhere it was used
      if (b.name !== undefined && b.renameExisting && before.name !== b.name) {
        const n = cleanText(b.name, "Name");
        const col = { setup_categories: ["setup_items", "category"], household_categories: ["household_expenses", "category"],
          bill_kinds: ["bills", "kind"], setup_sources: ["setup_items", "bought_by"] }[before.list as typeof LISTS[number]];
        if (col) await db.prepare(`UPDATE ${col[0]} SET ${col[1]} = ? WHERE ${col[1]} = ?`).bind(n, before.name).run();
      }
      return Response.json({ ok: true });
    }
    if (method === "DELETE" && id) {
      await db.prepare(`DELETE FROM catalog WHERE id = ?`).bind(int(id)).run();
      return Response.json({ ok: true });
    }
  }

  // ---- category requests ----
  if (what === "requests") {
    if (method === "GET" && !id) {
      const status = url.searchParams.get("status") ?? "pending";
      const { results } = await db.prepare(`SELECT r.id, r.list, r.name, r.note, r.status, r.scope, r.admin_note AS adminNote,
          r.created_at AS createdAt, r.decided_at AS decidedAt, f.id AS familyId, f.name AS familyName, u.display_name AS requestedBy
          FROM category_requests r JOIN families f ON f.id = r.family_id JOIN users u ON u.id = r.user_id
          WHERE (? = 'all' OR r.status = ?) ORDER BY r.status = 'pending' DESC, r.id DESC LIMIT 200`).bind(status, status).all();
      return Response.json(results);
    }
    if (method === "POST" && id && (action === "approve" || action === "reject")) {
      const b = await body(req);
      const r = await db.prepare(`SELECT * FROM category_requests WHERE id = ?`).bind(int(id))
        .first<{ id: number; family_id: number; list: string; name: string; status: string }>();
      if (!r) throw new HttpError(404, "Not found");
      if (r.status !== "pending") throw new BadRequest(`This request was already ${r.status}`);
      const note = b.adminNote == null ? null : String(b.adminNote).trim().slice(0, 200) || null;
      let summary: string;
      if (action === "approve") {
        const scope = b.scope === "family" ? "family" : "global";
        const name = b.name ? cleanText(b.name, "Name") : r.name; // the admin may tidy the wording
        await db.prepare(`INSERT OR IGNORE INTO catalog (list, name, family_id) VALUES (?, ?, ?)`).bind(r.list, name, scope === "family" ? r.family_id : null).run();
        await db.prepare(`UPDATE catalog SET active = 1 WHERE list = ? AND lower(name) = lower(?) AND IFNULL(family_id, 0) = ?`)
          .bind(r.list, name, scope === "family" ? r.family_id : 0).run();
        await db.prepare(`UPDATE category_requests SET status = 'approved', scope = ?, name = ?, admin_note = ?, decided_by = ?, decided_at = datetime('now') WHERE id = ?`)
          .bind(scope, name, note, claims.sub, r.id).run();
        summary = `"${name}" was approved and can now be picked${note ? ` – ${note}` : ""}`;
      } else {
        await db.prepare(`UPDATE category_requests SET status = 'rejected', admin_note = ?, decided_by = ?, decided_at = datetime('now') WHERE id = ?`)
          .bind(note, claims.sub, r.id).run();
        summary = `"${r.name}" wasn't approved${note ? ` – ${note}` : ""}`;
      }
      // tell the family (activity feed + push)
      await db.prepare(`INSERT INTO activity (family_id, user_id, actor, action, resource, record_id, summary) VALUES (?, NULL, 'Admin', 'updated', 'category_requests', ?, ?)`)
        .bind(r.family_id, r.id, summary).run();
      ctx.waitUntil(notifyOthers(db, env.FCM_SERVICE_ACCOUNT, r.family_id, -1, "Home expenses", summary, url.origin + "/").catch(() => {}));
      return Response.json({ ok: true });
    }
  }

  // ---- families ----
  if (what === "families") {
    if (method === "GET" && !id) {
      const q = `%${(url.searchParams.get("q") ?? "").toLowerCase()}%`;
      const { results } = await db.prepare(`SELECT f.id, f.name, f.created_at AS createdAt,
          (SELECT COUNT(*) FROM memberships m WHERE m.family_id = f.id) AS members,
          (SELECT u.display_name FROM memberships m JOIN users u ON u.id = m.user_id WHERE m.family_id = f.id AND m.role = 'owner' LIMIT 1) AS owner,
          (SELECT COUNT(*) FROM homes h WHERE h.family_id = f.id) AS homes,
          (SELECT MAX(created_at) FROM activity a WHERE a.family_id = f.id) AS lastActivity
          FROM families f WHERE lower(f.name) LIKE ? ORDER BY f.id DESC LIMIT 500`).bind(q).all();
      return Response.json(results);
    }
    if (method === "GET" && id && !action) {
      const f = await db.prepare(`SELECT id, name, created_at AS createdAt FROM families WHERE id = ?`).bind(int(id)).first();
      if (!f) throw new HttpError(404, "Not found");
      const { results: members } = await db.prepare(`SELECT u.id AS userId, u.display_name AS name, u.username, u.email, m.role, m.income_share AS share, u.disabled, h.name AS home
          FROM memberships m JOIN users u ON u.id = m.user_id LEFT JOIN homes h ON h.id = m.home_id WHERE m.family_id = ? ORDER BY m.role = 'owner' DESC, m.joined_at`).bind(int(id)).all();
      const counts = await db.prepare(`SELECT (SELECT COUNT(*) FROM setup_items WHERE family_id = ?1) setup, (SELECT COUNT(*) FROM rental_payments WHERE family_id = ?1) rental,
          (SELECT COUNT(*) FROM bills WHERE family_id = ?1) bills, (SELECT COUNT(*) FROM household_expenses WHERE family_id = ?1) household,
          (SELECT COUNT(*) FROM helper_payments WHERE family_id = ?1) helpers`).bind(int(id)).first();
      return Response.json({ ...f, members, counts });
    }
    if (method === "PUT" && id && !action) {
      const b = await body(req);
      await db.prepare(`UPDATE families SET name = ? WHERE id = ?`).bind(cleanText(b.name, "Family name", 60), int(id)).run();
      return Response.json({ ok: true });
    }
    // master access: a session working inside that family, used by the main app
    if (method === "POST" && id && action === "open") return Response.json(await session(env, claims.sub, int(id)));
    if (method === "PUT" && id && action === "members" && path[4]) {
      const b = await body(req);
      if (b.role !== "owner" && b.role !== "member") throw new BadRequest("role must be owner or member");
      await db.prepare(`UPDATE memberships SET role = ? WHERE family_id = ? AND user_id = ?`).bind(b.role, int(id), int(path[4])).run();
      return Response.json({ ok: true });
    }
    if (method === "DELETE" && id && action === "members" && path[4]) {
      await db.prepare(`DELETE FROM memberships WHERE family_id = ? AND user_id = ?`).bind(int(id), int(path[4])).run();
      return Response.json({ ok: true });
    }
  }

  // ---- people ----
  if (what === "users") {
    if (method === "GET" && !id) {
      const q = `%${(url.searchParams.get("q") ?? "").toLowerCase()}%`;
      const { results } = await db.prepare(`SELECT u.id, u.username, u.display_name AS name, u.email, u.is_admin AS isAdmin, u.disabled, u.created_at AS createdAt,
          (SELECT group_concat(f.name, ', ') FROM memberships m JOIN families f ON f.id = m.family_id WHERE m.user_id = u.id) AS families
          FROM users u WHERE lower(u.username) LIKE ?1 OR lower(u.display_name) LIKE ?1 OR lower(IFNULL(u.email, '')) LIKE ?1
          ORDER BY u.id DESC LIMIT 500`).bind(q).all();
      return Response.json(results);
    }
    if (method === "PUT" && id && !action) {
      const b = await body(req);
      const target = int(id);
      if (target === claims.sub && (b.isAdmin === false || b.disabled === true)) throw new BadRequest("You can't remove your own admin access or disable yourself");
      const sets: string[] = [], vals: unknown[] = [];
      if (b.isAdmin !== undefined) { sets.push("is_admin = ?"); vals.push(b.isAdmin ? 1 : 0); }
      if (b.disabled !== undefined) { sets.push("disabled = ?"); vals.push(b.disabled ? 1 : 0); }
      if (b.name !== undefined) { sets.push("display_name = ?"); vals.push(cleanText(b.name, "Name")); }
      if (!sets.length) throw new BadRequest("Nothing to update");
      await db.prepare(`UPDATE users SET ${sets.join(", ")} WHERE id = ?`).bind(...vals, target).run();
      return Response.json({ ok: true });
    }
    if (method === "POST" && id && action === "reset-link") {
      const token = randomToken();
      await db.prepare(`INSERT INTO password_resets (token_hash, user_id, created_by, expires_at) VALUES (?, ?, ?, ?)`)
        .bind(await sha256Hex(token), int(id), claims.sub, inHours(24)).run();
      return Response.json({ link: `${url.origin}/?reset=${encodeURIComponent(token)}`, expiresInHours: 24 });
    }
  }

  // ---- app-wide configuration ----
  if (what === "config") {
    if (method === "GET") return Response.json(await appConfig(db));
    if (method === "PUT") {
      const b = await body(req);
      const stmts = Object.entries(b).filter(([k]) => k in CONFIG_KEYS).map(([k, v]) =>
        db.prepare(`INSERT INTO app_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value`).bind(k, CONFIG_KEYS[k](String(v ?? ""))));
      if (stmts.length) await db.batch(stmts);
      return Response.json(await appConfig(db));
    }
  }

  throw new HttpError(404, "Not found");
}
