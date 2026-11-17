import 'dart:convert';

import 'package:http/http.dart' as http;

import 'backup_provider.dart';

/// Google Drive, hidden app data folder (`appDataFolder`, scope
/// `https://www.googleapis.com/auth/drive.appdata`). Only this app can see the files, the
/// person does not see them in Drive, and Google deletes them when the app is removed from the
/// account.
///
/// Written from the Drive v3 REST documentation and not run against the real service. Check
/// the calls below on a real account before relying on it.
///
/// Drive does not enforce unique names, so [write] without `overwrite` checks for a clash
/// after creating the file: the file created first (by `createdTime`) wins and the loser
/// deletes its own copy and reports [BackupNameTaken].
class DriveBackupProvider implements BackupProvider {
  DriveBackupProvider({required this.accessToken, http.Client? client, Uri? apiBase, Uri? uploadBase})
      : _http = client ?? http.Client(),
        _api = apiBase ?? Uri.parse('https://www.googleapis.com/drive/v3'),
        _upload = uploadBase ?? Uri.parse('https://www.googleapis.com/upload/drive/v3');

  /// A fresh access token for `drive.appdata`. Called for every request, so it can refresh.
  /// Throws [BackupAuthLost] when none can be had without a person.
  final Future<String> Function() accessToken;
  final http.Client _http;
  final Uri _api;
  final Uri _upload;

  static const String scope = 'https://www.googleapis.com/auth/drive.appdata';

  @override
  BackupProviderKind get kind => BackupProviderKind.drive;

  Future<Map<String, String>> _headers([Map<String, String>? more]) async =>
      {'authorization': 'Bearer ${await accessToken()}', ...?more};

  Never _fail(http.Response r) {
    if (r.statusCode == 401) throw const BackupAuthLost('drive 401');
    if (r.statusCode == 403 && r.body.contains('storageQuotaExceeded')) throw const BackupQuotaExceeded();
    if (r.statusCode == 403) throw const BackupAuthLost('drive 403');
    throw Exception('drive ${r.statusCode}');
  }

  /// Every file in the folder: id, name and creation time, oldest first.
  Future<List<_File>> _files({String? name}) async {
    final out = <_File>[];
    String? page;
    do {
      final q = <String, String>{
        'spaces': 'appDataFolder',
        'fields': 'nextPageToken,files(id,name,createdTime)',
        'pageSize': '1000',
        if (name != null) 'q': "name = '${name.replaceAll("'", "\\'")}'",
        if (page != null) 'pageToken': page,
      };
      final r = await _http.get(Uri.parse('$_api/files').replace(queryParameters: q), headers: await _headers());
      if (r.statusCode != 200) _fail(r);
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      for (final f in (j['files'] as List? ?? const [])) {
        out.add(_File(f['id'] as String, f['name'] as String, f['createdTime'] as String? ?? ''));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    out.sort((a, b) => a.created.compareTo(b.created));
    return out;
  }

  @override
  Future<List<String>> list() async => {for (final f in await _files()) f.name}.toList();

  @override
  Future<List<int>?> read(String name) async {
    final f = await _files(name: name);
    if (f.isEmpty) return null;
    final r = await _http.get(Uri.parse('$_api/files/${f.first.id}').replace(queryParameters: {'alt': 'media'}),
        headers: await _headers());
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) _fail(r);
    return r.bodyBytes;
  }

  @override
  Future<void> write(String name, List<int> bytes, {bool overwrite = false}) async {
    final existing = await _files(name: name);
    if (existing.isNotEmpty) {
      if (!overwrite) throw BackupNameTaken(name);
      final r = await _http.patch(
        Uri.parse('$_upload/files/${existing.first.id}').replace(queryParameters: {'uploadType': 'media'}),
        headers: await _headers({'content-type': 'application/octet-stream'}),
        body: bytes,
      );
      if (r.statusCode != 200) _fail(r);
      return;
    }
    final id = await _create(name, bytes);
    if (overwrite) return;
    // Two phones may have created the same name at once. The oldest wins.
    final now = await _files(name: name);
    if (now.length > 1 && now.first.id != id) {
      await _http.delete(Uri.parse('$_api/files/$id'), headers: await _headers());
      throw BackupNameTaken(name);
    }
  }

  Future<String> _create(String name, List<int> bytes) async {
    const boundary = 'gaamtachi-boundary-7d1f';
    final meta = jsonEncode({'name': name, 'parents': ['appDataFolder']});
    final body = <int>[
      ...utf8.encode('--$boundary\r\ncontent-type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'),
      ...utf8.encode('--$boundary\r\ncontent-type: application/octet-stream\r\n\r\n'),
      ...bytes,
      ...utf8.encode('\r\n--$boundary--'),
    ];
    final r = await _http.post(
      Uri.parse('$_upload/files').replace(queryParameters: {'uploadType': 'multipart', 'fields': 'id'}),
      headers: await _headers({'content-type': 'multipart/related; boundary=$boundary'}),
      body: body,
    );
    if (r.statusCode != 200) _fail(r);
    return (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['id'] as String;
  }

  @override
  Future<void> delete(String name) async {
    for (final f in await _files(name: name)) {
      final r = await _http.delete(Uri.parse('$_api/files/${f.id}'), headers: await _headers());
      if (r.statusCode != 204 && r.statusCode != 404) _fail(r);
    }
  }
}

class _File {
  const _File(this.id, this.name, this.created);
  final String id;
  final String name;
  final String created;
}
