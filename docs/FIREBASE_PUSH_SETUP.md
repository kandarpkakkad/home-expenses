# Push notifications (Firebase) setup

Push notifications – "Asha added Milk – ₹62", "Rent for Jan 2027 – ₹25,000 due by 5 Feb" – reach the
phone and the browser through **Firebase Cloud Messaging (FCM)**. Firebase only delivers the
message; no expense data is stored there. Free, no card. About 5 minutes, once.

Until this is done, everything still shows up in the app's 🔔 activity feed.

## 1. Create the project

1. Open **https://console.firebase.google.com** and sign in with Google.
2. **Create a project** → name it `home-expenses` → turn **Google Analytics off** → Create.

## 2. Add the website

1. On the project home page click the **Web** icon (`</>`).
2. Nickname: `home-expenses-web`. Leave "Firebase Hosting" unticked → **Register app**.
3. It shows a `firebaseConfig = { ... }` block. Copy `apiKey`, `projectId`, `messagingSenderId`
   and `appId`. (These are public identifiers, not secrets – fine to paste in chat.)

## 3. Add the Android app

1. Project home → **Add app** → **Android**.
2. Package name: `com.kandarp.home_expenses` → **Register app**.
3. Skip the `google-services.json` download and the remaining steps (not needed).
4. **Project settings** (⚙ → Project settings) → *Your apps* → the Android app → copy its **App ID**
   (looks like `1:1234567890:android:abc123...`).

## 4. Web push key

**Project settings → Cloud Messaging → Web Push certificates → Generate key pair** → copy the key.

## 5. Server key (secret)

**Project settings → Service accounts → Generate new private key → Generate key**. A `.json`
file downloads. **Don't paste its contents anywhere** – just leave it in Downloads.

## 6. Plug it in

Values from steps 2–4 go in `app/config/prod.json`:

```json
"FB_API_KEY": "<apiKey>",
"FB_PROJECT_ID": "<projectId>",
"FB_SENDER_ID": "<messagingSenderId>",
"FB_APP_ID_WEB": "<web appId>",
"FB_APP_ID_ANDROID": "<android App ID>",
"FB_VAPID_KEY": "<web push key>"
```

The service-account file becomes a Worker secret (never committed), then rebuild + deploy:

```sh
cd api && npx wrangler secret put FCM_SERVICE_ACCOUNT < ~/Downloads/<file>.json
rm ~/Downloads/<file>.json          # Cloudflare keeps the only copy needed
cd .. && ./build.sh deploy
```

## 7. Turn it on per device

- **Android app**: install the new APK, open it, allow notifications when asked.
- **Browser** (each phone / laptop): open the site → ⚙ Settings → **Turn on notifications** → Allow.
  On iPhone, web push only works after *Share → Add to Home Screen* and opening it from there.

Each person gets notified about the *other* person's changes; reminders go to both.
