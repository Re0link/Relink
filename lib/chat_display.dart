import 'dart:convert';

enum BubbleShape {
  round('默认'),
  small('小圆角'),
  tail('带尖角'),
  rounded('全圆角');

  const BubbleShape(this.label);
  final String label;
  static const companionOptions = [round, small, tail];
  static const assistantOptions = [round, rounded];
}

enum MessageTimeMode {
  smart('智能'),
  inline('外侧'),
  off('关闭');

  const MessageTimeMode(this.label);
  final String label;
}

enum AvatarShape {
  circle('圆形', .5),
  rounded('圆角', .26),
  square('方形', .10);

  const AvatarShape(this.label, this.radius);
  final String label;
  final double radius;
}

enum DisplayMetric {
  avatarSize('大小', 28, 52, 2, 0),
  fontSize('字号', 13, 20, .5, 1),
  lineHeight('行距', 1.2, 2.2, .05, 2),
  letterSpacing('字间距', 0, 3, .2, 1);

  const DisplayMetric(this.label, this.min, this.max, this.step, this.decimals);
  final String label;
  final double min, max, step;
  final int decimals;

  double clamp(double value) =>
      double.parse(value.clamp(min, max).toStringAsFixed(decimals));
}

class ChatDisplay {
  const ChatDisplay({
    this.social = false,
    this.bubbles = true,
    this.replyToolbar = true,
    this.bubbleShape = BubbleShape.round,
    this.names = false,
    this.timeMode = MessageTimeMode.smart,
    this.showAvatars = false,
    this.shape = AvatarShape.circle,
    this.avatarSize = defaultAvatarSize,
    this.fontSize = 15.5,
    this.lineHeight = 1.65,
    this.letterSpacing = 0,
  });

  static const defaultAvatarSize = 38.0;
  static const companionDefault = ChatDisplay(
    social: true,
    shape: AvatarShape.square,
    fontSize: 15,
    lineHeight: 1.56,
  );

  static ChatDisplay restore(
    String? encoded, {
    ChatDisplay defaults = const ChatDisplay(),
  }) {
    if (encoded == null) return defaults;
    try {
      final data = jsonDecode(encoded) as Map<String, dynamic>;
      var display = defaults.copyWith(
        social: data['social'] as bool?,
        bubbles: data['bubbles'] as bool?,
        replyToolbar: data['replyToolbar'] as bool?,
        bubbleShape: BubbleShape.values
            .where((value) => value.name == data['bubbleShape'])
            .firstOrNull,
        names: data['names'] as bool?,
        timeMode: MessageTimeMode.values
            .where((mode) => mode.name == data['timeMode'])
            .firstOrNull,
        shape: AvatarShape.values
            .where((shape) => shape.name == data['shape'])
            .firstOrNull,
      );
      for (final metric in DisplayMetric.values) {
        if (data[metric.name] case final num value) {
          display = display.withMetric(metric, value.toDouble());
        }
      }
      return display;
    } on FormatException {
      return defaults;
    } on TypeError {
      return defaults;
    }
  }

  final bool social, bubbles, replyToolbar, names, showAvatars;
  final BubbleShape bubbleShape;
  final AvatarShape shape;
  final MessageTimeMode timeMode;
  final double avatarSize, fontSize, lineHeight, letterSpacing;

  @override
  bool operator ==(Object other) =>
      other is ChatDisplay && _values == other._values;

  @override
  int get hashCode => _values.hashCode;

  get _values => (
    social,
    bubbles,
    replyToolbar,
    bubbleShape,
    names,
    timeMode,
    showAvatars,
    shape,
    avatarSize,
    fontSize,
    lineHeight,
    letterSpacing,
  );

  ChatDisplay copyWith({
    bool? social,
    bool? bubbles,
    bool? replyToolbar,
    BubbleShape? bubbleShape,
    bool? names,
    MessageTimeMode? timeMode,
    bool? showAvatars,
    AvatarShape? shape,
    double? avatarSize,
    double? fontSize,
    double? lineHeight,
    double? letterSpacing,
  }) => ChatDisplay(
    social: social ?? this.social,
    bubbles: bubbles ?? this.bubbles,
    replyToolbar: replyToolbar ?? this.replyToolbar,
    bubbleShape: bubbleShape ?? this.bubbleShape,
    names: names ?? this.names,
    timeMode: timeMode ?? this.timeMode,
    showAvatars: showAvatars ?? this.showAvatars,
    shape: shape ?? this.shape,
    avatarSize: avatarSize ?? this.avatarSize,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    letterSpacing: letterSpacing ?? this.letterSpacing,
  );

  double metric(DisplayMetric metric) => switch (metric) {
    DisplayMetric.avatarSize => avatarSize,
    DisplayMetric.fontSize => fontSize,
    DisplayMetric.lineHeight => lineHeight,
    DisplayMetric.letterSpacing => letterSpacing,
  };

  ChatDisplay withMetric(DisplayMetric metric, double value) {
    if (!value.isFinite) return this;
    final next = metric.clamp(value);
    if (next == this.metric(metric)) return this;
    return switch (metric) {
      DisplayMetric.avatarSize => copyWith(avatarSize: next),
      DisplayMetric.fontSize => copyWith(fontSize: next),
      DisplayMetric.lineHeight => copyWith(lineHeight: next),
      DisplayMetric.letterSpacing => copyWith(letterSpacing: next),
    };
  }

  String encode() => jsonEncode({
    'social': social,
    'bubbles': bubbles,
    'replyToolbar': replyToolbar,
    'bubbleShape': bubbleShape.name,
    'names': names,
    'timeMode': timeMode.name,
    'shape': shape.name,
    for (final value in DisplayMetric.values) value.name: metric(value),
  });
}

bool startsMessageTimeGroup(DateTime time, DateTime? previous) {
  if (previous == null) return false;
  final currentDay = time.toLocal();
  final previousDay = previous.toLocal();
  return currentDay.year != previousDay.year ||
      currentDay.month != previousDay.month ||
      currentDay.day != previousDay.day ||
      time.difference(previous) >= const Duration(minutes: 5);
}

String formatAssistantTime(DateTime time) {
  final local = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

String formatMessageTime(
  DateTime time, {
  DateTime? now,
  bool clockOnly = false,
}) {
  final local = time.toLocal();
  final clock =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (clockOnly) return clock;
  final current = (now ?? DateTime.now()).toLocal();
  final sameYear = local.year == current.year;
  if (sameYear && local.month == current.month && local.day == current.day) {
    return clock;
  }
  final date = '${local.month}月${local.day}日';
  return sameYear ? '$date $clock' : '${local.year}年$date $clock';
}
