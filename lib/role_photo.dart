import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class RolePhoto {
  RolePhoto(Uint8List bytes) : _bytes = bytes, automatic = false;
  RolePhoto.fromPortrait(Uint8List bytes) : _bytes = bytes, automatic = true;
  RolePhoto._restore(String encoded, {this.automatic = false})
    : _encoded = encoded;

  final bool automatic;
  Object get stored => automatic ? {'frame': encoded} : encoded;

  static RolePhoto? restorePhoto(String? encoded) =>
      encoded == null || encoded.isEmpty ? null : RolePhoto._restore(encoded);

  Uint8List? _bytes;
  String? _encoded;
  MemoryImage? _image;

  Uint8List get bytes => _bytes ??= base64Decode(_encoded!);

  ImageProvider? get image {
    if (_image != null) return _image;
    try {
      return _image = MemoryImage(bytes);
    } on FormatException {
      return null;
    }
  }

  String get encoded => _encoded ??= base64Encode(_bytes!);

  void evict() {
    if (_image case final image?) {
      PaintingBinding.instance.imageCache.evict(image);
    }
  }

  static Map<String, ValueNotifier<RolePhoto?>> restore(String? saved) {
    if (saved == null) return {};
    try {
      final data = jsonDecode(saved);
      if (data is Map<String, dynamic>) {
        return {
          for (final entry in data.entries)
            if (entry.value case final String encoded when encoded.isNotEmpty)
              entry.key: ValueNotifier(RolePhoto._restore(encoded))
            else if (entry.value case {
              'frame': final String frame,
            } when frame.isNotEmpty)
              entry.key: ValueNotifier(
                RolePhoto._restore(frame, automatic: true),
              ),
        };
      }
    } on FormatException {
      return {};
    }
    return {};
  }
}
