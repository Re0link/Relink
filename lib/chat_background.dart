import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show Uint8List, ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show Provider, ProviderListenableSelect;
import 'package:flutter/gestures.dart'
    show ScaleGestureRecognizer, DeviceGestureSettings;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_background_store.dart';
import 'chat_beauty.dart' show defaultBubbleFill;
import 'chat_mist.dart';
import 'chat_wallpaper_contrast.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'companion_chrome.dart';
import 'role_photo.dart';
import 'role_catalog.dart' show ChatRole;
import 'state_providers.dart';

part 'profile_background.dart';
part 'background_crop.dart';

final _backgroundLookProvider = stateFromValue(
  'chatBackgroundLook',
  (ValueListenable<ChatBackgroundLook> look) => look,
);

typedef BackgroundPortrait = ({
  ValueListenable<RolePhoto?> photo,
  String? asset,
});

BackgroundPortrait backgroundPortrait(
  ChatRole role,
  ValueListenable<RolePhoto?> photo,
) => (
  photo: photo,
  asset: role.image == null ? null : 'assets/characters/${role.image}',
);

typedef _WallpaperSelection = ({
  ChatBackgroundLibrary library,
  String scope,
  ValueListenable<RolePhoto?> cover,
  String? coverAsset,
  BackgroundPortrait? portrait,
});

final _backgroundCoverProvider = stateFromValue(
  'chatBackgroundCover',
  (ValueListenable<RolePhoto?> cover) => cover,
);

typedef _CoverSource = ({
  ValueListenable<RolePhoto?> cover,
  String? asset,
  BackgroundPortrait? portrait,
});
final _resolvedCover = Provider.autoDispose
    .family<ImageProvider?, _CoverSource>((ref, source) {
      final photo = ref.watch(_backgroundCoverProvider(source.cover));
      ImageProvider? image = photo?.image;
      if (image == null && source.asset != null) {
        image = AssetImage('assets/characters/${source.asset}');
      }
      final portrait = source.portrait;
      if (image == null && portrait != null) {
        image = ref.watch(_backgroundCoverProvider(portrait.photo))?.image;
        if (image == null && portrait.asset != null)
          image = AssetImage(portrait.asset!);
      }
      return image;
    });

final _wallpaperImageProvider = Provider.autoDispose
    .family<ImageProvider?, _WallpaperSelection>((ref, selection) {
      final look = selection.library.lookOf(selection.scope);
      final source = ref.watch(
        _backgroundLookProvider(look).select((value) => value.source),
      );
      if (source == 'pure') return null;
      if (source != 'cover') return selection.library.image(source)?.image;
      return ref.watch(
        _resolvedCover((
          cover: selection.cover,
          asset: selection.coverAsset,
          portrait: selection.portrait,
        )),
      );
    });

final _wallpaperShadeProvider = Provider.autoDispose
    .family<int, ValueListenable<ChatBackgroundLook>>(
      (ref, look) => ref.watch(
        _backgroundLookProvider(look).select((value) => value.shade),
      ),
    );

class ChatBackground extends StatefulWidget {
  const ChatBackground({
    super.key,
    required this.library,
    required this.scope,
    required this.cover,
    this.coverAsset,
    this.portrait,
  });

  final ChatBackgroundLibrary library;
  final String scope;
  final ValueListenable<RolePhoto?> cover;
  final String? coverAsset;
  final BackgroundPortrait? portrait;

  _WallpaperSelection get _selection => (
    library: library,
    scope: scope,
    cover: cover,
    coverAsset: coverAsset,
    portrait: portrait,
  );

  ProviderListenable<bool> get hasWallpaper =>
      _wallpaperImageProvider(_selection).select((image) => image != null);

  Widget withTimestampContrast({
    required Color surface,
    required Widget child,
  }) => ChatWallpaperTimeColors(
    wallImage: _wallpaperImageProvider(_selection),
    shade: _wallpaperShadeProvider(library.lookOf(scope)),
    surface: surface,
    child: ProviderView(
      // Scrolling rows only need wallpaper presence for their fill. Keep
      // image decoding and user-selected blur in the background layer.
      provider: hasWallpaper,
      builder: (_, active) => WallpaperMist(active: active, child: child),
    ),
  );

  @override
  State<ChatBackground> createState() => _ChatBackgroundState();
}

class _ChatBackgroundState extends State<ChatBackground> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.library.load().then<void>((_) {}, onError: (Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.library.lookOf(widget.scope);
    return IgnorePointer(
      child: RepaintBoundary(
        child: ProviderView(
          provider: _wallpaperImageProvider(widget._selection),
          builder: (_, image) => image == null
              ? const SizedBox.shrink()
              : _Wallpaper(image, look: look),
        ),
      ),
    );
  }
}

class _Wallpaper extends StatelessWidget {
  const _Wallpaper(this.image, {required this.look});
  final ImageProvider image;
  final ValueListenable<ChatBackgroundLook> look;

  @override
  Widget build(BuildContext context) {
    final settings = _backgroundLookProvider(look);
    final artwork = Image(
      image: image,
      fit: BoxFit.cover,
      gaplessPlayback: false,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.expand(),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: ProviderView(
            provider: settings.select((value) => value.blur),
            builder: (_, blur) => ClipRect(
              child: ImageFiltered(
                enabled: blur > 0,
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: blur.toDouble(),
                  sigmaY: blur.toDouble(),
                  tileMode: TileMode.clamp,
                ),
                child: artwork,
              ),
            ),
          ),
        ),
        ProviderView(
          provider: _wallpaperShadeProvider(look),
          builder: (context, shade) {
            final tint = chatWallpaperTint(context.dark, shade);
            return tint.a == 0
                ? const SizedBox.shrink()
                : ColoredBox(color: tint);
          },
        ),
      ],
    );
  }
}

Future<void> openChatBackground(
  BuildContext context, {
  required ChatBackgroundLibrary library,
  required String scope,
  required ValueListenable<RolePhoto?> cover,
  required String? coverAsset,
  BackgroundPortrait? portrait,
  required Future<List<Uint8List>> Function() pick,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: context.panel,
  barrierColor: const Color(0x0f000000),
  isScrollControlled: true,
  useSafeArea: true,
  clipBehavior: Clip.antiAlias,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  sheetAnimationStyle: context.reducedMotion
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 280),
          reverseDuration: Duration(milliseconds: 220),
        ),
  builder: (context) => ChatBackgroundPicker(
    library: library,
    scope: scope,
    cover: cover,
    coverAsset: coverAsset,
    portrait: portrait,
    pick: pick,
  ),
);

class ChatBackgroundPicker extends StatefulWidget {
  const ChatBackgroundPicker({
    super.key,
    this.inline = false,
    required this.library,
    required this.scope,
    required this.cover,
    required this.coverAsset,
    this.portrait,
    required this.pick,
  });
  final ChatBackgroundLibrary library;
  final String scope;
  final ValueListenable<RolePhoto?> cover;
  final String? coverAsset;
  final BackgroundPortrait? portrait;
  final Future<List<Uint8List>> Function() pick;
  final bool inline;

  @override
  State<ChatBackgroundPicker> createState() => _ChatBackgroundPickerState();
}

class _ChatBackgroundPickerState extends State<ChatBackgroundPicker> {
  late Future<Object> _load = widget.library.load();
  bool _managing = false;
  bool _busy = false;
  bool _adjusted = false;
  String? _error;

  void _tune(ChatBackgroundLook look) {
    if (widget.library.lookOf(widget.scope).value == look) return;
    _adjusted = true;
    widget.library.preview(widget.scope, look);
  }

  Future<void> _saveTuning() async {
    if (!_adjusted) return;
    _adjusted = false;
    try {
      await widget.library.save();
    } catch (_) {
      if (mounted) setState(() => _error = '未能保存背景设置');
    }
  }

  @override
  void dispose() {
    unawaited(_saveTuning());
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String error) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on PlatformException catch (failure) {
      if (mounted) setState(() => _error = failure.message ?? error);
    } catch (_) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleManagement() {
    if (!_busy) setState(() => _managing = !_managing);
  }

  void _retryLoad() {
    final retry = widget.library.load();
    setState(() => _load = retry);
  }

  Future<void> _pick() => _run(() async {
    final photos = await widget.pick();
    if (photos.isEmpty || !mounted) return;
    setState(() => _managing = false);
    await widget.library.add(widget.scope, photos);
  }, '未能添加图片');

  Future<void> _choose(String source) => _run(() async {
    if (_managing) return;
    final previous = widget.library.lookOf(widget.scope).value;
    if (previous.source == source) return;
    final profile = widget.inline;
    widget.library.preview(widget.scope, (
      source: source,
      shade: profile ? (previous.source == 'pure' ? 18 : previous.shade) : 0,
      blur: profile ? previous.blur : 0,
    ));
    await widget.library.save();
  }, '未能保存背景设置');

  Future<void> _crop() => _run(() async {
    final image = await _pickCropImage();
    if (image == null) return;
    try {
      if (!mounted) return;
      final bytes = await _cropBackground(context, image, false);
      if (bytes == null || !mounted) return;
      final current = widget.library.lookOf(widget.scope).value;
      await widget.library.add(
        widget.scope,
        [bytes],
        shade: current.source == 'pure' ? 18 : current.shade,
        blur: current.blur,
      );
    } finally {
      await image.evict();
    }
  }, '未能添加图片');

  Future<void> _delete(ChatBackgroundImage item) => _run(() async {
    final confirmed = await confirmRelink(
      context,
      title: '删除这张图片？',
      detail: '图片会从图库删除，正在使用它的对话会恢复纯净背景。',
      action: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    await widget.library.delete(item);
    if (mounted && widget.inline && widget.library.gallery.value.isEmpty) {
      setState(() => _managing = false);
    }
  }, '未能删除图片，请重试');

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final look = library.lookOf(widget.scope);
    if (widget.inline) return _profileBackground(context, look);
    return ValueListenableBuilder(
      valueListenable: library.gallery,
      builder: (context, images, _) => LayoutBuilder(
        builder: (context, bounds) {
          final row = _BackgroundGrid.rowExtent(context, bounds.maxWidth);
          const adjustments = 108;
          final rows = images.isEmpty ? 1 : 2;
          final minimum =
              68 +
              rows * row +
              (rows - 1) * 10 +
              12 +
              adjustments +
              MediaQuery.paddingOf(context).bottom;
          final height = math.min(
            bounds.maxHeight,
            math.max(bounds.maxHeight * .60, minimum),
          );
          return SizedBox(
            height: height,
            child: SafeArea(
              top: false,
              child: FutureBuilder(
                future: _load,
                builder: (context, state) => Column(
                  children: [
                    const SizedBox(height: 10),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.outline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: const SizedBox(width: 36, height: 4),
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        20,
                        4,
                        12,
                        3,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              uiLabel(context, '聊天背景'),
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (images.isNotEmpty)
                            TextButton(
                              onPressed: _busy ? null : _toggleManagement,
                              style: TextButton.styleFrom(
                                foregroundColor: _managing
                                    ? context.foreground
                                    : context.secondaryText,
                              ),
                              child: Text(uiLabel(context, _managing ? '完成' : '管理')),
                            ),
                          RoundAction(
                            'close',
                            '关闭聊天背景',
                            () => Navigator.pop(context),
                            hitSize: 40,
                            iconSize: 17,
                            tint: context.secondaryText,
                          ),
                        ],
                      ),
                    ),
                    if (_error case final message?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          uiLabel(context, message),
                          style: TextStyle(
                            color: context.secondaryText,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (state.hasError)
                      Expanded(
                        child: Center(
                          child: TextButton(
                            onPressed: _retryLoad,
                            child: Text(uiLabel(context, '重新读取图库')),
                          ),
                        ),
                      )
                    else if (state.connectionState != ConnectionState.done)
                      const Expanded(
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else ...[
                      Expanded(
                        child: _BackgroundGrid(
                          look: look,
                          images: images,
                          cover: widget.cover,
                          coverAsset: widget.coverAsset,
                          portrait: widget.portrait,
                          managing: _managing,
                          busy: _busy,
                          onManage: () => setState(() => _managing = true),
                          onPick: _pick,
                          onChoose: _choose,
                          onDelete: _delete,
                        ),
                      ),
                      ProviderView(
                        provider: _backgroundLookProvider(
                          look,
                        ).select((value) => value.source != 'pure'),
                        builder: (context, hasBackground) => hasBackground
                            ? RepaintBoundary(
                                child: _BackgroundAdjustments(
                                  look: look,
                                  onChanged: _tune,
                                  onEnd: _saveTuning,
                                ),
                              )
                            : const SizedBox(height: 8),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BackgroundGrid extends StatelessWidget {
  const _BackgroundGrid({
    required this.look,
    required this.images,
    required this.cover,
    required this.coverAsset,
    this.portrait,
    required this.managing,
    required this.busy,
    required this.onManage,
    required this.onPick,
    required this.onChoose,
    required this.onDelete,
  });

  final ValueListenable<ChatBackgroundLook> look;
  final List<ChatBackgroundImage> images;
  final ValueListenable<RolePhoto?> cover;
  final String? coverAsset;
  final BackgroundPortrait? portrait;
  final bool managing, busy;
  final VoidCallback onManage, onPick;
  final ValueChanged<String> onChoose;
  final ValueChanged<ChatBackgroundImage> onDelete;

  static double rowExtent(BuildContext context, double width) =>
      (width - 60) / 3 * 1.35 +
      7 +
      MediaQuery.textScalerOf(context).scale(12) * 1.4;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      return ProviderView(
        provider: _backgroundLookProvider(look).select((value) => value.source),
        builder: (context, source) => GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: rowExtent(context, constraints.maxWidth),
          ),
          itemCount: images.length + 3,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _BackgroundTile(
                label: uiLabel(context, '纯净'),
                selected: source == 'pure',
                onTap: busy || managing ? null : () => onChoose('pure'),
                child: Text(
                  uiLabel(context, '默认'),
                  style: TextStyle(color: context.subtle, fontSize: 12),
                ),
              );
            }
            if (index == 1) {
              return ProviderView(
                provider: _resolvedCover((
                  cover: cover,
                  asset: coverAsset,
                  portrait: portrait,
                )),
                builder: (context, picture) {
                  return _BackgroundTile(
                    label: uiLabel(context, '角色封面'),
                    selected: source == 'cover',
                    onTap: busy || managing || picture == null
                        ? null
                        : () => onChoose('cover'),
                    child: picture == null
                        ? Text(
                            uiLabel(context, '暂无封面'),
                            style: TextStyle(
                              color: context.subtle,
                              fontSize: 12,
                            ),
                          )
                        : _previewImage(picture),
                  );
                },
              );
            }
            if (index == 2) {
              return _BackgroundTile(
                label: uiLabel(context, '添加'),
                dashed: true,
                onTap: busy ? null : onPick,
                child: RpIcon('plus', size: 22, color: context.secondaryText),
              );
            }
            final picture = images[index - 3];
            return _BackgroundTile(
              key: ValueKey(picture.id),
              label: uiLabel(context, '图 {0}', [index - 2]),
              selected: source == picture.id,
              onTap: busy || managing ? null : () => onChoose(picture.id),
              onHold: busy || managing ? null : onManage,
              onDelete: managing && !busy ? () => onDelete(picture) : null,
              child: _previewImage(picture.thumbnail),
            );
          },
        ),
      );
    },
  );
}

Widget _previewImage(ImageProvider image) => Image(
  image: image,
  fit: BoxFit.cover,
  width: double.infinity,
  height: double.infinity,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) => const SizedBox.expand(),
);

class _BackgroundTile extends StatelessWidget {
  const _BackgroundTile({
    super.key,
    required this.label,
    required this.child,
    this.selected = false,
    this.dashed = false,
    this.onTap,
    this.onHold,
    this.onDelete,
  });

  final String label;
  final Widget child;
  final bool selected, dashed;
  final VoidCallback? onTap, onHold, onDelete;

  @override
  Widget build(BuildContext context) {
    const corners = BorderRadius.all(Radius.circular(11));
    final outline = context.outline;
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Semantics(
                label: uiLabel(context, label),
                selected: selected,
                button: true,
                child: Material(
                  color: dashed ? context.assistantBubble : context.panel,
                  borderRadius: corners,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onTap,
                    onLongPress: onHold,
                    child: CustomPaint(
                      foregroundPainter: dashed ? _DashFrame(outline) : null,
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: corners,
                          border: dashed
                              ? null
                              : Border.all(
                                  color: selected
                                      ? context.foreground
                                      : outline,
                                  width: selected ? 2 : .7,
                                ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(selected ? 4 : 0),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              selected ? 7 : 11,
                            ),
                            child: Center(child: child),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onDelete != null)
                PositionedDirectional(
                  top: 0,
                  end: 0,
                  child: Semantics(
                    button: true,
                    label: uiLabel(context, '删除{0}', [label]),
                    child: GestureDetector(
                      onTap: onDelete,
                      behavior: HitTestBehavior.opaque,
                      child: const SizedBox.square(
                        dimension: 38,
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color(0xbd141416),
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(5),
                              child: RpIcon(
                                'close',
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Text(
            uiLabel(context, label),
            style: TextStyle(
              fontSize: 12,
              color: selected ? context.foreground : context.secondaryText,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ],
    );
  }
}

class _DashFrame extends CustomPainter {
  const _DashFrame(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.5),
          const Radius.circular(11),
        ),
      );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = color;
    final metric = path.computeMetrics().first;
    for (var start = 0.0; start < metric.length; start += 6) {
      canvas.drawPath(metric.extractPath(start, start + 3), stroke);
    }
  }

  @override
  bool shouldRepaint(_DashFrame oldDelegate) => color != oldDelegate.color;
}

class _BackgroundAdjustments extends StatelessWidget {
  const _BackgroundAdjustments({
    required this.look,
    required this.onChanged,
    required this.onEnd,
  });
  final ValueListenable<ChatBackgroundLook> look;
  final ValueChanged<ChatBackgroundLook> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    Widget slider(
      String name,
      int max,
      String unit,
      int Function(ChatBackgroundLook) selectValue,
      ChatBackgroundLook Function(ChatBackgroundLook, int) withValue,
    ) => ProviderView(
      provider: _backgroundLookProvider(look).select(selectValue),
      builder: (context, value) => Row(
        children: [
          SizedBox(
            width: 32,
            child: Text(
              name,
              style: TextStyle(color: context.secondaryText, fontSize: 12),
            ),
          ),
          Expanded(
            child: Semantics(
              label: name,
              child: SizedBox(
                height: kMinInteractiveDimension,
                child: RelinkSlider(
                  value: value.toDouble(),
                  max: math.max(value, max).toDouble(),
                  feedbackDivisions: math.max(value, max),
                  onChanged: (position) =>
                      onChanged(withValue(look.value, position.round())),
                  onChangeEnd: (_) => onEnd(),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 37,
            child: Text(
              '$value$unit',
              textAlign: TextAlign.end,
              style: TextStyle(color: context.subtle, fontSize: 12),
            ),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 3, 20, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      decoration: BoxDecoration(
        color: context.assistantBubble,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          slider(
            '遮罩',
            68,
            '%',
            (look) => look.shade,
            (look, value) =>
                (source: look.source, shade: value, blur: look.blur),
          ),
          slider(
            '模糊',
            14,
            '',
            (look) => look.blur,
            (look, value) =>
                (source: look.source, shade: look.shade, blur: value),
          ),
        ],
      ),
    );
  }
}
