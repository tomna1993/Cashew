import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/accountAndBackup.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:universal_html/html.dart' as html;

class RemoteSyncPairingConfig {
  final String url;
  final String token;

  const RemoteSyncPairingConfig({
    required this.url,
    required this.token,
  });
}

RemoteSyncPairingConfig? pendingRemoteSyncPairing;

class RemoteSyncFile {
  final String name;
  final DateTime modifiedTime;
  final int size;

  const RemoteSyncFile({
    required this.name,
    required this.modifiedTime,
    required this.size,
  });

  factory RemoteSyncFile.fromJson(Map<String, dynamic> json) {
    final String rawTime = (json['modifiedTime'] ?? '').toString();
    final DateTime parsedTime =
        DateTime.tryParse(rawTime)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final dynamic rawSize = json['size'];
    final int parsedSize = rawSize is int
        ? rawSize
        : int.tryParse(rawSize?.toString() ?? '0') ?? 0;

    return RemoteSyncFile(
      name: (json['name'] ?? '').toString(),
      modifiedTime: parsedTime,
      size: parsedSize,
    );
  }
}

String normalizeRemoteSyncUrl(String rawUrl) {
  String cleaned = rawUrl.trim();
  while (cleaned.endsWith('/')) {
    cleaned = cleaned.substring(0, cleaned.length - 1);
  }
  return cleaned;
}

String getRemoteSyncUrl() {
  return normalizeRemoteSyncUrl(
      (appStateSettings["remoteSyncUrl"] ?? "").toString());
}

String getRemoteSyncToken() {
  return (appStateSettings["remoteSyncToken"] ?? "").toString().trim();
}

bool isCustomSyncConfigured() {
  final String url = getRemoteSyncUrl();
  final String token = getRemoteSyncToken();
  return url.isNotEmpty && token.isNotEmpty;
}

bool isSyncLoggedIn() {
  return isCustomSyncConfigured();
}

Map<String, String> _remoteSyncHeaders({
  String? overrideToken,
  String? contentType,
}) {
  final String token = (overrideToken ?? getRemoteSyncToken()).trim();
  return {
    'Authorization': 'Bearer $token',
    if (contentType != null) 'Content-Type': contentType,
  };
}

Uri _buildSyncUri(String path, {String? overrideBaseUrl}) {
  final String baseUrl =
      normalizeRemoteSyncUrl(overrideBaseUrl ?? getRemoteSyncUrl());
  return Uri.parse('$baseUrl$path');
}

void _ensureOk(http.Response response, String action) {
  if (response.statusCode < 200 || response.statusCode >= 300) {
    final String body = response.body.trim();
    throw Exception(
      'Remote sync $action failed (${response.statusCode})${body.isNotEmpty ? ': $body' : ''}',
    );
  }
}

Future<List<RemoteSyncFile>> listRemoteSyncFiles({
  String? overrideBaseUrl,
  String? overrideToken,
}) async {
  final http.Response response = await http
      .get(
        _buildSyncUri('/sync', overrideBaseUrl: overrideBaseUrl),
        headers: _remoteSyncHeaders(overrideToken: overrideToken),
      )
      .timeout(const Duration(seconds: 20));
  _ensureOk(response, 'list');

  final dynamic decoded = jsonDecode(response.body);
  if (decoded is! List) {
    throw Exception('Remote sync list returned unexpected JSON.');
  }
  return decoded
      .whereType<Map>()
      .map((item) => RemoteSyncFile.fromJson(Map<String, dynamic>.from(item)))
      .toList();
}

Future<Uint8List> downloadRemoteSyncFile(String fileName) async {
  final String encoded = Uri.encodeComponent(fileName);
  final http.Response response = await http
      .get(
        _buildSyncUri('/sync/$encoded'),
        headers: _remoteSyncHeaders(),
      )
      .timeout(const Duration(seconds: 30));
  _ensureOk(response, 'download $fileName');
  return response.bodyBytes;
}

Future<RemoteSyncFile> uploadRemoteSyncFile(
  String fileName,
  Uint8List bytes,
) async {
  final String encoded = Uri.encodeComponent(fileName);
  final http.Response response = await http
      .put(
        _buildSyncUri('/sync/$encoded'),
        headers: _remoteSyncHeaders(
          contentType: fileName.endsWith('.json')
              ? 'application/json; charset=utf-8'
              : 'application/octet-stream',
        ),
        body: bytes,
      )
      .timeout(const Duration(seconds: 30));
  _ensureOk(response, 'upload $fileName');

  final dynamic decoded = jsonDecode(response.body);
  if (decoded is Map) {
    return RemoteSyncFile.fromJson(Map<String, dynamic>.from(decoded));
  }
  return RemoteSyncFile(
    name: fileName,
    modifiedTime: DateTime.now().toUtc(),
    size: bytes.length,
  );
}

Future<void> deleteRemoteSyncFile(String fileName) async {
  final String encoded = Uri.encodeComponent(fileName);
  final http.Response response = await http
      .delete(
        _buildSyncUri('/sync/$encoded'),
        headers: _remoteSyncHeaders(),
      )
      .timeout(const Duration(seconds: 20));
  if (response.statusCode == 404) return;
  _ensureOk(response, 'delete $fileName');
}

Future<int> deleteAllRemoteSyncFiles() async {
  final List<RemoteSyncFile> files = await listRemoteSyncFiles();
  int deleted = 0;
  for (final RemoteSyncFile file in files) {
    if (!file.name.startsWith('sync-') || !file.name.endsWith('.sqlite')) {
      continue;
    }
    await deleteRemoteSyncFile(file.name);
    deleted++;
  }
  return deleted;
}

Future<List<RemoteSyncFile>> testRemoteSyncConnection({
  required String baseUrl,
  required String token,
}) async {
  return await listRemoteSyncFiles(
    overrideBaseUrl: baseUrl,
    overrideToken: token,
  );
}

String? encodeRemoteSyncPairing(String baseUrl, String token) {
  final String cleanedUrl = normalizeRemoteSyncUrl(baseUrl);
  final String cleanedToken = token.trim();
  if (cleanedUrl.isEmpty || cleanedToken.isEmpty) return null;
  if (!cleanedUrl.startsWith('https://') && !cleanedUrl.startsWith('http://')) {
    return null;
  }
  final String payload = jsonEncode({
    'v': 1,
    'u': cleanedUrl,
    't': cleanedToken,
  });
  return base64Url.encode(utf8.encode(payload)).replaceAll('=', '');
}

String? buildRemoteSyncPairingUrl({
  String? baseUrl,
  String? token,
}) {
  final String? encoded = encodeRemoteSyncPairing(
    baseUrl ?? getRemoteSyncUrl(),
    token ?? getRemoteSyncToken(),
  );
  if (encoded == null) return null;
  if (!kIsWeb) return null;
  final Uri base = Uri.base;
  if (!base.hasScheme ||
      (base.scheme != 'http' && base.scheme != 'https') ||
      base.host.isEmpty) {
    return null;
  }
  final String path = base.path.isEmpty ? '/' : base.path;
  return '${base.origin}$path#sync=$encoded';
}

bool _fragmentContainsSyncParam(String fragment) {
  String cleaned = fragment;
  if (cleaned.startsWith('/')) cleaned = cleaned.substring(1);
  if (cleaned.isEmpty) return false;
  for (final String part in cleaned.split('&')) {
    if (part.startsWith('sync=')) return true;
  }
  return false;
}

RemoteSyncPairingConfig? parseRemoteSyncPairingFromUri(Uri uri) {
  try {
    String fragment = uri.fragment;
    if (fragment.startsWith('/')) fragment = fragment.substring(1);
    if (fragment.isEmpty) return null;

    String? encoded;
    for (final String part in fragment.split('&')) {
      if (part.startsWith('sync=')) {
        encoded = part.substring(5).trim();
        break;
      }
    }
    if (encoded == null || encoded.isEmpty) return null;

    final int remainder = encoded.length % 4;
    final String padded =
        remainder == 0 ? encoded : encoded + ('=' * (4 - remainder));
    final String jsonStr = utf8.decode(base64Url.decode(padded));
    final dynamic decoded = jsonDecode(jsonStr);
    if (decoded is! Map) return null;

    final dynamic version = decoded['v'];
    if (version != null && version != 1) return null;

    final String url = normalizeRemoteSyncUrl((decoded['u'] ?? '').toString());
    final String token = (decoded['t'] ?? '').toString().trim();
    final Uri? parsedUrl = Uri.tryParse(url);
    if (parsedUrl == null ||
        (parsedUrl.scheme != 'https' && parsedUrl.scheme != 'http') ||
        parsedUrl.host.isEmpty) {
      return null;
    }
    if (token.isEmpty) return null;

    return RemoteSyncPairingConfig(url: url, token: token);
  } catch (_) {
    return null;
  }
}

void captureRemoteSyncPairingFromBrowserUrl() {
  if (!kIsWeb) return;
  try {
    final Uri? uri = Uri.tryParse(html.window.location.href);
    if (uri == null || !_fragmentContainsSyncParam(uri.fragment)) return;

    final RemoteSyncPairingConfig? parsed = parseRemoteSyncPairingFromUri(uri);
    if (parsed != null) {
      pendingRemoteSyncPairing = parsed;
    }

    if (uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      final String cleanUrl =
          '${uri.origin}${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
      html.window.history.replaceState(null, '', cleanUrl);
    }
  } catch (_) {
    // Ignore restricted browser history contexts.
  }
}

String generateSecureSyncToken({int byteLength = 24}) {
  final Random rng = Random.secure();
  final Uint8List bytes =
      Uint8List.fromList(List<int>.generate(byteLength, (_) => rng.nextInt(256)));
  return base64Url.encode(bytes).replaceAll('=', '');
}

String? getSameOriginSyncUrl() {
  if (!kIsWeb) return null;
  final Uri base = Uri.base;
  if (!base.hasScheme ||
      (base.scheme != 'http' && base.scheme != 'https') ||
      base.host.isEmpty) {
    return null;
  }
  return base.origin;
}

Future<bool> checkSameOriginSetupAvailable() async {
  if (!kIsWeb) return false;
  if (isCustomSyncConfigured()) return false;
  if (pendingRemoteSyncPairing != null) return false;
  final String? origin = getSameOriginSyncUrl();
  if (origin == null) return false;

  try {
    final http.Response response = await http
        .get(Uri.parse('$origin/sync/status'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return false;
    final String contentType =
        (response.headers['content-type'] ?? '').toLowerCase();
    if (!contentType.contains('application/json')) return false;
    final dynamic decoded = jsonDecode(response.body);
    if (decoded is! Map) return false;
    return decoded['setupAvailable'] == true &&
        decoded['dbConfigured'] == true;
  } catch (_) {
    return false;
  }
}

Future<void> initializeRemoteSyncServer({
  required String baseUrl,
  required String token,
}) async {
  final http.Response response = await http
      .post(
        _buildSyncUri('/sync/setup', overrideBaseUrl: baseUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'token': token.trim()}),
      )
      .timeout(const Duration(seconds: 15));
  _ensureOk(response, 'setup');
}
