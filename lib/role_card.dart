import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'avatar_crop.dart' show renderRolePicture;
import 'role_catalog.dart';
import 'role_photo.dart';
import 'voice_account.dart';

const maxRoleCardBytes = 32 * 1024 * 1024;
typedef ImportedRoleCard = ({
  ChatRole role,
  RolePhoto? photo,
  RolePhoto? cover,
});

Future<Uint8List> exportRoleCard(
  ChatRole role,
  RolePhoto? photo,
  RolePhoto? cover,
) async {
  Future<Uint8List?> source(RolePhoto? value, String? asset) async {
    if (value != null) return value.bytes;
    if (asset == null) return null;
    final data = await rootBundle.load('assets/characters/$asset');
    return Uint8List.sublistView(data);
  }

  // Only the explicit export action reads the images. Preserve the saved
  // cover's framing and decode an avatar just once for both outputs.
  final background = await source(cover, role.card);
  final portrait = await source(photo, role.image);
  final Uint8List image;
  Uint8List? avatar;
  final String picture;
  if (background != null) {
    picture = 'cover';
    image = await _png(background);
    if (portrait != null) avatar = await _png(portrait);
  } else if (portrait != null) {
    picture = 'avatar';
    final original = await _decodeImage(portrait);
    try {
      final ratio = role.portraitRatio;
      if (original.width == (original.height * ratio).round()) {
        image = await _encodeImage(original);
      } else {
        image = await renderRolePicture(
          original,
          coverAspectRatio: ratio,
          center: ui.Offset(original.width / 2, original.height / 2),
          zoom: 1,
        );
        avatar = await _encodeImage(original);
      }
    } finally {
      original.dispose();
    }
  } else {
    picture = 'placeholder';
    image = await _placeholder(role.portraitRatio);
  }
  final bytes = await compute(_encodeCard, (role, image, avatar, picture));
  if (bytes.length > maxRoleCardBytes)
    throw const FormatException('角色卡超过 32 MB');
  return bytes;
}

Uint8List _encodeCard((ChatRole, Uint8List, Uint8List?, String) input) {
  final (role, image, avatar, picture) = input;
  final json = jsonEncode({
    'spec': 'chara_card_v2',
    'spec_version': '2.0',
    'data': {
      'name': role.name,
      'description': role.description,
      'first_mes': role.opening,
      'personality': '',
      'scenario': '',
      'mes_example': '',
      'creator_notes': '',
      'system_prompt': '',
      'post_history_instructions': '',
      'alternate_greetings': [],
      'tags': [],
      'creator': '',
      'character_version': '',
      'extensions': {
        'relink': {
          'picture': picture,
          if (avatar != null) 'avatarData': base64Encode(avatar),
          'category': role.category,
          if (role.title != null) 'title': role.title,
          if (role.aspectRatio != null) 'aspectRatio': role.aspectRatio,
          if (role.voiceOutput.isNotEmpty) 'voiceOutput': role.voiceOutput,
          if (role.accountVoice != null)
            'accountVoice': role.accountVoice!.toJson(),
          if (role.voicePlaybackRate != 1)
            'voicePlaybackRate': role.voicePlaybackRate,
        },
      },
    },
  });
  final text = ascii.encode('chara\u0000' + base64Encode(utf8.encode(json)));
  final chunk = Uint8List(text.length + 12);
  final data = ByteData.sublistView(chunk);
  data.setUint32(0, text.length);
  chunk.setAll(4, ascii.encode('tEXt'));
  chunk.setAll(8, text);
  data.setUint32(chunk.length - 4, _crc(chunk, 4, chunk.length - 4));
  final end = image.length - 12;
  return (BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(image, 0, end))
        ..add(chunk)
        ..add(Uint8List.sublistView(image, end)))
      .takeBytes();
}

final _crcTable = List<int>.generate(256, (n) {
  for (var i = 0; i < 8; i++) {
    n = n.isOdd ? 0xedb88320 ^ (n >> 1) : n >> 1;
  }
  return n;
});

int _crc(Uint8List bytes, int start, int end) {
  var value = 0xffffffff;
  for (var i = start; i < end; i++) {
    value = _crcTable[(value ^ bytes[i]) & 255] ^ (value >> 8);
  }
  return value ^ 0xffffffff;
}

String _pngCardText(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  Uint8List? v2, v3;
  for (int offset = 8; offset + 12 <= bytes.length;) {
    final length = data.getUint32(offset);
    final start = offset + 8;
    final end = start + length;
    if (end + 4 > bytes.length) break;
    final type = data.getUint32(offset + 4);
    if (type == 0x49454e44 && length == 0) {
      final payload = v3 ?? v2;
      if (payload == null)
        throw const FormatException('图片里没有角色资料，请选择原始 PNG 角色卡');
      return utf8.decode(base64Decode(ascii.decode(payload)));
    }
    if (type == 0x74455874 && length > 5) {
      final key = String.fromCharCodes(bytes, start, start + 6).toLowerCase();
      if (key == 'chara\u0000' || key.startsWith('ccv3\u0000')) {
        if (_crc(bytes, offset + 4, end) != data.getUint32(end)) break;
        if (key.startsWith('ccv3')) {
          v3 = Uint8List.sublistView(bytes, start + 5, end);
        } else {
          v2 = Uint8List.sublistView(bytes, start + 6, end);
        }
      }
    }
    offset = end + 4;
  }
  throw const FormatException('角色卡图片不完整');
}

typedef _Parsed = ({ChatRole role, Uint8List? photo, Uint8List? cover});

_Parsed _parseCard((Uint8List, String) input) {
  final (bytes, group) = input;
  final png =
      bytes.length >= 8 &&
      ByteData.sublistView(bytes).getUint64(0) == 0x89504e470d0a1a0a;
  final json = jsonDecode(png ? _pngCardText(bytes) : utf8.decode(bytes));
  if (json is! Map) throw const FormatException();
  final data = json['data'] ?? json;
  if (data is! Map ||
      data['name'] is! String ||
      (data['name'] as String).trim().isEmpty ||
      (data['description'] is! String && data['first_mes'] is! String)) {
    throw const FormatException('没有找到角色名称或人设');
  }
  final extra = switch (data['extensions']) {
    {'relink': final Map fields} => fields,
    _ => const {},
  };
  String? string(Object? value) => value is String ? value : null;
  Uint8List? image(String key) {
    final encoded = string(extra[key]);
    return encoded == null ? null : base64Decode(encoded);
  }

  final picture = extra['picture'];
  final ratio = extra['aspectRatio'];
  final speed = extra['voicePlaybackRate'];
  return (
    role: ChatRole(
      (data['name'] as String).trim(),
      [
        for (final key in ['description', 'personality', 'scenario'])
          if (string(data[key]) case final value? when value.isNotEmpty) value,
      ].join('\n\n'),
      opening: string(data['first_mes']) ?? '',
      category: string(extra['category']) ?? group,
      title: string(extra['title']),
      aspectRatio: ratio is num && ratio.isFinite ? ratio.toDouble() : null,
      voiceOutput: string(extra['voiceOutput']) ?? '',
      accountVoice: RoleVoiceSelection.read(extra['accountVoice']),
      voicePlaybackRate: speed is num
          ? speed.clamp(minVoicePlaybackRate, maxVoicePlaybackRate).toDouble()
          : 1,
    ),
    photo: png && picture == null
        ? bytes
        : image('avatarData') ?? (png && picture == 'avatar' ? bytes : null),
    cover: png && picture == 'cover' ? bytes : image('coverData'),
  );
}

Future<ImportedRoleCard> importRoleCard(Uint8List bytes, String group) async {
  if (bytes.length > maxRoleCardBytes)
    throw const FormatException('角色卡超过 32 MB');
  final card = await compute(_parseCard, (bytes, group));
  Future<RolePhoto?> picture(Uint8List? bytes) async =>
      bytes == null ? null : RolePhoto(await _png(bytes));
  return (
    role: card.role,
    photo: await picture(card.photo),
    cover: await picture(card.cover),
  );
}

Future<Uint8List> _png(Uint8List source) async {
  final image = await _decodeImage(source);
  try {
    return await _encodeImage(image);
  } finally {
    image.dispose();
  }
}

Future<ui.Image> _decodeImage(Uint8List source) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(source);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width, height = descriptor.height;
    if (width * height > 40000000) throw const FormatException('角色卡图片尺寸过大');
    codec = await descriptor.instantiateCodec(
      targetWidth: width >= height && width > 1536 ? 1536 : null,
      targetHeight: height > width && height > 1536 ? 1536 : null,
    );
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<Uint8List> _encodeImage(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  if (data == null) throw const FormatException();
  return Uint8List.sublistView(data);
}

Future<Uint8List> _placeholder(double ratio) async {
  final width = ratio > 1 ? 768 : (768 * ratio).round();
  final height = ratio > 1 ? (768 / ratio).round() : 768;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawPaint(
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset(width * .3125, 0),
        ui.Offset(width * .65625, height.toDouble()),
        const [
          ui.Color(0xff009bea),
          ui.Color(0xff00aff9),
          ui.Color(0xffe0f5ff),
          ui.Color(0xff94d8ff),
        ],
        const [0, .42, .62, 1],
      ),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      return await _encodeImage(image);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
