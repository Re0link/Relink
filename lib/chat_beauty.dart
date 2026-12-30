import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'beauty_media.dart';
import 'chat_display.dart';
import 'composer_geometry.dart' show mistInputRadius;
import 'controls.dart';

enum BeautyPart {
  composer('输入框', '默认'),
  userBubble('我的气泡', '默认'),
  replyBubble('对方气泡', '默认'),
  frame('头像框', '无');

  const BeautyPart(this.label, this.defaultLabel);
  final String label, defaultLabel;
}

typedef BeautyColor = ({Color light, Color dark});

// ClipPath caches this outline across scrolling and color changes. Both the
// translucent fill and wallpaper must use one contour, including the tip.
class BubbleTailClipper extends CustomClipper<Path> {
  const BubbleTailClipper(this.user, {this.firstLineHeight = 40});
  final double firstLineHeight;
  final bool user;
  static const width = 5.0;

  static EdgeInsets inset(bool user) => user
      ? const EdgeInsets.only(right: width)
      : const EdgeInsets.only(left: width);

  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    final edge = math.min(width, w / 3);
    final r = math.min(4.0, math.min(h / 4, (w - edge) / 2));
    final y = h <= firstLineHeight + 1 ? h / 2 : firstLineHeight / 2;
    final a = math.min(5.5, y - r);
    double x(double u) => user ? w - u : u;
    return Path()
      ..moveTo(x(edge + r), 0)
      ..lineTo(x(w - r), 0)
      ..arcToPoint(
        Offset(x(w), r),
        radius: Radius.circular(r),
        clockwise: !user,
      )
      ..lineTo(x(w), h - r)
      ..arcToPoint(
        Offset(x(w - r), h),
        radius: Radius.circular(r),
        clockwise: !user,
      )
      ..lineTo(x(edge + r), h)
      ..arcToPoint(
        Offset(x(edge), h - r),
        radius: Radius.circular(r),
        clockwise: !user,
      )
      ..lineTo(x(edge), y + a)
      ..quadraticBezierTo(x(edge), y + a * .82, x(edge * .84), y + a * .7)
      ..lineTo(x(edge * .09), y + a * .13)
      ..quadraticBezierTo(x(-edge * .09), y, x(edge * .09), y - a * .13)
      ..lineTo(x(edge * .84), y - a * .7)
      ..quadraticBezierTo(x(edge), y - a * .82, x(edge), y - a)
      ..lineTo(x(edge), r)
      ..arcToPoint(
        Offset(x(edge + r), 0),
        radius: Radius.circular(r),
        clockwise: !user,
      )
      ..close();
  }

  @override
  bool shouldReclip(BubbleTailClipper oldClipper) =>
      oldClipper.user != user || oldClipper.firstLineHeight != firstLineHeight;
}

enum BubbleInk {
  black('黑色', Color(0xff111111)),
  white('白色', Color(0xffffffff)),
  gray('石灰', Color(0xff646470)),
  blue('蓝色', Color(0xff2158c7)),
  purple('紫色', Color(0xff7441bb)),
  rose('玫红', Color(0xffb62962)),
  orange('琥珀', Color(0xffad510b)),
  teal('青绿', Color(0xff007565));

  const BubbleInk(this.label, this.color);
  final String label;
  final Color color;

  static BubbleInk? parse(Object? name) =>
      name == null ? null : values.where((ink) => ink.name == name).firstOrNull;
}

typedef BubbleInks = ({BubbleInk? light, BubbleInk? dark});
const BubbleInks automaticInks = (light: null, dark: null);

const _mine = (light: Color(0xffdcebff), dark: Color(0xff006fee));
const _theirs = (light: Color(0xfff3f5f8), dark: Color(0xff1c1d22));

// Visible rows and the web template reuse the same four wallpaper colors.
final _wallMine = (
  light: _mine.light.withAlpha(230),
  dark: _mine.dark.withAlpha(230),
);
final _wallTheirs = (
  light: _theirs.light.withAlpha(230),
  dark: _theirs.dark.withAlpha(230),
);

Color defaultBubbleFill(bool dark, bool user, {bool wallpaper = false}) {
  final palette = wallpaper
      ? (user ? _wallMine : _wallTheirs)
      : (user ? _mine : _theirs);
  return dark ? palette.dark : palette.light;
}

class BeautyStyle {
  const BeautyStyle(
    this.name, {
    this.surface,
    this.field,
    this.inks = automaticInks,
    this.radius,
    this.image,
    this.overlay,
    this.inset = 0,
    this.opacity = 1,
  });

  final String name;
  final BeautyColor? surface, field;
  final BubbleInks inks;
  final double? radius;
  final BeautyImage? image, overlay;

  Widget artwork(Widget child) =>
      image == null ? child : BubbleArtwork(image!, overlay, opacity, child);
  final double inset, opacity;

  static const standard = BeautyStyle('默认');
  static const noFrame = BeautyStyle('无');

  Color? fill(BuildContext context, {bool editor = false, Color? fallback}) {
    final color = editor ? field : surface;
    final fill = (context.dark ? color?.dark : color?.light) ?? fallback;
    return fill == null || opacity == 1
        ? fill
        : fill.withValues(alpha: opacity);
  }

  Color bubbleFill(
    BuildContext context, {
    required bool user,
    bool wallpaper = false,
  }) => fill(
    context,
    fallback: defaultBubbleFill(context.dark, user, wallpaper: wallpaper),
  )!;

  Color bubbleForeground(BuildContext context, {required bool user}) {
    final ink = context.dark ? inks.dark : inks.light;
    if (ink != null) return ink.color;
    if (image != null) return BubbleInk.black.color;
    if (surface == null) {
      if (user)
        return context.dark ? const Color(0xfff5f5f7) : const Color(0xff11141c);
      return context.dark ? const Color(0xfff5f5f7) : const Color(0xff111112);
    }
    final fillColor = fill(context)!;
    final backdrop = Color.alphaBlend(fillColor, context.background);
    final luminance = backdrop.computeLuminance();
    if (context.dark && luminance > .35) return const Color(0xff0d0d0d);
    if (!context.dark && luminance < .17) return const Color(0xfff8f8f8);
    return context.foreground;
  }

  Border? bubbleBorder(BuildContext context) => name == '纯白细描边' && !context.dark
      ? Border.all(
          color: const Color(0x18111420),
          width: .75,
          strokeAlign: BorderSide.strokeAlignOutside,
        )
      : null;

  BorderRadius bubbleCorners({
    required BubbleShape shape,
    required bool companion,
    required bool social,
    required bool user,
  }) {
    if (!companion && shape == BubbleShape.rounded) {
      return BorderRadius.circular(radius ?? 18);
    }
    if (companion && shape == BubbleShape.small)
      return const BorderRadius.all(Radius.circular(9));
    if (companion && shape == BubbleShape.tail) return BorderRadius.zero;
    if (companion && !social) {
      final r = Radius.circular(radius ?? 22);
      const tip = Radius.circular(7);
      return BorderRadius.only(
        topLeft: r,
        topRight: r,
        bottomLeft: user ? r : tip,
        bottomRight: user ? tip : r,
      );
    }
    final outer = Radius.circular(radius ?? (companion ? 16 : 18));
    return BorderRadius.only(
      topLeft: !user ? const Radius.circular(6) : outer,
      topRight: user ? const Radius.circular(6) : outer,
      bottomLeft: outer,
      bottomRight: outer,
    );
  }
}

typedef BubbleTuning = ({
  double? hue,
  double light,
  double? opacity,
  BubbleInks inks,
});
const BubbleTuning defaultBubbleTuning = (
  hue: null,
  light: .72,
  opacity: null,
  inks: automaticInks,
);

BeautyStyle tuneBubble(BeautyStyle style, BubbleTuning tuning) {
  if (tuning == defaultBubbleTuning) return style;
  final hue = tuning.hue;
  final lightness = tuning.light;
  return BeautyStyle(
    style.name,
    surface: hue == null
        ? style.surface
        : (
            light: HSLColor.fromAHSL(
              1,
              hue,
              .30,
              .66 + .30 * lightness,
            ).toColor(),
            dark: HSLColor.fromAHSL(
              1,
              hue,
              .26,
              .12 + .17 * lightness,
            ).toColor(),
          ),
    image: style.image,
    overlay: style.overlay,
    radius: style.radius,
    inks: tuning.inks,
    opacity: tuning.opacity ?? style.opacity,
  );
}

const beautySwatches = <String, BeautyStyle>{
  'gray': BeautyStyle(
    '柔灰',
    surface: (light: Color(0xffe8e8ed), dark: Color(0xff2c2c32)),
  ),
  'cloud': BeautyStyle(
    '云白',
    surface: (light: Color(0xfff3f3f5), dark: Color(0xff1c1c1c)),
  ),
  'ink': BeautyStyle(
    '墨黑',
    surface: (light: Color(0xff1c1c20), dark: Color(0xffe9e9e5)),
  ),
  'mist': BeautyStyle(
    '雾蓝',
    surface: (light: Color(0xffdce7f5), dark: Color(0xff243345)),
  ),
  'sage': BeautyStyle(
    '鼠尾草',
    surface: (light: Color(0xffdeebe2), dark: Color(0xff23352b)),
  ),
  'apricot': BeautyStyle(
    '暖杏',
    surface: (light: Color(0xfff3e8dd), dark: Color(0xff393028)),
  ),
  'blush': BeautyStyle(
    '樱雾',
    surface: (light: Color(0xfff5e3e9), dark: Color(0xff3c2a32)),
  ),
  'lilac': BeautyStyle(
    '丁香',
    surface: (light: Color(0xffe8e3f5), dark: Color(0xff2f2b40)),
  ),
};

const builtInBeauty = <BeautyPart, Map<String, BeautyStyle>>{
  BeautyPart.composer: {'': BeautyStyle('默认', radius: mistInputRadius)},
  BeautyPart.userBubble: {
    '': BeautyStyle.standard,
    ...beautySwatches,
    'skyInk': BeautyStyle(
      '墨色',
      surface: (light: Color(0xff16171c), dark: Color(0xff2a2c34)),
    ),
    'sand': BeautyStyle(
      '砂岩',
      surface: (light: Color(0xffefe9df), dark: Color(0xff3b352c)),
    ),
    'lavender': BeautyStyle(
      '淡紫',
      surface: (light: Color(0xffebe3ff), dark: Color(0xff34294a)),
    ),
    'pink': BeautyStyle(
      '樱粉',
      surface: (light: Color(0xffffe4ee), dark: Color(0xff482835)),
    ),
  },
  BeautyPart.replyBubble: {
    '': BeautyStyle.standard,
    ...beautySwatches,
    'warm': BeautyStyle(
      '柔云暖白',
      surface: (light: Color(0xfff5f3ef), dark: Color(0xff1c1d22)),
    ),
    'ring': BeautyStyle(
      '纯白细描边',
      surface: (light: Color(0xffffffff), dark: Color(0xff1c1d22)),
    ),
  },
  BeautyPart.frame: {'': BeautyStyle.noFrame},
};

class BeautyPack {
  BeautyPack._(this.id, this.name, this.source, this.styles, this.presets);
  final String id, name, source;
  final Map<BeautyPart, Map<String, BeautyStyle>> styles;
  final Map<String, Map<BeautyPart, String>> presets;

  static const maxBytes = 5 * 1024 * 1024;
  static final _identifier = RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$');
  static final _color = RegExp(r'^#[a-fA-F0-9]{6}$');

  static BeautyPack parse(String source) {
    if (utf8.encode(source).length > maxBytes) {
      throw const FormatException('美化包不能超过 5 MB');
    }
    return _document(source, _object(jsonDecode(source)));
  }

  static BeautyPack fromDocument(Map<String, dynamic> data) {
    final source = jsonEncode(data);
    if (utf8.encode(source).length > maxBytes)
      throw const FormatException('美化包不能超过 5 MB');
    return _document(source, data);
  }

  static BeautyPack _document(String source, Map<String, dynamic> data) {
    if (data['version'] != 1) throw const FormatException('不支持的美化包版本');
    final id = _id(data['id']);
    final name = _name(data['name']);
    final entries = _object(data['styles']);
    final shared = data['bubble'] == null
        ? null
        : _art(_object(data['bubble']));
    if (entries.keys.any(
      (key) => !BeautyPart.values.any((part) => part.name == key),
    )) {
      throw const FormatException('存在未知的美化分类');
    }
    final styles = {
      for (final part in BeautyPart.values)
        part: <String, BeautyStyle>{
          for (final entry in _entries(entries[part.name]).entries)
            '$id/${_id(entry.key)}': _style(part, _object(entry.value), shared),
        },
    };
    if (styles.values.every((styles) => styles.isEmpty)) {
      throw const FormatException('美化包里没有样式');
    }
    final presets = <String, Map<BeautyPart, String>>{};
    for (final entry in _entries(data['themes']).entries) {
      final title = _name(entry.key);
      final choices = _object(entry.value);
      if (choices.isEmpty ||
          choices.keys.any(
            (key) => !BeautyPart.values.any((part) => part.name == key),
          )) {
        throw const FormatException('主题样式无效');
      }
      presets[title] = {
        for (final part in BeautyPart.values)
          if (choices.containsKey(part.name))
            part: '$id/${_id(choices[part.name])}',
      };
      if (presets[title]!.entries.any(
        (item) => !styles[item.key]!.containsKey(item.value),
      )) {
        throw const FormatException('主题引用了不存在的样式');
      }
    }
    return BeautyPack._(id, name, source, styles, presets);
  }

  Future<void>? _validation;
  Future<void> validateImages() => _validation ??= _validateImages();

  Future<void> _validateImages() async {
    final checked = <BeautyImage>{};
    for (final part in styles.entries) {
      for (final style in part.value.values) {
        for (final image in [
          style.image,
          style.overlay,
        ].whereType<BeautyImage>()) {
          if (checked.add(image))
            await image.validate(avatar: part.key == BeautyPart.frame);
        }
      }
    }
  }

  Iterable<BeautyImage> get images sync* {
    for (final group in styles.values) {
      for (final item in group.values) {
        if (item.image != null) yield item.image!;
        if (item.overlay != null) yield item.overlay!;
      }
    }
  }

  static Map<String, dynamic> _object(Object? value) {
    if (value is Map<String, dynamic>) return value;
    throw const FormatException('美化包格式有误');
  }

  static Map<String, dynamic> _entries(Object? value) {
    if (value == null) return {};
    final entries = _object(value);
    if (entries.length > 12) throw const FormatException('每个分类最多 12 套样式');
    return entries;
  }

  static String _id(Object? value) {
    if (value is String && _identifier.hasMatch(value)) return value;
    throw const FormatException('样式或美化包 ID 无效');
  }

  static String _name(Object? value) {
    if (value is String && value.trim().isNotEmpty && value.length <= 36) {
      return value.trim();
    }
    throw const FormatException('名称须为 1 至 36 个字符');
  }

  static BeautyColor? _palette(Object? value) {
    if (value == null) return null;
    final map = _object(value);
    Color parse(Object? raw) {
      if (raw is! String || !_color.hasMatch(raw)) {
        throw const FormatException('颜色须为 #RRGGBB');
      }
      return Color(0xff000000 | int.parse(raw.substring(1), radix: 16));
    }

    final light = parse(map['light']);
    final dark = parse(map['dark']);
    final lightContrast = (light.computeLuminance() + .05) / .056;
    final darkContrast =
        (RelinkDarkColors.foreground.computeLuminance() + .05) /
        (dark.computeLuminance() + .05);
    if (lightContrast < 4.5 || darkContrast < 4.5) {
      throw const FormatException('颜色和文字的对比度太低');
    }
    return (light: light, dark: dark);
  }

  static double? _number(Object? value, double min, double max) {
    if (value == null) return null;
    if (value is num && value.isFinite && value >= min && value <= max) {
      return value.toDouble();
    }
    throw const FormatException('样式数值超出范围');
  }

  static BeautyStyle _art(Map<String, dynamic> data) {
    final raw = data['image'];
    if (raw is! String) throw const FormatException('缺少气泡底图');
    List<int>? point;
    if (data['point'] case [int x, int y]) {
      point = [x, y];
    } else if (data['point'] != null) {
      throw const FormatException('气泡拉伸位置无效');
    }
    final image = BeautyImage([base64Decode(raw)], point: point);
    BeautyImage? overlay;
    if (data['frames'] case final List frames) {
      if (frames.length > maxBeautyFrames ||
          frames.any((frame) => frame is! String))
        throw const FormatException('气泡帧无效');
      overlay = BeautyImage(
        frames.cast<String>().map(base64Decode).toList(),
        interval: (_number(data['interval'], 16, 10000) ?? 100).toInt(),
        point: point,
      );
      if (overlay.width != image.width || overlay.height != image.height)
        throw const FormatException('装饰与气泡尺寸不匹配');
    }
    return BeautyStyle('', image: image, overlay: overlay);
  }

  static BeautyStyle _style(
    BeautyPart part,
    Map<String, dynamic> data,
    BeautyStyle? shared,
  ) {
    final name = _name(data['name']);
    if (part == BeautyPart.frame) {
      final raw = data['image'] ?? data['png'];
      if (raw is! String) throw const FormatException('头像框缺少图片');
      return BeautyStyle(
        name,
        image: BeautyImage([base64Decode(raw)]),
        inset: _number(data['inset'], 0, .26) ?? .08,
      );
    }
    if (part != BeautyPart.composer && data['art'] == true) {
      if (shared == null) throw const FormatException('找不到气泡图片');
      return BeautyStyle(name, image: shared.image, overlay: shared.overlay);
    }
    return BeautyStyle(
      name,
      surface: _palette(data['surface']),
      field: part == BeautyPart.composer ? _palette(data['field']) : null,
      radius: part == BeautyPart.composer
          ? mistInputRadius
          : _number(data['radius'], 4, 28),
      opacity: part == BeautyPart.composer
          ? 1
          : _number(data['opacity'], .52, 1) ?? 1,
    );
  }
}

class ChatBeauty extends ChangeNotifier {
  ChatBeauty(String? packs, String? selected, this._save) {
    try {
      if (packs != null) {
        for (final source
            in (jsonDecode(packs) as List).whereType<String>().take(8)) {
          try {
            final pack = BeautyPack.parse(source);
            _packs[pack.id] = pack;
          } on FormatException {
            continue;
          }
        }
      }
      if (selected != null) {
        final selection = jsonDecode(selected) as Map;
        for (final part in BeautyPart.values) {
          final key = selection[part.name];
          if (key is String && _resolve(part, key) != null) {
            _selected[part] = key;
          }
          if (selection['tuning'] case final Map tuning
              when part == BeautyPart.userBubble ||
                  part == BeautyPart.replyBubble) {
            if (tuning[part.name] case final Map row) {
              _tuning[part] = (
                hue: BeautyPack._number(row['hue'], 0, 360),
                light: BeautyPack._number(row['light'], 0, 1) ?? .72,
                opacity: BeautyPack._number(row['opacity'], .52, 1),
                inks: (
                  light: BubbleInk.parse(row['lightInk']),
                  dark: BubbleInk.parse(row['darkInk']),
                ),
              );
            }
          }
        }
      }
    } on FormatException {
      _tuning.clear();
    } on TypeError {
      _tuning.clear();
    }
    _updateStyles();
  }

  final Future<void> Function(Map<String, Object?> changed) _save;
  final _packs = <String, BeautyPack>{};
  final _selected = <BeautyPart, String>{};
  final _tuning = <BeautyPart, BubbleTuning>{};
  final _styles = <BeautyPart, BeautyStyle>{};
  final _tunedInputs = <BeautyPart, (BeautyStyle, BubbleTuning)>{};
  int _revision = 0;
  int get revision => _revision;
  BubbleTuning tuning(BeautyPart part) => _tuning[part] ?? defaultBubbleTuning;
  BeautyStyle tunedPreview(BeautyPart part, BubbleTuning value) =>
      tuneBubble(_resolve(part, selected(part)) ?? _default(part), value);

  void _updateStyles() {
    _revision++;
    for (final part in BeautyPart.values) {
      final inputs = (
        _resolve(part, selected(part)) ?? _default(part),
        tuning(part),
      );
      if (_tunedInputs[part] == inputs) continue;
      _tunedInputs[part] = inputs;
      _styles[part] = tuneBubble(inputs.$1, inputs.$2);
    }
  }

  String _encodeSelection(
    Map<BeautyPart, String> choices,
    Map<BeautyPart, BubbleTuning> settings,
  ) => jsonEncode({
    for (final entry in choices.entries) entry.key.name: entry.value,
    if (settings.isNotEmpty)
      'tuning': {
        for (final entry in settings.entries)
          entry.key.name: {
            'hue': entry.value.hue,
            'light': entry.value.light,
            'opacity': entry.value.opacity,
            if (entry.value.inks.light case final ink?) 'lightInk': ink.name,
            if (entry.value.inks.dark case final ink?) 'darkInk': ink.name,
          },
      },
  });

  Future<void> adjustBubble(BeautyPart part, BubbleTuning value) =>
      _commit(() async {
        if (value == tuning(part)) return;
        final next = {..._tuning, part: value};
        if (value == defaultBubbleTuning) next.remove(part);
        await _save({'beautySelection': _encodeSelection(_selected, next)});
        if (_disposed) return;
        _tuning
          ..clear()
          ..addAll(next);
        _updateStyles();
        notifyListeners();
      });
  bool _disposed = false;
  Future<void> _pending = Future<void>.value();

  Future<void> _commit(Future<void> Function() change) {
    final operation = _pending.then((_) async {
      if (!_disposed) await change();
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  List<BeautyPack> get packs => List.unmodifiable(_packs.values);
  String selected(BeautyPart part) => _selected[part] ?? '';
  BeautyStyle _default(BeautyPart part) => builtInBeauty[part]!['']!;
  BeautyStyle? _resolve(BeautyPart part, String key) =>
      builtInBeauty[part]![key] ??
      _packs[key.split('/').first]?.styles[part]?[key];
  BeautyStyle style(BeautyPart part) => _styles[part] ?? _default(part);

  Map<String, BeautyStyle> styles(BeautyPart part) => {
    ...builtInBeauty[part]!,
    for (final pack in _packs.values) ...pack.styles[part]!,
  };

  Future<void> select(
    Map<BeautyPart, String> changes, {
    int? expectedRevision,
    bool replace = false,
    Map<BeautyPart, BubbleTuning> bubbleTuning = const {},
  }) => _commit(() async {
    if (expectedRevision != null &&
        (expectedRevision != revision ||
            changes.entries.any(
              (entry) => _resolve(entry.key, entry.value) == null,
            ))) {
      throw StateError('美化样式已变化');
    }
    final next = {
      if (!replace) ..._selected,
      for (final entry in changes.entries)
        if (_resolve(entry.key, entry.value) != null) entry.key: entry.value,
    };
    final tuning = Map<BeautyPart, BubbleTuning>.of(_tuning)
      ..removeWhere((part, _) => replace || changes.containsKey(part));
    for (final entry in bubbleTuning.entries) {
      if (entry.value == defaultBubbleTuning) {
        tuning.remove(entry.key);
      } else {
        tuning[entry.key] = entry.value;
      }
    }
    if (BeautyPart.values.every(
      (part) =>
          selected(part) == (next[part] ?? '') &&
          this.tuning(part) == (tuning[part] ?? defaultBubbleTuning),
    )) {
      return;
    }
    await _save({'beautySelection': _encodeSelection(next, tuning)});
    if (_disposed) return;
    _selected
      ..clear()
      ..addAll(next);
    _tuning
      ..clear()
      ..addAll(tuning);
    _updateStyles();
    notifyListeners();
  });

  Future<void> importPack(BeautyPack pack, {BeautyPart? apply}) =>
      _commit(() async {
        if (apply != null && pack.styles[apply]!.length != 1)
          throw const FormatException('请选择要应用的单个样式');
        if (!_packs.containsKey(pack.id) && _packs.length >= 8) {
          throw const FormatException('最多安装 8 个美化包');
        }
        if (_packs[pack.id]?.source == pack.source) return;
        await pack.validateImages();
        if (!_disposed)
          await _setPacks(
            {..._packs, pack.id: pack},
            apply: apply,
            imported: pack,
          );
      });

  Future<void> remove(BeautyPack pack) => _commit(() async {
    if (identical(_packs[pack.id], pack)) {
      await _setPacks({..._packs}..remove(pack.id));
    }
  });

  Future<void> _setPacks(
    Map<String, BeautyPack> packs, {
    BeautyPart? apply,
    BeautyPack? imported,
  }) async {
    final next = Map<BeautyPart, String>.of(_selected)
      ..removeWhere(
        (part, key) =>
            key.contains('/') &&
            packs[key.split('/').first]?.styles[part]?.containsKey(key) != true,
      );
    final tuning = Map<BeautyPart, BubbleTuning>.of(_tuning)
      ..removeWhere(
        (part, _) => _selected.containsKey(part) && !next.containsKey(part),
      );
    if (apply != null && imported != null) {
      next[apply] = imported.styles[apply]!.keys.first;
      tuning.remove(apply);
    }
    await _save({
      'beautyPacks': jsonEncode(
        packs.values.map((pack) => pack.source).toList(),
      ),
      'beautySelection': _encodeSelection(next, tuning),
    });
    if (_disposed) return;
    for (final pack in _packs.values) {
      if (!identical(packs[pack.id], pack)) {
        for (final image in pack.images.toSet()) {
          image.evict();
        }
      }
    }
    _packs
      ..clear()
      ..addAll(packs);
    _selected
      ..clear()
      ..addAll(next);
    _tuning
      ..clear()
      ..addAll(tuning);
    _updateStyles();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class ChatBeautyScope extends InheritedModel<BeautyPart> {
  const ChatBeautyScope({
    super.key,
    required this.styles,
    required super.child,
  });
  final Map<BeautyPart, BeautyStyle> styles;

  static BeautyStyle of(BuildContext context, BeautyPart part) =>
      InheritedModel.inheritFrom<ChatBeautyScope>(
        context,
        aspect: part,
      )?.styles[part] ??
      builtInBeauty[part]!['']!;

  @override
  bool updateShouldNotify(ChatBeautyScope oldWidget) =>
      BeautyPart.values.any((part) => styles[part] != oldWidget.styles[part]);

  @override
  bool updateShouldNotifyDependent(
    ChatBeautyScope oldWidget,
    Set<BeautyPart> dependencies,
  ) => dependencies.any((part) => styles[part] != oldWidget.styles[part]);
}

class BeautyAvatar extends StatelessWidget {
  const BeautyAvatar({
    super.key,
    required this.style,
    required this.size,
    required this.child,
  });
  final BeautyStyle style;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final image = style.image;
    if (image == null) return child;
    final overflow = math.max(0.0, style.inset - .08);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: EdgeInsets.all(
              (style.inset - overflow * (1 - 2 * style.inset)) * size,
            ),
            child: child,
          ),
          Positioned.fill(
            left: -size * overflow,
            right: -size * overflow,
            top: -size * overflow,
            bottom: -size * overflow,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: Image(
                  image: image,
                  excludeFromSemantics: true,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
