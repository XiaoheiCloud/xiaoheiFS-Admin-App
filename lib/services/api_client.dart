import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../models/auth_tokens.dart';

class ApiClient {
  final String baseUrl;
  final Duration readTimeout;
  IOClient? _reader;
  bool _closed = false;
  final _pending = <(Uri, String?), Future<http.Response>>{};

  void close() {
    _closed = true;
    _pending.clear();
    _reader?.close();
    _reader = null;
  }

  String? token;
  final String? apiKey;
  final Future<AuthTokens?> Function()? refreshAuth;
  final void Function(AuthTokens tokens)? onTokens;

  ApiClient({
    required this.baseUrl,
    this.readTimeout = const Duration(seconds: 12),
    this.token,
    this.apiKey,
    this.refreshAuth,
    this.onTokens,
  });

  Future<WebSocket> connectApproval() async {
    final uri = _buildUri('/admin/api/v1/auth/approval/ws');
    final target = uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
    var timedOut = false;
    final connecting = WebSocket.connect(
      target.toString(),
      headers: {'Authorization': 'Bearer $token'},
    );
    return connecting
        .then((socket) {
          if (timedOut) socket.close();
          return socket;
        })
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            timedOut = true;
            throw TimeoutException('握手超时');
          },
        );
  }

  Uri _buildUri(String path, [Map<String, String>? query]) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$normalizedBase$normalizedPath');
    if (query == null || query.isEmpty) {
      return uri;
    }
    return uri.replace(queryParameters: query);
  }

  Map<String, String> _headers() {
    final auth = token?.isNotEmpty == true
        ? token
        : (apiKey?.isNotEmpty == true ? apiKey : null);
    return {
      if (auth != null) 'Authorization': 'Bearer $auth',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
  }

  Future<Map<String, dynamic>> uploadImage(String name, List<int> bytes) async {
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
      throw const FormatException('图片大小应在 20 MB 以内');
    }
    final client = http.Client();
    Future<http.Response> send() async {
      final req = http.MultipartRequest(
        'POST',
        _buildUri('/admin/api/v1/uploads'),
      )..followRedirects = false;
      final headers = _headers()..remove('Content-Type');
      req.headers.addAll(headers);
      req.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: name),
      );
      return http.Response.fromStream(await client.send(req));
    }

    try {
      final sent = token;
      var resp = await send().timeout(const Duration(seconds: 90));
      if (resp.statusCode == 401 &&
          refreshAuth != null &&
          (token != sent || await refreshAuth!() != null)) {
        resp = await send().timeout(const Duration(seconds: 90));
      }
      return _decode(resp);
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    return _request('GET', path, query: query);
  }

  Future<Map<String, dynamic>> postJson(
    String path, {
    http.Client? transport,
    Object? body,
    Map<String, String>? query,
  }) async {
    return _request(
      'POST',
      path,
      body: body,
      query: query,
      transport: transport,
    );
  }

  Future<Map<String, dynamic>> patchJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    return _request('PATCH', path, body: body, query: query);
  }

  Future<Map<String, dynamic>> putJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    return _request('PUT', path, body: body, query: query);
  }

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    return _request('DELETE', path, body: body, query: query);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    http.Client? transport,
    Object? body,
    Map<String, String>? query,
  }) async {
    final uri = _buildUri(path, query);
    final payload = body == null ? null : jsonEncode(body);
    final sentToken = token;
    http.Response resp = await _send(method, uri, payload, transport);
    if (resp.statusCode == 401 && refreshAuth != null && apiKey == null) {
      if (sentToken != token && token != null) {
        return _decode(await _send(method, uri, payload, transport));
      }
      final tokens = await refreshAuth!.call();
      if (tokens != null) {
        token = tokens.accessToken;
        onTokens?.call(tokens);
        resp = await _send(method, uri, payload, transport);
      }
    }
    return _decode(resp);
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    String? payload,
    http.Client? transport,
  ) {
    if (_closed) throw StateError('登录会话已结束');
    final headers = _headers();
    // The overview endpoint is a read despite its POST verb. Never replay
    // changes or fold a post-mutation refresh into a pre-mutation read.
    if (method == 'GET' ||
        (method == 'POST' &&
            uri.path.endsWith('/admin/api/v1/dashboard/overview') &&
            payload == null)) {
      final key = (uri, token);
      final existing = _pending[key];
      if (existing != null) return existing;
      late final Future<http.Response> request;
      request = _read(method, uri, headers).whenComplete(() {
        if (identical(_pending[key], request)) _pending.remove(key);
      });
      return _pending[key] = request;
    }
    _pending.clear();
    switch (method) {
      case 'POST':
        if (transport != null) {
          return transport.post(uri, headers: headers, body: payload);
        }
        return http.post(uri, headers: headers, body: payload);
      case 'PATCH':
        return http.patch(uri, headers: headers, body: payload);
      case 'PUT':
        return http.put(uri, headers: headers, body: payload);
      case 'DELETE':
        return http.delete(uri, headers: headers, body: payload);
      default:
        throw UnsupportedError(method);
    }
  }

  Future<http.Response> _read(
    String method,
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = _reader ??= IOClient(
      HttpClient()
        ..connectionTimeout = const Duration(seconds: 5)
        ..idleTimeout = const Duration(seconds: 15)
        ..maxConnectionsPerHost = 6,
    );
    final abort = Completer<void>();
    Future<http.Response> run() async {
      for (int attempt = 0; ; attempt++) {
        if (_closed || abort.isCompleted) throw TimeoutException('读取超时');
        final request = http.AbortableRequest(
          method,
          uri,
          abortTrigger: abort.future,
        )..headers.addAll(headers);
        try {
          final response = await http.Response.fromStream(
            await client.send(request),
          );
          if (attempt > 0 ||
              !const {502, 503, 504}.contains(response.statusCode) ||
              response.headers.containsKey('retry-after')) {
            return response;
          }
        } on http.ClientException {
          if (attempt > 0 || _closed || abort.isCompleted) rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    return run().timeout(
      readTimeout,
      onTimeout: () {
        abort.complete();
        throw TimeoutException('读取超时，请检查网络后重试', readTimeout);
      },
    );
  }

  Map<String, dynamic> _decode(http.Response resp) {
    final status = resp.statusCode;
    final body = resp.body.isEmpty ? '{}' : resp.body;
    if (status >= 500) {
      throw ApiException(status: status, message: '服务暂时不可用（HTTP $status）');
    }
    final decoded = jsonDecode(body);
    if (status >= 200 && status < 300) {
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'data': decoded};
    }
    String message = '请求失败';
    if (decoded is Map<String, dynamic> && decoded['error'] is String) {
      message = decoded['error'] as String;
    }
    throw ApiException(
      status: status,
      message: message,
      code: decoded is Map ? decoded['code']?.toString() ?? '' : '',
    );
  }
}

class ApiException implements Exception {
  final int status;
  final String message;

  final String code;
  ApiException({required this.status, required this.message, this.code = ''});

  @override
  String toString() => 'ApiException($status): $message';
}

/// Keep operational errors useful without exposing URLs or credentials.
String readFailure(Object? error, String fallback) {
  if (error is TimeoutException) return '请求超时，请检查网络后重试。';
  if (error is SocketException || error is http.ClientException) {
    return '与主控的连接中断，请检查网络后重试。';
  }
  if (error is HandshakeException) return '安全连接失败，请检查站点证书和手机时间。';
  if (error is ApiException) {
    if (error.status == 403) return '当前账号无权查看此数据。';
    if (error.status == 429) return '请求过于频繁，请稍后重试。';
    if (error.status >= 500) return '主控或网关暂时不可用（HTTP ${error.status}）。';
  }
  return fallback;
}
