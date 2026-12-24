#!/usr/bin/env python3
"""Write build/web/firebase-messaging-sw.js from config/prod.json (used by build.sh and deploy.yml).

Browsers need this service worker to show push notifications while the site is closed. It only
holds the public Firebase web config. Does nothing when push isn't configured.
Usage (from app/): python3 tool/write_push_sw.py config/prod.json build/web
"""
import json
import pathlib
import sys

config, out_dir = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
c = json.loads(config.read_text())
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
