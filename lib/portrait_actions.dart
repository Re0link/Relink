import 'package:flutter/foundation.dart';

import 'role_catalog.dart';

const portraitBasics = {
  'idle': ('待机', '对话空闲时的默认常态', '自然眨眼与轻微呼吸，肩膀轻柔起伏'),
  'working': ('运行中', '思考、调用工具或回复时', '微微托腮，低头专注地查看笔记，偶尔眨眼'),
};

const portraitEmotions = {
  'happy': ('开心', '分享好消息时', '笑弯眼睛，身体微微前倾轻晃'),
  'shy': ('害羞', '被夸奖或调侃时', '脸颊泛红，眼神微闪，轻撩耳边碎发'),
  'coax': ('撒娇', '想让你陪伴时', '微微歪头，眨眼嘟嘴，衣袖轻晃'),
  'angry': ('生气', '不高兴或轻哼时', '轻皱眉头，微微鼓腮，抱起双臂'),
  'sad': ('委屈', '失落或想被安慰时', '眉梢低垂，眼眶湿润，低头轻扯衣角'),
  'wow': ('惊讶', '听到意外消息时', '眼睛睁大，抬手掩唇，微微后仰'),
  'smirk': ('偷笑', '暗自得意时', '眼波斜睨，嘴角上扬，轻轻掩唇偷笑'),
  'sigh': ('无奈', '拿你没办法时', '轻叹一口气，摇头露出纵容的微笑'),
};

String? portraitEmotionNames(ChatRole role) {
  if (role.motion == 'static' || role.clips.isEmpty) return null;
  final names = [
    for (final entry in portraitEmotions.entries)
      if (role.clips[entry.key]?.isNotEmpty == true) entry.value.$1,
  ];
  return names.isEmpty ? null : names.join(',');
}

String portraitToolId(String name) =>
    name.startsWith('functions.') ? name.substring(10) : name;

bool isMemoryActivity(String? id) =>
    id == 'submit_compaction' || (id?.contains('memory') ?? false);

String runningPortraitClip(
  ChatRole role, {
  required bool memory,
  required bool thinking,
  required bool replying,
  required String? tool,
}) {
  String? bound(String trigger) {
    final key = role.portraitBindings[trigger];
    return role.clips.containsKey(key) ? key : null;
  }

  if (memory) return bound('memory') ?? 'working';
  if (tool != null) return bound('tool:$tool') ?? bound('tools') ?? 'working';
  if (thinking) return bound('thinking') ?? 'working';
  if (replying) return bound('reply') ?? 'working';
  return 'working';
}

class PortraitSignals {
  final _entries = <String, PortraitSignal>{};
  final _rooms = <String, _RoomSignals>{};
  bool _closed = false;

  Map<String, String> get labels => {
    for (final entry in _entries.values) entry.id: entry.label,
  };

  PortraitSignal register(String plugin, String state, String label) {
    final id = 'plugin:$plugin:$state';
    if (_closed || _entries.containsKey(id)) throw StateError(id);
    if (plugin.isEmpty ||
        state.isEmpty ||
        state.contains(':') ||
        label.trim().isEmpty) {
      throw ArgumentError(id);
    }
    return _entries[id] = PortraitSignal._(this, id, label);
  }

  ValueListenable<List<String>> watch(String room) =>
      _rooms.putIfAbsent(room, () => _RoomSignals(this, room));

  void _set(String room, String id, bool active) {
    final signals = _rooms.putIfAbsent(room, () => _RoomSignals(this, room));
    signals.value = [
      if (active) id,
      for (final key in signals.value)
        if (key != id) key,
    ];
    signals.prune();
  }

  void dispose() {
    _closed = true;
    _entries.clear();
    for (final room in _rooms.values) {
      room.dispose();
    }
    _rooms.clear();
  }
}

class _RoomSignals extends ValueNotifier<List<String>> {
  _RoomSignals(this.owner, this.room) : super(const []);
  final PortraitSignals owner;
  final String room;

  void prune() {
    if (!hasListeners && value.isEmpty && identical(owner._rooms[room], this)) {
      owner._rooms.remove(room);
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    prune();
  }
}

class PortraitSignal {
  PortraitSignal._(this._owner, this.id, this.label);
  final PortraitSignals _owner;
  final String id, label;
  final _active = <String>{};

  void setActive(String conversationId, bool active) {
    if (conversationId.isEmpty || !identical(_owner._entries[id], this)) return;
    if (active ? _active.add(conversationId) : _active.remove(conversationId)) {
      _owner._set(conversationId, id, active);
    }
  }

  void dispose() {
    if (!identical(_owner._entries[id], this)) return;
    _owner._entries.remove(id);
    for (final room in _active) {
      _owner._set(room, id, false);
    }
    _active.clear();
  }
}
