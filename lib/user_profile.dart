import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class UserProfile {
  const UserProfile({
    this.fullName = '',
    this.gender = '',
    this.persona = '',
    this.photo,
  });

  static const defaultDisplayName = 'User';

  final String fullName, gender, persona;
  final Uint8List? photo;

  String get displayName => fullName.isEmpty ? defaultDisplayName : fullName;

  ImageProvider? get image {
    final bytes = photo;
    return bytes == null ? null : MemoryImage(bytes);
  }

  static void evictPhoto(Uint8List? bytes) {
    if (bytes != null) {
      PaintingBinding.instance.imageCache.evict(MemoryImage(bytes));
    }
  }

  static UserProfile restore(String? saved) {
    if (saved == null) return const UserProfile();
    try {
      final json = jsonDecode(saved);
      if (json is Map<String, dynamic>) {
        final photo = json['photo'];
        return UserProfile(
          fullName: json['fullName'] as String? ?? '',
          gender: json['gender'] as String? ?? '',
          persona: json['persona'] as String? ?? '',
          photo: photo is String ? base64Decode(photo) : null,
        );
      }
    } on FormatException {
      return const UserProfile();
    }
    return const UserProfile();
  }

  String encode() => jsonEncode({
    'fullName': fullName,
    if (gender.isNotEmpty) 'gender': gender,
    if (persona.isNotEmpty) 'persona': persona,
    if (photo case final bytes?) 'photo': base64Encode(bytes),
  });
}

class UserProfileScope extends InheritedWidget {
  const UserProfileScope({
    super.key,
    required this.profile,
    required super.child,
  });

  final UserProfile profile;

  @override
  bool updateShouldNotify(UserProfileScope oldWidget) =>
      oldWidget.profile != profile;

  static UserProfile of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UserProfileScope>()?.profile ??
      const UserProfile();
}
