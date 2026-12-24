// Push notifications through Firebase Cloud Messaging (HTTP v1).
// FCM is used only as the delivery pipe to Android and browsers; all data stays in D1.
// Needs the FCM_SERVICE_ACCOUNT secret (the Firebase service-account JSON). Without it, push is skipped.

interface ServiceAccount { project_id: string; client_email: string; private_key: string }

let cached: { token: string; exp: number } | null = null;

const b64url = (buf: ArrayBuffer | Uint8Array) =>
  btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function accessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.exp > now + 60) return cached.token;
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const enc = new TextEncoder();
  const head = b64url(enc.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claims = b64url(enc.encode(JSON.stringify({
    iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600,
  })));
  const sig = b64url(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, enc.encode(`${head}.${claims}`)));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: `grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=${head}.${claims}.${sig}`,
  });
  const j = (await r.json()) as { access_token?: string; expires_in?: number };
  if (!j.access_token) throw new Error(`FCM auth failed: ${JSON.stringify(j)}`);
  cached = { token: j.access_token, exp: now + (j.expires_in ?? 3600) };
  return j.access_token;
}

/**
 * Send `body` to every device of the home's members – including the other devices of whoever made
 * the change (add on the laptop → the phone hears about it) – except `exceptToken`, the device the
 * change was made on (the app sends it as X-Device). Dead tokens are removed.
 */
export async function notifyOthers(db: D1Database, saJson: string | undefined, home: number, exceptToken: string | null, title: string, body: string, link: string) {
  if (!saJson) return;
  const { results } = await db.prepare(`SELECT DISTINCT t.token FROM push_tokens t JOIN memberships m ON m.user_id = t.user_id
      WHERE m.home_id = ? AND t.token IS NOT ?`).bind(home, exceptToken).all<{ token: string }>();
  if (!results.length) return;
  const sa = JSON.parse(saJson) as ServiceAccount;
  const auth = await accessToken(sa);
  await Promise.all(results.map(async ({ token }) => {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${auth}`, "Content-Type": "application/json" },
      body: JSON.stringify({ message: {
        token,
        notification: { title, body },
        data: { link },
        android: { priority: "high", notification: { channel_id: "activity" } },
        webpush: { fcm_options: { link } },
      } }),
    });
    if (r.status === 404 || r.status === 400) {
      const t = await r.text();
      if (t.includes("UNREGISTERED") || t.includes("INVALID_ARGUMENT")) await db.prepare(`DELETE FROM push_tokens WHERE token = ?`).bind(token).run();
    }
  }));
}

/** The same, for every home of a family (family-level entries, admin decisions). */
export async function notifyFamily(db: D1Database, saJson: string | undefined, fam: number, exceptToken: string | null, title: string, body: string, link: string) {
  const { results } = await db.prepare(`SELECT id FROM homes WHERE family_id = ?`).bind(fam).all<{ id: number }>();
  await Promise.all(results.map((h) => notifyOthers(db, saJson, h.id, exceptToken, title, body, link)));
}
