import 'dart:async';
import 'package:flutter/material.dart';

import 'models/session.dart';
import 'models/auth_tokens.dart';
import 'services/app_storage.dart';
import 'services/api_client.dart';
import 'services/admin_auth.dart';

class AppState extends ChangeNotifier {
  final AppStorage _storage = AppStorage();

  Session? _session;
  bool _isReady = false;

  bool get isReady => _isReady;
  bool get isLoggedIn => _session != null;
  Session? get session => _session;

  ApiClient? _client;
  Future<AuthTokens?>? _renewal;
  Future<void> _writes = Future.value();
  Future<void> _persist(Session? value) => _writes = _writes.then(
    (_) =>
        value == null ? _storage.clearSession() : _storage.saveSession(value),
  );
  void _reset() {
    _client?.close();
    _client?.token = null;
    _client = null;
    _renewal = null;
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  ApiClient? get apiClient {
    final s = _session;
    if (s == null) return null;
    if (_client != null) return _client;
    late final ApiClient client;
    client = ApiClient(
      baseUrl: s.apiUrl,
      token: s.token,
      apiKey: s.apiKey,
      refreshAuth: s.authType == 'password'
          ? () => identical(client, _client)
                ? refreshTokens()
                : Future.value(null)
          : null,
    );
    return _client = client;
  }

  Future<void> load() async {
    _session = await _storage.loadSession();
    _isReady = true;
    notifyListeners();
  }

  Future<void> loginWithApiKey({
    required String apiUrl,
    required String apiKey,
    required String username,
  }) async {
    _reset();
    _session = Session(
      apiUrl: apiUrl,
      apiKey: apiKey,
      username: username,
      authType: 'api_key',
    );
    await _persist(_session);
    notifyListeners();
  }

  Future<void> loginWithPassword({
    required String apiUrl,
    required AuthTokens tokens,
    required String username,
    String? email,
  }) async {
    final expiresAt = tokens.expiresIn > 0
        ? DateTime.now().add(Duration(seconds: tokens.expiresIn))
        : null;
    _reset();
    _session = Session(
      apiUrl: apiUrl,
      token: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      tokenExpiresAt: expiresAt,
      username: username,
      email: email,
      authType: 'password',
    );
    await _persist(_session);
    notifyListeners();
  }

  Future<void> logout() async {
    _reset();
    _session = null;
    await _persist(null);
    notifyListeners();
  }

  Future<void> updateProfile({
    String? apiUrl,
    String? username,
    String? token,
    String? refreshToken,
    DateTime? tokenExpiresAt,
    String? apiKey,
    String? email,
  }) async {
    if (_session == null) return;
    if ((apiUrl != null && apiUrl != _session!.apiUrl) || apiKey != null) {
      _reset();
    }
    if (token != null) _client?.token = token;
    _session = _session!.copyWith(
      apiUrl: apiUrl,
      username: username,
      token: token,
      refreshToken: refreshToken,
      tokenExpiresAt: tokenExpiresAt,
      apiKey: apiKey,
      email: email,
    );
    await _persist(_session);
    notifyListeners();
  }

  Future<bool> ensureFresh() async {
    final s = session;
    if (s == null) return false;
    if (s.authType != 'password' || s.refreshToken?.isNotEmpty != true) {
      return true;
    }
    if (s.tokenExpiresAt?.isAfter(
          DateTime.now().add(const Duration(minutes: 2)),
        ) ==
        true) {
      return true;
    }
    return await refreshTokens() != null;
  }

  Future<AuthTokens?> refreshTokens() {
    final current = _renewal;
    if (current != null) return current;
    late final Future<AuthTokens?> next;
    next = _renew().whenComplete(() {
      if (identical(next, _renewal)) _renewal = null;
    });
    return _renewal = next;
  }

  Future<AuthTokens?> _renew() async {
    final s = _session;
    if (s == null || s.refreshToken?.isNotEmpty != true) return null;
    bool current() =>
        _session?.apiUrl == s.apiUrl &&
        _session?.refreshToken == s.refreshToken &&
        _session?.token == s.token;
    try {
      final tokens = await AdminAuthService()
          .refresh(apiUrl: s.apiUrl, refreshToken: s.refreshToken!)
          .timeout(const Duration(seconds: 15));
      if (!current() ||
          tokens.accessToken.isEmpty ||
          tokens.refreshToken.isEmpty) {
        return null;
      }
      _session = _session!.copyWith(
        token: tokens.accessToken,
        refreshToken: tokens.refreshToken,
        tokenExpiresAt: DateTime.now().add(Duration(seconds: tokens.expiresIn)),
      );
      _client?.token = tokens.accessToken;
      final updated = _session;
      await _persist(updated);
      return _session == updated ? tokens : null;
    } on RefreshRejected {
      if (current()) await logout();
    } catch (_) {
      /* Keep both credentials during outages. */
    }
    return null;
  }
}
