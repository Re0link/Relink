import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'chat_beauty.dart';

Future<Uint8List> readBeautyBytes(Stream<List<int>> stream, int limit) async {
  final result = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (result.length + chunk.length > limit)
      throw const FormatException('文件太大，请换一份素材');
    result.add(chunk);
  }
  return result.takeBytes();
}

String _title(String name) {
  final value = name
      .replaceFirst(
        RegExp(r'(\.9)?\.(png|apng|gif|webp)$', caseSensitive: false),
        '',
      )
      .trim();
  if (value.isEmpty) return '我的装扮';
  return String.fromCharCodes(value.runes.take(18));
}

BeautyPack picturePack(String name, Uint8List image, {required bool avatar}) {
  final title = _title(name);
  final art = {'name': title, 'art': true};
  const key = 'picture';
  final style = avatar
      ? {
          'frame': {
            key: {'name': title, 'image': base64Encode(image), 'inset': .18},
          },
        }
      : {
          for (final part in ['userBubble', 'replyBubble']) part: {key: art},
        };
  return BeautyPack.fromDocument({
    'version': 1,
    'id': 'local-' + DateTime.now().microsecondsSinceEpoch.toString(),
    'name': title,
    'styles': style,
    if (!avatar) 'bubble': {'image': base64Encode(image)},
  });
}
