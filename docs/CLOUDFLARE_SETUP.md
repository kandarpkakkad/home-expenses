# Cloudflare setup

How to put Home expenses online on Cloudflare's free plan: one Worker serves the website and
the API, and a D1 database stores the data. Takes about 15 minutes, once.

**Cost: ₹0.** The free plan needs no card. If a daily limit is ever hit, requests fail until
the limit resets at 05:30 IST (00:00 UTC). Nothing is ever charged unless you upgrade.

| Free-plan limit | What we use |
|---|---|
| 100,000 Worker requests / day | a few hundred |
| 5 million database rows read / day | a few thousand |
| 100,000 database rows written / day | a few dozen |
| 500 MB per database | well under 5 MB |
| 7 days of database point-in-time restore | built in |

---

## 1. Create a Cloudflare account

1. Go to **https://dash.cloudflare.com/sign-up**.
2. Sign up with email + password (or "Sign up with Google").
3. Open the verification email and click the link.
4. If asked to pick a plan or add a website, skip it: Workers don't need a domain.

## 2. Choose your workers.dev address

1. In the dashboard sidebar open **Compute (Workers) → Workers & Pages**.
2. If it shows **Create application** / "Add an application": **skip it**. That's for building
   an app in the browser; our app is code, and `wrangler deploy` (step 5) creates it.
3. Set the **workers.dev subdomain** if Cloudflare asks (or later under Workers & Pages →
   Settings → Subdomain) – pick something short, e.g. `kk-home`. If you skip it,
   `wrangler deploy` asks the first time instead.
4. The app will live at `https://home-expenses.<subdomain>.workers.dev`.

## 3. Connect this Mac to the account

`wrangler` (Cloudflare's command-line tool) needs Node 22; the repo pins it in `.nvmrc`.

```sh
cd ~/Downloads/GitHub/home-expenses/api
source ~/.nvm/nvm.sh && nvm use          # switches to Node 22
npm install
npx wrangler login                        # opens the browser → click "Allow"
npx wrangler whoami                       # should print your email and account
```

## 4. Create the database

```sh
npx wrangler d1 create home-expenses
```

It prints a `database_id`. Paste it into `api/wrangler.jsonc`, replacing
`00000000-0000-0000-0000-000000000000`, then create the tables:

```sh
npx wrangler d1 migrations apply home-expenses --remote
```

## 5. Put the website + API online

```sh
cd ..
cp app/config/prod.example.json app/config/prod.json
# edit app/config/prod.json → "API_URL": "https://home-expenses.<subdomain>.workers.dev"
./build.sh deploy                         # builds the website + APK, deploys the Worker
```

## 6. Add the login secret

The API signs logins with a secret key. Generate a random one and store it in Cloudflare
(it is never saved in the repo):

```sh
cd api
openssl rand -hex 32 | npx wrangler secret put JWT_SECRET
```

Changing this secret later signs everyone out (they just sign in again).

## 7. Create the two logins

```sh
# usually not needed: people sign up in the app. To create a login by hand:
node scripts/add-user.mjs asha Asha 1 --remote --owner
```

Each prints a one-time random password. Sign in with it and change it in
**Settings → Change password**. Run the same command again to reset a forgotten password.

## 8. Load the data from the Google Sheet

```sh
~/Downloads/mcp-servers/files-and-drive-tools/.venv/bin/python scripts/import_sheet.py
npx wrangler d1 execute home-expenses --remote --file scripts/seed.sql
```

The import replaces everything except the logins. Do this **once**: after the app is in use,
re-running it would wipe what you've entered in the app.

## 9. Check it works

```sh
curl https://home-expenses.<subdomain>.workers.dev/api/health    # {"ok":true}
```

Open the address in a browser and sign in. The Android app is at
`app/build/app/outputs/flutter-apk/app-release.apk` – copy it to the phone and install it
(allow "install unknown apps" for your file manager when Android asks).

---

## Automatic deploys (GitHub Actions)

`.github/workflows/deploy.yml` deploys on every push to main that changes the app or API.
It needs an API token (the account id secret is already set):

1. Dashboard → top-right profile icon → **My Profile → API Tokens → Create Token**.
2. Use the **Edit Cloudflare Workers** template → **+ Add more** → *Account · D1 · Edit*.
3. Account resources: your account. Zone resources: *All zones* (or leave as is) → **Continue → Create Token**.
4. Store it without pasting it anywhere:

   ```sh
   gh secret set CLOUDFLARE_API_TOKEN --repo <you>/home-expenses   # paste when prompted
   ```

Until the token is set, the Deploy workflow skips itself with a warning.

## Day to day

| Task | Command (from `api/`, Node 22) |
|---|---|
| Deploy code changes | `../build.sh deploy` |
| Apply a new migration | `npx wrangler d1 migrations apply home-expenses --remote` (also run by `build.sh deploy`) |
| Back up the database | `npx wrangler d1 export home-expenses --remote --output ~/home-expenses-backup.sql` |
| Undo a mistake (last 7 days) | `npx wrangler d1 time-travel restore home-expenses --timestamp=<ISO time>` |
| See live logs | `npx wrangler tail` |
| Reset a password | `node scripts/add-user.mjs <username> <Name> <share> --remote` |

You can also browse the data in the dashboard: **Storage & Databases → D1 → home-expenses → Console**.

## Optional: your own domain

If you own a domain on Cloudflare: **Workers & Pages → home-expenses → Settings → Domains &
Routes → Add → Custom domain**, then update `API_URL` in `app/config/prod.json` and rebuild
the APK.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Wrangler requires at least Node.js v22` | Run `source ~/.nvm/nvm.sh && nvm use` in that terminal first |
| `Not logged in` / authentication error | `npx wrangler login` again |
| `database_id ... 00000000` or "database not found" | Step 4: paste the real id into `api/wrangler.jsonc` |
| Site loads but sign-in says "Server is missing JWT_SECRET" | Step 6 |
| "Wrong username or password" | Step 7 (re-run to reset) |
| Android app says it can't reach the server | `API_URL` in `app/config/prod.json` must be the https workers.dev address; rebuild the APK |
