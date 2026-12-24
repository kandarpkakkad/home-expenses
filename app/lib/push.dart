import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

/// Firebase is used ONLY to deliver push notifications; all data lives in Cloudflare D1.
/// Values come from --dart-define-from-file=config/prod.json. Missing values = push off.
const _apiKeyWeb = String.fromEnvironment('FB_API_KEY');
// Firebase restricts API keys per platform, so Android has its own (from google-services.json).
const _apiKeyAndroid = String.fromEnvironment('FB_API_KEY_ANDROID');
const _apiKey = kIsWeb || _apiKeyAndroid == '' ? _apiKeyWeb : _apiKeyAndroid;
const _projectId = String.fromEnvironment('FB_PROJECT_ID');
const _senderId = String.fromEnvironment('FB_SENDER_ID');
const _appIdWeb = String.fromEnvironment('FB_APP_ID_WEB');
const _appIdAndroid = String.fromEnvironment('FB_APP_ID_ANDROID');
const _vapidKey = String.fromEnvironment('FB_VAPID_KEY');

bool get pushConfigured => _apiKey.isNotEmpty && (kIsWeb ? _appIdWeb.isNotEmpty && _vapidKey.isNotEmpty : _appIdAndroid.isNotEmpty);

bool _started = false;

/// Ask for permission, register this device with our API, and listen for foreground messages.
/// Returns a short status for the Settings screen.
Future<String> startPush({void Function(String text)? onForegroundMessage}) async {
  if (!pushConfigured) return 'Push notifications are not set up in this build';
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: FirebaseOptions(
        apiKey: _apiKey, projectId: _projectId, messagingSenderId: _senderId,
        appId: kIsWeb ? _appIdWeb : _appIdAndroid,
      ));
    }
    final m = FirebaseMessaging.instance;
    final perm = await m.requestPermission();
    if (perm.authorizationStatus == AuthorizationStatus.denied) {
      return 'Notifications are blocked. Allow them in your ${kIsWeb ? 'browser' : 'phone'} settings.';
    }
    // getToken() returns a classic FCM registration token, which the Worker sends to via FCM HTTP v1.
    // firebase_messaging 17 deprecates it for register()/onRegistered (installation IDs); switch
    // together with the Worker's send code once that path is verified.
    // ignore: deprecated_member_use
    final token = await m.getToken(vapidKey: kIsWeb ? _vapidKey : null);
    if (token == null) return "Couldn't get a notification token";
    api.deviceToken = token;
    await api.postQuiet('/api/push', {'token': token, 'platform': kIsWeb ? 'web' : 'android'});
    if (!_started) {
      _started = true;
      // ignore: deprecated_member_use
      m.onTokenRefresh.listen((t) {
        api.deviceToken = t;
        api.postQuiet('/api/push', {'token': t, 'platform': kIsWeb ? 'web' : 'android'});
      });
      FirebaseMessaging.onMessage.listen((msg) {
        final text = msg.notification?.body;
        if (text != null) onForegroundMessage?.call(text);
      });
    }
    return 'Notifications are on for this ${kIsWeb ? 'browser' : 'phone'}';
  } catch (e) {
    return 'Notifications failed: $e';
  }
}

/// Has the user already granted notification permission (so we can start silently)?
Future<bool> pushAlreadyAllowed() async {
  if (!pushConfigured) return false;
  try {
    if (Firebase.apps.isEmpty) return !kIsWeb; // Android: asking at start-up is fine
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    return s.authorizationStatus == AuthorizationStatus.authorized;
  } catch (_) {
    return false;
  }
}
