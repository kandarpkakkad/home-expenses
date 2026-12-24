#!/usr/bin/env bash
# Build the website + Android app from the ONE Flutter codebase, then (optionally) deploy.
#   ./build.sh            build web + apk with app/config/prod.json
#   ./build.sh deploy     ...and deploy the Worker (API + website + DB migrations)
set -euo pipefail
cd "$(dirname "$0")"
CONFIG=app/config/prod.json
[ -f "$CONFIG" ] || { echo "Missing $CONFIG (copy app/config/prod.example.json)"; exit 1; }

(cd app && flutter build web --release --dart-define-from-file=config/prod.json)

# Web push needs a service worker with the (public) Firebase web config.
python3 - "$CONFIG" app/build/web/firebase-messaging-sw.js <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
if not c.get("FB_API_KEY"):
    print("push not configured – skipping service worker"); sys.exit()
cfg = {"apiKey": c["FB_API_KEY"], "projectId": c["FB_PROJECT_ID"], "messagingSenderId": c["FB_SENDER_ID"], "appId": c["FB_APP_ID_WEB"]}
open(sys.argv[2], "w").write(f"""importScripts('https://www.gstatic.com/firebasejs/11.10.0/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/11.10.0/firebase-messaging-compat.js');
firebase.initializeApp({json.dumps(cfg)});
firebase.messaging(); // shows notifications while the site is closed
""")
print("wrote firebase-messaging-sw.js")
PY

(cd app && flutter build apk --release --dart-define-from-file=config/prod.json)
echo "APK: app/build/app/outputs/flutter-apk/app-release.apk"

if [ "${1:-}" = "deploy" ]; then
  source ~/.nvm/nvm.sh >/dev/null && nvm use 22 >/dev/null
  (cd api && npx wrangler d1 migrations apply home-expenses --remote && npx wrangler deploy)
fi
