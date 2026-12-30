import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/model_service_picker.dart';
import '../lib/voice_output.dart';

void main() {
  test('every media preset reaches its SDK transport', () async {
    final presets = [
      for (final MapEntry(key: id, value: p) in mediaPresets.entries)
        for (final kind in ['image', 'video'])
          if ((kind == 'image' ? p.image : p.video) case final model?)
            {
              'provider': id,
              'baseURL': p.baseURL,
              'model': model,
              'kind': kind,
            },
      for (final p in VoiceProtocol.values)
        {
          'provider': p.name,
          'baseURL': p.base,
          'model': p.model,
          'kind': 'voice',
          'voice': p.defaultVoice,
        },
    ];
    final process = await Process.start('node', ['dsh/media-matrix-test.mjs']);
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdin.add(utf8.encode(jsonEncode(presets)));
    await process.stdin.close();
    expect(await process.exitCode, 0, reason: await errors);
    expect(jsonDecode(await output), {
      'platforms': 32,
      'voice': 16,
      'image': 21,
      'video': 16,
    });
  });
}
