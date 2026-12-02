import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class DownloadedFile {
  DownloadedFile(this.name, this.bytes, this.contentType);
  final String name;
  final Uint8List bytes;
  final String contentType;
}

/// Praat met `facturatie-backend`. Zelfde opzet als robberts-assistent: het sessie-token staat
/// in `SharedPreferences` en gaat als Bearer-header mee met elke aanroep.
class Api {
  static const baseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: '');
  static const _tokenKey = 'facturatie_token';
  static const _usernameKey = 'facturatie_username';
  static const _administrationKey = 'facturatie_administration';

  String? token;
  String? username;

  /// Wordt aangeroepen als de backend de sessie weigert; de app toont dan het loginscherm.
  void Function()? onUnauthorized;

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString(_tokenKey);
    username = prefs.getString(_usernameKey);
    administration = prefs.getString(_administrationKey);
  }

  Future<void> loginWithGoogle(String idToken) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/google'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'idToken': idToken}),
    );
    if (response.statusCode >= 400) {
      throw ApiException(response.statusCode, _message(response));
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    token = body['token'] as String;
    username = body['username'] as String?;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token!);
    if (username != null) await prefs.setString(_usernameKey, username!);
  }

  /// De administratie waarin gewerkt wordt (e-mailadres van de eigenaar); null = de eigen.
  String? administration;

  Future<void> setAdministration(String? owner) async {
    administration = owner;
    final prefs = await SharedPreferences.getInstance();
    owner == null ? await prefs.remove(_administrationKey) : await prefs.setString(_administrationKey, owner);
  }

  Future<void> logout() async {
    await setAdministration(null);
    token = null;
    username = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_usernameKey);
  }

  Map<String, String> _headers({bool json = false}) => {
    'X-Administration': ?administration,
    if (token != null) 'Authorization': 'Bearer $token',
    if (json) 'Content-Type': 'application/json',
  };

  String _message(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map && body['message'] is String && (body['message'] as String).isNotEmpty) {
        return body['message'] as String;
      }
    } catch (_) {}
    return 'Er ging iets mis (status ${response.statusCode}).';
  }

  Future<http.Response> _send(String method, String path, Object? body) async {
    final request = http.Request(method, Uri.parse('$baseUrl$path'))
      ..headers.addAll(_headers(json: body != null));
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode == 401) {
      await logout();
      onUnauthorized?.call();
      throw ApiException(401, 'Je bent uitgelogd. Log opnieuw in.');
    }
    if (response.statusCode >= 400) {
      throw ApiException(response.statusCode, _message(response));
    }
    return response;
  }

  Future<dynamic> _json(String method, String path, [Object? body]) async {
    final response = await _send(method, path, body);
    if (response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<dynamic> get(String path) => _json('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _json('POST', path, body ?? const {});
  Future<dynamic> put(String path, Object body) => _json('PUT', path, body);
  Future<dynamic> delete(String path) => _json('DELETE', path);

  /// Stuurt een bestand (bijvoorbeeld een afbeelding) als request-body.
  Future<dynamic> putBytes(String path, Uint8List bytes, String contentType) async {
    final request = http.Request('PUT', Uri.parse('$baseUrl$path'))
      ..headers.addAll({..._headers(), 'Content-Type': contentType})
      ..bodyBytes = bytes;
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode == 401) {
      await logout();
      onUnauthorized?.call();
      throw ApiException(401, 'Je bent uitgelogd. Log opnieuw in.');
    }
    if (response.statusCode >= 400) throw ApiException(response.statusCode, _message(response));
    return response.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
  }

  /// Haalt een bestand (PDF, zip, CSV) op met de sessie van de gebruiker.
  Future<DownloadedFile> download(String path, {Object? body}) async {
    final response = await _send(body == null ? 'GET' : 'POST', path, body);
    final name = Uri.decodeComponent(response.headers['x-file-name'] ?? 'download');
    return DownloadedFile(name, response.bodyBytes,
        response.headers['content-type'] ?? 'application/octet-stream');
  }
}

final api = Api();
