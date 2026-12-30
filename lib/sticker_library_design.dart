part of 'sticker_widgets.dart';

const _stickerEase = Cubic(.22, 1, .36, 1);
const _stickerPop = Cubic(.22, 1.18, .36, 1);
const _stickerSpring = Cubic(.34, 1.56, .64, 1);

Duration _stickerMotion(BuildContext context, int milliseconds) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

class _StickerPalette {
  _StickerPalette.of(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;

  final bool dark;
  Color get background =>
      dark ? const Color(0xff050505) : const Color(0xfffcfcfc);
  Color get card => dark ? const Color(0xff18181e) : Colors.white;
  Color get surface => dark ? const Color(0xff22222a) : const Color(0xffefeff3);
  Color get hovered => dark ? const Color(0xff2b2b35) : const Color(0xffe7e7ed);
  Color get text => dark ? const Color(0xfff3f3f7) : const Color(0xff141417);
  Color get soft => dark ? const Color(0xffc0c0cc) : const Color(0xff4a4a55);
  Color get muted => dark ? const Color(0xff848492) : const Color(0xff8e8e99);
  Color get subtle => dark ? const Color(0xff585866) : const Color(0xffb8b8c2);
  Color get line => dark ? const Color(0x13ffffff) : const Color(0x0f141418);
  Color get dash => dark ? const Color(0x26ffffff) : const Color(0x2414141a);
  Color get folder => dark ? const Color(0xff25252e) : const Color(0xffe6e6ec);
  Color get pocket => dark ? const Color(0xff1e1e26) : const Color(0xfffcfcfd);
  Color get glass => dark ? const Color(0xe622222a) : const Color(0xebffffff);
  Color get scrim => dark ? const Color(0x7a000000) : const Color(0x470e0f14);
  Color get danger => dark ? const Color(0xffff6b70) : const Color(0xffe5484d);
  Color get inverse => dark ? const Color(0xff111115) : Colors.white;

  TextStyle style(double size, FontWeight weight, [Color? color]) => TextStyle(
    color: color ?? text,
    fontSize: size,
    fontWeight: weight,
    height: 1.25,
  );

  List<BoxShadow> get cardShadow => [
    BoxShadow(
      color: dark ? const Color(0x80000000) : const Color(0x0e0f121c),
      offset: Offset(0, dark ? 6 : 3),
      blurRadius: dark ? 20 : 14,
      spreadRadius: dark ? -6 : -4,
    ),
  ];

  List<BoxShadow> get glassShadow => [
    BoxShadow(
      color: dark ? const Color(0xa6000000) : const Color(0x2e0f121c),
      offset: Offset(0, dark ? 22 : 18),
      blurRadius: dark ? 52 : 44,
      spreadRadius: -8,
    ),
  ];
}

class _StickerIcon extends StatelessWidget {
  const _StickerIcon(this.glyph, {this.size = 24, this.color});

  final _StickerGlyph glyph;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    _stickerGlyphSvg[glyph]!,
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(
      color ?? _StickerPalette.of(context).text,
      BlendMode.srcIn,
    ),
    excludeFromSemantics: true,
  );
}

class _StickerTouch extends StatefulWidget {
  const _StickerTouch({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.scale = .96,
    this.pressOpacity = 1,
    this.onHover,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final double pressOpacity;
  final ValueChanged<bool>? onHover;

  @override
  State<_StickerTouch> createState() => _StickerTouchState();
}

class _StickerTouchState extends State<_StickerTouch> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onHover: widget.onHover,
      borderRadius: BorderRadius.circular(12),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
      child: AnimatedScale(
        duration: _stickerMotion(context, 180),
        curve: _stickerSpring,
        scale: _pressed ? widget.scale : 1,
        child: AnimatedOpacity(
          opacity: _pressed ? widget.pressOpacity : 1,
          duration: _stickerMotion(context, 180),
          child: widget.child,
        ),
      ),
    ),
  );
}

class _StickerIconButton extends StatelessWidget {
  const _StickerIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.width = 44,
    this.height = 44,
    this.iconSize = 24,
    this.color,
  });

  final _StickerGlyph icon;
  final String label;
  final ValueChanged<BuildContext>? onTap;
  final double width;
  final double height;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: Semantics(
      label: uiLabel(context, label),
      button: true,
      enabled: onTap != null,
      child: _StickerTouch(
        scale: .86,
        pressOpacity: .55,
        onTap: onTap == null ? null : () => onTap!(context),
        child: SizedBox(
          width: width,
          height: height,
          child: Center(
            child: _StickerIcon(icon, size: iconSize, color: color),
          ),
        ),
      ),
    ),
  );
}

class _StickerHeader extends StatelessWidget {
  const _StickerHeader({required this.title, this.back, required this.actions});

  final String title;
  final VoidCallback? back;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: back == null ? 24 : 6,
        right: back == null ? 18 : 10,
      ),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            if (back != null)
              _StickerIconButton(
                icon: _StickerGlyph.back,
                label: uiLabel(context, '返回表情文件夹'),
                width: 30,
                iconSize: 17,
                onTap: (_) => back!(),
              ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: back == null
                      ? TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: CompanionColors(context).muted,
                        )
                      : palette.style(15, FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

class _StickerEntrance extends StatelessWidget {
  const _StickerEntrance({
    super.key,
    required this.progress,
    required this.delay,
    required this.duration,
    required this.startScale,
    this.startY = 0,
    required this.child,
  });

  final AnimationController progress;
  final int delay;
  final int duration;
  final double startScale;
  final double startY;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final total = progress.duration!.inMilliseconds;
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (_, child) {
        final time = ((progress.value * total - delay) / duration).clamp(
          0.0,
          1.0,
        );
        final t = reducedMotion ? 1.0 : _stickerPop.transform(time);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, startY * (1 - t)),
            child: Transform.scale(
              scale: startScale + (1 - startScale) * t,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

const _folderPlateRadius = BorderRadius.only(
  topLeft: Radius.circular(6),
  topRight: Radius.circular(18),
  bottomLeft: Radius.circular(20),
  bottomRight: Radius.circular(20),
);

const _folderPocketRadius = BorderRadius.vertical(
  top: Radius.circular(16),
  bottom: Radius.circular(20),
);

class _StickerFolderCard extends StatefulWidget {
  const _StickerFolderCard({
    required this.folder,
    required this.count,
    required this.previews,
    required this.remote,
    required this.onTap,
    required this.onMenu,
  });

  final _StickerFolder folder;
  final int count;
  final List<_Sticker> previews;
  final DshRemote remote;
  final VoidCallback? onTap;
  final ValueChanged<BuildContext>? onMenu;

  @override
  State<_StickerFolderCard> createState() => _StickerFolderCardState();
}

class _StickerFolderCardState extends State<_StickerFolderCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    final previews = widget.previews;
    final content = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: 80,
          height: 22,
          child: CustomPaint(
            painter: _FolderEarPainter(palette.folder, palette.line),
          ),
        ),
        Positioned.fill(
          top: 12,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.folder,
              border: Border.all(width: .5, color: palette.line),
              borderRadius: _folderPlateRadius,
            ),
          ),
        ),
        Positioned(
          top: 20,
          height: 76,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Stack(
              alignment: Alignment.bottomCenter,
              clipBehavior: Clip.none,
              children: [
                if (previews.length > 1)
                  _peek(
                    palette,
                    previews[previews.length == 2 ? 0 : 1],
                    size: 58,
                    x: -28,
                    y: 6,
                    angle: -9,
                    hoverX: -34,
                    hoverY: -2,
                    hoverAngle: -13,
                  ),
                if (previews.length > 1)
                  _peek(
                    palette,
                    previews.last,
                    size: 58,
                    x: 28,
                    y: 7,
                    angle: 9,
                    hoverX: 34,
                    hoverY: -1,
                    hoverAngle: 13,
                  ),
                if (previews.length == 1 || previews.length == 3)
                  _peek(
                    palette,
                    previews.first,
                    size: 62,
                    x: 0,
                    y: previews.length == 1 ? -1 : -2,
                    angle: previews.length == 1 ? -2 : 1,
                    hoverX: 0,
                    hoverY: previews.length == 1 ? -9 : -11,
                    hoverAngle: 0,
                  ),
              ],
            ),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 84,
          child: AnimatedContainer(
            duration: _stickerMotion(context, 300),
            curve: _stickerPop,
            transformAlignment: Alignment.bottomCenter,
            transform: Matrix4.identity()
              ..translateByDouble(0, _hover ? 1 : 0, 0, 1)
              ..rotateX(_hover ? -.19 : 0),
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
            decoration: BoxDecoration(
              color: palette.pocket,
              borderRadius: _folderPocketRadius,
              border: Border.all(
                width: .75,
                color: palette.dark
                    ? const Color(0x1cffffff)
                    : const Color(0xfaffffff),
              ),
              boxShadow: [
                BoxShadow(
                  color: palette.dark
                      ? const Color(0x8f000000)
                      : const Color(0x1f12141e),
                  offset: Offset(0, palette.dark ? 14 : 10),
                  blurRadius: palette.dark ? 28 : 24,
                  spreadRadius: -10,
                ),
                if (!palette.dark)
                  const BoxShadow(
                    color: Color(0x0a12141e),
                    offset: Offset(0, 1),
                    blurRadius: 2,
                  ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: _StickerIconButton(
                    icon: _StickerGlyph.morePill,
                    label: uiLabel(context, '{0}的选项', [widget.folder.name]),
                    width: 28,
                    height: 24,
                    iconSize: 17,
                    color: palette.muted,
                    onTap: widget.onMenu,
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        widget.folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: palette.style(15, FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${widget.count}',
                      semanticsLabel: uiLabel(context, '{0} 张', [widget.count]),
                      style: palette
                          .style(12, FontWeight.w500, palette.muted)
                          .copyWith(
                            fontFeatures: [ui.FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Builder(
      builder: (anchor) => _StickerTouch(
        onTap: widget.onTap,
        onLongPress: widget.onMenu == null
            ? null
            : () => widget.onMenu!(anchor),
        onHover: (hover) {
          if (_hover != hover) setState(() => _hover = hover);
        },
        child: content,
      ),
    );
  }

  Widget _peek(
    _StickerPalette palette,
    _Sticker item, {
    required double size,
    required double x,
    required double y,
    required double angle,
    required double hoverX,
    required double hoverY,
    required double hoverAngle,
  }) => AnimatedContainer(
    key: ValueKey(item.id),
    width: size,
    height: size,
    duration: _stickerMotion(context, 320),
    curve: _stickerSpring,
    transformAlignment: Alignment.center,
    transform: Matrix4.identity()
      ..translateByDouble(_hover ? hoverX : x, _hover ? hoverY : y, 0, 1)
      ..rotateZ((_hover ? hoverAngle : angle) * math.pi / 180)
      ..scaleByDouble(_hover ? 1.04 : 1, _hover ? 1.04 : 1, 1, 1),
    decoration: BoxDecoration(
      color: palette.card,
      borderRadius: BorderRadius.circular(13),
      boxShadow: [
        const BoxShadow(
          color: Color(0x1a000000),
          offset: Offset(0, 4),
          blurRadius: 12,
        ),
        BoxShadow(color: palette.card, spreadRadius: 1.5),
      ],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: _StickerPhoto(remote: widget.remote, item: item, size: size),
    ),
  );
}

class _FolderEarPainter extends CustomPainter {
  const _FolderEarPainter(this.color, this.line);

  final Color color;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = Path()
      ..moveTo(0, 22)
      ..lineTo(0, 11)
      ..quadraticBezierTo(0, 0, 11, 0)
      ..lineTo(57, 0)
      ..quadraticBezierTo(68, 0, 68, 11)
      ..quadraticBezierTo(68, 20, 80, 22)
      ..close();
    canvas.drawPath(shape, Paint()..color = color);
    canvas.drawPath(
      shape,
      Paint()
        ..color = line
        ..strokeWidth = .5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_FolderEarPainter old) =>
      old.color != color || old.line != line;
}

class _StickerDash extends CustomPainter {
  const _StickerDash(this.color, {this.ghost = false});

  final Color color;
  final bool ghost;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    if (ghost) {
      path
        ..moveTo(.7, 20)
        ..lineTo(.7, 10)
        ..quadraticBezierTo(.7, .7, 10, .7)
        ..lineTo(54, .7)
        ..quadraticBezierTo(63.3, .7, 63.3, 10);
      path.addRRect(
        _folderPlateRadius.toRRect(
          Rect.fromLTRB(.7, 12.7, size.width - .7, size.height - .7),
        ),
      );
    } else {
      path.addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.7),
          const Radius.circular(17),
        ),
      );
    }
    final brush = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    for (final contour in path.computeMetrics()) {
      for (var start = 0.0; start < contour.length; start += 7) {
        canvas.drawPath(
          contour.extractPath(start, math.min(start + 4, contour.length)),
          brush,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_StickerDash old) =>
      old.color != color || old.ghost != ghost;
}

class _NewStickerFolder extends StatelessWidget {
  const _NewStickerFolder({required this.onTap})
    : super(key: const ValueKey(keyId));

  static const keyId = 'new-sticker-folder';
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    return _StickerTouch(
      onTap: onTap,
      child: CustomPaint(
        painter: _StickerDash(palette.dash, ghost: true),
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _StickerIcon(_StickerGlyph.plus, color: palette.muted),
              const SizedBox(height: 7),
              Text(
                uiLabel(context, '新建文件夹'),
                style: palette.style(13, FontWeight.w600, palette.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StickerPhoto extends StatelessWidget {
  const _StickerPhoto({
    required this.remote,
    required this.item,
    required this.size,
    this.fit = BoxFit.cover,
  });

  final DshRemote remote;
  final _Sticker item;
  final double size;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final source = remote.stickerImage(item.id);
    return Image.network(
      source.url,
      headers: source.headers,
      width: size,
      height: size,
      fit: fit,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

class _StickerSelection extends ChangeNotifier {
  final _ids = <String>{};
  final _listeners = <String, VoidCallback>{};

  bool contains(String id) => _ids.contains(id);
  int get count => _ids.length;

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    _listeners[id]?.call();
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    final removed = _ids.toList();
    _ids.clear();
    for (final id in removed) {
      _listeners[id]?.call();
    }
    notifyListeners();
  }

  void attach(String id, VoidCallback listener) => _listeners[id] = listener;
  void detach(String id) => _listeners.remove(id);
}

class _StickerFolderDetail extends StatefulWidget {
  const _StickerFolderDetail({
    super.key,
    required this.folder,
    required this.items,
    required this.remote,
    required this.selection,
    required this.progress,
    required this.busy,
    required this.onBack,
    required this.onUpload,
    required this.onFolderMenu,
    required this.onOpen,
    required this.onMenu,
    required this.onMove,
    required this.onDelete,
  });

  final _StickerFolder folder;
  final List<_Sticker> items;
  final DshRemote remote;
  final _StickerSelection selection;
  final AnimationController progress;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onUpload;
  final ValueChanged<BuildContext> onFolderMenu;
  final ValueChanged<_Sticker> onOpen;
  final void Function(_Sticker, BuildContext) onMenu;
  final Future<bool> Function(List<_Sticker>) onMove;
  final Future<bool> Function(List<_Sticker>) onDelete;

  @override
  State<_StickerFolderDetail> createState() => _StickerFolderDetailState();
}

class _StickerFolderDetailState extends State<_StickerFolderDetail> {
  bool _selecting = false;

  void _selectingChanged(bool value) {
    widget.selection.clear();
    setState(() => _selecting = value);
  }

  List<_Sticker> _selectedItems() =>
      widget.items.where((item) => widget.selection.contains(item.id)).toList();

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          children: [
            _StickerHeader(
              title: widget.folder.name,
              back: widget.onBack,
              actions: [
                TextButton(
                  onPressed: widget.busy
                      ? null
                      : () => _selectingChanged(!_selecting),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    uiLabel(context, _selecting ? '完成' : '选择'),
                    style: palette
                        .style(13, FontWeight.w500)
                        .copyWith(color: palette.muted),
                  ),
                ),
                if (!_selecting) ...[
                  _StickerIconButton(
                    icon: _StickerGlyph.morePill,
                    label: uiLabel(context, '文件夹操作'),
                    iconSize: 18,
                    width: 36,
                    color: palette.muted,
                    onTap: widget.busy ? null : widget.onFolderMenu,
                  ),
                ],
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = (constraints.maxWidth - 52) / 3;
                  final labelHeight =
                      MediaQuery.textScalerOf(context).scale(11.5) * 1.25;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 72),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisExtent: size + labelHeight + 6,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: widget.items.length + (_selecting ? 0 : 1),
                    findChildIndexCallback: (key) {
                      final id = (key as ValueKey<String>).value;
                      if (id == 'upload')
                        return _selecting ? null : widget.items.length;
                      final index = widget.items.indexWhere(
                        (item) => item.id == id,
                      );
                      return index < 0 ? null : index;
                    },
                    itemBuilder: (context, index) {
                      if (index == widget.items.length) {
                        return Align(
                          key: const ValueKey('upload'),
                          alignment: Alignment.topCenter,
                          child: SizedBox.square(
                            dimension: size,
                            child: _StickerTouch(
                              scale: .94,
                              onTap: widget.busy ? null : widget.onUpload,
                              child: CustomPaint(
                                painter: _StickerDash(palette.dash),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _StickerIcon(
                                      _StickerGlyph.plus,
                                      size: 22,
                                      color: palette.muted,
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      uiLabel(context, '上传'),
                                      style: palette.style(
                                        11.5,
                                        FontWeight.w600,
                                        palette.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      final item = widget.items[index];
                      return _StickerEntrance(
                        key: ValueKey(item.id),
                        progress: widget.progress,
                        delay: math.min(index * 22, 180),
                        duration: 300,
                        startScale: .9,
                        child: _StickerTile(
                          item: item,
                          size: size,
                          photo: _StickerPhoto(
                            remote: widget.remote,
                            item: item,
                            size: math.max(1, size - 12),
                          ),
                          selection: widget.selection,
                          selecting: _selecting,
                          onTap: widget.busy
                              ? null
                              : () {
                                  if (_selecting) {
                                    widget.selection.toggle(item.id);
                                  } else {
                                    widget.onOpen(item);
                                  }
                                },
                          onMenu: widget.busy || _selecting
                              ? null
                              : (anchor) => widget.onMenu(item, anchor),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
        AnimatedPositioned(
          duration: _stickerMotion(context, 280),
          curve: const Cubic(.22, 1.12, .36, 1),
          bottom: _selecting ? 24 : -72,
          left: 16,
          right: 16,
          height: 54,
          child: IgnorePointer(
            ignoring: !_selecting,
            child: ExcludeSemantics(
              excluding: !_selecting,
              child: AnimatedOpacity(
                duration: _stickerMotion(context, 200),
                opacity: _selecting ? 1 : 0,
                child: _StickerGlass(
                  radius: 20,
                  blur: 24,
                  child: ListenableBuilder(
                    listenable: widget.selection,
                    builder: (context, _) {
                      final count = widget.selection.count;
                      final available = count > 0 && !widget.busy;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _StickerActionLabel(
                              action: _StickerAction.move,
                              onTap: available
                                  ? () async {
                                      if (await widget.onMove(
                                            _selectedItems(),
                                          ) &&
                                          mounted) {
                                        _selectingChanged(false);
                                      }
                                    }
                                  : null,
                            ),
                            Flexible(
                              child: Text(
                                uiLabel(context, count == 0 ? '未选择' : '已选 $count'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: palette.style(
                                  12,
                                  FontWeight.w500,
                                  palette.muted,
                                ),
                              ),
                            ),
                            _StickerActionLabel(
                              action: _StickerAction.delete,
                              onTap: available
                                  ? () async {
                                      if (await widget.onDelete(
                                            _selectedItems(),
                                          ) &&
                                          mounted) {
                                        _selectingChanged(false);
                                      }
                                    }
                                  : null,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StickerTile extends StatefulWidget {
  const _StickerTile({
    required this.item,
    required this.size,
    required this.photo,
    required this.selection,
    required this.selecting,
    required this.onTap,
    required this.onMenu,
  });

  final _Sticker item;
  final double size;
  final Widget photo;
  final _StickerSelection selection;
  final bool selecting;
  final VoidCallback? onTap;
  final ValueChanged<BuildContext>? onMenu;

  @override
  State<_StickerTile> createState() => _StickerTileState();
}

class _StickerTileState extends State<_StickerTile> {
  void _updateSelection() => setState(() {});

  @override
  void initState() {
    super.initState();
    widget.selection.attach(widget.item.id, _updateSelection);
  }

  @override
  void didUpdateWidget(_StickerTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.selection != widget.selection) {
      oldWidget.selection.detach(oldWidget.item.id);
      widget.selection.attach(widget.item.id, _updateSelection);
    }
  }

  @override
  void dispose() {
    widget.selection.detach(widget.item.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    final selected = widget.selection.contains(widget.item.id);
    return Tooltip(
      message: '${widget.item.name}的选项',
      excludeFromSemantics: true,
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        selected: widget.selecting ? selected : null,
        child: Builder(
          builder: (anchor) => _StickerTouch(
            onTap: widget.onTap,
            onLongPress: widget.onMenu == null
                ? null
                : () => widget.onMenu!(anchor),
            scale: .93,
            child: Column(
              children: [
                AnimatedScale(
                  scale: selected ? .91 : 1,
                  duration: _stickerMotion(context, 200),
                  curve: _stickerSpring,
                  child: Container(
                    width: widget.size,
                    height: widget.size,
                    decoration: BoxDecoration(
                      color: palette.card,
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: palette.line, width: .5),
                      boxShadow: palette.cardShadow,
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          left: 5.5,
                          top: 5.5,
                          right: 5.5,
                          bottom: 5.5,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: widget.photo,
                          ),
                        ),
                        if (widget.selecting)
                          Positioned(
                            right: 7,
                            bottom: 7,
                            child: AnimatedContainer(
                              width: 22,
                              height: 22,
                              duration: _stickerMotion(context, 180),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? palette.text
                                    : palette.card.withValues(alpha: .78),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x24000000),
                                    offset: Offset(0, 2),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                              child: selected
                                  ? Center(
                                      child: _StickerIcon(
                                        _StickerGlyph.check,
                                        size: 16,
                                        color: palette.inverse,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    widget.item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.style(11.5, FontWeight.w500, palette.soft),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
