import { verifyToken, type TokenClaims } from "./auth";
import { BadRequest, cleanBody, RESOURCES } from "./resources";
import { buildFamilySummary, buildSummary } from "./summary";
import { describe } from "./activity";
import { notifyFamily, notifyOthers } from "./push";
import { agreementOf, dueFor, loadTerms, monthsBetween, monthsOrRecent, rentalsWithCycles, runReminders, syncHelperSchedule, syncHomeAddress, syncRentSchedule, todayIST, type Term } from "./schedule";
import { accountRoutes, currentFamily, HttpError, publicRoutes, type FamilyEnv, type FamilyRef } from "./family";
import { adminRoutes } from "./admin";

export interface Env extends FamilyEnv {
  ASSETS: Fetcher;
  FCM_SERVICE_ACCOUNT?: string; // Firebase service-account JSON; push is skipped without it
}

// Auth is a bearer token (no cookies), so allowing any origin is safe and lets the
// Flutter dev server and the Android app call the API.
const CORS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET,POST,PUT,DELETE,OPTIONS",
  "Access-Control-Allow-Headers": "Authorization,Content-Type,X-Home,X-Device",
  "Access-Control-Max-Age": "86400",
};

const json = (data: unknown, status = 200) => Response.json(data, { status });
const fail = (status: number, error: string) => json({ error }, status);

async function body(req: Request): Promise<unknown> {
  try {
    return await req.json();
  } catch {
    throw new BadRequest("Body must be JSON");
  }
}

type Row = Record<string, unknown>;
const UNTOUCHED = `status = 'TO PAY' AND amount_paid IS NULL AND paid_on IS NULL AND paid_by IS NULL AND notes IS NULL`;

/**
 * Which home a request works in: the X-Home header (or ?home=) if it names a home of this family,
 * "family" for family-level entries, otherwise the person's own home. Everyone in the family can
 * look at every home; only its members (and the head of the family / admins) can change it.
 */
interface Scope { home: number | null; own: number | null; canEdit: boolean; familyLevel: boolean }
async function resolveScope(req: Request, db: D1Database, claims: TokenClaims, family: FamilyRef): Promise<Scope> {
  const asked = req.headers.get("X-Home") ?? new URL(req.url).searchParams.get("home");
  const mine = await db.prepare(`SELECT home_id FROM memberships WHERE user_id = ? AND family_id = ?`).bind(claims.sub, family.id).first<{ home_id: number | null }>();
  const firstHome = await db.prepare(`SELECT MIN(id) id FROM homes WHERE family_id = ?`).bind(family.id).first<{ id: number | null }>();
  const own = mine?.home_id ?? (family.role === "admin" ? firstHome?.id ?? null : null);
  const boss = family.role === "owner" || family.role === "admin";
  if (asked === "family") return { home: null, own, canEdit: true, familyLevel: true };
  if (asked && Number.isInteger(Number(asked))) {
    const ok = await db.prepare(`SELECT 1 FROM homes WHERE id = ? AND family_id = ?`).bind(Number(asked), family.id).first();
    if (!ok) throw new HttpError(404, "That home isn't in this family");
    const home = Number(asked);
    return { home, own, canEdit: boss || home === own, familyLevel: false };
  }
  return { home: own, own, canEdit: own != null, familyLevel: false };
}

/** A rental_id in a request must be one of this home's rentals. */
async function checkRental(db: D1Database, home: number, data: Row) {
  if (data.rental_id == null) return;
  const ok = await db.prepare(`SELECT 1 FROM rentals WHERE id = ? AND home_id = ?`).bind(data.rental_id, home).first();
  if (!ok) throw new BadRequest("That rental isn't in this home");
}

/** A rent period must have a sensible range and not overlap another period of the same rental. */
async function checkTerm(db: D1Database, home: number, t: Row, id: number | null) {
  const start = String(t.start_date), end = String(t.end_date), due = Number(t.due_day);
  if (start > end) throw new BadRequest("The end date must be after the start date");
  if (!(due >= 1 && due <= 28)) throw new BadRequest("Pay-by day must be between 1 and 28");
  const clash = await db.prepare(`SELECT start_date, end_date FROM rent_terms WHERE home_id = ? AND id != ? AND rental_id IS ? AND start_date <= ? AND end_date >= ?`)
    .bind(home, id ?? -1, t.rental_id ?? null, end, start).first<Term>();
  if (clash) throw new BadRequest(`Overlaps this rental's period ${clash.start_date} – ${clash.end_date}`);
}

/** After a write: keep schedules in step, log it to the feed, push it to the home's other members. */
async function record(req: Request, env: Env, ctx: ExecutionContext, claims: TokenClaims, fam: number, home: number | null,
                      action: "added" | "updated" | "deleted", resource: string, before: Row | null, after: Row | null) {
  if (home != null) {
    // Helper payments are linked by role name: keep history when a helper is renamed or removed.
    if (resource === "helpers" && action === "updated" && before && after && before.role !== after.role) {
      await env.DB.batch([
        env.DB.prepare(`DELETE FROM helper_payments WHERE home_id = ? AND role = ? AND ${UNTOUCHED}
          AND month IN (SELECT month FROM helper_payments WHERE home_id = ? AND role = ?)`).bind(home, after.role, home, before.role),
        env.DB.prepare(`UPDATE OR IGNORE helper_payments SET role = ?, updated_at = datetime('now') WHERE home_id = ? AND role = ?`).bind(after.role, home, before.role),
      ]);
    }
    if (resource === "helpers" && action === "deleted" && before) {
      await env.DB.prepare(`DELETE FROM helper_payments WHERE home_id = ? AND role = ? AND ${UNTOUCHED}`).bind(home, before.role).run();
    }
    if (resource === "rent_terms" || resource === "helpers" || resource === "rentals") {
      await syncRentSchedule(env.DB, fam, home);
      await syncHelperSchedule(env.DB, fam, home);
    }
    // the current rental's address is the home's address (and the rental that's current can change with its dates)
    if (resource === "rentals" || resource === "rent_terms") await syncHomeAddress(env.DB, home, "rental");
  }
  const summary = describe(claims.name, action, resource, before, after);
  if (!summary) return;
  const id = (after ?? before)?.id ?? null;
  await env.DB.prepare(`INSERT INTO activity (family_id, home_id, user_id, actor, action, resource, record_id, summary) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`)
    .bind(fam, home, claims.sub, claims.name, action, resource, id, home == null ? `${summary} (family)` : summary).run();
  const link = new URL(req.url).origin + "/";
  const device = req.headers.get("X-Device"); // this device's push token: it isn't told about its own change
  if (home != null) {
    ctx.waitUntil(notifyOthers(env.DB, env.FCM_SERVICE_ACCOUNT, home, device, "Home expenses", summary, link).catch((e) => console.error("push failed", e)));
  } else {
    // family-level entry: tell every home
    ctx.waitUntil(notifyFamily(env.DB, env.FCM_SERVICE_ACCOUNT, fam, device, "Family expenses", summary, link).catch((e) => console.error("push failed", e)));
  }
}

async function handleApi(req: Request, env: Env, ctx: ExecutionContext, path: string[]): Promise<Response> {
  const method = req.method;
  if (!env.JWT_SECRET) return fail(500, "Server is missing JWT_SECRET");
  if (path[0] === "health") return json({ ok: true });

  // ---- sign in / sign up / join / reset (no token) ----
  const pub = await publicRoutes(req, env, path);
  if (pub) return pub;

  // ---- everything else needs a valid token ----
  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  const claims: TokenClaims | null = token ? await verifyToken(token, env.JWT_SECRET) : null;
  if (!claims) return fail(401, "Please sign in again");
  const family: FamilyRef | null = await currentFamily(env.DB, claims);

  // ---- my account, the family, its homes and members, invites ----
  const acct = await accountRoutes(req, env, path, claims, family);
  if (acct) return acct;

  // ---- admin site (admins only) ----
  const adm = await adminRoutes(req, env, ctx, path, claims);
  if (adm) return adm;

  // Register / unregister this device for push notifications (per person)
  if (path[0] === "push") {
    const b = (await body(req)) as { token?: string; platform?: string };
    const pushToken = String(b.token ?? "");
    if (!pushToken) throw new BadRequest("token is required");
    if (method === "POST") {
      if (b.platform !== "android" && b.platform !== "web") throw new BadRequest("platform must be android or web");
      await env.DB.prepare(`INSERT INTO push_tokens (token, user_id, platform) VALUES (?, ?, ?)
        ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id`).bind(pushToken, claims.sub, b.platform).run();
      return json({ ok: true });
    }
    if (method === "DELETE") {
      await env.DB.prepare(`DELETE FROM push_tokens WHERE token = ? AND user_id = ?`).bind(pushToken, claims.sub).run();
      return json({ ok: true });
    }
  }

  // ---- from here on, everything is inside the family, and usually one of its homes ----
  if (!family) return fail(409, "You're not in a family yet – create one or join with an invite");
  const fam = family.id;
  const scope = await resolveScope(req, env.DB, claims, family);
  const needHome = () => {
    if (scope.home == null) throw new BadRequest(scope.familyLevel ? "Pick a home for this" : "You're not in a home yet – ask the head of the family to add you to one");
    return scope.home;
  };
  const q = new URL(req.url).searchParams;
  const rangeOf = () => {
    const from = q.get("from"), to = q.get("to");
    const ok = (d: string | null) => d && /^\d{4}-\d{2}-\d{2}$/.test(d);
    return ok(from) && ok(to) ? { from: from!, to: to! } : null;
  };

  if (path[0] === "summary" && method === "GET") {
    if (scope.familyLevel) return json(await buildFamilySummary(env.DB, fam, rangeOf()));
    return json(await buildSummary(env.DB, fam, needHome(), rangeOf()));
  }

  // Activity feed for the home being viewed (or the family-level feed); unread counts only my own home
  if (path[0] === "activity" && path.length === 1 && method === "GET") {
    const limit = Math.min(Number(q.get("limit")) || 50, 200);
    const read = await env.DB.prepare(`SELECT last_read_id FROM activity_reads WHERE user_id = ? AND family_id = ?`).bind(claims.sub, fam).first<{ last_read_id: number }>();
    const lastRead = read?.last_read_id ?? 0;
    const where = scope.familyLevel ? "home_id IS NULL" : "home_id = ?";
    const items = await env.DB.prepare(`SELECT id, actor, action, resource, record_id, summary, created_at FROM activity
        WHERE family_id = ? AND ${where} ORDER BY id DESC LIMIT ?`).bind(...(scope.familyLevel ? [fam, limit] : [fam, scope.home, limit])).all();
    const unread = await env.DB.prepare(`SELECT COUNT(*) n FROM activity WHERE family_id = ? AND (home_id = ? OR home_id IS NULL)
        AND id > ? AND (user_id IS NULL OR user_id != ?)`).bind(fam, scope.own, lastRead, claims.sub).first<{ n: number }>();
    return json({ items: items.results, unread: unread?.n ?? 0, lastReadId: lastRead });
  }
  if (path[0] === "activity" && path[1] === "read" && method === "POST") {
    const b = (await body(req)) as { lastId?: number };
    await env.DB.prepare(`INSERT INTO activity_reads (user_id, family_id, last_read_id) VALUES (?, ?, ?)
      ON CONFLICT(user_id, family_id) DO UPDATE SET last_read_id = MAX(last_read_id, excluded.last_read_id)`).bind(claims.sub, fam, Number(b.lastId) || 0).run();
    return json({ ok: true });
  }

  // Income shares inside a home (the home's fair split)
  if (path[0] === "people" && !scope.familyLevel) {
    const home = needHome();
    if (method === "GET") {
      const { results } = await env.DB.prepare(`SELECT u.display_name AS name, m.income_share AS share FROM memberships m JOIN users u ON u.id = m.user_id
          WHERE m.home_id = ? ORDER BY m.income_share DESC, u.id`).bind(home).all();
      return json(results);
    }
    if (method === "PUT") {
      if (!scope.canEdit) throw new HttpError(403, "Only this home's members can change its shares");
      const b = (await body(req)) as Record<string, unknown>;
      const shares = Object.entries(b).map(([name, v]) => [name, Number(v)] as const);
      if (shares.some(([, v]) => !Number.isFinite(v) || v < 0 || v > 1)) throw new BadRequest("Shares must be between 0 and 1");
      if (Math.abs(shares.reduce((a, [, v]) => a + v, 0) - 1) > 0.0001) throw new BadRequest("Shares must add up to 100%");
      await env.DB.batch(shares.map(([name, v]) => env.DB.prepare(`UPDATE memberships SET income_share = ?
          WHERE home_id = ? AND user_id IN (SELECT id FROM users WHERE display_name = ?)`).bind(v, home, name)));
      return json({ ok: true });
    }
  }

  // Kept for older app versions (their Rent screen reads monthly_rent from here).
  if (path[0] === "settings" && method === "GET") {
    const home = needHome();
    const terms = await loadTerms(env.DB, home);
    const ag = agreementOf(terms);
    const current = terms.find((t) => t.start_date <= todayIST() && todayIST() <= t.end_date) ?? terms[0];
    return json({
      ...(current ? { monthly_rent: String(current.monthly_rent) } : {}),
      ...(ag ? { agreement_start: ag.start, agreement_end: ag.end } : {}),
    });
  }

  // The home's rentals and months for pickers (the family view gets the 12 months around today)
  if (path[0] === "agreement" && method === "GET") {
    if (scope.familyLevel) return json({ start: null, end: null, months: monthsOrRecent(null), terms: [], rentals: [], currentRentalId: null });
    const home = needHome();
    const [terms, { rentals, currentRentalId }] = await Promise.all([loadTerms(env.DB, home), rentalsWithCycles(env.DB, home)]);
    const current = rentals.find((h) => h.id === currentRentalId) ?? null;
    const all = agreementOf(terms);
    const today = todayIST();
    const months = all ? monthsBetween(all.start < today ? all.start : today, all.end > today ? all.end : today) : monthsOrRecent(null);
    return json({
      start: current?.start ?? all?.start ?? null, end: current?.end ?? all?.end ?? null,
      months, terms: terms.filter((t) => current == null || t.rental_id === current.id),
      rentals, currentRentalId,
      // older app versions call rented places "homes"
      homes: rentals, currentHomeId: currentRentalId,
    });
  }
  if (path[0] === "due" && method === "GET") return json(await dueFor(env.DB, needHome(), q.get("month") ?? todayIST().slice(0, 7)));

  // ---- generic CRUD: /api/<resource>[/<id>], limited to the home (or family-level entries) ----
  const res = RESOURCES[path[0]];
  if (res && path.length <= 2) {
    if (scope.familyLevel && !res.familyLevel) throw new BadRequest("That belongs to a home – pick one");
    const home = scope.familyLevel ? null : needHome();
    const homeWhere = home == null ? "home_id IS NULL" : "home_id = ?";
    const homeArgs = home == null ? [] : [home];
    const id = path[1] ? Number(path[1]) : null;
    if (path[1] && !Number.isInteger(id)) return fail(404, "Not found");
    const mustEdit = () => { if (!scope.canEdit) throw new HttpError(403, "You can only change your own home – this one belongs to other members"); };

    if (method === "GET" && id === null) {
      const month = q.get("month"), rental = q.get("rental");
      const where: string[] = ["family_id = ?", homeWhere], args: unknown[] = [fam, ...homeArgs];
      if (month && res.monthColumn) { where.push(`${res.monthColumn} = ?`); args.push(month); }
      if (rental && res.rentalColumn) {
        if (rental === "none") where.push(`${res.rentalColumn} IS NULL`);
        else { where.push(`${res.rentalColumn} = ?`); args.push(Number(rental)); }
      }
      const { results } = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE ${where.join(" AND ")} ORDER BY ${res.orderBy}`).bind(...args).all();
      return json(results);
    }
    if (method === "GET" && id !== null) {
      const row = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ? AND ${homeWhere}`).bind(id, fam, ...homeArgs).first();
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "POST" && id === null) {
      mustEdit();
      const data = cleanBody(res, await body(req), true);
      if (home != null) await checkRental(env.DB, home, data);
      if (path[0] === "rent_terms") await checkTerm(env.DB, home!, data, null);
      if (path[0] === "setup_items" && data.purchase_date == null && (data.status === "ORDERED" || data.status === "RECEIVED")) data.purchase_date = todayIST();
      if (path[0] === "settlements" && data.from_name === data.to_name) throw new BadRequest("Pick two different people");
      // a rented place is shown as the home's address; the stored nickname is just a fallback label
      if (path[0] === "rentals" && !data.nickname) data.nickname = String(data.address_line ?? data.area ?? "Rented place");
      const cols = Object.keys(data);
      const row = await env.DB.prepare(`INSERT INTO ${res.table} (family_id, home_id, ${cols.join(",")}) VALUES (?, ?, ${cols.map(() => "?").join(",")}) RETURNING *`)
        .bind(fam, home, ...cols.map((c) => data[c])).first<Row>();
      await record(req, env, ctx, claims, fam, home, "added", path[0], null, row);
      return json(row, 201);
    }
    if (method === "PUT" && id !== null) {
      mustEdit();
      const data = cleanBody(res, await body(req), false);
      if (!Object.keys(data).length) throw new BadRequest("Nothing to update");
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ? AND ${homeWhere}`).bind(id, fam, ...homeArgs).first<Row>();
      if (!before) return fail(404, "Not found");
      if (home != null) await checkRental(env.DB, home, data);
      if (path[0] === "rent_terms") await checkTerm(env.DB, home!, { ...before, ...data }, id);
      // the day an item was ordered / received is when it was bought (for period summaries)
      if (path[0] === "setup_items" && !("purchase_date" in data) && before.purchase_date == null
          && (data.status === "ORDERED" || data.status === "RECEIVED") && data.status !== before.status) data.purchase_date = todayIST();
      const cols = Object.keys(data);
      const row = await env.DB.prepare(`UPDATE ${res.table} SET ${cols.map((c) => `${c} = ?`).join(", ")}, updated_at = datetime('now')
          WHERE id = ? AND family_id = ? AND ${homeWhere} RETURNING *`).bind(...cols.map((c) => data[c]), id, fam, ...homeArgs).first<Row>();
      if (row) await record(req, env, ctx, claims, fam, home, "updated", path[0], before, row);
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "DELETE" && id !== null) {
      mustEdit();
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ? AND ${homeWhere}`).bind(id, fam, ...homeArgs).first<Row>();
      if (!before) return fail(404, "Not found");
      await env.DB.prepare(`DELETE FROM ${res.table} WHERE id = ? AND family_id = ? AND ${homeWhere}`).bind(id, fam, ...homeArgs).run();
      await record(req, env, ctx, claims, fam, home, "deleted", path[0], before, null);
      return json({ ok: true });
    }
  }
  return fail(404, "Not found");
}

function withCors(res: Response): Response {
  const out = new Response(res.body, res);
  for (const [k, v] of Object.entries(CORS)) out.headers.set(k, v);
  out.headers.set("Cache-Control", "no-store"); // API data is never cached – a refresh always shows the latest
  return out;
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (!url.pathname.startsWith("/api/")) return env.ASSETS.fetch(req); // the Flutter website (+ /admin)
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    try {
      return withCors(await handleApi(req, env, ctx, url.pathname.slice(5).split("/").filter(Boolean)));
    } catch (e) {
      if (e instanceof BadRequest) return withCors(fail(400, e.message));
      if (e instanceof HttpError) return withCors(fail(e.status, e.message));
      const msg = e instanceof Error ? e.message : String(e);
      if (msg.includes("CHECK constraint")) return withCors(fail(400, "One of the values isn't allowed (check status / type / kind)"));
      if (msg.includes("UNIQUE constraint")) return withCors(fail(409, "That entry already exists"));
      console.error(e);
      return withCors(fail(500, "Something went wrong"));
    }
  },
  // Daily at 09:00 IST (cron in wrangler.jsonc): payment reminders for every home
  async scheduled(event: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(runReminders(env.DB, env.FCM_SERVICE_ACCOUNT, new Date(event.scheduledTime)).then((r) => console.log("reminders", JSON.stringify(r))));
  },
} satisfies ExportedHandler<Env>;
