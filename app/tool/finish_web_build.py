#!/usr/bin/env python3
"""Finish the web build from config/prod.json (used by build.sh and deploy.yml):
- fill %APP_URL% (link-preview tags) in build/web/index.html with API_URL
- replace flutter_service_worker.js with one that removes itself and its caches (browsers that
  installed the old caching worker would otherwise keep showing an old layout after a deploy)
- write build/web/firebase-messaging-sw.js for web push

Browsers need this service worker to show push notifications while the site is closed. It only
holds the public Firebase web config. Does nothing when push isn't configured.
Usage (from app/): python3 tool/finish_web_build.py config/prod.json build/web
"""
import json
import pathlib
import sys

config, out_dir = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
c = json.loads(config.read_text())

index = out_dir / "index.html"
url = c.get("API_URL", "").rstrip("/")
html = index.read_text()
if url:
    html = html.replace("%APP_URL%", url)
else:  # no address known: drop the absolute preview tags rather than ship a placeholder
    html = "\n".join(l for l in html.splitlines() if "%APP_URL%" not in l)
index.write_text(html)
print("index.html: preview links", "set to " + url if url else "removed (no API_URL)")

# The app no longer registers a service worker (web/flutter_bootstrap.js). Browsers that still have
# the old caching one fetch this file when checking for updates: it deletes its caches, unregisters
# and reloads open pages once, so they load the current version from the network.
(out_dir / "flutter_service_worker.js").write_text("""// Removes the old caching service worker (see tool/finish_web_build.py).
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const key of await caches.keys()) await caches.delete(key);
  await self.registration.unregister();
  for (const client of await self.clients.matchAll({ type: 'window' })) client.navigate(client.url);
})()));
""")
print("flutter_service_worker.js: self-removing")

if not c.get("FB_API_KEY"):
    print("push not configured – no service worker written")
    sys.exit()
cfg = {"apiKey": c["FB_API_KEY"], "projectId": c["FB_PROJECT_ID"], "messagingSenderId": c["FB_SENDER_ID"], "appId": c["FB_APP_ID_WEB"]}
(out_dir / "firebase-messaging-sw.js").write_text(
    "importScripts('https://www.gstatic.com/firebasejs/11.10.0/firebase-app-compat.js');\n"
    "importScripts('https://www.gstatic.com/firebasejs/11.10.0/firebase-messaging-compat.js');\n"
    f"firebase.initializeApp({json.dumps(cfg)});\n"
    "firebase.messaging(); // shows notifications while the site is closed\n")
print("wrote firebase-messaging-sw.js")
