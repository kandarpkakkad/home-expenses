{{flutter_js}}
{{flutter_build_config}}

// No service worker: the app's code is always fetched fresh (Cloudflare makes the browser revalidate
// every file), so a refresh after a deploy shows the new layout straight away. Web push uses its own
// worker (firebase-messaging-sw.js), registered by the app.
_flutter.loader.load();
