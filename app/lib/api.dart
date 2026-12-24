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

  /// Notifies listeners (the app root) when the user signs in or out.
  final ValueNotifier<bool> signedIn = ValueNotifier(false);

  /// Bumped after every write so open screens and the summary can refresh.
  final ValueNotifier<int> changes = ValueNotifier(0);

  String get baseUrl {
    if (_apiUrl.isNotEmpty) return _apiUrl.endsWith('/') ? _apiUrl.substring(0, _apiUrl.length - 1) : _apiUrl;
    if (kIsWeb) return Uri.base.origin;
    throw StateError('Build the Android app with --dart-define=API_URL=https://<your worker>');
  }

  Future<void> restore() async {
    final p = await SharedPreferences.getInstance();
    _token = p.getString('token');
    userName = p.getString('userName');
    signedIn.value = _token != null;
  }

  Future<void> login(String username, String password) async {
    final r = await _send('POST', '/api/login', {'username': username, 'password': password}, false) as Json;
    _token = r['token'] as String;
    userName = r['name'] as String;
    final p = await SharedPreferences.getInstance();
    await p.setString('token', _token!);
    await p.setString('userName', userName!);
    signedIn.value = true;
  }

  Future<void> logout() async {
    _token = null;
    userName = null;
    final p = await SharedPreferences.getInstance();
    await p.remove('token');
    await p.remove('userName');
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
