import 'dart:io';

import 'package:path_provider/path_provider.dart';

class BeautyFiles {
  BeautyFiles(this.folder);
  final Directory folder;
  static Future<BeautyFiles> open() async {
    final dir = await getApplicationSupportDirectory();
    return BeautyFiles(Directory('${dir.path}/beauty'));
  }

  static final _name = RegExp(r'^packs-[0-9]+\.json$');

  static Future<Map<String, Object?>> restore(
    Map<String, Object?> values,
  ) async {
    final token = values['beautyPacks'];
    if (token is! String || !_name.hasMatch(token)) return values;
    final storage = await open();
    final file = File('${storage.folder.path}/$token');
    return {
      ...values,
      'beautyPacks': await file.exists() ? await file.readAsString() : null,
    };
  }

  Future<void> write(
    String source,
    Future<void> Function(String) commit,
  ) async {
    await folder.create(recursive: true);
    final token = 'packs-${DateTime.now().microsecondsSinceEpoch}.json';
    final file = File('${folder.path}/$token');
    try {
      if (source != '[]') await file.writeAsString(source, flush: true);
      await commit(source == '[]' ? '[]' : token);
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
    try {
      await for (final entry in folder.list(followLinks: false)) {
        if (entry is File &&
            entry.uri.pathSegments.last != token &&
            _name.hasMatch(entry.uri.pathSegments.last))
          await entry.delete();
      }
    } on FileSystemException {
      // A later successful write retries cleanup without reverting the committed selection.
    }
  }
}
