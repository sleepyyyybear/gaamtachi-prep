import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'clinic_directory_service.dart';

// Phone only. The browser build keeps the list in memory instead.

/// Public data, so a plain file is enough. Written to a temp file and renamed,
/// so a crash cannot leave half a list behind.
class FileClinicCache implements ClinicCache {
  FileClinicCache({this.name = 'clinics.json'});
  final String name;
  Future<File> _file() async => File(p.join((await getApplicationSupportDirectory()).path, name));

  @override
  Future<String?> read() async {
    final f = await _file();
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String json) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> clear() async {
    final f = await _file();
    if (await f.exists()) await f.delete();
  }
}
