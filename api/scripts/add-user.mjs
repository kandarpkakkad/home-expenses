#!/usr/bin/env node
// Create or reset a login.
//   node scripts/add-user.mjs <username> <Display Name> <income share 0-1> [--remote] [--password <pw>] [--family <id>] [--owner]
// Adds (or resets) the login and makes them a member of the family (default family 1).
// Without --password a random one is generated and printed once. Nothing is written to disk.
import { execFileSync } from "node:child_process";
import { randomBytes, webcrypto } from "node:crypto";

const positional = [];
let remote = false;
let family = 1;
let role = "member";
let password = randomBytes(9).toString("base64url");
for (let i = 2; i < process.argv.length; i++) {
  const a = process.argv[i];
  if (a === "--remote") remote = true;
  else if (a === "--password") password = process.argv[++i];
  else if (a === "--family") family = Number(process.argv[++i]);
  else if (a === "--owner") role = "owner";
  else positional.push(a);
}
const [username, displayName, share] = positional;
if (!username || !displayName || share === undefined) {
  console.error("usage: node scripts/add-user.mjs <username> <Display Name> <share 0-1> [--remote] [--password <pw>]");
  process.exit(1);
}

// Same format as src/auth.ts: pbkdf2$<iterations>$<salt b64>$<hash b64>
const ITERATIONS = 100_000;
const salt = webcrypto.getRandomValues(new Uint8Array(16));
const key = await webcrypto.subtle.importKey("raw", new TextEncoder().encode(password), "PBKDF2", false, ["deriveBits"]);
const bits = await webcrypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: ITERATIONS }, key, 256);
const hash = `pbkdf2$${ITERATIONS}$${Buffer.from(salt).toString("base64")}$${Buffer.from(bits).toString("base64")}`;

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;
const sql = `INSERT INTO users (username, display_name, password_hash, income_share)
VALUES (${q(username.toLowerCase())}, ${q(displayName)}, ${q(hash)}, ${Number(share)})
ON CONFLICT(username) DO UPDATE SET display_name = excluded.display_name, password_hash = excluded.password_hash, income_share = excluded.income_share;
INSERT INTO memberships (user_id, family_id, home_id, role, income_share)
SELECT id, ${family}, (SELECT MIN(id) FROM homes WHERE family_id = ${family}), ${q(role)}, ${Number(share)} FROM users WHERE username = ${q(username.toLowerCase())} AND EXISTS (SELECT 1 FROM families WHERE id = ${family})
ON CONFLICT(user_id, family_id) DO UPDATE SET role = excluded.role, income_share = excluded.income_share;`;

execFileSync("npx", ["wrangler", "d1", "execute", "home-expenses", remote ? "--remote" : "--local", "--command", sql], { stdio: ["ignore", "ignore", "inherit"] });
console.log(`${remote ? "remote" : "local"} user ready → username: ${username.toLowerCase()}  password: ${password}`);
