part of 'sticker_widgets.dart';

enum _StickerAction {
  upload(_StickerGlyph.upload, '上传表情包'),
  rename(_StickerGlyph.rename, '重命名'),
  move(_StickerGlyph.move, '移动'),
  delete(_StickerGlyph.trash, '删除');

  const _StickerAction(this.icon, this.label);
  final _StickerGlyph icon;
  final String label;
}

class _StickerGlass extends StatelessWidget {
  const _StickerGlass({
    required this.radius,
    required this.blur,
    required this.child,
    this.topOnly = false,
  });

  final double radius;
  final double blur;
  final Widget child;
  final bool topOnly;

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    final rounded = Radius.circular(radius);
    final border = topOnly
        ? BorderRadius.vertical(top: rounded)
        : BorderRadius.all(rounded);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        boxShadow: palette.glassShadow,
      ),
      child: ClipRRect(
        borderRadius: border,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.glass,
              border: Border.all(color: palette.line, width: .5),
              borderRadius: border,
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}

class _StickerActionLabel extends StatelessWidget {
  const _StickerActionLabel({
    required this.action,
    required this.onTap,
    this.label,
    this.inDock = false,
    this.menu = false,
  });

  final _StickerAction action;
  final VoidCallback? onTap;
  final String? label;
  final bool inDock;
  final bool menu;

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    final color = action == _StickerAction.delete
        ? palette.danger
        : palette.text;
    return Opacity(
      opacity: onTap == null ? .35 : 1,
      child: _StickerTouch(
        onTap: onTap,
        scale: inDock ? .94 : .97,
        child: Container(
          height: menu
              ? 42
              : inDock
              ? 40
              : 36,
          padding: EdgeInsets.symmetric(
            horizontal: menu
                ? 10
                : inDock
                ? 9
                : 12,
          ),
          decoration: inDock
              ? BoxDecoration(
                  color: action == _StickerAction.delete
                      ? palette.danger.withValues(alpha: .1)
                      : palette.surface,
                  borderRadius: BorderRadius.circular(13),
                )
              : null,
          child: Row(
            mainAxisSize: menu ? MainAxisSize.max : MainAxisSize.min,
            children: [
              _StickerIcon(action.icon, size: menu ? 19 : 17, color: color),
              SizedBox(width: menu ? 10 : 6),
              Flexible(
                child: Text(
                  uiLabel(context, label ?? action.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: palette.style(
                    menu ? 13 : 13.5,
                    FontWeight.w600,
                    color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<_StickerAction?> _stickerMenu(
  BuildContext context,
  BuildContext anchor,
  List<_StickerAction> actions,
) {
  final palette = _StickerPalette.of(context);
  final folder = actions.first == _StickerAction.upload;
  final separated = actions.length > 1 && actions.last == _StickerAction.delete;
  final height = 12.0 + actions.length * 42 + (separated ? 9 : 0);
  return _stickerPopup<_StickerAction>(
    context,
    anchor,
    width: 186,
    height: height,
    builder: (context) => Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in actions) ...[
            if (separated && action == _StickerAction.delete)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                child: SizedBox(
                  height: 1,
                  child: ColoredBox(color: palette.line),
                ),
              ),
            _StickerActionLabel(
              action: action,
              label: uiOptional(context, folder && action == _StickerAction.delete
                  ? '删除文件夹'
                  : action == _StickerAction.move
                  ? '移动至文件夹'
                  : null),
              menu: true,
              onTap: () => Navigator.pop(context, action),
            ),
          ],
        ],
      ),
    ),
  );
}

Future<T?> _stickerPopup<T>(
  BuildContext context,
  BuildContext anchor, {
  required double width,
  required double height,
  required WidgetBuilder builder,
  bool alignLeft = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final target = anchor.findRenderObject()! as RenderBox;
  final rect =
      target.localToGlobal(Offset.zero, ancestor: overlay) & target.size;
  final screen = overlay.size;
  final insets = MediaQuery.viewPaddingOf(context);
  width = math.min(width, screen.width - 28);
  final left = (alignLeft ? rect.left : rect.right - width).clamp(
    14.0,
    screen.width - width - 14,
  );
  final gap = alignLeft ? 4.0 : 6.0;
  final bottom = screen.height - math.max(28, insets.bottom);
  final below =
      rect.bottom + gap + height <= bottom ||
      (alignLeft && bottom - rect.bottom >= rect.top - insets.top);
  final top = below
      ? rect.bottom + gap
      : math.max(insets.top + 4, rect.top - height - gap);
  final origin = Alignment(
    !alignLeft && rect.left > screen.width * .45 ? 1 : -1,
    below ? -1 : 1,
  );
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: _stickerMotion(context, 210),
    pageBuilder: (context, _, _) => Stack(
      children: [
        Positioned(
          left: left,
          top: alignLeft && !below ? null : top,
          bottom: alignLeft && !below ? screen.height - rect.top + gap : null,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: alignLeft
                  ? math.max(
                      0.0,
                      below ? bottom - top : rect.top - gap - insets.top - 4,
                    )
                  : double.infinity,
            ),
            child: _StickerGlass(radius: 18, blur: 28, child: builder(context)),
          ),
        ),
      ],
    ),
    transitionBuilder: (context, animation, _, child) {
      final animated = _stickerPop.transform(animation.value);
      return Opacity(
        opacity: (animation.value * 1.4).clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, -6 * (1 - animated)),
          child: Transform.scale(
            scale: .88 + .12 * animated,
            alignment: Alignment(
              (left + width * (origin.x + 1) / 2) / screen.width * 2 - 1,
              (top + height * (origin.y + 1) / 2) / screen.height * 2 - 1,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

Future<T?> _stickerModal<T>(BuildContext context, WidgetBuilder builder) {
  final palette = _StickerPalette.of(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: palette.scrim,
    transitionDuration: _stickerMotion(context, 260),
    pageBuilder: (context, _, _) => Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        KeyboardAnchoredDialog(
          avoidKeyboard: false,
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 316),
              child: SizedBox(
                width: double.infinity,
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      ],
    ),
    transitionBuilder: (context, animation, _, child) =>
        _StickerModalProgress(animation: animation, child: child),
  );
}

class _StickerModalProgress extends InheritedWidget {
  const _StickerModalProgress({required this.animation, required super.child});
  final Animation<double> animation;

  @override
  bool updateShouldNotify(_StickerModalProgress oldWidget) =>
      animation != oldWidget.animation;
}

class _StickerModalPanel extends StatelessWidget {
  const _StickerModalPanel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = context
        .dependOnInheritedWidgetOfExactType<_StickerModalProgress>()!
        .animation;
    return AnimatedBuilder(
      animation: animation,
      child: _StickerGlass(
        radius: 26,
        blur: 30,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: child,
        ),
      ),
      builder: (_, panel) {
        final t = const Cubic(.22, 1.15, .36, 1).transform(animation.value);
        return Opacity(
          opacity: (animation.value * 1.44).clamp(0, 1),
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: Transform.scale(scale: .92 + .08 * t, child: panel),
          ),
        );
      },
    );
  }
}

Future<String?> _stickerNameDialog(
  BuildContext context, {
  required String title,
  required String initial,
  required String label,
  required _StickerGlyph icon,
  required int maxLength,
}) => showRelinkDialog<String>(
  context: context,
  useSafeArea: false,
  builder: (_) => KeyboardAnchoredDialog(
    anchor: const Alignment(0, -.12),
    margin: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
    child: _StickerNameForm(
      title: title,
      initial: initial,
      label: uiLabel(context, label),
      icon: icon,
      maxLength: maxLength,
    ),
  ),
);

class _StickerNameForm extends StatefulWidget {
  const _StickerNameForm({
    required this.title,
    required this.initial,
    required this.label,
    required this.icon,
    required this.maxLength,
  });

  final String title;
  final String initial;
  final String label;
  final _StickerGlyph icon;
  final int maxLength;

  @override
  State<_StickerNameForm> createState() => _StickerNameFormState();
}

class _StickerNameFormState extends State<_StickerNameForm>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 370),
  );
  late final _pulseScale = TweenSequence([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 1.10,
      ).chain(CurveTween(curve: _stickerSpring)),
      weight: 150,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.10,
        end: 1.0,
      ).chain(CurveTween(curve: _stickerSpring)),
      weight: 220,
    ),
  ]).animate(_pulse);
  late final _controller = TextEditingController(text: widget.initial);
  final _focus = FocusNode();

  @override
  void dispose() {
    _pulse.dispose();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final palette = _StickerPalette.of(context);
    return RelinkDialog(
      title: widget.title,
      anchored: true,
      content: Container(
        height: 46,
        padding: const EdgeInsets.only(left: 14, right: 6),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            ScaleTransition(
              scale: _pulseScale,
              child: _StickerIcon(widget.icon, size: 19, color: palette.text),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextFormField(
                controller: _controller,
                focusNode: _focus,
                autofocus: true,
                maxLength: widget.maxLength,
                textInputAction: TextInputAction.done,
                style: palette.style(15, FontWeight.w500),
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: uiLabel(context, widget.label),
                  hintStyle: palette.style(15, FontWeight.w500, palette.muted),
                  counterText: '',
                ),
                onChanged: (_) {
                  if (!MediaQuery.disableAnimationsOf(context))
                    _pulse.forward(from: 0);
                },
                onFieldSubmitted: (_) => _save(),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _controller,
              builder: (_, value, _) => Visibility(
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                visible: value.text.isNotEmpty,
                child: _StickerIconButton(
                  icon: _StickerGlyph.clearX,
                  label: uiLabel(context, '清除'),
                  width: 32,
                  height: 36,
                  iconSize: 20,
                  color: palette.muted,
                  onTap: (_) {
                    _controller.clear();
                    _focus.requestFocus();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        RelinkDialogAction('取消', () => Navigator.pop(context)),
        RelinkDialogAction(
          widget.initial.isEmpty ? '创建' : '保存',
          _save,
          requiredInput: _controller,
        ),
      ],
    );
  }
}

Future<bool> _stickerConfirm(BuildContext context, {required String title}) =>
    confirmRelink(context, title: title, action: '删除', destructive: true);

Future<_StickerAction?> _stickerLightbox(
  BuildContext context, {
  required _Sticker item,
  required DshRemote remote,
  required List<_StickerAction> actions,
}) => _stickerModal<_StickerAction>(context, (context) {
  final palette = _StickerPalette.of(context);
  return _StickerModalPanel(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 196,
          height: 196,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x29000000),
                offset: Offset(0, 18),
                blurRadius: 42,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Builder(
              builder: (tile) => GestureDetector(
                onTap: () {
                  final source = remote.stickerImage(item.id);
                  openMediaPreview(context, [
                    PreviewMedia.network(
                      item.name,
                      source.url,
                      headers: source.headers,
                    ),
                  ], thumbnail: tile);
                },
                child: _StickerPhoto(
                  item: item,
                  remote: remote,
                  size: 176,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          item.name,
          textAlign: TextAlign.center,
          style: palette.style(15.5, FontWeight.w600),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            for (final action in actions)
              _StickerActionLabel(
                action: action,
                inDock: true,
                label: uiOptional(context, action == _StickerAction.rename ? '改名' : null),
                onTap: () => Navigator.pop(context, action),
              ),
          ],
        ),
      ],
    ),
  );
});

Future<String?> _stickerDestination(
  BuildContext context, {
  required String title,
  required List<XFile> previews,
  required List<({_StickerFolder folder, int count})> choices,
}) {
  final palette = _StickerPalette.of(context);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: palette.scrim,
    transitionDuration: _stickerMotion(context, 320),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.bottomCenter,
      child: FractionallySizedBox(
        widthFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: _StickerGlass(
            radius: 26,
            blur: 28,
            topOnly: true,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 9),
                  Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.subtle.withValues(alpha: .45),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        style: palette.style(16, FontWeight.w700),
                      ),
                    ),
                  ),
                  if (previews.isNotEmpty)
                    SizedBox(
                      height: 56,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        scrollDirection: Axis.horizontal,
                        itemCount: previews.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, i) => ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: Image.file(
                            File(previews[i].path),
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                            cacheWidth:
                                (48 * MediaQuery.devicePixelRatioOf(context))
                                    .ceil(),
                            errorBuilder: (_, _, _) =>
                                const SizedBox.square(dimension: 48),
                          ),
                        ),
                      ),
                    ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: choices.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final (:folder, :count) = choices[index];
                        return _StickerTouch(
                          onTap: () => Navigator.pop(context, folder.id),
                          scale: .985,
                          child: Container(
                            height: 54,
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            decoration: BoxDecoration(
                              color: palette.card,
                              borderRadius: BorderRadius.circular(15),
                              boxShadow: palette.cardShadow,
                            ),
                            child: Row(
                              children: [
                                const _StickerIcon(
                                  _StickerGlyph.folderPlain,
                                  size: 22,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    folder.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: palette.style(14, FontWeight.w600),
                                  ),
                                ),
                                Text(
                                  '$count',
                                  semanticsLabel: uiLabel(context, '{0} 张', [count]),
                                  style: palette.style(
                                    12,
                                    FontWeight.w500,
                                    palette.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1.04), end: Offset.zero).animate(
        animation.drive(CurveTween(curve: const Cubic(.22, 1.08, .36, 1))),
      ),
      child: child,
    ),
  );
}

class _StickerToastController {
  OverlayEntry? _entry;
  Timer? _timer;
  bool _visible = false;

  void show(BuildContext context, String text) {
    dispose();
    final palette = _StickerPalette.of(context);
    final duration = _stickerMotion(context, 180);
    final top = MediaQuery.viewPaddingOf(context).top + 68;
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        top: top,
        left: 20,
        right: 20,
        child: IgnorePointer(
          child: Center(
            child: AnimatedSlide(
              offset: _visible ? Offset.zero : const Offset(0, -.2),
              duration: duration,
              curve: _stickerPop,
              child: AnimatedOpacity(
                opacity: _visible ? .94 : 0,
                duration: duration,
                child: Material(
                  color: palette.text,
                  shape: const StadiumBorder(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        uiLabel(context, text),
                        style: palette.style(12, FontWeight.w600, palette.card),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _entry = entry;
    _visible = false;
    Overlay.of(context).insert(entry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_entry != entry) return;
      _visible = true;
      entry.markNeedsBuild();
    });
    _timer = Timer(const Duration(milliseconds: 1500), () {
      _visible = false;
      entry.markNeedsBuild();
      _timer = Timer(duration, dispose);
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }
}
