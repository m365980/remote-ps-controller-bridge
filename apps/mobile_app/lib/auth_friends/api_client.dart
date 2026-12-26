import 'dart:convert';
import 'dart:io';

class ApiException implements Exception {
  const ApiException(this.statusCode, this.message, [this.code]);

  final int statusCode;
  final String message;
  final String? code;

  @override
  String toString() => 'ApiException($statusCode${code != null ? '/$code' : ''}): $message';
}

/// Pure `dart:io` REST HTTP client with JWT Bearer auth & automatic 401 token rotation.
class BackendHttpClient {
  BackendHttpClient({
    required String baseUrl,
    this.timeout = const Duration(seconds: 10),
  }) : _baseUrl = _normalizeBaseUrl(baseUrl);

  String _baseUrl;
  final Duration timeout;
  String? accessToken;
  Future<bool> Function()? onUnauthorizedRefresh;

  String get baseUrl => _baseUrl;
  set baseUrl(String value) => _baseUrl = _normalizeBaseUrl(value);

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Uri buildUri(String path, [Map<String, String>? queryParameters]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$_baseUrl$normalizedPath');
    if (queryParameters == null || queryParameters.isEmpty) return uri;
    return uri.replace(queryParameters: queryParameters);
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
    bool authenticated = true,
  }) => _request(
    method: 'GET',
    path: path,
    query: query,
    authenticated: authenticated,
  );

  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) => _request(
    method: 'POST',
    path: path,
    body: body,
    authenticated: authenticated,
  );

  Future<Map<String, dynamic>> patchJson(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) => _request(
    method: 'PATCH',
    path: path,
    body: body,
    authenticated: authenticated,
  );

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    bool authenticated = true,
  }) => _request(
    method: 'DELETE',
    path: path,
    authenticated: authenticated,
  );

  Future<Map<String, dynamic>> _request({
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    bool authenticated = true,
    bool isRetry = false,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = buildUri(path, query);
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (authenticated && accessToken != null && accessToken!.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      }
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = encoded.length;
        req.add(encoded);
      }

      final resp = await req.close().timeout(timeout);
      final rawText = await resp.transform(utf8.decoder).join().timeout(timeout);
      final decoded = rawText.isNotEmpty
          ? (jsonDecode(rawText) as Map<String, dynamic>)
          : <String, dynamic>{};

      if (resp.statusCode == 401 &&
          authenticated &&
          !isRetry &&
          onUnauthorizedRefresh != null) {
        final refreshed = await onUnauthorizedRefresh!();
        if (refreshed) {
          return await _request(
            method: method,
            path: path,
            query: query,
            body: body,
            authenticated: true,
            isRetry: true,
          );
        }
      }

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final errorObj = decoded['error'];
        final message = errorObj is Map
            ? (errorObj['message'] as String? ?? 'Request failed')
            : (decoded['message'] as String? ?? 'HTTP ${resp.statusCode}');
        final code = errorObj is Map ? errorObj['code'] as String? : null;
        throw ApiException(resp.statusCode, message, code);
      }

      return decoded;
    } on ApiException {
      rethrow;
    } on SocketException catch (e) {
      throw ApiException(0, 'Network unreachable: ${e.message}', 'NETWORK_ERROR');
    } on HttpException catch (e) {
      throw ApiException(0, 'HTTP error: ${e.message}', 'HTTP_ERROR');
    } finally {
      client.close(force: true);
    }
  }
}
