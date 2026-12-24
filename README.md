# Home expenses

Shared expense tracker for our rented home (1 Jan 2026 – 31 Dec 2026). It replaces the
"New Home Setup" Google Sheet: setup purchases, rent, bills, household expenses, helpers,
and a summary with charts and a 7 : 3 income-based fair split.

## How it's built

| Part | Tech | Where it runs (free) |
|---|---|---|
| Website **and** Android app | One Flutter codebase in `app/` | Website served by the Worker; APK sideloaded |
| API | TypeScript Cloudflare Worker in `api/` | Cloudflare Workers |
| Database | Cloudflare D1 (SQLite) | Same Cloudflare account |
| Push notifications | Firebase Cloud Messaging (delivery only, no data stored) | Google, free |

One Worker serves both the website (static Flutter build) and `/api/*`, so the site and
API share one address. Free-plan limits (100k row writes and 5M reads a day, 500 MB) are
far above what two people use.

### Families

Anyone can **create a family** (sign-up asks for a username, email and password, behind a Cloudflare
Turnstile check and rate limits) and becomes its owner. The owner shares an **invite link / code**
(7 days, up to 5 people); members join with it. One person can be in several families and switch
from the top bar. Every row in the database carries a `family_id` and every query is limited to the
signed-in family. *Forgot password* emails a link once an email provider is configured
(`BREVO_API_KEY` + `MAIL_FROM` Worker secrets); until then the owner can create a one-time reset link
for a member (Settings → member → Password reset link). The original data is the "Sharma family".

### Rules carried over from the sheet

- **Setup**: total = every priced item; spent = `ORDERED` + `RECEIVED`.
- **Rent and helper pay** count only once `PAID` / `PARTIALLY PAID`; deposit and agent fee count in full.
- **Bills and household** count as entered.
- **Fair split** leaves out the refundable deposit. Each person's *paid + to pay* (everything
  with their name on it) is compared with their income share of the total. Someone owes money
  only once a person goes over their share; otherwise "You are all settled up".
- The maintenance cut from the deposit goes in the *Deposit deduction* rental row and counts as a real expense.

### Rent agreement and reminders

- The agreement is a list of **rent periods** (Rent screen → *Rent agreement*): dates, monthly rent and a
  pay-by day (rent is paid in arrears: rent for December is due by the pay-by day in January). Extending the agreement or a rent increase = *Extend / change rent*. The monthly rent rows
  are rebuilt from the periods; a month split across two rents is charged by days (e.g. 1–24 Nov at the
  old rent + 25–30 Nov at the new one). Months already paid are never changed.
- Helpers have a monthly pay and a pay-by day; their monthly rows follow the agreement dates.
- A Cloudflare cron runs every day at **09:00 IST**: from the 1st until the pay-by day (rent: in the month
  after the rent month; helpers: in the same month), everything still unpaid becomes one reminder in the activity feed and a push to both phones.
  The Summary shows a *Due this month* card.

### Notifications

Every add / edit / delete is written to an activity feed (🔔 in the app, with an unread
count). If Firebase is configured, the other person also gets a push notification on Android
and in the browser.

## Build pipelines (GitHub Actions)

Same shape as Little Loaf:

| Workflow | When | What |
|---|---|---|
| `debug.yml` | every push / PR to main (docs-only skipped), or manually | bumps the patch version (push only), type-checks the API, `flutter analyze` + `flutter test`, debug APKs (arm64 + x86_64) signed with the fixed debug key → **run artifacts, 14 days** |
| `release.yml` | *Run workflow* (minor / patch / major) or a `v*` tag | bumps + tags, debug APKs → artifacts, **signed release APKs (arm64 + arm32) → GitHub Release**; APKs pruned beyond the newest 10 releases |
| `deploy.yml` | push to main touching `api/` or the app, or manually | D1 migrations + `wrangler deploy` (API + website), then a smoke test |

Release signing key: `secrets/upload-keystore.jks` (gitignored – **back it up**; losing it means
users must uninstall to update). CI gets it from the `ANDROID_KEYSTORE_*` repository secrets.
`app/tool/bump_version.sh` is the only way to change the version (`lib/version.dart` + pubspec).

## Run locally

```sh
nvm use                       # Node 22 (wrangler needs >= 22.19)
cd api && npm install
echo "JWT_SECRET=$(openssl rand -hex 32)" > .dev.vars
npx wrangler d1 migrations apply home-expenses --local
node scripts/add-user.mjs asha Asha 0.7
node scripts/add-user.mjs ravi Ravi 0.3
npx wrangler d1 execute home-expenses --local --file scripts/seed.sql   # optional: data from the sheet
(cd ../app && flutter build web) && npx wrangler dev                    # http://localhost:8787
```

`scripts/import_sheet.py` regenerates `scripts/seed.sql` from the Google Sheet (gitignored;
it holds personal data).

## Deploy

Step-by-step guide (account, database, secrets, logins, data import, backups, troubleshooting):
**[docs/CLOUDFLARE_SETUP.md](docs/CLOUDFLARE_SETUP.md)**. Short version:

```sh
cd api
npx wrangler login
npx wrangler d1 create home-expenses        # put the id into wrangler.jsonc
npx wrangler secret put JWT_SECRET          # any long random string
npx wrangler d1 migrations apply home-expenses --remote
node scripts/add-user.mjs asha Asha 0.7 --remote
node scripts/add-user.mjs ravi Ravi 0.3 --remote
npx wrangler d1 execute home-expenses --remote --file scripts/seed.sql
cd .. && cp app/config/prod.example.json app/config/prod.json   # set API_URL (+ Firebase values)
./build.sh deploy
```

For push, follow **[docs/FIREBASE_PUSH_SETUP.md](docs/FIREBASE_PUSH_SETUP.md)**. In short: create a free Firebase project, add a Web app and an Android app
(`com.kandarp.home_expenses`), copy their config and the Web Push (VAPID) key into
`app/config/prod.json`, and store a service-account key as the Worker secret
`FCM_SERVICE_ACCOUNT` (`npx wrangler secret put FCM_SERVICE_ACCOUNT < key.json`).
