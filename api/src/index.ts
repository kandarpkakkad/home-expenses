import { hashPassword, signToken, verifyPassword, verifyToken, type TokenClaims } from "./auth";
import { BadRequest, cleanBody, RESOURCES } from "./resources";
import { buildSummary } from "./summary";
import { describe } from "./activity";
import { notifyOthers } from "./push";
import { agreementOf, dueFor, loadTerms, runReminders, syncHelperSchedule, syncRentSchedule, todayIST, type Term } from "./schedule";

export interface Env {
  DB: D1Database;
  ASSETS: Fetcher;
  JWT_SECRET: string;
  FCM_SERVICE_ACCOUNT?: string; // Firebase service-account JSON; push is skipped without it
}

// Auth is a bearer token (no cookies), so allowing any origin is safe and lets the
// Flutter dev server and the Android app call the API.
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET,POST,PUT,DELETE,OPTIONS",
  "Access-Control-Allow-Headers": "Authorization,Content-Type",
  "Access-Control-Max-Age": "86400",
};

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json", ...CORS } });
const fail = (status: number, error: string) => json({ error }, status);

async function body(req: Request): Promise<unknown> {
  try {
    return await req.json();
  } catch {
    throw new BadRequest("Body must be JSON");
  }
}

type Row = Record<string, unknown>;

/** A rent period must have a sensible range and not overlap another period. */
async function checkTerm(db: D1Database, t: Row, id: number | null) {
  const start = String(t.start_date), end = String(t.end_date), due = Number(t.due_day);
  if (start > end) throw new BadRequest("The end date must be after the start date");
  if (!(due >= 1 && due <= 28)) throw new BadRequest("Pay-by day must be between 1 and 28");
  const clash = await db.prepare(`SELECT start_date, end_date FROM rent_terms WHERE id != ? AND start_date <= ? AND end_date >= ?`)
    .bind(id ?? -1, end, start).first<Term>();
  if (clash) throw new BadRequest(`Overlaps the rent period ${clash.start_date} – ${clash.end_date}`);
}

/** Log a change to the activity feed and push it to the other person's devices. */
async function record(req: Request, env: Env, ctx: ExecutionContext, claims: TokenClaims,
                      action: "added" | "updated" | "deleted", resource: string, before: Row | null, after: Row | null) {
  // Helper payments are linked by role name: keep history when a helper is renamed or removed.
  const UNTOUCHED = `status = 'TO PAY' AND amount_paid IS NULL AND paid_on IS NULL AND paid_by IS NULL AND notes IS NULL`;
  if (resource === "helpers" && action === "updated" && before && after && before.role !== after.role) {
    await env.DB.batch([
      // drop empty rows already made under the new name for months the old name has
      env.DB.prepare(`DELETE FROM helper_payments WHERE role = ? AND ${UNTOUCHED}
        AND month IN (SELECT month FROM helper_payments WHERE role = ?)`).bind(after.role, before.role),
      env.DB.prepare(`UPDATE OR IGNORE helper_payments SET role = ?, updated_at = datetime('now') WHERE role = ?`).bind(after.role, before.role),
    ]);
  }
  if (resource === "helpers" && action === "deleted" && before) {
    await env.DB.prepare(`DELETE FROM helper_payments WHERE role = ? AND ${UNTOUCHED}`).bind(before.role).run();
  }
  if (resource === "rent_terms" || resource === "helpers") {
    await syncRentSchedule(env.DB);
    await syncHelperSchedule(env.DB);
  }
  const summary = describe(claims.name, action, resource, before, after);
  if (!summary) return;
  const id = (after ?? before)?.id ?? null;
  await env.DB.prepare(`INSERT INTO activity (user_id, actor, action, resource, record_id, summary) VALUES (?, ?, ?, ?, ?, ?)`)
    .bind(claims.sub, claims.name, action, resource, id, summary).run();
  ctx.waitUntil(notifyOthers(env.DB, env.FCM_SERVICE_ACCOUNT, claims.sub, "Home expenses", summary, new URL(req.url).origin + "/")
    .catch((e) => console.error("push failed", e)));
}

async function handleApi(req: Request, env: Env, ctx: ExecutionContext, path: string[]): Promise<Response> {
  const method = req.method;
  if (!env.JWT_SECRET) return fail(500, "Server is missing JWT_SECRET");

  // ---- public ----
  if (path[0] === "health") return json({ ok: true });
  if (path[0] === "login" && method === "POST") {
    const b = (await body(req)) as { username?: string; password?: string };
    const username = String(b.username ?? "").trim().toLowerCase();
    const user = await env.DB.prepare(`SELECT id, display_name, password_hash FROM users WHERE username = ?`).bind(username).first<{ id: number; display_name: string; password_hash: string }>();
    if (!user || !(await verifyPassword(String(b.password ?? ""), user.password_hash))) return fail(401, "Wrong username or password");
    return json({ token: await signToken(user.id, user.display_name, env.JWT_SECRET), name: user.display_name });
  }

  // ---- everything else needs a valid token ----
  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  const claims: TokenClaims | null = token ? await verifyToken(token, env.JWT_SECRET) : null;
  if (!claims) return fail(401, "Please sign in again");

  if (path[0] === "me" && path.length === 1 && method === "GET") return json({ id: claims.sub, name: claims.name });
  if (path[0] === "me" && path[1] === "password" && method === "POST") {
    const b = (await body(req)) as { current?: string; new?: string };
    if (String(b.new ?? "").length < 8) throw new BadRequest("New password must be at least 8 characters");
    const row = await env.DB.prepare(`SELECT password_hash FROM users WHERE id = ?`).bind(claims.sub).first<{ password_hash: string }>();
    if (!row || !(await verifyPassword(String(b.current ?? ""), row.password_hash))) return fail(403, "Current password is wrong");
    await env.DB.prepare(`UPDATE users SET password_hash = ? WHERE id = ?`).bind(await hashPassword(String(b.new)), claims.sub).run();
    return json({ ok: true });
  }

  if (path[0] === "summary" && method === "GET") return json(await buildSummary(env.DB));

  // Activity feed: newest first; "unread" = newer than my read marker and done by someone else
  if (path[0] === "activity" && path.length === 1 && method === "GET") {
    const limit = Math.min(Number(new URL(req.url).searchParams.get("limit")) || 50, 200);
    const read = await env.DB.prepare(`SELECT last_read_id FROM activity_reads WHERE user_id = ?`).bind(claims.sub).first<{ last_read_id: number }>();
    const lastRead = read?.last_read_id ?? 0;
    const [items, unread] = await env.DB.batch([
      env.DB.prepare(`SELECT id, actor, action, resource, record_id, summary, created_at FROM activity ORDER BY id DESC LIMIT ?`).bind(limit),
      env.DB.prepare(`SELECT COUNT(*) n FROM activity WHERE id > ? AND (user_id IS NULL OR user_id != ?)`).bind(lastRead, claims.sub),
    ]);
    return json({ items: items.results, unread: (unread.results[0] as { n: number }).n, lastReadId: lastRead });
  }
  if (path[0] === "activity" && path[1] === "read" && method === "POST") {
    const b = (await body(req)) as { lastId?: number };
    await env.DB.prepare(`INSERT INTO activity_reads (user_id, last_read_id) VALUES (?, ?)
      ON CONFLICT(user_id) DO UPDATE SET last_read_id = MAX(last_read_id, excluded.last_read_id)`).bind(claims.sub, Number(b.lastId) || 0).run();
    return json({ ok: true });
  }

  // Register / unregister this device for push notifications
  if (path[0] === "push") {
    const b = (await body(req)) as { token?: string; platform?: string };
    const token = String(b.token ?? "");
    if (!token) throw new BadRequest("token is required");
    if (method === "POST") {
      if (b.platform !== "android" && b.platform !== "web") throw new BadRequest("platform must be android or web");
      await env.DB.prepare(`INSERT INTO push_tokens (token, user_id, platform) VALUES (?, ?, ?)
        ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id`).bind(token, claims.sub, b.platform).run();
      return json({ ok: true });
    }
    if (method === "DELETE") {
      await env.DB.prepare(`DELETE FROM push_tokens WHERE token = ?`).bind(token).run();
      return json({ ok: true });
    }
  }

  // People and their income shares (the fair split)
  if (path[0] === "people") {
    if (method === "GET") {
      const { results } = await env.DB.prepare(`SELECT display_name AS name, income_share AS share FROM users ORDER BY income_share DESC, id`).all();
      return json(results);
    }
    if (method === "PUT") {
      const b = (await body(req)) as Record<string, unknown>;
      const shares = Object.entries(b).map(([name, v]) => [name, Number(v)] as const);
      if (shares.some(([, v]) => !Number.isFinite(v) || v < 0 || v > 1)) throw new BadRequest("Shares must be between 0 and 1");
      if (Math.abs(shares.reduce((a, [, v]) => a + v, 0) - 1) > 0.0001) throw new BadRequest("Shares must add up to 100%");
      await env.DB.batch(shares.map(([name, v]) => env.DB.prepare(`UPDATE users SET income_share = ? WHERE display_name = ?`).bind(v, name)));
      return json({ ok: true });
    }
  }

  // Kept for older app versions (their Rent screen reads monthly_rent from here).
  if (path[0] === "settings" && method === "GET") {
    const { results } = await env.DB.prepare(`SELECT key, value FROM settings`).all<{ key: string; value: string }>();
    const terms = await loadTerms(env.DB);
    const ag = agreementOf(terms);
    const current = terms.find((t) => t.start_date <= todayIST() && todayIST() <= t.end_date) ?? terms[0];
    return json({
      ...Object.fromEntries(results.map((r) => [r.key, r.value])),
      ...(current ? { monthly_rent: String(current.monthly_rent) } : {}),
      ...(ag ? { agreement_start: ag.start, agreement_end: ag.end } : {}),
    });
  }

  // The rental agreement (from rent_terms) and what's due this month
  if (path[0] === "agreement" && method === "GET") {
    const terms = await loadTerms(env.DB);
    return json({ ...(agreementOf(terms) ?? { start: null, end: null, months: [] }), terms });
  }
  if (path[0] === "due" && method === "GET") {
    const month = new URL(req.url).searchParams.get("month") ?? todayIST().slice(0, 7);
    return json(await dueFor(env.DB, month));
  }

  // ---- generic CRUD: /api/<resource>[/<id>] ----
  const res = RESOURCES[path[0]];
  if (res && path.length <= 2) {
    const id = path[1] ? Number(path[1]) : null;
    if (path[1] && !Number.isInteger(id)) return fail(404, "Not found");

    if (method === "GET" && id === null) {
      const month = new URL(req.url).searchParams.get("month");
      const where = month && res.monthColumn ? `WHERE ${res.monthColumn} = ?` : "";
      const stmt = env.DB.prepare(`SELECT * FROM ${res.table} ${where} ORDER BY ${res.orderBy}`);
      const { results } = await (where ? stmt.bind(month) : stmt).all();
      return json(results);
    }
    if (method === "GET" && id !== null) {
      const row = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ?`).bind(id).first();
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "POST" && id === null) {
      const data = cleanBody(res, await body(req), true);
      if (path[0] === "rent_terms") await checkTerm(env.DB, data, null);
      const cols = Object.keys(data);
      const row = await env.DB.prepare(`INSERT INTO ${res.table} (${cols.join(",")}) VALUES (${cols.map(() => "?").join(",")}) RETURNING *`)
        .bind(...cols.map((c) => data[c])).first<Row>();
      await record(req, env, ctx, claims, "added", path[0], null, row);
      return json(row, 201);
    }
    if (method === "PUT" && id !== null) {
      const data = cleanBody(res, await body(req), false);
      const cols = Object.keys(data);
      if (!cols.length) throw new BadRequest("Nothing to update");
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ?`).bind(id).first<Row>();
      if (!before) return fail(404, "Not found");
      if (path[0] === "rent_terms") await checkTerm(env.DB, { ...before, ...data }, id);
      const row = await env.DB.prepare(`UPDATE ${res.table} SET ${cols.map((c) => `${c} = ?`).join(", ")}, updated_at = datetime('now') WHERE id = ? RETURNING *`)
        .bind(...cols.map((c) => data[c]), id).first<Row>();
      if (row) await record(req, env, ctx, claims, "updated", path[0], before, row);
      return row ? json(row) : fail(404, "Not found");
    }
    if (method === "DELETE" && id !== null) {
      const before = await env.DB.prepare(`SELECT * FROM ${res.table} WHERE id = ?`).bind(id).first<Row>();
      if (!before) return fail(404, "Not found");
      if (path[0] === "rent_terms") {
        const n = await env.DB.prepare(`SELECT COUNT(*) n FROM rent_terms`).first<{ n: number }>();
        if ((n?.n ?? 0) <= 1) throw new BadRequest("The agreement needs at least one rent period");
      }
      await env.DB.prepare(`DELETE FROM ${res.table} WHERE id = ?`).bind(id).run();
      await record(req, env, ctx, claims, "deleted", path[0], before, null);
      return json({ ok: true });
    }
  }
  return fail(404, "Not found");
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (!url.pathname.startsWith("/api/")) return env.ASSETS.fetch(req); // the Flutter website
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    try {
      return await handleApi(req, env, ctx, url.pathname.slice(5).split("/").filter(Boolean));
    } catch (e) {
      if (e instanceof BadRequest) return fail(400, e.message);
      const msg = e instanceof Error ? e.message : String(e);
      if (msg.includes("CHECK constraint")) return fail(400, "One of the values isn't allowed (check status / type / kind)");
      if (msg.includes("UNIQUE constraint")) return fail(409, "That entry already exists");
      console.error(e);
      return fail(500, "Something went wrong");
    }
  },
  // Daily at 09:00 IST (cron in wrangler.jsonc): payment reminders
  async scheduled(event: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(runReminders(env.DB, env.FCM_SERVICE_ACCOUNT, new Date(event.scheduledTime)).then((r) => console.log("reminders", JSON.stringify(r))));
  },
} satisfies ExportedHandler<Env>;
