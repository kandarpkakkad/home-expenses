#!/usr/bin/env bash
# Build the website + Android app from the ONE Flutter codebase, then (optionally) deploy.
#   ./build.sh            build web + apk with app/config/prod.json
#   ./build.sh deploy     ...and deploy the Worker (API + website + DB migrations)
set -euo pipefail
cd "$(dirname "$0")"
CONFIG=app/config/prod.json
[ -f "$CONFIG" ] || { echo "Missing $CONFIG (copy app/config/prod.example.json)"; exit 1; }

(cd app && flutter build web --release --dart-define-from-file=config/prod.json)
# the admin website, served at /admin
(cd app && flutter build web --release -t lib/admin_main.dart --base-href /admin/ -o "$PWD/build/web/admin" --dart-define-from-file=config/prod.json)

# Fill the link-preview URL and write the web-push service worker.
(cd app && python3 tool/finish_web_build.py config/prod.json build/web && python3 tool/finish_web_build.py config/prod.json build/web/admin)

(cd app && flutter build apk --release --dart-define-from-file=config/prod.json)
echo "APK: app/build/app/outputs/flutter-apk/app-release.apk"

if [ "${1:-}" = "deploy" ]; then
  source ~/.nvm/nvm.sh >/dev/null && nvm use 22 >/dev/null
  (cd api && npx wrangler d1 migrations apply home-expenses --remote && npx wrangler deploy)
fi
