import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Where the backend lives. On the website it's the same origin (the Worker serves both);
/// the Android build and local web dev pass --dart-define=API_URL=https://...
const _apiUrl = String.fromEnvironment('API_URL');

class ApiException implements Exception {
  ApiException(this.message, [this.status = 0]);
  final String message;
  final int status;
  @override
  String toString() => message;
}

typedef Json = Map<String, dynamic>;

class Api {
  Api._();
  static final Api instance = Api._();

  String? _token;
  String? userName;

  /// This device's push token (once notifications are on). Sent as X-Device so the server tells your
  /// other devices – not this one – about a change you make here.
  String? deviceToken;

  /// The family this session works in ({id, name, role}) and every family the person is in.
  Json? family;
  List<Json> families = const [];
  bool isAdmin = false;
  String? announcement;

  /// My home in the family ({id, name, ownership}), every home of the family, and the head of the family.
  Json? home;
  List<Json> homes = const [];
  String? headOfFamily;

  /// What the screens show: null = my own home, a home's id = another home of the family, 'family' = family-level
  /// expenses (e.g. functions). Sent to the server as the X-Home header.
  String? viewing;
  final ValueNotifier<String?> viewChanged = ValueNotifier(null);
  bool get viewingFamily => viewing == 'family';
  /// The home on screen (mine unless another one is picked); null in the family view.
  Json? get viewedHome => viewingFamily ? null : viewing == null ? home : homes.where((h) => '${h['id']}' == viewing).firstOrNull ?? home;
  bool get viewingOwnHome => !viewingFamily && (viewing == null || viewing == '${home?['id']}');
  /// Changes allowed here: my own home, family-level entries, or anything for the head of the family / admins.
  bool get canEdit => viewingFamily || viewingOwnHome || isOwner;
  Future<void> view(String? v) async {
    viewing = (v == null || v == '${home?['id']}') ? null : v;
    (await SharedPreferences.getInstance()).setString('viewing', viewing ?? '');
    viewChanged.value = viewing;
    changes.value++;
  }

  bool get isOwner => family?['role'] == 'owner' || family?['role'] == 'admin';
  /// An admin looking at a family they're not a member of (master access).
  bool get viewingAsAdmin => family?['role'] == 'admin';

  /// Notifies listeners (the app root) when the user signs in or out.
  final ValueNotifier<bool> signedIn = ValueNotifier(false);

  /// Bumped when the session changes (family switched, renamed, joined…).
  final ValueNotifier<int> sessionChanged = ValueNotifier(0);

  /// Bumped after every write so open screens and the summary can refresh.
  final ValueNotifier<int> changes = ValueNotifier(0);

  String get baseUrl {
    if (_apiUrl.isNotEmpty) return _apiUrl.endsWith('/') ? _apiUrl.substring(0, _apiUrl.length - 1) : _apiUrl;
    if (kIsWeb) return Uri.base.origin;
    throw StateError('Build the Android app with --dart-define=API_URL=https://<your worker>');
  }

  /// Saved keys that survive a refresh: the sign-in and the light / dark choice (a setting, not a cache).
  static const _authKeys = {'token', 'userName', 'themeMode'};

  /// Forget everything saved on this device except the sign-in (family, homes, which home was open,
  /// the remembered page…). The app then loads all of it fresh from the server.
  Future<void> clearCacheKeepAuth() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().toList()) {
      if (!_authKeys.contains(k)) await p.remove(k);
    }
    family = null;
    families = const [];
    home = null;
    homes = const [];
    headOfFamily = null;
    announcement = null;
    isAdmin = false;
    viewing = null;
    viewChanged.value = null;
  }

  Future<void> restore() async {
    // Website: every page load is a refresh – keep only the sign-in, load the rest fresh.
    // (The open page survives: it's in the address, e.g. …/#/helpers.)
    if (kIsWeb) await clearCacheKeepAuth();
    final p = await SharedPreferences.getInstance();
    _token = p.getString('token');
    userName = p.getString('userName');
    final saved = p.getString('session');
    if (saved != null) _readSession(jsonDecode(saved) as Json);
    viewing = (p.getString('viewing') ?? '').isEmpty ? null : p.getString('viewing');
    viewChanged.value = viewing;
    signedIn.value = _token != null;
  }

  void _readSession(Json s) {
    _token = s['token'] as String? ?? _token;
    userName = s['name'] as String? ?? userName;
    family = s['family'] as Json?;
    families = ((s['families'] as List?) ?? const []).cast<Json>();
    isAdmin = s['isAdmin'] == true;
    home = s['home'] as Json?;
    homes = ((s['homes'] as List?) ?? const []).cast<Json>();
    headOfFamily = s['headOfFamily'] as String?;
    // a home that no longer exists (or another family's) → back to my own home
    if (viewing != null && viewing != 'family' && !homes.any((h) => '${h['id']}' == viewing)) viewing = null;
    announcement = (s['announcement'] as String?)?.trim().isEmpty ?? true ? null : s['announcement'] as String;
  }

  /// Every account call (login, sign-up, join, switch family…) answers with a session.
  Future<void> applySession(Json s) async {
    _readSession(s);
    final p = await SharedPreferences.getInstance();
    await p.setString('token', _token!);
    await p.setString('userName', userName ?? '');
    await p.setString('session', jsonEncode({'token': _token, 'name': userName, 'family': family, 'families': families, 'isAdmin': isAdmin, 'announcement': announcement,
        'home': home, 'homes': homes, 'headOfFamily': headOfFamily}));
    signedIn.value = true;
    sessionChanged.value++;
    changes.value++;
  }

  Future<void> login(String username, String password) async =>
      applySession(await _send('POST', '/api/login', {'username': username, 'password': password}, false) as Json);

  /// Public (no token) calls: sign-up, join, invite preview, forgot / reset password.
  Future<dynamic> publicPost(String path, Object body) => _send('POST', path, body, false);
  Future<dynamic> publicGet(String path) => _send('GET', path, null, false);

  /// Refresh who I am / my families (e.g. after someone renamed the family).
  Future<void> refreshSession() async => applySession(await get('/api/me') as Json);

  Future<void> switchFamily(int id) async => applySession(await _send('POST', '/api/families/$id/switch', const {}) as Json);

  Future<void> logout() async {
    _token = null;
    userName = null;
    family = null;
    families = const [];
    home = null;
    homes = const [];
    viewing = null;
    final p = await SharedPreferences.getInstance();
    await p.remove('viewing');
    await p.remove('token');
    await p.remove('userName');
    await p.remove('session');
    signedIn.value = false;
  }

  Future<dynamic> get(String path) => _send('GET', path);
  /// A write that shouldn't refresh screens (push registration, read markers).
  Future<dynamic> postQuiet(String path, Object body) => _send('POST', path, body);
  Future<dynamic> post(String path, Object body) => _write('POST', path, body);
  Future<dynamic> put(String path, Object body) => _write('PUT', path, body);
  Future<dynamic> delete(String path, [Object? body]) => _write('DELETE', path, body);

  Future<dynamic> _write(String method, String path, Object? body) async {
    final r = await _send(method, path, body);
    changes.value++;
    return r;
  }

  Future<dynamic> _send(String method, String path, [Object? body, bool auth = true]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'));
    req.headers['Content-Type'] = 'application/json';
    if (auth && _token != null) req.headers['Authorization'] = 'Bearer $_token';
    if (auth && viewing != null) req.headers['X-Home'] = viewing!;
    if (auth && deviceToken != null) req.headers['X-Device'] = deviceToken!;
    if (body != null) req.body = jsonEncode(body);
    late http.Response res;
    try {
      res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 30)));
    } catch (_) {
      throw ApiException("Can't reach the server. Check your internet connection.");
    }
    final data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode == 401 && auth) {
      await logout();
      throw ApiException('Please sign in again', 401);
    }
    if (res.statusCode >= 400) {
      throw ApiException((data is Map && data['error'] != null) ? data['error'] as String : 'Error ${res.statusCode}', res.statusCode);
    }
    return data;
  }
}

final api = Api.instance;
