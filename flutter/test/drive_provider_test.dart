import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/data/backup/drive_backup_provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A small fake of the parts of Drive v3 the provider uses (appDataFolder only).
class FakeDrive {
  final Map<String, ({String name, List<int> bytes, String created})> files = {};
  final List<String> auth = [];
  int _n = 0;
  int status = 200; // set to 401 or 403 to simulate refusals
  String body403 = '';
  bool duplicateNextCreate = false;

  http.Client client() => MockClient((r) async {
        auth.add(r.headers['authorization'] ?? '');
        if (status != 200) return http.Response(status == 403 ? body403 : '', status);
        final path = r.url.path;
        if (r.method == 'GET' && path == '/drive/v3/files') {
          expect(r.url.queryParameters['spaces'], 'appDataFolder');
          final q = r.url.queryParameters['q'];
          final name = q == null ? null : RegExp(r"name = '(.*)'").firstMatch(q)!.group(1)!.replaceAll("\\'", "'");
          final out = [
            for (final e in files.entries)
              if (name == null || e.value.name == name) {'id': e.key, 'name': e.value.name, 'createdTime': e.value.created}
          ];
          return http.Response(jsonEncode({'files': out}), 200);
        }
        final m = RegExp(r'^/drive/v3/files/(.+)$').firstMatch(path);
        if (r.method == 'GET' && m != null) {
          final f = files[m.group(1)];
          if (f == null) return http.Response('', 404);
          expect(r.url.queryParameters['alt'], 'media');
          return http.Response.bytes(f.bytes, 200);
        }
        if (r.method == 'DELETE' && m != null) {
          return files.remove(m.group(1)) == null ? http.Response('', 404) : http.Response('', 204);
        }
        if (r.method == 'POST' && path == '/upload/drive/v3/files') {
          expect(r.url.queryParameters['uploadType'], 'multipart');
          final parsed = _multipart(r);
          final id = 'id${_n++}';
          files[id] = (name: parsed.$1, bytes: parsed.$2, created: '2026-10-23T20:00:${(_n).toString().padLeft(2, '0')}Z');
          if (duplicateNextCreate) {
            // another phone created the same name a moment earlier
            duplicateNextCreate = false;
            final other = 'id${_n++}';
            files[other] = (name: parsed.$1, bytes: [9, 9, 9], created: '2026-10-23T19:59:00Z');
          }
          return http.Response(jsonEncode({'id': id}), 200);
        }
        final u = RegExp(r'^/upload/drive/v3/files/(.+)$').firstMatch(path);
        if (r.method == 'PATCH' && u != null) {
          final f = files[u.group(1)];
          if (f == null) return http.Response('', 404);
          files[u.group(1)!] = (name: f.name, bytes: r.bodyBytes, created: f.created);
          return http.Response('{}', 200);
        }
        return http.Response('unexpected ${r.method} $path', 500);
      });

  /// (name, bytes) from a multipart/related body: a JSON part, then the file part.
  (String, List<int>) _multipart(http.Request r) {
    final boundary = RegExp(r'boundary=(.+)$').firstMatch(r.headers['content-type']!)!.group(1)!;
    final b = r.bodyBytes;
    final sep = utf8.encode('--$boundary');
    final idx = <int>[];
    for (var i = 0; i + sep.length <= b.length; i++) {
      var ok = true;
      for (var j = 0; j < sep.length && ok; j++) {
        ok = b[i + j] == sep[j];
      }
      if (ok) idx.add(i);
    }
    expect(idx.length, 3); // two parts and the closing marker
    List<int> part(int from, int to) {
      final p = b.sublist(from + sep.length, to);
      final cut = _find(p, utf8.encode('\r\n\r\n'));
      return p.sublist(cut + 4, p.length - 2); // drop the CRLF before the next boundary
    }

    final meta = jsonDecode(utf8.decode(part(idx[0], idx[1]))) as Map;
    expect(meta['parents'], ['appDataFolder']);
    return (meta['name'] as String, part(idx[1], idx[2]));
  }

  static int _find(List<int> hay, List<int> needle) {
    for (var i = 0; i + needle.length <= hay.length; i++) {
      var ok = true;
      for (var j = 0; j < needle.length && ok; j++) {
        ok = hay[i + j] == needle[j];
      }
      if (ok) return i;
    }
    return -1;
  }
}

void main() {
  late FakeDrive drive;
  late DriveBackupProvider p;
  var tokens = 0;

  setUp(() {
    drive = FakeDrive();
    tokens = 0;
    p = DriveBackupProvider(accessToken: () async => 'tok${tokens++}', client: drive.client());
  });

  test('write, list, read round trip with binary bytes', () async {
    final bytes = List<int>.generate(300, (i) => i % 256);
    await p.write('chunk-000000.bin', bytes);
    expect(await p.list(), ['chunk-000000.bin']);
    expect(await p.read('chunk-000000.bin'), bytes);
    expect(await p.read('missing.bin'), isNull);
  });

  test('a fresh access token is asked for on every request', () async {
    await p.write('a.bin', [1]);
    await p.list();
    expect(drive.auth.toSet().length, drive.auth.length);
    expect(drive.auth.every((a) => a.startsWith('Bearer tok')), isTrue);
  });

  test('writing an existing name without overwrite is refused; with overwrite it replaces', () async {
    await p.write('a.bin', [1, 2]);
    await expectLater(p.write('a.bin', [3]), throwsA(isA<BackupNameTaken>()));
    await p.write('a.bin', [3], overwrite: true);
    expect(await p.read('a.bin'), [3]);
    expect(drive.files, hasLength(1));
  });

  test('two phones creating the same name at once: the older file wins and the loser cleans up', () async {
    drive.duplicateNextCreate = true;
    await expectLater(p.write('chunk-000001.bin', [1]), throwsA(isA<BackupNameTaken>()));
    expect(drive.files, hasLength(1));
    expect(await p.read('chunk-000001.bin'), [9, 9, 9]);
  });

  test('delete removes every file with that name, and a missing one is fine', () async {
    await p.write('a.bin', [1]);
    await p.write('b.bin', [2]);
    await p.delete('a.bin');
    await p.delete('nope.bin');
    expect(await p.list(), ['b.bin']);
  });

  test('a name with an apostrophe is escaped in the query', () async {
    await p.write("it's.bin", [1]);
    expect(await p.read("it's.bin"), [1]);
  });

  test('401 and 403 mean the sign-in is gone; a full account is reported as such', () async {
    drive.status = 401;
    await expectLater(p.list(), throwsA(isA<BackupAuthLost>()));
    drive.status = 403;
    await expectLater(p.list(), throwsA(isA<BackupAuthLost>()));
    drive.body403 = '{"error":{"errors":[{"reason":"storageQuotaExceeded"}]}}';
    await expectLater(p.list(), throwsA(isA<BackupQuotaExceeded>()));
    drive.status = 500;
    await expectLater(p.list(), throwsException);
  });

  test('a token source that cannot give a token stops the call', () async {
    final q = DriveBackupProvider(accessToken: () async => throw const BackupAuthLost('no'), client: drive.client());
    await expectLater(q.list(), throwsA(isA<BackupAuthLost>()));
  });
}
