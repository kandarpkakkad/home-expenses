# Home expenses

A shared expense tracker for families living together: one-time setup purchases, rent, bills,
household expenses and helpers, with a summary, charts and an income-based fair split. Several
families can use one deployment; each sees only its own data.

## How it's built

| Part | Tech | Where it runs (free) |
|---|---|---|
| Website, Android app and **admin website** | One Flutter codebase in `app/` (`lib/main.dart`, `lib/admin_main.dart`) | Served by the Worker; APK from GitHub Releases |
| API | TypeScript Cloudflare Worker in `api/` | Cloudflare Workers |
| Database | Cloudflare D1 (SQLite) | Same Cloudflare account |
| Push notifications | Firebase Cloud Messaging (delivery only, no data stored) | Google, free |
| Bot check on sign-up | Cloudflare Turnstile | Cloudflare, free |

One Worker serves the website (`/`), the admin website (`/admin`) and the API (`/api/*`).

Nothing about a particular family lives in the code. Families, people, categories, rent periods,
helpers and app-wide settings are all rows in the database. The deployment's address and
Firebase / Turnstile ids live in `app/config/prod.json`, which is gitignored; CI writes it from the
`APP_CONFIG_JSON` secret (see `app/config/prod.example.json`).

### Families and people

- Anyone can **create a family** (username, email, password; Turnstile + rate limits) and becomes its owner.
- The owner shares an **invite link / code**; members join with it. One person can be in several
  families and switch from the top bar.
- Every row carries a `family_id`; every query is limited to the signed-in family.
- **Forgot password** emails a link once an email provider is configured (`BREVO_API_KEY` + `MAIL_FROM`
  Worker secrets). Until then a family owner (or an admin) can create a one-time reset link.

### Categories and the admin website

- Setup categories, household categories, bill types and extra "Bought by" choices come from a
  **catalog** in the database. Families **ask for** a new choice in the app (Settings → Lists).
- The **admin website** (`/admin`) approves a request **for everyone** or **only for that family**, or
  rejects it with a note; the family is notified. Admins also manage the catalog, families, people
  (make admin, disable, reset links), app-wide settings (sign-ups on/off, invite length, an
  announcement banner), and can **open any family** in the app (master access).
- Admins are marked in the database (`users.is_admin`); there is no admin in the code:

  ```sh
  npx wrangler d1 execute home-expenses --remote --command "UPDATE users SET is_admin = 1 WHERE username = '<you>'"
  ```

### Money rules

- **Setup**: total = every priced item; spent = `ORDERED` + `RECEIVED`.
- **Rent and helper pay** count once `PAID` / `PARTIALLY PAID`; deposit and other one-time rental items count in full.
- **Bills and household** count as entered.
- **Fair split** leaves out the refundable deposit. Each person's *paid + to pay* is compared with their
  income share of the total; anyone over their share is owed by those under it ("You are all settled
  up" otherwise). A maintenance cut from the deposit goes in as a one-time rental row.

### Homes, periods and settling up

- Each rented place is a **home** (rental cycle): nickname, address, landlord (tap to call) and a
  Google Maps pin. Its rent periods, payments, deposit and setup purchases belong to it. The app
  opens on the current home; previous homes are one tap away, so years of history never crowd the screen.
- The **Summary** shows one period at a time – Month, Quarter, Half-year, Year or a whole Home – with
  ‹ › to move. Quarters, halves and years follow the financial year (start month in `app_config`,
  April by default).
- "Who owes whom" is one **running balance**; **Settle up** records a repayment and the balance
  starts fresh from there.

### Rent and reminders

- The rent agreement is a list of **rent periods** (dates, monthly rent, pay-by day). Extending the
  agreement or a rent increase is a new period; months are rebuilt from the periods, and a month split
  across two rents is charged by days. Paid months are never changed. Rent is paid in arrears
  (rent for a month is due by the pay-by day of the next month).
- Helpers have a monthly pay and a pay-by day.
- A cron runs daily at **09:00 IST**: anything unpaid between the 1st and its pay-by day becomes one
  reminder per family (activity feed + push). The Summary shows *Due this month*.

### Notifications

Every change goes to the family's activity feed (🔔 with an unread count) and, with Firebase
configured, as a push to the other members' phones and browsers.

## Build pipelines (GitHub Actions)

| Workflow | When | What |
|---|---|---|
| `debug.yml` | every push / PR to main (docs-only skipped) | bumps the patch version (push only), API type-check, `flutter analyze` + `flutter test`, debug APKs → run artifacts (14 days) |
| `release.yml` | *Run workflow* (minor / patch / major) or a `v*` tag | bumps + tags, signed release APKs (arm64 + arm32) → GitHub Release; APKs pruned beyond the newest 10 releases |
| `deploy.yml` | push to main touching `api/` or the app | D1 migrations + `wrangler deploy` (API + website + admin), then a smoke test |

Repository secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `APP_CONFIG_JSON`,
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`,
`ANDROID_DEBUG_KEYSTORE_BASE64`. Repository variable: `APP_URL`.
Keep a backup of the release keystore (`secrets/`, gitignored): without it, installed apps can't be updated.
`app/tool/bump_version.sh` is the only way to change the version.

## Run locally

```sh
nvm use                                    # Node 22 (wrangler needs >= 22.19)
cd api && npm install
echo "JWT_SECRET=$(openssl rand -hex 32)" > .dev.vars
npx wrangler d1 migrations apply home-expenses --local
cd ../app && flutter build web && flutter build web -t lib/admin_main.dart --base-href /admin/ -o "$PWD/build/web/admin"
cd ../api && npx wrangler dev               # http://localhost:8787 and /admin
```

Create a family in the app, then make yourself an admin with the SQL above (use `--local`).
`api/scripts/import_sheet.py` can import an existing Google Sheet once.

## Deploy

Step-by-step: **[docs/CLOUDFLARE_SETUP.md](docs/CLOUDFLARE_SETUP.md)** (Cloudflare) and
**[docs/FIREBASE_PUSH_SETUP.md](docs/FIREBASE_PUSH_SETUP.md)** (push notifications).
After that, every push to main deploys itself.
