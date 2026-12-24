import { verifyToken, type TokenClaims } from "./auth";
import { BadRequest, cleanBody, RESOURCES } from "./resources";
import { buildSummary } from "./summary";
import { describe } from "./activity";
import { notifyOthers } from "./push";
import { agreementOf, dueFor, homesWithCycles, loadTerms, monthsBetween, monthsOrRecent, runReminders, syncHelperSchedule, syncRentSchedule, todayIST, type Term } from "./schedule";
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
  "Access-Control-Allow-Headers": "Authorization,Content-Type",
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

/** A home_id in a request must be one of this family's homes. */
async function checkHome(db: D1Database, fam: number, data: Row) {
  if (data.home_id == null) return;
  const ok = await db.prepare(`SELECT 1 FROM homes WHERE id = ? AND family_id = ?`).bind(data.home_id, fam).first();
  if (!ok) throw new BadRequest("That home isn't in this family");
}
const UNTOUCHED = `status = 'TO PAY' AND amount_paid IS NULL AND paid_on IS NULL AND paid_by IS NULL AND notes IS NULL`;

/** A rent period must have a sensible range and not overlap another period of the same family. */
async function checkTerm(db: D1Database, fam: number, t: Row, id: number | null) {
  const start = String(t.start_date), end = String(t.end_date), due = Number(t.due_day);
  if (start > end) throw new BadRequest("The end date must be after the start date");
  if (!(due >= 1 && due <= 28)) throw new BadRequest("Pay-by day must be between 1 and 28");
  const clash = await db.prepare(`SELECT start_date, end_date FROM rent_terms WHERE family_id = ? AND id != ? AND home_id IS ? AND start_date <= ? AND end_date >= ?`)
    .bind(fam, id ?? -1, t.home_id ?? null, end, start).first<Term>();
  if (clash) throw new BadRequest(`Overlaps this home's rent period ${clash.start_date} – ${clash.end_date}`);
}

/** After a write: keep schedules in step, log it to the family's feed, push it to the other members. */
async function record(req: Request, env: Env, ctx: ExecutionContext, claims: TokenClaims, fam: number,
                      action: "added" | "updated" | "deleted", resource: string, before: Row | null, after: Row | null) {
  // Helper payments are linked by role name: keep history when a helper is renamed or removed.
  if (resource === "helpers" && action === "updated" && before && after && before.role !== after.role) {
    await env.DB.batch([
      env.DB.prepare(`DELETE FROM helper_payments WHERE family_id = ? AND role = ? AND ${UNTOUCHED}
        AND month IN (SELECT month FROM helper_payments WHERE family_id = ? AND role = ?)`).bind(fam, after.role, fam, before.role),
      env.DB.prepare(`UPDATE OR IGNORE helper_payments SET role = ?, updated_at = datetime('now') WHERE family_id = ? AND role = ?`).bind(after.role, fam, before.role),
    ]);
  }
  if (resource === "helpers" && action === "deleted" && before) {
    await env.DB.prepare(`DELETE FROM helper_payments WHERE family_id = ? AND role = ? AND ${UNTOUCHED}`).bind(fam, before.role).run();
  }
  if (resource === "rent_terms" || resource === "helpers") {
    await syncRentSchedule(env.DB, fam);
    await syncHelperSchedule(env.DB, fam);
  }
  const summary = describe(claims.name, action, resource, before, after);
  if (!summary) return;
  const id = (after ?? before)?.id ?? null;
  await env.DB.prepare(`INSERT INTO activity (family_id, user_id, actor, action, resource, record_id, summary) VALUES (?, ?, ?, ?, ?, ?, ?)`)
    .bind(fam, claims.sub, claims.name, action, resource, id, summary).run();
  ctx.waitUntil(notifyOthers(env.DB, env.FCM_SERVICE_ACCOUNT, fam, claims.sub, "Home expenses", summary, new URL(req.url).origin + "/")
    .catch((e) => console.error("push failed", e)));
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

  // ---- my account, my families, members, invites ----
  const acct = await accountRoutes(req, env, path, claims, family);
  if (acct) return acct;

  // ---- admin site (admins only) ----
  const adm = await adminRoutes(req, env, ctx, path, claims);
  if (adm) return adm;

  // Register / unregister this device for push notifications (per person, any family)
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

  // ---- from here on, everything is inside the current family ----
  if (!family) return fail(409, "You're not in a family yet – create one or join with an invite");
  const fam = family.id;

  if (path[0] === "summary" && method === "GET") {
    const q = new URL(req.url).searchParams;
    const from = q.get("from"), to = q.get("to");
    const ok = (d: string | null) => d && /^\d{4}-\d{2}-\d{2}$/.test(d);
    return json(await buildSummary(env.DB, fam, ok(from) && ok(to) ? { from: from!, to: to! } : null));
  }

  // Activity feed: newest first; "unread" = newer than my read marker and done by someone else
  if (path[0] === "activity" && path.length === 1 && method === "GET") {
    const limit = Math.min(Number(new URL(req.url).searchParams.get("limit")) || 50, 200);
    const read = await env.DB.prepare(`SELECT last_read_id FROM activity_reads WHERE user_id = ? AND family_id = ?`).bind(claims.sub, fam).first<{ last_read_id: number }>();
    const lastRead = read?.last_read_id ?? 0;
    const [items, unread] = await env.DB.batch([
      env.DB.prepare(`SELECT id, actor, action, resource, record_id, summary, created_at FROM activity WHERE family_id = ? ORDER BY id DESC LIMIT ?`).bind(fam, limit),
      env.DB.prepare(`SELECT COUNT(*) n FROM activity WHERE family_id = ? AND id > ? AND (user_id IS NULL OR user_id != ?)`).bind(fam, lastRead, claims.sub),
    ]);
    return json({ items: items.results, unread: (unread.results[0] as { n: number }).n, lastReadId: lastRead });
  }
  if (path[0] === "activity" && path[1] === "read" && method === "POST") {
    const b = (await body(req)) as { lastId?: number };
    await env.DB.prepare(`INSERT INTO activity_reads (user_id, family_id, last_read_id) VALUES (?, ?, ?)
      ON CONFLICT(user_id, family_id) DO UPDATE SET last_read_id = MAX(last_read_id, excluded.last_read_id)`).bind(claims.sub, fam, Number(b.lastId) || 0).run();
    return json({ ok: true });
  }

  // Kept for older app versions (their Rent screen reads monthly_rent from here).
  if (path[0] === "settings" && method === "GET") {
    const { results } = await env.DB.prepare(`SELECT key, value FROM settings WHERE family_id = ?`).bind(fam).all<{ key: string; value: string }>();
    const terms = await loadTerms(env.DB, fam);
    const ag = agreementOf(terms);
    const current = terms.find((t) => t.start_date <= todayIST() && todayIST() <= t.end_date) ?? terms[0];
    return json({
      ...Object.fromEntries(results.map((r) => [r.key, r.value])),
      ...(current ? { monthly_rent: String(current.monthly_rent) } : {}),
      ...(ag ? { agreement_start: ag.start, agreement_end: ag.end } : {}),
    });
  }

  // The rental agreement (from rent_terms); months fall back to the year around today without one
  if (path[0] === "agreement" && method === "GET") {
    const [terms, { homes, currentHomeId }] = await Promise.all([loadTerms(env.DB, fam), homesWithCycles(env.DB, fam)]);
    const current = homes.find((h) => h.id === currentHomeId) ?? null;
    const all = agreementOf(terms);
    // month pickers: from the first home's start to the later of the last home's end and next month
    const today = todayIST();
    const months = all ? monthsBetween(all.start < today ? all.start : today, all.end > today ? all.end : today) : monthsOrRecent(null);
    return json({
      // the current home's cycle (older app versions read start / end / terms)
      start: current?.start ?? all?.start ?? null, end: current?.end ?? all?.end ?? null,
      months, terms: terms.filter((t) => current == null || t.home_id === current.id),
      homes, currentHomeId,
    });
  }
  if (path[0] === "due" && method === "GET") {
    const month = new URL(req.url).searchParams.get("month") ?? todayIST().slice(0, 7);
    return json(await dueFor(env.DB, fam, month));
  }

  // ---- generic CRUD: /api/<resource>[/<id>], always limited to this family ----
  const res = RESOURCES[path[0]];
  if (res && path.length <= 2) {
    const id = path[1] ? Number(path[1]) : null;
    if (path[1] && !Number.isInteger(id)) return fail(404, "Not found");

    if (method === "GET" && id === null) {
      const month = new URL(req.url).searchParams.get("month");
      const home = new URL(req.url).searchParams.get("home");
      const where: string[] = ["family_id = ?"], args: unknown[] = [fam];
      if (month && res.monthColumn) { where.push(`${res.monthColumn} = ?`); args.push(month); }
      if (home && res.homeColumn) {
        if (home === "none") where.push(`${res.homeColumn} IS NULL`);
        else { where.push(`${res.homeColumn} = ?`); args.push(Number(home)); }
      }
      const { results } = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE ${where.join(" AND ")} ORDER BY ${res.orderBy}`).bind(...args).all();
      return json(results);
    }
    if (method === "GET" && id !== null) {
      const row = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ?`).bind(id, fam).first();
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "POST" && id === null) {
      const data = cleanBody(res, await body(req), true);
      await checkHome(env.DB, fam, data);
      if (path[0] === "rent_terms") await checkTerm(env.DB, fam, data, null);
      if (path[0] === "setup_items" && data.purchase_date == null && (data.status === "ORDERED" || data.status === "RECEIVED")) data.purchase_date = todayIST();
      if (path[0] === "settlements" && data.from_name === data.to_name) throw new BadRequest("Pick two different people");
      const cols = Object.keys(data);
      const row = await env.DB.prepare(`INSERT INTO ${res.table} (family_id, ${cols.join(",")}) VALUES (?, ${cols.map(() => "?").join(",")}) RETURNING *`)
        .bind(fam, ...cols.map((c) => data[c])).first<Row>();
      await record(req, env, ctx, claims, fam, "added", path[0], null, row);
      return json(row, 201);
    }
    if (method === "PUT" && id !== null) {
      const data = cleanBody(res, await body(req), false);
      const cols = Object.keys(data);
      if (!cols.length) throw new BadRequest("Nothing to update");
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ?`).bind(id, fam).first<Row>();
      if (!before) return fail(404, "Not found");
      await checkHome(env.DB, fam, data);
      if (path[0] === "rent_terms") await checkTerm(env.DB, fam, { ...before, ...data }, id);
      // the day an item was ordered / received is when it was bought (for period summaries)
      if (path[0] === "setup_items" && !("purchase_date" in data) && before.purchase_date == null
          && (data.status === "ORDERED" || data.status === "RECEIVED") && data.status !== before.status) data.purchase_date = todayIST();
      if (path[0] === "setup_items" && "purchase_date" in data) cols.splice(0, cols.length, ...Object.keys(data));
      const row = await env.DB.prepare(`UPDATE ${res.table} SET ${cols.map((c) => `${c} = ?`).join(", ")}, updated_at = datetime('now')
          WHERE id = ? AND family_id = ? RETURNING *`).bind(...cols.map((c) => data[c]), id, fam).first<Row>();
      if (row) await record(req, env, ctx, claims, fam, "updated", path[0], before, row);
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "DELETE" && id !== null) {
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ? AND family_id = ?`).bind(id, fam).first<Row>();
      if (!before) return fail(404, "Not found");
      await env.DB.prepare(`DELETE FROM ${res.table} WHERE id = ? AND family_id = ?`).bind(id, fam).run();
      await record(req, env, ctx, claims, fam, "deleted", path[0], before, null);
      return json({ ok: true });
    }
  }
  return fail(404, "Not found");
}

function withCors(res: Response): Response {
  const out = new Response(res.body, res);
  for (const [k, v] of Object.entries(CORS)) out.headers.set(k, v);
  return out;
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (!url.pathname.startsWith("/api/")) return env.ASSETS.fetch(req); // the Flutter website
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
  // Daily at 09:00 IST (cron in wrangler.jsonc): payment reminders for every family
  async scheduled(event: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(runReminders(env.DB, env.FCM_SERVICE_ACCOUNT, new Date(event.scheduledTime)).then((r) => console.log("reminders", JSON.stringify(r))));
  },
} satisfies ExportedHandler<Env>;
