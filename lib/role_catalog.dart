import 'dart:convert';
import 'package:flutter/foundation.dart' show mapEquals;
import 'app_branding.dart';
import 'voice_account.dart';
import 'portrait_crop.dart';

class ChatRole {
  const ChatRole(
    this.name,
    this.description, {
    this.image,
    this.card,
    this.category = '自建',
    this.title,
    this.aspectRatio,
    this.opening = '',
    this.residence = '',
    this.voiceOutput = '',
    this.accountVoice,
    this.personaEdited,
    this.clips = const {},
    this.clipCrops = const {},
    this.portraitBindings = const {},
    this.motion = "",
    this.voicePlaybackRate = 1,
  });

  final String name, description, category;
  final String? image, card, title;
  final double? aspectRatio;
  final String opening, residence;
  final String voiceOutput;
  final RoleVoiceSelection? accountVoice;
  final double voicePlaybackRate;
  final Map<String, String> clips, portraitBindings;
  final Map<String, PortraitCrop> clipCrops;
  final String motion;
  final DateTime? personaEdited;

  bool get isBuiltInAssistant => image == assistantAvatarAsset;
  bool get canUseVideoPhoto => image == null || isBuiltInAssistant;

  double get portraitRatio {
    final ratio = aspectRatio;
    if (isBuiltInAssistant && ratio == 1 && card == null) return .75;
    return ratio != null && ratio.isFinite ? ratio.clamp(.5, 2.0) : .75;
  }

  ChatRole copyWith({
    String? name,
    String? description,
    String? category,
    bool clearCard = false,
    String? opening,
    String? residence,
    String? voiceOutput,
    RoleVoiceSelection? accountVoice,
    bool clearAccountVoice = false,
    DateTime? personaEdited,
    Map<String, String>? clips,
    Map<String, PortraitCrop>? clipCrops,
    Map<String, String>? portraitBindings,
    String? motion,
    double? voicePlaybackRate,
  }) => ChatRole(
    name ?? this.name,
    description ?? this.description,
    category: category ?? this.category,
    image: image,
    card: clearCard ? null : card,
    title: title,
    aspectRatio: aspectRatio,
    opening: opening ?? this.opening,
    residence: residence ?? this.residence,
    voiceOutput: voiceOutput ?? this.voiceOutput,
    accountVoice: clearAccountVoice ? null : accountVoice ?? this.accountVoice,
    personaEdited: personaEdited ?? this.personaEdited,
    clips: clips ?? this.clips,
    clipCrops: clipCrops ?? this.clipCrops,
    portraitBindings: portraitBindings ?? this.portraitBindings,
    motion: motion ?? this.motion,
    voicePlaybackRate: voicePlaybackRate ?? this.voicePlaybackRate,
  );

  static List<ChatRole> restore(String? saved, {String? retiredCategory}) {
    if (saved == null) return const [];
    try {
      return [
        for (final item in jsonDecode(saved) as List)
          ChatRole(
            item['name'] as String,
            item['description'] as String,
            image: item['image'] as String?,
            card: item['card'] as String?,
            category: switch (item['category'] as String?) {
              null => '自建',
              final String group when group != retiredCategory => group,
              _ => '',
            },
            title: item['title'] as String?,
            aspectRatio: (item['aspectRatio'] as num?)?.toDouble(),
            opening: item['opening'] as String? ?? '',
            residence: item['residence'] as String? ?? '',
            personaEdited: DateTime.tryParse(
              item['personaEdited'] as String? ?? '',
            ),
            clipCrops: readPortraitCrops(item['clipCrops']),
            clips: (item['clips'] as Map?)?.cast<String, String>() ?? const {},
            portraitBindings:
                (item['portraitBindings'] as Map?)?.cast<String, String>() ??
                const {},
            motion: item['motion'] as String? ?? '',
            voiceOutput: item['voiceOutput'] as String? ?? '',
            accountVoice: RoleVoiceSelection.read(item['accountVoice']),
            voicePlaybackRate: (item['voicePlaybackRate'] as num? ?? 1)
                .clamp(minVoicePlaybackRate, maxVoicePlaybackRate)
                .toDouble(),
          ),
      ];
    } on FormatException {
      return const [];
    } on TypeError {
      return const [];
    }
  }

  Map<String, Object> toJson() => {
    'name': name,
    'description': description,
    'category': category,
    if (personaEdited != null)
      'personaEdited': personaEdited!.toIso8601String(),
    if (clips.isNotEmpty) 'clips': clips,
    if (clipCrops.isNotEmpty)
      'clipCrops': {
        for (final entry in clipCrops.entries)
          if (clips.containsKey(entry.key)) entry.key: entry.value.toJson(),
      },
    if (portraitBindings.isNotEmpty) 'portraitBindings': portraitBindings,
    if (motion.isNotEmpty) 'motion': motion,
    if (image != null) 'image': image!,
    if (card != null) 'card': card!,
    if (title != null) 'title': title!,
    if (aspectRatio != null) 'aspectRatio': aspectRatio!,
    if (opening.isNotEmpty) 'opening': opening,
    if (residence.isNotEmpty) 'residence': residence,
    if (voiceOutput.isNotEmpty) 'voiceOutput': voiceOutput,
    if (accountVoice != null) 'accountVoice': accountVoice!.toJson(),
    if (voicePlaybackRate != 1) 'voicePlaybackRate': voicePlaybackRate,
  };

  bool hasSameDetails(ChatRole other) =>
      hasSameGalleryDetails(other) &&
      mapEquals(clips, other.clips) &&
      mapEquals(clipCrops, other.clipCrops) &&
      mapEquals(portraitBindings, other.portraitBindings) &&
      motion == other.motion &&
      description == other.description &&
      opening == other.opening &&
      residence == other.residence &&
      voiceOutput == other.voiceOutput &&
      voicePlaybackRate == other.voicePlaybackRate &&
      (accountVoice?.same(other.accountVoice) ?? (other.accountVoice == null));

  bool hasSameGalleryDetails(ChatRole other) =>
      hasSameContactDetails(other) &&
      aspectRatio == other.aspectRatio;

  bool hasSameContactDetails(ChatRole other) =>
      name == other.name &&
      image == other.image &&
      card == other.card &&
      category == other.category &&
      title == other.title;
}

const previewRole = ChatRole('AI', '');
const relinkAssistant = ChatRole(
  appDisplayName,
  '你的 AI 助手，可以陪你聊天、整理思路、一起完成任务。',
  opening: '你好，我是 $appDisplayName。今天想一起做点什么？',
  category: '',
  image: assistantAvatarAsset,
);
