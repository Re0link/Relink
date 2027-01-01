part of 'chat.dart';

const _headerHitSide = 48.0;
const _profileSide = 92.0;
const _draftSide = 104.0;
const _compactHeaderHeight = 40.0;
const _compactHeaderInset = (_headerHitSide - _compactHeaderHeight) / 2;

double _portraitSide(BuildContext context, double base) {
  final size = MediaQuery.sizeOf(context);
  final scaled = base * (size.height / 800).clamp(1.0, 1.25);
  return math.min(scaled, math.max(0.0, size.width - 252));
}

class _CompanionStage extends StatefulWidget {
  const _CompanionStage({
    required this.child,
    required this.chat,
    required this.role,
    required this.nodes,
    this.connection,
    required this.generating,
    required this.conversationId,
    required this.onPortrait,
    required this.history,
    super.key,
    this.standalone = false,
    this.draft,
    this.onSaved,
    this.onChat,
    this.onDelete,
    required this.menu,
    required this.dismissInput,
  });
  final Widget child;
  final ChatState chat;
  final ChatRole role;
  final DshChatNodes? nodes;
  final ValueListenable<String?>? connection;
  final bool generating;
  final String? conversationId;
  final VoidCallback history, dismissInput;
  final void Function(BuildContext) menu;
  final bool standalone;
  final RoleDraft? draft;
  final ValueChanged<String> onPortrait;
  ValueListenable<RolePhoto?> get photo =>
      draft?.photo ?? chat.rolePhoto(role.name);
  final VoidCallback? onDelete, onChat;
  final ValueChanged<ChatRole>? onSaved;
  Future<String?> save(
    ChatRole next, {
    RolePhoto? photo,
    RolePhoto? cover,
    Future<Uint8List?>? portraitPreview,
  }) async {
    if (draft case final editing?) {
      return editing.save(next, photo: photo, cover: cover);
    }
    try {
      final error = await chat.saveRole(
        next,
        previousName: role.name,
        portraitPreview: portraitPreview,
        photo: photo,
        cover: cover,
        preserveDescription: true,
      );
      if (error == null) {
        onSaved?.call(chat.role(next.name.trim()));
        TouchCue.success.play();
      }
      return error;
    } catch (_) {
      return '角色保存失败，请重试';
    }
  }

  @override
  State<_CompanionStage> createState() => _CompanionStageState();
}

class _CompanionStageState extends State<_CompanionStage>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 415),
    reverseDuration: const Duration(milliseconds: 350),
  );
  final _pencil = GlobalKey();
  final _stickerKey = GlobalKey();
  bool profile = false;
  int tab = 0;
  final _action = ValueNotifier<String?>(null);
  Timer? _actionEnd;
  PhonePreviewAccess? _phone;

  void _bindPhone() {
    _phone?.dispose();
    _phone = widget.standalone
        ? null
        : PhonePreviewAccess(widget.chat, widget.role.name);
  }

  Future<void> chooseAction(BuildContext anchor) async {
    final items = [
      for (final key in widget.role.clips.keys)
        (key, 'play', _AvatarEditorState.slotTitle(key)),
    ];
    final choice = await companionMenu(anchor, items, center: true);
    if (!mounted || choice == null || widget.generating || profile) return;
    _actionEnd?.cancel();
    _action.value = choice;
    _actionEnd = Timer(const Duration(seconds: 4), () => _action.value = null);
  }

  @override
  void initState() {
    super.initState();
    _bindPhone();
    if (widget.standalone) {
      profile = true;
      motion.value = 1;
    }
  }

  @override
  void didUpdateWidget(_CompanionStage old) {
    super.didUpdateWidget(old);
    if (widget.chat != old.chat ||
        widget.role.name != old.role.name ||
        widget.standalone != old.standalone) {
      _bindPhone();
    }
    if (widget.conversationId != old.conversationId ||
        widget.role.name != old.role.name ||
        (widget.generating && !old.generating)) {
      _actionEnd?.cancel();
      _action.value = null;
    }
  }

  void change(bool open) {
    if (!open && widget.standalone) {
      if (widget.draft case final draft?) {
        draft.leave();
      } else {
        Navigator.pop(context, widget.role);
      }
      return;
    }
    if (open) widget.dismissInput();
    setState(() {
      profile = open;
      if (open) tab = 0;
    });
    if (context.reducedMotion) {
      motion.value = open ? 1 : 0;
    } else if (open) {
      motion.forward();
    } else {
      motion.reverse();
    }
  }

  @override
  void dispose() {
    _actionEnd?.cancel();
    _phone?.dispose();
    _action.dispose();
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final role = widget.role;
    final call = VoiceCallScope.of(context);
    final full = call?.full == true;
    final statusInset = MediaQuery.viewPaddingOf(context).top;
    final top = statusInset + 14;
    final size = widget.chat.portraitSize.value;
    final nodes = widget.nodes;
    // Only the portrait moves during call transitions. Keep the same player
    // mounted across both modes (voice call paints only the wave).
    final portrait = ValueListenableBuilder(
      valueListenable: full
          ? call!.typing
          : const AlwaysStoppedAnimation(false),
      builder: (context, hide, child) {
        return IgnorePointer(
          ignoring: hide,
          child: AnimatedOpacity(
            duration: Duration(milliseconds: context.reducedMotion ? 0 : 160),
            opacity: hide ? 0 : 1,
            child: child,
          ),
        );
      },
      child: ValueListenableBuilder(
        valueListenable: _action,
        builder: (_, action, _) => _LivingPortrait(
          action: action,
          chooseAction: chooseAction,
          standalone: widget.standalone,
          draftPhoto: widget.draft?.photo,
          role: role,
          chat: widget.chat,
          nodes: nodes,
          connection: widget.connection,
          generating: widget.generating,
          conversationId: widget.conversationId,
          profile: profile,
          open: () => change(true),
          pencil: _pencil,
          edit: () => _avatarMenu(_pencil.currentContext!, widget),
        ),
      ),
    );
    final compact = size == 0;
    final buttonSide = compact ? _compactHeaderHeight : _headerHitSide;
    final buttonSurface = BoxDecoration(
      shape: BoxShape.circle,
      color: c.chatControl,
      boxShadow: c.pill,
    );
    Widget headerButton(
      String icon,
      String label,
      VoidCallback tap, {
      VoidCallback? longPress,
      bool shared = false,
    }) => CompanionPress(
      label: uiLabel(context, label),
      tap: tap,
      longPress: longPress,
      child: Container(
        width: buttonSide,
        height: buttonSide,
        margin: EdgeInsets.all(compact ? _compactHeaderInset : 0),
        alignment: Alignment.center,
        decoration: shared ? null : buttonSurface,
        child: companionIcon(icon, compact ? 22 : 24, c.fg),
      ),
    );
    final phone = _phone;
    Widget historyButton({bool shared = false}) => Builder(
      builder: (anchor) => headerButton(
        widget.chat.workMode ? 'createSparkle' : 'chatMenu',
        '聊天记录',
        widget.history,
        longPress: () => widget.menu(anchor),
        shared: shared,
      ),
    );
    final controls = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        headerButton('back', '返回', () => Navigator.maybePop(context)),
        if (call != null)
          call.controls
        else if (phone == null)
          historyButton()
        else
          ValueListenableBuilder(
            valueListenable: phone,
            builder: (context, ready, _) {
              if (!ready) return historyButton();
              final inset = compact ? _compactHeaderInset : 0.0;
              final extra = _headerHitSide + (compact ? 0 : 2);
              final surface = buttonSurface.copyWith(
                shape: BoxShape.rectangle,
                borderRadius: BorderRadius.circular(99),
              );
              final menu = historyButton(shared: true);
              final reduced = context.reducedMotion;
              return RepaintBoundary(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: reduced ? 1 : 0, end: 1),
                  duration: Duration(milliseconds: reduced ? 0 : 260),
                  curve: companionEase,
                  child: TextFieldTapRegion(
                    child: headerButton(
                      'phoneDevice',
                      '查看虚拟屏',
                      () => phone.open(context),
                      shared: true,
                    ),
                  ),
                  builder: (_, t, button) => SizedBox(
                    width: _headerHitSide + extra,
                    height: _headerHitSide,
                    child: Stack(
                      alignment: Alignment.centerRight,
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          left: inset + extra * (1 - t),
                          top: inset,
                          right: inset,
                          bottom: inset,
                          child: DecoratedBox(
                            key: const ValueKey('chat-phone-pill'),
                            decoration: surface,
                          ),
                        ),
                        Positioned(
                          left: extra * (1 - t),
                          child: Opacity(
                            opacity: t,
                            child: Transform.scale(
                              scale: .78 + .22 * t,
                              child: button,
                            ),
                          ),
                        ),
                        menu,
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
    final profileControls = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        companionButton(context, 'close', '关闭角色页', () => change(false)),
        if (widget.draft case final draft?)
          companionPair(
            context,
            companionButton(
              context,
              'download',
              '导入角色卡',
              draft.importCard,
              circle: false,
              size: 20,
            ),
            companionButton(
              context,
              'check',
              '创建角色',
              draft.create,
              circle: false,
              size: 21,
            ),
          )
        else if (profile)
          RoleProfile(
            widget.chat,
            role: role,
            actionsOnly: true,
            onDeleted: widget.onDelete,
            onChat: widget.onChat == null
                ? null
                : (_) async => widget.onChat!(),
          ),
      ],
    );
    final draftInset = widget.draft == null ? 0.0 : 24.0;
    final portraitSide = widget.draft == null ? _profileSide : _draftSide;
    final panel = _CompanionProfile(
      stage: widget,
      motion: motion,
      tab: tab,
      stickerKey: _stickerKey,
      select: (i) => setState(() => tab = i),
    );
    return PopScope(
      canPop: !profile || (widget.standalone && widget.draft == null),
      onPopInvokedWithResult: (did, _) {
        if (did || !profile) return;
        if (tab == 4 && _stickerKey.currentContext != null) return;
        change(false);
      },
      child: Material(
        color: c.bg,
        child: AnimatedBuilder(
          animation: motion,
          child: widget.child,
          builder: (context, child) {
            final p = motion.value;
            double progress(int ms, [int delay = 0]) =>
                companionEase.transform(((415 * p - delay) / ms).clamp(0, 1));
            final fade = Curves.ease.transform((415 * p / 260).clamp(0, 1));
            final scale = progress(340);
            final ctrl = progress(300);
            final headerFade = Curves.ease.transform(
              (415 * p / 220).clamp(0, 1),
            );
            Widget bar(bool secondary, Row body) => IgnorePointer(
              ignoring: profile != secondary,
              child: Opacity(
                opacity: secondary ? headerFade : 1 - headerFade,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final (index, item) in body.children.indexed)
                      Transform.rotate(
                        angle: secondary && index == 0
                            ? -.1 * math.pi * (1 - ctrl)
                            : 0,
                        child: Transform.scale(
                          scale: secondary ? .84 + .16 * ctrl : 1 - .16 * ctrl,
                          child: item,
                        ),
                      ),
                  ],
                ),
              ),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                ExcludeFocus(
                  excluding: full,
                  child: IgnorePointer(
                    ignoring: profile || full,
                    child: Opacity(
                      opacity: full ? 0 : 1 - fade,
                      child: Transform.scale(
                        scale: 1 - .045 * scale,
                        child: child,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: call == null
                      ? ChatEdgeHaze.height(statusInset, size)
                      : top + callPortraitSide(context) + 58,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 1 - fade,
                      child: ChatEdgeHaze(color: c.bg),
                    ),
                  ),
                ),
                if (p > 0)
                  Positioned.fill(
                    top: top + draftInset + portraitSide + 60,
                    child: IgnorePointer(
                      ignoring: !profile,
                      child: Opacity(
                        opacity: Curves.ease.transform(
                          (p * 415 / 240).clamp(0, 1),
                        ),
                        child: panel,
                      ),
                    ),
                  ),
                if (full)
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: Duration(
                        milliseconds: context.reducedMotion ? 0 : 240,
                      ),
                      curve: companionEase,
                      child: call!.page(context),
                      builder: (_, opacity, child) =>
                          Opacity(opacity: opacity, child: child),
                    ),
                  ),
                Positioned(
                  key: const ValueKey('shared-avatar'),
                  top: top + draftInset - 4 * progress(360),
                  left: 0,
                  right: 0,
                  child: Center(
                    child: phone == null || size > _headerHitSide
                        ? portrait
                        : ValueListenableBuilder(
                            valueListenable: phone,
                            child: portrait,
                            builder: (context, ready, child) => ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: ready && !profile && call == null
                                    ? math.max(
                                        64.0,
                                        MediaQuery.sizeOf(context).width - 244,
                                      )
                                    : double.infinity,
                              ),
                              child: child,
                            ),
                          ),
                  ),
                ),
                if (!full)
                  Positioned(
                    key: const ValueKey('header-buttons'),
                    top: top - 10 * progress(360),
                    left: 16,
                    right: 16,
                    child: Stack(
                      children: [
                        bar(false, controls),
                        if (p > 0) bar(true, profileControls),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Widget _watchPortrait({
  required DshChatNodes? source,
  required ChatRole role,
  required bool generating,
  bool staticEntry = false,
  bool captionOnly = false,
  required Widget Function(DshTurnProcess?, ProcessActivity?, String?) builder,
}) {
  Widget resolve(
    DshTurnProcess? process,
    DshCompanionActivity? activity,
    bool organizing,
    bool output,
  ) {
    final rawTool = activity?.live == true ? activity?.tool : null;
    final tool = rawTool == null ? null : portraitToolId(rawTool);
    final cardLabel = activity?.label;
    final memory = organizing || isMemoryActivity(tool);
    final busy = generating || organizing || activity?.live == true || output;
    ProcessActivity? status() {
      if (organizing || tool == 'submit_compaction') {
        return (label: '正在整理记忆', glyph: ProcessGlyph.book);
      }
      if (memory) {
        return (
          label: tool == 'memory_write' ? '正在更新记忆' : '正在查阅记忆',
          glyph: ProcessGlyph.memory,
        );
      }
      if (cardLabel != null) {
        return (label: cardLabel, glyph: ProcessGlyph.message);
      }
      if (tool != null) {
        if (tool == 'web.run' ||
            tool == 'web_fetch' ||
            tool.endsWith('web_search')) {
          return (label: '正在查找资料', glyph: ProcessGlyph.webSearch);
        }
        return processToolActivity(tool);
      }
      if (activity != null &&
          activity.live &&
          (activity.thinking || !activity.hasReply)) {
        return _portraitThinking;
      }
      if (output || activity?.live == true) {
        return (label: '正在回复', glyph: ProcessGlyph.reply);
      }
      return null;
    }

    return builder(
      process,
      status(),
      busy && !captionOnly
          ? runningPortraitClip(
              role,
              memory: memory,
              thinking: activity?.thinking == true,
              replying: activity?.live == true || output,
              tool: tool,
            )
          : null,
    );
  }

  // Keep the player at the same element depth across queue, first step,
  // tool handoffs and completion. Only the inner subscriptions change.
  if (source == null && staticEntry) return resolve(null, null, false, false);
  return ValueListenableBuilder(
    valueListenable: source?.organizing ?? const AlwaysStoppedAnimation(false),
    builder: (_, organizing, _) => ValueListenableBuilder(
      valueListenable:
          source?.liveProcess ??
          const AlwaysStoppedAnimation<DshTurnProcess?>(null),
      builder: (_, process, _) => ValueListenableBuilder<DshCompanionActivity?>(
        valueListenable:
            process?.companionActivity ?? const AlwaysStoppedAnimation(null),
        builder: (_, activity, _) => ValueListenableBuilder(
          valueListenable: activity?.live == true
              ? const AlwaysStoppedAnimation(false)
              : source?.replyOutput ?? const AlwaysStoppedAnimation(false),
          builder: (_, output, _) =>
              resolve(process, activity, organizing, output),
        ),
      ),
    ),
  );
}

typedef _PortraitRun = ({
  String? room,
  DshChatNodes? nodes,
  ValueListenable<String?>? connection,
  bool generating,
});

_PortraitRun portraitRun(ChatState source, Conversation? room) {
  if (room == null) {
    return (room: null, nodes: null, connection: null, generating: false);
  }
  final session = source.officialChat(room.dshSession);
  return (
    room: room.id,
    nodes: session?.nodes ?? source.coldHistory(room.dshSession),
    connection: session?.status,
    generating:
        source.reply?.conversation == room.id ||
        source.companionReplyQueuedFor(room) ||
        source.retryingDshTurn(session) != null ||
        source.submittingAttachment &&
            source.attachmentInputFor(room)?.conversationId == room.id,
  );
}

Widget inboxPortrait({
  required BuildContext context,
  required ChatRole role,
  required ChatState chat,
  required String room,
  required DshChatNodes? nodes,
  required bool generating,
  required Widget Function(String?, Widget Function(Widget)?) builder,
}) {
  if (role.clips.isNotEmpty) chat.ensurePortraitPhoto(role);
  final animated =
      role.clips.isNotEmpty &&
      role.motion != 'static' &&
      !context.reducedMotion;
  return _watchPortrait(
    source: nodes,
    role: role,
    generating: generating,
    staticEntry: !animated,
    builder: (_, status, running) {
      final label =
          status?.label ?? (generating ? _portraitThinking.label : null);
      Widget portrait(Widget fallback) {
        return _PortraitPlayback(
          key: ValueKey((room, role.name)),
          role: role,
          signals: chat.portraitSignals,
          nodes: nodes,
          room: room,
          clip: running,
          fallback: fallback,
        );
      }

      return builder(label, animated && running != null ? portrait : null);
    },
  );
}

class _LivingPortrait extends StatelessWidget {
  final String? action;
  final ValueChanged<BuildContext> chooseAction;
  const _LivingPortrait({
    required this.action,
    required this.chooseAction,
    required this.role,
    required this.chat,
    required this.nodes,
    this.connection,
    required this.generating,
    required this.conversationId,
    required this.standalone,
    required this.draftPhoto,
    required this.profile,
    required this.open,
    required this.pencil,
    required this.edit,
  });
  final ChatRole role;
  final ChatState chat;
  final DshChatNodes? nodes;
  final ValueListenable<String?>? connection;
  final bool generating, profile, standalone;
  final ValueListenable<RolePhoto?>? draftPhoto;
  final String? conversationId;
  final VoidCallback open;
  final GlobalKey pencil;
  final VoidCallback edit;
  @override
  Widget build(BuildContext context) {
    if (draftPhoto == null && role.clips.isNotEmpty) {
      chat.ensurePortraitPhoto(role);
    }
    return _watchPortrait(
      source: nodes,
      role: role,
      generating: generating,
      staticEntry: standalone,
      captionOnly: profile,
      builder: (process, status, running) =>
          portrait(context, process, status, running),
    );
  }

  Widget portrait(
    BuildContext context,
    DshTurnProcess? process,
    ProcessActivity? status,
    String? running,
  ) {
    final c = CompanionColors(context);
    final busy = running != null;
    final base = chat.portraitSize.value;
    final call = VoiceCallScope.of(context);
    final full = call?.full == true;
    final compact = call == null && !profile && base == 0;
    final profileSide = draftPhoto == null ? _profileSide : _draftSide;
    final size = call != null
        ? callPortraitSide(context, full: full)
        : profile
        ? profileSide
        : _portraitSide(context, base);
    final lift = full ? callPortraitOffset(context) : 0.0;
    final duration = Duration(
      milliseconds: context.reducedMotion
          ? 0
          : call == null
          ? 350
          : 410,
    );
    final curve = call == null
        ? companionEase
        : const Cubic(.24, .82, .3, 1.08);
    final (overlap, font, h, v, b, r) = switch (base) {
      0 => (0.0, 16.0, 16.0, 6.0, 6.0, 99.0),
      44 => (8.0, 13.5, 11.0, 7.0, 5.0, 18.0),
      56 => (8.0, 14.5, 12.0, 8.0, 6.0, 20.0),
      68 => (8.0, 15.0, 13.0, 9.0, 6.5, 21.0),
      _ => (8.0, 15.5, 12.0, 8.0, 8.0, 22.0),
    };
    Duration d(int ms) =>
        Duration(milliseconds: context.reducedMotion ? 0 : ms);
    Widget caption(Widget? shown) {
      final active = call != null || shown != null;
      return AnimatedContainer(
        duration: d(300),
        curve: companionEase,
        constraints: compact
            ? BoxConstraints(
                minWidth: 64,
                minHeight: _compactHeaderHeight,
                maxWidth: (MediaQuery.sizeOf(context).width - 144).clamp(
                  64,
                  210,
                ),
              )
            : call == null
            ? const BoxConstraints(maxWidth: 210)
            : BoxConstraints(
                maxWidth: (MediaQuery.sizeOf(context).width - 144).clamp(
                  64,
                  210,
                ),
              ),
        margin: EdgeInsets.symmetric(
          vertical: compact ? _compactHeaderInset : 0,
        ),
        padding: profile ? EdgeInsets.zero : EdgeInsets.fromLTRB(h, v, h, b),
        decoration: BoxDecoration(
          color: profile ? c.chatControl.withAlpha(0) : c.chatControl,
          borderRadius: BorderRadius.circular(active ? 22 : r),
          boxShadow: profile ? const [] : c.pill,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedDefaultTextStyle(
              duration: d(320),
              curve: companionEase,
              style: TextStyle(
                color: c.fg,
                fontSize: profile ? 22 : font,
                fontWeight: FontWeight.w700,
                height: 1.2,
                letterSpacing: profile ? -.44 : -.22,
              ),
              child: Text(
                role.name.isEmpty ? '新建角色' : role.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (call != null && !full)
              call.status
            else if (shown != null)
              Padding(padding: const EdgeInsets.only(top: 3), child: shown)
            else
              AnimatedSize(
                duration: d(280),
                reverseDuration: d(240),
                alignment: Alignment.topCenter,
                curve: companionEase,
                child: profile && draftPhoto == null
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          uiLabel(context, '在线'),
                          style: TextStyle(color: c.muted, fontSize: 13.5),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
      );
    }

    final name = standalone && draftPhoto == null && call == null
        ? _RoleCaption(
            key: ValueKey((chat, role.name)),
            chat: chat,
            role: role,
            builder: caption,
          )
        : _PortraitCaption(
            key: ValueKey((conversationId, role.name)),
            nodes: call == null ? nodes : null,
            generating: call == null && generating,
            status: call == null ? status : null,
            connection: call == null ? connection : null,
            builder: caption,
          );
    final animated =
        role.clips.isNotEmpty &&
        role.motion != 'static' &&
        size > 0 &&
        !context.reducedMotion;
    final clip = !animated
        ? null
        : profile
        ? 'idle'
        : running ?? action;
    Widget portrait(Widget fallback) => AnimatedContainer(
      key: const ValueKey('living-portrait-disc'),
      duration: duration,
      curve: curve,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.bg,
        border: profile ? Border.all(width: .5, color: c.soft) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox.square(
          dimension: _profileSide,
          child: animated
              ? _PortraitPlayback(
                  key: ValueKey((conversationId, role.name)),
                  role: role,
                  signals: chat.portraitSignals,
                  nodes: profile ? null : nodes,
                  room: conversationId,
                  clip: clip,
                  fallback: fallback,
                )
              : fallback,
        ),
      ),
    );
    final draft = draftPhoto;
    final avatar = draft != null && role.image == null && !animated
        ? ValueListenableBuilder(
            valueListenable: draft,
            builder: (_, photo, _) => photo == null
                ? const CloudPortrait(draft: true)
                : portrait(
                    RoleAvatar(
                      name: role.name,
                      size: _profileSide,
                      imageProvider: photo.image,
                      showBorder: false,
                    ),
                  ),
          )
        : portrait(
            RoleAvatar(
              name: role.name,
              size: _profileSide,
              image: role.image,
              animateCloud: !animated && role.motion != 'static' && size > 0,
              photo: draft ?? chat.rolePhoto(role.name),
              showBorder: false,
            ),
          );
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        AnimatedPadding(
          duration: duration,
          curve: call == null ? companionEase : const Cubic(.3, .58, .26, 1),
          padding: EdgeInsets.only(
            top: profile ? profileSide + 10 : size - overlap + lift,
          ),
          child: Offstage(
            offstage: full,
            child: IgnorePointer(
              ignoring: profile,
              child: CompanionPress(
                label: call != null
                    ? '语音通话'
                    : profile
                    ? null
                    : process != null && process.hasContent.value
                    ? '查看当前过程'
                    : '角色资料',
                tap:
                    call?.tapPortrait ??
                    () {
                      if (process != null && process.hasContent.value) {
                        showDshTurnProcess(context, process);
                      } else {
                        open();
                      }
                    },
                child: name,
              ),
            ),
          ),
        ),
        AnimatedPadding(
          padding: EdgeInsets.only(top: lift),
          duration: duration,
          curve: companionEase,
          child: CompanionPress(
            longPress: call != null || profile || busy || !animated
                ? null
                : () => chooseAction(context),
            tap: call?.tapPortrait ?? (profile ? edit : open),
            label: uiLabel(
              context,
              call != null
                  ? '语音通话'
                  : profile
                  ? '修改形象'
                  : '打开角色页',
            ),
            scale: .95,
            child: avatar,
          ),
        ),
        if (profile)
          Positioned(
            top: profileSide - 28,
            left: 0,
            right: 0,
            child: Center(
              child: Transform.translate(
                offset: Offset(profileSide / 2 - 14, 0),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: d(420),
                  curve: const Interval(
                    .286,
                    1,
                    curve: Cubic(.34, 1.56, .64, 1),
                  ),
                  builder: (_, t, child) => Transform.scale(
                    scale: .35 + .65 * t,
                    child: Opacity(opacity: t.clamp(0, 1), child: child),
                  ),
                  child: CompanionPress(
                    key: pencil,
                    tap: edit,
                    label: uiLabel(context, '编辑头像'),
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: c.ring(),
                      child: companionIcon('pencil', 14, c.fg),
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

const _portraitThinking = (label: '正在思考', glyph: ProcessGlyph.thought);

class _RoleCaption extends StatefulWidget {
  const _RoleCaption({
    required super.key,
    required this.chat,
    required this.role,
    required this.builder,
  });
  final ChatState chat;
  final ChatRole role;
  final Widget Function(Widget?) builder;

  @override
  State<_RoleCaption> createState() => _RoleCaptionState();
}

class _RoleCaptionState extends State<_RoleCaption> {
  late final _events = Listenable.merge([
    widget.chat,
    widget.chat.conversationChanges,
    widget.chat.preferredConversations,
  ]);
  late _PortraitRun _run = _read();

  _PortraitRun _read() {
    final chat = widget.chat;
    return portraitRun(chat, chat.conversationForRole(widget.role.name));
  }

  @override
  void initState() {
    super.initState();
    _events.addListener(_update);
  }

  void _update() {
    final next = _read();
    if (next != _run) setState(() => _run = next);
  }

  @override
  void dispose() {
    _events.removeListener(_update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _watchPortrait(
    source: _run.nodes,
    role: widget.role,
    generating: _run.generating,
    captionOnly: true,
    builder: (_, status, _) => _PortraitCaption(
      key: ValueKey(_run.room),
      nodes: _run.nodes,
      connection: _run.connection,
      generating: _run.generating,
      status: status,
      builder: widget.builder,
    ),
  );
}

class _PortraitCaption extends StatefulWidget {
  const _PortraitCaption({
    super.key,
    required this.nodes,
    required this.generating,
    required this.status,
    required this.connection,
    required this.builder,
  });
  final bool generating;
  final ProcessActivity? status;
  final DshChatNodes? nodes;
  final Widget Function(Widget?) builder;
  final ValueListenable<String?>? connection;

  @override
  State<_PortraitCaption> createState() => _PortraitCaptionState();
}

class _PortraitCaptionState extends State<_PortraitCaption> {
  late final _title = DshLiveTitle<ProcessActivity?>(
    null,
    () => setState(() {}),
    minimum: const Duration(seconds: 1),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_PortraitCaption old) {
    super.didUpdateWidget(old);
    if (old.status != widget.status || old.generating != widget.generating) {
      _sync(old);
    }
  }

  void _sync([_PortraitCaption? old]) {
    // Use the send edge only. Generation can still be cleaning up after
    // the last visible paragraph, when the caption must stay empty.
    final starting = widget.generating && old?.generating != true;
    final status = widget.status ?? (starting ? _portraitThinking : null);
    _title.update(status, active: status != null);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  _Sweep? _sweep;

  Widget _activity(BuildContext context, IconData icon, String label) {
    final c = CompanionColors(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 14, color: c.muted),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.muted, fontSize: 12, height: 1.25),
          ),
        ),
      ],
    );
  }

  Widget _connected() {
    final nodes = widget.nodes;
    if (nodes == null) return widget.builder(_sweep);
    // A review must appear and clear immediately, outside the tool-title
    // throttle. Background workers only affect an otherwise idle caption.
    return ValueListenableBuilder(
      valueListenable: nodes.review,
      builder: (context, request, _) {
        if (request?['kind'] == 'approval') {
          return widget.builder(
            _activity(context, Icons.shield_outlined, uiLabel(context, '等待批准')),
          );
        }
        if (_sweep != null) return widget.builder(_sweep);
        return ValueListenableBuilder(
          valueListenable: nodes.runningSubagents,
          builder: (context, count, _) => widget.builder(
            count > 0
                ? _activity(
                    context,
                    Icons.group_outlined,
                    uiLabel(context, '{0} 个子智能体工作中', [count]),
                  )
                : null,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _title.value;
    if (_sweep?.status != status) {
      _sweep = status == null ? null : _Sweep(status);
    }
    // Connection changes affect only the second line. Leave the transcript,
    // portrait player and throttled process title on their existing lifetimes.
    final connection = widget.connection;
    if (connection == null) return _connected();
    return ValueListenableBuilder(
      valueListenable: connection,
      builder: (context, value, _) => value == null
          ? _connected()
          : widget.builder(
              Text(
                uiLabel(
                  context,
                  value == DshChat.reconnecting ? '正在重新连接' : '连接失败',
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: CompanionColors(context).muted,
                  fontSize: 12.5,
                ),
              ),
            ),
    );
  }
}

class _Sweep extends StatefulWidget {
  const _Sweep(this.status);
  final ProcessActivity status;
  @override
  State<_Sweep> createState() => _SweepState();
}

class _SweepState extends State<_Sweep> with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reducedMotion) {
      motion.stop();
    } else if (!motion.isAnimating) {
      motion.repeat();
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    if (widget.status.glyph == ProcessGlyph.reply) {
      final color = c.dark ? const Color(0xffcecece) : const Color(0xff595959);
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3.5,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('portrait-typing'),
              size: const Size(15, 14),
              painter: _TypingBubble(
                color,
                c.chatControl,
                context.reducedMotion ? null : motion,
              ),
            ),
          ),
          Flexible(
            child: Text(
              uiLabel(context, widget.status.label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      );
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: motion,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4.5,
          children: [
            CustomPaint(
              size: const Size.square(13),
              painter: ProcessGlyphPainter(widget.status.glyph, c.fg),
            ),
            Flexible(
              child: Text(
                uiLabel(context, widget.status.label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: c.fg,
                ),
              ),
            ),
          ],
        ),
        builder: (_, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) =>
              LinearGradient(colors: [c.muted, c.fg, c.muted]).createShader(
                Rect.fromLTWH(
                  bounds.width * (motion.value * 3.2 - 2.2),
                  0,
                  bounds.width * 2.2,
                  bounds.height,
                ),
              ),
          child: child,
        ),
      ),
    );
  }
}

class _TypingBubble extends CustomPainter {
  _TypingBubble(this.color, this.background, this.motion)
    : super(repaint: motion);

  final Color color, background;
  final Animation<double>? motion;

  // Only the dots move. Reuse the silhouette and repaint this icon without
  // rebuilding the label or the portrait on each tick.
  static final _body = Path()
    ..moveTo(7.5, .9)
    ..cubicTo(12.1, .9, 14.8, 3.2, 14.8, 6.4)
    ..cubicTo(14.8, 9.8, 11.7, 12, 7.5, 12)
    ..quadraticBezierTo(6.5, 12, 5.6, 11.8)
    ..cubicTo(4.7, 12.6, 3.5, 13.1, 2.1, 13.2)
    ..quadraticBezierTo(1.4, 13.2, 1.9, 12.6)
    ..quadraticBezierTo(2.7, 11.7, 2.8, 10.6)
    ..cubicTo(1.1, 9.6, .2, 8.2, .2, 6.4)
    ..cubicTo(.2, 3.2, 2.9, .9, 7.5, .9)
    ..close();
  late final _fill = Paint()..color = color;
  late final _ink = Paint()..color = background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(_body, _fill);
    final phase = ((motion?.value ?? 0) * 2) % 1;
    for (var i = 0; i < 3; i++) {
      final t = (phase - i * .13) / .38;
      final lift = t > 0 && t < 1 ? .6 * (1 - math.cos(2 * math.pi * t)) : 0.0;
      canvas.drawCircle(Offset(4.1 + i * 3.4, 6.55 - lift), 1, _ink);
    }
  }

  @override
  bool shouldRepaint(_TypingBubble old) =>
      old.color != color ||
      old.background != background ||
      old.motion != motion;
}

class _PortraitPlayback extends StatefulWidget {
  const _PortraitPlayback({
    required super.key,
    required this.role,
    required this.signals,
    required this.nodes,
    required this.room,
    required this.clip,
    required this.fallback,
  });
  final ChatRole role;
  final PortraitSignals signals;
  final DshChatNodes? nodes;
  final String? room, clip;
  final Widget fallback;
  @override
  State<_PortraitPlayback> createState() => _PortraitPlaybackState();
}

class _PortraitPlaybackState extends State<_PortraitPlayback> {
  StreamSubscription<String>? subscription;
  String? emotion;

  @override
  void initState() {
    super.initState();
    subscribe();
  }

  @override
  void didUpdateWidget(_PortraitPlayback old) {
    super.didUpdateWidget(old);
    if (widget.nodes != old.nodes) {
      subscription?.cancel();
      emotion = null;
      subscribe();
    } else if (emotion != null &&
        widget.role.clips[emotion] != old.role.clips[emotion]) {
      emotion = null;
    }
  }

  void subscribe() {
    subscription = widget.nodes?.portraitReactions.listen((name) {
      if (!mounted ||
          !(ModalRoute.of(context)?.isCurrent ?? true) ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused)
        return;
      for (final entry in portraitEmotions.entries) {
        if (entry.value.$1 != name ||
            widget.role.clips[entry.key]?.isNotEmpty != true)
          continue;
        if (emotion != entry.key) setState(() => emotion = entry.key);
        return;
      }
    });
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final conversation = widget.room;
    final role = widget.role;
    final signals = widget.signals;
    final clip = emotion ?? widget.clip;
    final fallback = widget.fallback;
    return ValueListenableBuilder<List<String>>(
      valueListenable:
          conversation != null &&
              clip == null &&
              role.portraitBindings.isNotEmpty
          ? signals.watch(conversation)
          : const AlwaysStoppedAnimation(<String>[]),
      builder: (_, active, _) {
        String? extension;
        for (final trigger in active) {
          final name = role.portraitBindings[trigger];
          if (name != null && role.clips.containsKey(name)) {
            extension = name;
            break;
          }
        }
        final selected = clip ?? extension ?? 'idle';
        final source = role.clips[selected] ?? role.clips['idle'];
        if (source == null || source.isEmpty) return fallback;
        return _MotionVideo(
          source: source,
          crop:
              role.clipCrops[role.clips[selected] == null
                  ? 'idle'
                  : selected] ??
              fullPortrait,
          clip: selected,
          fallback: fallback,
          onEnd: emotion == null
              ? null
              : () {
                  if (mounted && emotion == selected)
                    setState(() => emotion = null);
                },
        );
      },
    );
  }
}

class _MotionVideo extends StatefulWidget {
  const _MotionVideo({
    required this.source,
    this.crop = fullPortrait,
    required this.clip,
    required this.fallback,
    this.onEnd,
  });
  final VoidCallback? onEnd;
  final String source;
  final PortraitCrop crop;
  final String clip;
  final Widget fallback;
  @override
  State<_MotionVideo> createState() => _MotionVideoState();
}

class _PortraitTrack {
  _PortraitTrack(this.path, this.onEnd, this.crop);
  PortraitCrop crop;
  (String, int, int?) get playback => (path, crop.startMs, crop.endMs);
  LocalKey get fadeKey => crop.startMs == 0 && crop.endMs == null
      ? ValueKey(('portrait-fade', path))
      : ValueKey(('portrait-fade', playback));
  final String path;
  final VoidCallback? onEnd;
  ui.Codec? codec;
  bool _finished = false;

  void finish() {
    if (_disposed || _finished) return;
    _finished = true;
    onEnd?.call();
  }

  Future<void> waitForEnd(int id) async {
    try {
      await _channel.invokeMethod<void>('waitEnded', {'id': id});
    } on PlatformException {
      // A released native track also ends this reaction.
    } finally {
      finish();
    }
  }

  void checkPlayer() {
    final state = player!.value;
    if (_disposed || _finished) return;
    if (state.hasError) {
      finish();
      return;
    }
    if (!state.isCompleted &&
        (crop.endMs == null || state.position.inMilliseconds < crop.endMs!))
      return;
    if (onEnd != null) {
      finish();
      player!.pause();
    } else if (!_rewinding) {
      _rewinding = true;
      unawaited(_restart());
    }
  }

  bool _rewinding = false;
  bool _visible = true;
  Future<void> _restart() async {
    try {
      await player!.seekTo(Duration(milliseconds: crop.startMs));
      if (!_disposed && _visible) await player!.play();
    } finally {
      _rewinding = false;
    }
  }

  static const _channel = OptionalMethodChannel('relink/portrait');
  static int _nextId = 0;
  VideoPlayerController? player;
  int? _id, _texture;
  double _ratio = 1;
  bool _disposed = false;

  Future<void> prepare(BuildContext context) async {
    if (!isPortraitVideo(path)) {
      if (onEnd != null && !path.endsWith('.png')) {
        final width = (92 * MediaQuery.devicePixelRatioOf(context)).ceil();
        final decoded = await ui.instantiateImageCodec(
          await File(path).readAsBytes(),
          targetWidth: width,
          allowUpscaling: false,
        );
        if (_disposed) {
          decoded.dispose();
        } else {
          codec = decoded;
        }
        return;
      }
      final image = FileImage(File(path));
      await precacheImage(
        path.endsWith('.png')
            ? ResizeImage.resizeIfNeeded(
                (92 * 4 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                null,
                image,
              )
            : image,
        context,
      );
      return;
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // The native open reply is tied to one rendered frame, never a position
      // tick or a buffered/ready event. A cancelled open returns null.
      final id = _id = ++_nextId;
      final frame = await _channel.invokeMapMethod<String, dynamic>('open', {
        'id': id,
        'path': path,
        if (crop.startMs > 0) 'startMs': crop.startMs,
        if (crop.endMs != null) 'endMs': crop.endMs,
        if (onEnd != null) 'once': true,
      });
      if (_disposed) return;
      if (frame == null) throw StateError('Missing portrait frame');
      _texture = frame['texture'] as int;
      _ratio = frame['ratio'] as double;
      if (onEnd != null) unawaited(waitForEnd(id));
      return;
    }
    final options = VideoPlayerOptions(mixWithOthers: true);
    final controller = player = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: options,
    );
    await controller.initialize();
    if (_disposed) return;
    await controller.setVolume(0);
    if (crop.startMs > 0)
      await controller.seekTo(Duration(milliseconds: crop.startMs));
    if (onEnd == null && crop.startMs == 0 && crop.endMs == null) {
      await controller.setLooping(true);
    } else if (!_disposed) {
      controller.addListener(checkPlayer);
    }
    if (!_disposed) await controller.play();
  }

  void visible(bool value) {
    _visible = value;
    if (_id case final id?) {
      unawaited(
        _channel.invokeMethod<void>('visible', {'id': id, 'visible': value}),
      );
    } else if (value) {
      player?.play();
    } else {
      player?.pause();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_id case final id?) {
      unawaited(_channel.invokeMethod<void>('close', {'id': id}));
    }
    player?.removeListener(checkPlayer);
    player?.dispose();
    codec?.dispose();
  }

  Widget surface(Widget fallback) {
    if (codec != null) return _ReactionImage(track: this, fallback: fallback);
    final video = player;
    if (video == null && _texture == null) {
      return path.endsWith('.png')
          ? _SpritePortrait(
              key: ValueKey(path),
              path: path,
              fallback: fallback,
              onEnd: onEnd == null ? null : finish,
            )
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            );
    }
    return _portraitSurface(
      video == null ? Texture(textureId: _texture!) : VideoPlayer(video),
      video?.value.aspectRatio ?? _ratio,
      crop,
    );
  }
}

class _MotionVideoState extends State<_MotionVideo>
    with SingleTickerProviderStateMixin {
  late final mix = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..addStatusListener(_finish);
  late final opacity = mix.drive(CurveTween(curve: Curves.ease));
  _PortraitTrack? current, incoming;
  (String, int, int?)? target;
  bool enabled = false, blending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sync();
  }

  @override
  void didUpdateWidget(_MotionVideo old) {
    super.didUpdateWidget(old);
    sync();
  }

  void sync() {
    final visible = TickerMode.valuesOf(context).enabled;
    final crop = widget.crop;
    final next = (widget.source, crop.startMs, crop.endMs);
    // Spatial adjustments only change the transform, not the decoder.
    if (current?.playback == next) current!.crop = crop;
    if (incoming?.playback == next) incoming!.crop = crop;
    // Captions and streamed text never reopen a video. See the test
    // "portrait keeps one working track" for queue and tool handoffs.
    if (target == next && visible == enabled) return;
    target = next;
    if (enabled != visible) {
      enabled = visible;
      current?.visible(visible);
      if (blending) {
        incoming?.visible(visible);
      } else if (!visible) {
        _discardIncoming();
      }
    }
    if (!visible) return;
    if (incoming?.playback == next) {
      if (blending && mix.status == AnimationStatus.reverse) mix.forward();
      return;
    }
    if (current?.playback == next) {
      if (blending) {
        mix.reverse();
      } else {
        _discardIncoming();
      }
      return;
    }
    // A third source supersedes the unfinished target.
    // Only retain the more visible layer while waiting for its replacement.
    if (blending && opacity.value >= .5) {
      current?.dispose();
      current = incoming;
      incoming = null;
    }
    _discardIncoming();
    final track = incoming = _PortraitTrack(
      widget.source,
      widget.onEnd,
      widget.crop,
    );
    unawaited(_open(track));
  }

  void _discardIncoming() {
    blending = false;
    mix.stop();
    incoming?.dispose();
    incoming = null;
  }

  Future<void> _open(_PortraitTrack track) async {
    try {
      final firstFrame = track.prepare(context);
      // A cold decoder can take longer than the handoff deadline. The matching
      // avatar stays in place until its own video actually renders.
      if (current == null && track.onEnd == null) {
        await firstFrame;
      } else {
        await firstFrame.timeout(const Duration(milliseconds: 1500));
      }
    } catch (_) {
      if (mounted && identical(incoming, track)) {
        track.finish();
        _discardIncoming();
        // Do not leave a failed return to idle looking permanently busy.
        if (widget.clip == 'idle') {
          current?.dispose();
          setState(() => current = null);
        }
      }
      return;
    }
    if (!mounted || !identical(incoming, track)) return;
    if (track.onEnd != null) unawaited(TouchCue.tap.play());
    if (current == null) {
      setState(() {
        current = track;
        incoming = null;
      });
      return;
    }
    mix.reset();
    setState(() => blending = true);
    mix.forward();
  }

  void _finish(AnimationStatus status) {
    if (!blending ||
        (status != AnimationStatus.completed &&
            status != AnimationStatus.dismissed))
      return;
    if (status == AnimationStatus.completed) {
      current?.dispose();
      current = incoming;
    } else {
      incoming?.dispose();
    }
    incoming = null;
    setState(() => blending = false);
  }

  @override
  void dispose() {
    mix.dispose();
    current?.dispose();
    incoming?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (current case final track?)
          FadeTransition(
            key: track.fadeKey,
            opacity: const AlwaysStoppedAnimation(1),
            child: track.surface(widget.fallback),
          )
        else
          widget.fallback,
        if (blending && incoming != null)
          FadeTransition(
            key: incoming!.fadeKey,
            opacity: opacity,
            child: incoming!.surface(widget.fallback),
          ),
      ],
    ),
  );
}

Widget companionRolePage(
  ChatState chat,
  ChatRole role, {
  ValueChanged<ChatRole>? onSaved,
  RoleDraft? draft,
  required ValueChanged<String> onPortrait,
  VoidCallback? onChat,
  VoidCallback? onDelete,
}) {
  return _CompanionStage(
    chat: chat,
    role: role,
    child: const SizedBox.shrink(),
    standalone: true,
    onPortrait: onPortrait,
    draft: draft,
    onSaved: onSaved,
    onChat: onChat,
    onDelete: onDelete,
    nodes: null,
    generating: false,
    conversationId: null,
    history: () {},
    menu: (_) {},
    dismissInput: () {},
  );
}

// GIF/WebP files can request infinite repeats. Show exactly one pass at the
// encoded delays, with frame changes confined to this image.
class _ReactionImage extends StatefulWidget {
  const _ReactionImage({required this.track, required this.fallback});
  final _PortraitTrack track;
  final Widget fallback;
  @override
  State<_ReactionImage> createState() => _ReactionImageState();
}

class _ReactionImageState extends State<_ReactionImage> {
  ui.Image? image;
  Timer? timer;
  int count = 0;

  @override
  void initState() {
    super.initState();
    next();
  }

  Future<void> next() async {
    final track = widget.track;
    if (track._disposed) return;
    final codec = track.codec!;
    try {
      final frame = await codec.getNextFrame();
      if (!mounted || track._disposed) {
        frame.image.dispose();
        return;
      }
      image?.dispose();
      setState(() => image = frame.image);
      final last = ++count == codec.frameCount;
      timer = Timer(
        codec.frameCount == 1 ? const Duration(seconds: 2) : frame.duration,
        last ? track.finish : next,
      );
    } catch (_) {
      track.finish();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => image == null
      ? widget.fallback
      : RepaintBoundary(
          child: RawImage(image: image, fit: BoxFit.cover),
        );
}

class _SpritePortrait extends StatefulWidget {
  const _SpritePortrait({
    super.key,
    this.onEnd,
    required this.path,
    required this.fallback,
  });
  final VoidCallback? onEnd;
  final String path;
  final Widget fallback;
  @override
  State<_SpritePortrait> createState() => _SpritePortraitState();
}

class _SpritePortraitState extends State<_SpritePortrait>
    with SingleTickerProviderStateMixin {
  late final cycle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1333),
  );
  late final frame = StepTween(begin: 0, end: 16).animate(cycle);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reducedMotion) {
      cycle.stop();
    } else if (widget.onEnd != null) {
      if (!cycle.isAnimating && !cycle.isCompleted)
        cycle.forward().then((_) => widget.onEnd?.call());
    } else if (!cycle.isAnimating) {
      cycle.repeat();
    }
  }

  @override
  void dispose() {
    cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: LayoutBuilder(
        builder: (ctx, bounds) {
          // One decoded sheet per file. Only move the painted layer when the animation advances.
          return AnimatedBuilder(
            animation: frame,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: bounds.maxWidth * 4,
              maxWidth: bounds.maxWidth * 4,
              minHeight: bounds.maxHeight * 4,
              maxHeight: bounds.maxHeight * 4,
              child: Image.file(
                File(widget.path),
                fit: BoxFit.fill,
                cacheWidth:
                    (bounds.maxWidth * 4 * MediaQuery.devicePixelRatioOf(ctx))
                        .ceil(),
                errorBuilder: (_, _, _) => widget.fallback,
              ),
            ),
            builder: (_, child) {
              final index = frame.value.clamp(0, 15);
              return Transform.translate(
                offset: Offset(
                  -(index % 4) * bounds.maxWidth,
                  -(index ~/ 4) * bounds.maxHeight,
                ),
                child: child,
              );
            },
          );
        },
      ),
    ),
  );
}
