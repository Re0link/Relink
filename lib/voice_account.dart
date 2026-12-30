import 'package:flutter/foundation.dart';

const minVoicePlaybackRate = 0.7;
const maxVoicePlaybackRate = 1.5;

class RoleVoiceSelection {
  const RoleVoiceSelection(
    this.provider,
    this.id,
    this.name, {
    this.settings = const {},
  });

  final String provider, id, name;
  final Map<String, Object> settings;

  RoleVoiceSelection withSetting(String id, Object value) => RoleVoiceSelection(
    provider,
    this.id,
    name,
    settings: Map.unmodifiable({...settings, id: value}),
  );

  static RoleVoiceSelection? read(Object? value) => switch (value) {
    {
      'provider': final String provider,
      'id': final String id,
      'name': final String name,
    } =>
      RoleVoiceSelection(
        provider,
        id,
        name,
        settings: readVoiceSettings((value as Map)['settings']),
      ),
    _ => null,
  };

  Map<String, Object> toJson() => {
    'provider': provider,
    'id': id,
    'name': name,
    if (settings.isNotEmpty) 'settings': settings,
  };

  bool same(RoleVoiceSelection? other) =>
      other != null &&
      provider == other.provider &&
      id == other.id &&
      name == other.name &&
      mapEquals(settings, other.settings);
}

Map<String, Object> readVoiceSettings(Object? value) => value is Map
    ? Map.unmodifiable({
        for (final entry in value.entries)
          if (entry.key is String &&
              (entry.value is num || entry.value is bool))
            entry.key as String: entry.value as Object,
      })
    : const {};

Map<String, String> _voiceTags(Object? tags) {
  if (tags is! Map) return const {};
  const fields = {
    'gender': '性别',
    'language': '语言',
    'accent': '口音',
    'tone': '语气',
  };
  const names = {
    'female': '女性',
    'male': '男性',
    'neutral': '中性',
    'zh': '中文',
    'chinese': '中文',
    'en': '英语',
    'english': '英语',
    'ja': '日语',
    'japanese': '日语',
    'ko': '韩语',
    'korean': '韩语',
    'warm': '温暖',
    'calm': '沉稳',
    'friendly': '友好',
    'soft': '柔和',
    'deep': '低沉',
    'american': '美式口音',
    'british': '英式口音',
  };
  return {
    for (final entry in fields.entries)
      if (tags[entry.key] case final String value when value.isNotEmpty)
        entry.value: names[value.toLowerCase()] ?? value,
  };
}

class AccountVoice {
  AccountVoice(Map value)
    : id = value['id'] as String,
      name = value['name'] as String,
      category = value['category'] as String? ?? '',
      tags = _voiceTags(value['tags']),
      settings = readVoiceSettings(value['settings']),
      preview = value['preview'] == null
          ? null
          : Uri.tryParse(value['preview'] as String);

  final String id, name, category;
  final Map<String, String> tags;
  late final String details = [
    ...tags.values,
    if (tags.isEmpty && categoryLabel != null) categoryLabel!,
  ].join('，');
  late final String searchText = '$name $details ${categoryLabel ?? ''}'
      .toLowerCase();
  final Map<String, Object> settings;
  final Uri? preview;

  String? get categoryLabel => switch (category) {
    'premade' || 'system_voice' => '官方音色',
    'cloned' || 'professional' || 'voice_cloning' => '克隆音色',
    'generated' || 'voice_generation' => '设计音色',
    _ => null,
  };
}

class VoiceParameter {
  const VoiceParameter.playbackRate()
    : id = 'playbackRate',
      label = '语速',
      initial = 1.0,
      min = minVoicePlaybackRate,
      max = maxVoicePlaybackRate,
      step = 0.05,
      choices = const [];

  VoiceParameter(Map value)
    : id = value['id'] as String,
      label = value['label'] as String,
      initial = value['initial'] as Object,
      min = value['min'] as num?,
      max = value['max'] as num?,
      step = value['step'] as num?,
      choices = List.unmodifiable(
        (value['choices'] as List?)?.cast<String>() ?? const [],
      );

  final String id, label;
  final Object initial;
  final num? min, max, step;
  final List<String> choices;
}

class VoiceCatalogPage {
  VoiceCatalogPage(Map value)
    : voices = List.unmodifiable(
        (value['voices'] as List).cast<Map>().map(AccountVoice.new),
      ),
      controls = List.unmodifiable(
        (value['controls'] as List).cast<Map>().map(VoiceParameter.new),
      ),
      cursor = value['cursor'] as String?;

  final List<AccountVoice> voices;
  final List<VoiceParameter> controls;
  final String? cursor;
}
