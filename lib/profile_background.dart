part of 'chat_background.dart';

Color _blue(CompanionColors c) => Color(c.dark ? 0xff2684ff : 0xff0064e0);
Color _labelInk(CompanionColors c) => Color(c.dark ? 0xffcfd2dc : 0xff3b3e46);

extension _ProfileBackground on _ChatBackgroundPickerState {
  Widget _profileBackground(
    BuildContext context,
    ValueListenable<ChatBackgroundLook> look,
  ) {
    final c = CompanionColors(context);
    final library = widget.library;
    final settings = _backgroundLookProvider(look);
    return FutureBuilder(
      future: _load,
      builder: (context, state) {
        if (state.hasError) {
          return Center(
            child: TextButton(
              onPressed: _retryLoad,
              child: Text(uiLabel(context, '重新读取图库')),
            ),
          );
        }
        if (state.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return ValueListenableBuilder(
          valueListenable: library.gallery,
          builder: (context, images, _) => CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    if (_error case final message?)
                      SliverToBoxAdapter(
                        child: Text(uiLabel(context, message), style: TextStyle(color: c.muted)),
                      ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 2, 0, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                uiLabel(context, '聊天背景'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: c.muted,
                                ),
                              ),
                            ),
                            if (!_managing)
                              ProviderView(
                                provider: settings.select((v) => v.source),
                                builder: (ctx, source) => source == 'pure'
                                    ? const SizedBox.shrink()
                                    : CompanionTextAction(
                                        '调节',
                                        icon: 'sliders',
                                        tap: () =>
                                            _showTuning(ctx, look, source),
                                      ),
                              ),
                            if (images.isNotEmpty)
                              CompanionTextAction(
                                _managing ? '完成' : '管理',
                                color: _managing ? _blue(c) : null,
                                tap: _toggleManagement,
                              ),
                          ],
                        ),
                      ),
                    ),
                    ProviderView(
                      provider: settings.select((value) => value.source),
                      builder: (_, source) => _profileGrid(c, images, source),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: 18,
                          bottom: math.max(
                            48.0,
                            MediaQuery.viewPaddingOf(context).bottom + 14,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showTuning(
    BuildContext context,
    ValueListenable<ChatBackgroundLook> look,
    String source,
  ) {
    Widget tuning(ImageProvider? image) => _BackgroundTuning(
      image: image,
      look: look,
      onChanged: _tune,
      onEnd: _saveTuning,
    );
    companionSheet<void>(
      context,
      null,
      source == 'cover'
          ? ProviderView(
              provider: _resolvedCover((
                cover: widget.cover,
                asset: widget.coverAsset,
                portrait: widget.portrait,
              )),
              builder: (_, image) => tuning(image),
            )
          : tuning(widget.library.image(source)?.thumbnail),
    );
  }

  Widget _profileGrid(
    CompanionColors c,
    List<ChatBackgroundImage> images,
    String source,
  ) => SliverGrid.builder(
    key: const ValueKey('profile-background-grid'),
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      crossAxisSpacing: 11,
      mainAxisSpacing: 11,
      childAspectRatio: 3 / 4.05,
    ),
    itemCount: images.length + (_managing ? 1 : 2),
    itemBuilder: (context, index) {
      if (index == 0) {
        return _tile(
          c,
          '纯净',
          source == 'pure',
          () => _choose('pure'),
          _PureBackground(selected: source == 'pure'),
          builtin: true,
        );
      }
      if (index == images.length + 1) {
        return _tile(
          c,
          '添加',
          false,
          _crop,
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 5,
            children: [
              companionIcon('plus', 22, c.muted),
              Text(
                uiLabel(context, '添加'),
                style: TextStyle(
                  color: c.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        );
      }
      final item = images[index - 1];
      return _tile(
        c,
        '图 $index',
        source == item.id,
        () => _choose(item.id),
        _previewImage(item.thumbnail),
        item: item,
      );
    },
  );

  Widget _tile(
    CompanionColors c,
    String label,
    bool selected,
    VoidCallback tap,
    Widget content, {
    bool builtin = false,
    ChatBackgroundImage? item,
  }) {
    final active = selected && !_managing;
    final dimmed = builtin && _managing;
    final deleting = _managing && item != null;
    final radius = BorderRadius.circular(18);
    return IgnorePointer(
      ignoring: dimmed || _busy,
      child: AnimatedOpacity(
        opacity: dimmed ? .4 : 1,
        duration: const Duration(milliseconds: 180),
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            if (active)
              Positioned.fill(
                left: -4.5,
                top: -4.5,
                right: -4.5,
                bottom: -4.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22.5),
                    border: Border.all(color: _blue(c), width: 2),
                  ),
                ),
              ),
            Semantics(
              selected: active,
              child: CompanionPress(
                label: uiLabel(context, label),
                scale: .96,
                tap: tap,
                longPress: item != null && !_managing
                    ? _toggleManagement
                    : null,
                child: ExcludeSemantics(
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: radius,
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: radius,
                      border: active
                          ? null
                          : Border.all(color: c.soft, width: .75),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: content,
                  ),
                ),
              ),
            ),
            if (active)
              Positioned(
                top: 7,
                right: 7,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x470064e0),
                          offset: Offset(0, 2),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: companionIcon('circleCheck', 20, _blue(c)),
                  ),
                ),
              ),
            if (deleting)
              Positioned(
                top: 0,
                right: 0,
                child: CompanionPress(
                  label: uiLabel(context, '删除{0}', [label]),
                  tap: () => _delete(item),
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xad111112),
                      ),
                      child: companionIcon('close', 12, Colors.white),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PureBackground extends StatelessWidget {
  const _PureBackground({required this.selected});
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    Widget bar(double width, {bool mine = false}) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: width,
        child: Container(
          height: 11,
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: mine ? defaultBubbleFill(c.dark, true) : c.pressed,
          ),
        ),
      ),
    );
    return ColoredBox(
      color: c.elevated,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 26),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 7,
              children: [bar(.66), bar(.58, mine: true), bar(.48)],
            ),
          ),
          Positioned(
            bottom: 9,
            left: 0,
            right: 0,
            child: Text(
              uiLabel(context, '纯净'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: selected ? c.fg : c.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BackgroundTuning extends StatelessWidget {
  const _BackgroundTuning({
    required this.image,
    required this.look,
    required this.onChanged,
    required this.onEnd,
  });
  final ImageProvider? image;
  final ValueListenable<ChatBackgroundLook> look;
  final ValueChanged<ChatBackgroundLook> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final picture = image;
    final settings = _backgroundLookProvider(look);
    Widget slider(bool shade) => ProviderView(
      provider: settings.select((v) => shade ? v.shade : v.blur),
      builder: (_, value) => _PictureSlider(
        label: uiLabel(context, shade ? '遮罩' : '模糊'),
        text: shade ? '$value%' : '$value',
        value: value.toDouble(),
        max: (shade ? maxBackgroundShade : maxBackgroundBlur).toDouble(),
        feedbackDivisions: shade ? maxBackgroundShade : maxBackgroundBlur,
        onChanged: (v) {
          final old = look.value;
          onChanged((
            source: old.source,
            shade: shade ? v.round() : old.shade,
            blur: shade ? old.blur : v.round(),
          ));
        },
        onEnd: onEnd,
      ),
    );
    Widget bubble(bool mine, String text) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: defaultBubbleFill(c.dark, mine),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            style: TextStyle(
              color: mine && !c.dark ? const Color(0xff11141c) : c.fg,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                uiLabel(context, '画面调节'),
                style: TextStyle(
                  color: c.fg,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (picture != null)
              CompanionTextAction(
                '重置',
                icon: 'undo',
                tap: () {
                  onChanged((source: look.value.source, shade: 18, blur: 0));
                  onEnd();
                },
              ),
            CompanionPress(
              tap: () => Navigator.of(context).pop(),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                child: Text(
                  uiLabel(context, '完成'),
                  style: TextStyle(
                    color: _blue(c),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (picture == null)
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 14),
            child: Text(
              uiLabel(context, '选图后可调遮罩与模糊'),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
          )
        else ...[
          const SizedBox(height: 10),
          Container(
            height: 144,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(15),
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(width: .75, color: c.soft),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  left: -14,
                  right: -14,
                  top: -14,
                  bottom: -14,
                  child: RepaintBoundary(
                    child: _Wallpaper(picture, look: look),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 7,
                    children: [
                      bubble(false, '今天记得带伞了吗？'),
                      bubble(true, '带了带了，乖乖塞包里了'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          slider(true),
          slider(false),
        ],
      ],
    );
  }
}

class _PictureSlider extends StatelessWidget {
  const _PictureSlider({
    required this.label,
    required this.text,
    required this.value,
    required this.max,
    this.min = 0,
    this.feedbackDivisions,
    this.action,
    required this.onChanged,
    this.onEnd,
  });
  final String label, text;
  final double value, min, max;
  final int? feedbackDivisions;
  final Widget? action;
  final ValueChanged<double> onChanged;
  final VoidCallback? onEnd;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final number = Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: c.fg,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: 8,
          children: [
            Text(
              uiLabel(context, label),
              style: TextStyle(
                color: _labelInk(c),
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (action == null) const Spacer(),
            number,
            if (action != null) const Spacer(),
            ?action,
          ],
        ),
        Semantics(
          label: uiLabel(context, label),
          child: SizedBox(
            height: 28,
            child: RelinkSlider(
              value: value,
              min: min,
              max: max,
              feedbackDivisions: feedbackDivisions,
              onChanged: onChanged,
              onChangeEnd: onEnd == null ? null : (_) => onEnd!(),
            ),
          ),
        ),
      ],
    );
  }
}
