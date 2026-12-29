import 'dart:convert';
import 'dart:typed_data';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/accountAndBackup.dart';
import 'package:http/http.dart' as http;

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
  return isCustomSyncConfigured() || googleUser != null;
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
        headers: _remoteSyncHeaders(contentType: 'application/octet-stream'),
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
