import 'app_language.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'co_draw.dart';
import 'co_draw_data.dart';
import 'controls.dart';
import 'chat_failure_ui.dart';
import 'design_widgets.dart' show RoleAvatar;
import 'dsh_remote.dart';
import 'red_packet_action.dart';
import 'rich_floor_viewport.dart';
import 'rich_message.dart';
import 'rich_message_html.dart';
import 'role_catalog.dart';
import 'role_photo.dart';
import 'user_profile.dart';

class RichCardCaption extends StatelessWidget {
  const RichCardCaption(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: context.secondaryText, fontSize: 12),
  );
}

class RichCardView extends StatefulWidget {
  const RichCardView({
    super.key,
    required this.message,
    required this.remote,
    this.sessionId,
    this.frame,
    this.role,
    this.rolePhoto,
    this.onPresented,
  });

  final RichMessage message;
  final DshRemote? remote;
  final String? sessionId;
  final Widget Function(Widget)? frame;
  final ChatRole? role;
  final ValueListenable<RolePhoto?>? rolePhoto;
  final VoidCallback? onPresented;

  @override
  State<RichCardView> createState() => _RichCardViewState();
}

class _RichCardViewState extends State<RichCardView> {
  ValueNotifier<RichTemplate?>? _template;
  RichFloorViewport? _viewport;
  VoidCallback? _unregister;
  bool _live = false;
  bool _decided = false;
  bool _history = false;
  bool _timedOut = false;
  Timer? _deadline;
  bool get _waiting => _deadline != null;
  bool _sourceMissing = false;
  // Preserve the measured extent while this floor is outside the live
  // WebView budget. A resize only lays out its own surface, not the feed.
  final _extent = ValueNotifier<double?>(null);
  RichCardStyle? _readyStyle;
  RichCardStyle? _failedStyle;
  bool? _opened;
  DateTime? _receivedAt;
  bool _loadingState = false;
  bool _opening = false;
  bool _presented = false;
  CoDrawBoard? _drawing;
  Future<void>? _drawingRestored;

  bool get _hasDrawing => widget.message.action == RichCardAction.coDraw;
  CoDrawBoard get _board =>
      _drawing ??
      widget.message.drawing ??
      CoDrawBoard(
        widget.message.note.isEmpty
            ? widget.message.title
            : widget.message.note,
        const [],
      );

  @override
  void initState() {
    super.initState();
    if (_hasDrawing) {
      _drawing = _board;
      _drawingRestored = _restoreDrawing();
    }
  }

  Future<void> _restoreDrawing() async {
    try {
      final board = await CoDrawStore.read(widget.message.id);
      if (mounted && board != null) setState(() => _drawing = board);
    } on Exception {
      return;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(RichCardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.remote != oldWidget.remote ||
        widget.message.templateId != oldWidget.message.templateId) {
      _finishWait();
      _timedOut = false;
      _template?.removeListener(_onTemplate);
      _template = null;
      _sourceMissing = false;
      _readyStyle = _failedStyle = null;
      _attach();
      if (_live) {
        _startWait();
        _load();
      }
    }
  }

  void _attach() {
    final remote = widget.remote;
    if (_hasDrawing && _template == null) _load();
    final useWebView =
        !_hasDrawing ||
        (_template?.value?.style != null &&
            _template?.value?.style != defaultDrawStyle);
    // An opaque page disables this subtree's tickers. A popup still leaves
    // the conversation visible, so it retains its live floor registrations.
    final enabled =
        useWebView &&
        richHtmlSupported &&
        remote != null &&
        TickerMode.valuesOf(context).enabled;
    final position = enabled ? Scrollable.maybeOf(context)?.position : null;
    final next = position == null ? null : RichFloorViewport.of(position);
    if (next != _viewport) {
      _finishWait();
      _unregister?.call();
      _viewport = next;
      _timedOut = false;
      _live = false;
      _decided = next == null;
      _readyStyle = _failedStyle = null;
      _history = next?.towardHistory == true && widget.onPresented == null;
      _unregister = next?.register(context, _onLive, () => _waiting);
    }
    if (enabled && next == null) {
      _live = true;
      _decided = true;
      _load();
    } else if (!enabled) {
      if (_live) _readyStyle = _failedStyle = null;
      _live = false;
      _decided = true;
    }
  }

  void _startWait() {
    if (!_history || _sourceMissing && _template?.value?.style == null) return;
    // Limit the scroll hold, while a slow visible WebView can still finish.
    _deadline = Timer(const Duration(seconds: 2), () {
      _finishWait();
      setState(() => _timedOut = true);
    });
  }

  void _finishWait() {
    if (_deadline == null) return;
    _deadline!.cancel();
    _deadline = null;
    _viewport?.schedule();
  }

  void _onLive(bool live, bool history) {
    _finishWait();
    _history = history && widget.onPresented == null;
    _timedOut = false;
    if (live) _startWait();
    setState(() {
      _decided = true;
      _live = live;
      _readyStyle = _failedStyle = null;
    });
    if (live) {
      _load();
    }
  }

  void _load() {
    final remote = widget.remote;
    if (remote == null) return;
    final library = RichTemplateLibrary.of(remote);
    final id = widget.message.templateId;
    _template ??= library.watch(id)..addListener(_onTemplate);
    if (_template?.value == null) {
      final watched = _template;
      unawaited(
        library.load(id).then((value) {
          if (mounted &&
              identical(watched, _template) &&
              value?.style == null &&
              !_sourceMissing) {
            _finishWait();
            setState(() => _sourceMissing = true);
          }
        }),
      );
    }
    if (_hasDrawing || !widget.message.reveal) {
      _opened = false;
    } else if (_opened == null && !_loadingState) {
      _loadingState = true;
      unawaited(_restore());
    }
  }

  Future<void> _restore() async {
    var opened = false;
    DateTime? receivedAt;
    try {
      final message = widget.message;
      if (message.action == RichCardAction.redPacket) {
        receivedAt = await RichCardActions.receivedAt(message.id);
      }
      opened = receivedAt != null || await RichCardActions.opened(message.id);
    } on Exception {
      opened = false;
    }
    if (!mounted) return;
    _loadingState = false;
    _receivedAt = receivedAt;
    if (_live) {
      setState(() => _opened = opened);
    } else {
      _opened = opened;
    }
  }

  void _onTemplate() {
    if (_hasDrawing) _attach();
    if (_live || _hasDrawing) setState(() {});
  }

  Future<bool> _open() async {
    if (_opening || ModalRoute.isCurrentOf(context) == false) return false;
    _opening = true;
    try {
      return await switch (widget.message.action) {
        RichCardAction.none => Future.value(false),
        RichCardAction.reveal => _recordOpen(),
        RichCardAction.redPacket => _openRedPacket(),
        RichCardAction.coDraw => _openDrawing(),
      };
    } finally {
      _opening = false;
    }
  }

  Future<bool> _recordOpen() async {
    if (_opened == true) return false;
    await RichCardActions.open(widget.message.id);
    if (mounted) setState(() => _opened = true);
    return true;
  }

  String get _senderName => widget.role?.name ?? 'TA';

  RoleAvatar _senderAvatar(double size, {double? radius}) => RoleAvatar(
    name: _senderName,
    size: size,
    radius: radius,
    image: widget.role?.image,
    photo: widget.rolePhoto,
    showBorder: false,
  );

  RoleAvatar _myAvatar(double size, {double? radius}) => RoleAvatar(
    name: '我',
    size: size,
    radius: radius,
    showBorder: false,
    imageProvider: context
        .getInheritedWidgetOfExactType<UserProfileScope>()
        ?.profile
        .image,
  );

  Future<bool> _openRedPacket() async {
    final message = widget.message;
    final sender = _senderAvatar(26, radius: 6);
    if (_opened != true) {
      final accepted = await showRedPacketEnvelope(
        context,
        senderName: _senderName,
        senderAvatar: sender,
        blessing: message.title,
      );
      if (!accepted || !mounted) return false;
      final receivedAt = DateTime.now();
      await RichCardActions.claim(message.id, receivedAt);
      if (!mounted) return false;
      setState(() {
        _receivedAt = receivedAt;
        _opened = true;
      });
    }
    unawaited(
      showRedPacketReceipt(
        context,
        senderName: _senderName,
        senderAvatar: sender,
        recipientAvatar: _myAvatar(38, radius: 8),
        blessing: message.title,
        amount: message.amount,
        receivedAt: _receivedAt,
      ),
    );
    return true;
  }

  Future<bool> _openDrawing() async {
    await _drawingRestored;
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return false;
    final remote = widget.remote;
    final sessionId = widget.sessionId;
    final messageId = widget.message.id;
    final role = widget.role;
    final name = _senderName;
    final description = role?.description ?? '';
    final rolePhoto = widget.rolePhoto;
    final profileImage = context
        .getInheritedWidgetOfExactType<UserProfileScope>()
        ?.profile
        .image;
    final drawing = await showCoDrawRoom(
      context,
      board: _board,
      partnerName: name,
      partner: (size) => RoleAvatar(
        name: name,
        size: size,
        image: role?.image,
        photo: rolePhoto,
        showBorder: false,
      ),
      mine: (size) => RoleAvatar(
        name: '我',
        size: size,
        imageProvider: profileImage,
        showBorder: false,
      ),
      relay: remote == null || sessionId == null
          ? null
          : (board, cancelled, preview) async {
              Uint8List? previewPng;
              if (board.strokes.isNotEmpty &&
                  await remote.canSeeDrawing(sessionId, cancelled)) {
                try {
                  previewPng = await preview();
                } on Exception {
                  // Keep the coordinate request usable if the preview cannot be rendered.
                }
              }
              final lines = board.strokes.reversed.take(24).toList().reversed;
              final result = await remote.relayDrawing(
                sessionId: sessionId,
                role: name.length > 120 ? name.substring(0, 120) : name,
                description: description.length > 800
                    ? description.substring(0, 800)
                    : description,
                note: board.note,
                cancelled: cancelled,
                previewPng: previewPng,
                strokes: [
                  for (final line in lines)
                    {
                      'tool': line.tool.name,
                      'color': line.color.toARGB32() & 0xffffff,
                      'width': line.width,
                      if (line.mine) 'mine': true,
                      'points': [
                        for (
                          var i = 0;
                          i < line.points.length;
                          i += (line.points.length / 23).ceil()
                        )
                          [line.points[i].dx, line.points[i].dy],
                        if (line.points.length > 1)
                          [line.points.last.dx, line.points.last.dy],
                      ],
                    },
                ],
              );
              return CoDrawBoard.read(result) ??
                  (throw const FormatException());
            },
      save: (board) => CoDrawStore.save(messageId, board),
    );
    if (!mounted || drawing == null) return false;
    setState(() => _drawing = drawing);
    return true;
  }

  void _afterLayout() => _viewport?.schedule();

  @override
  void dispose() {
    _finishWait();
    _extent.dispose();
    _unregister?.call();
    _template?.removeListener(_onTemplate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final style = _template?.value?.style;
    final opened = _opened;
    final nativeDrawing = _hasDrawing && style == defaultDrawStyle;
    final failed = style != null && style == _failedStyle;
    final fallback =
        (_decided && !_live) || (_sourceMissing && style == null) || failed;
    final ready =
        nativeDrawing ||
        fallback ||
        (_readyStyle != null && _readyStyle == style);
    if (ready && !_presented && widget.onPresented != null) {
      _presented = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPresented?.call();
      });
    }
    final hideUntilDraw = _history && !ready && !_timedOut;
    final remote = widget.remote;
    final layoutStyle =
        style ??
        (remote == null
            ? null
            : RichTemplateLibrary.of(remote).cachedStyle(message.templateId)) ??
        (message.templateId == 'redpacket' ? defaultRedPacketStyle : null);
    final body = nativeDrawing
        ? CoDrawCard(
            board: _board,
            partner: _senderAvatar(20),
            mine: _myAvatar(20),
            onTap: () => unawaited(_open()),
          )
        : SizedBox(
            width: richCardStyleWidth(layoutStyle),
            // Keep the platform view painting beneath the cover. Opacity.zero
            // prevents the native draw handshake needed to release history.
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (!fallback && _live && style != null && opened != null)
                  _LiveRichHtml(
                    key: ValueKey((
                      message.id,
                      style,
                      message.action,
                      _drawing,
                    )),
                    extent: _extent,
                    style: style,
                    message: message,
                    opened: _drawing?.shared ?? opened,
                    drawing: _drawing,
                    onOpen: _open,
                    onVisualState: (visible) {
                      if (!mounted ||
                          !_live ||
                          _template?.value?.style != style)
                        return;
                      _finishWait();
                      if (visible && _readyStyle != style) {
                        setState(() => _readyStyle = style);
                      } else if (!visible && _failedStyle != style) {
                        setState(() => _failedStyle = style);
                      }
                    },
                  ),
                if (hideUntilDraw) ...[
                  SizedBox(height: _extent.value ?? 56, width: double.infinity),
                  Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                    ),
                  ),
                ] else if (!ready || fallback)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: double.infinity,
                      minHeight: _extent.value ?? 0,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: ColoredBox(
                        color: context.panel,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: _RichCardText(
                            message: message,
                            opened: opened == true,
                            preparing: !ready,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
    final content = IgnorePointer(
      ignoring: !ready,
      child: widget.frame?.call(body) ?? body,
    );
    return RichFloorLayout(onLayout: _afterLayout, child: content);
  }
}

class _LiveRichHtml extends StatefulWidget {
  const _LiveRichHtml({
    super.key,
    required this.style,
    required this.message,
    this.opened = false,
    this.drawing,
    this.onOpen,
    this.onVisualState,
    this.extent,
  });

  final RichCardStyle style;
  final RichMessage message;
  final bool opened;
  final CoDrawBoard? drawing;
  final Future<bool> Function()? onOpen;
  final ValueChanged<bool>? onVisualState;
  final ValueNotifier<double?>? extent;

  @override
  State<_LiveRichHtml> createState() => _LiveRichHtmlState();
}

class _LiveRichHtmlState extends State<_LiveRichHtml> {
  RichCardAction get _action => widget.message.action;
  late final _initialOpened = widget.opened;
  late final _document = richCardDocument(
    widget.style,
    widget.message,
    opened: _initialOpened,
    openAgain: _action.reopens,
    dark: context.dark,
    drawing: widget.drawing,
  );
  late bool _opened = _initialOpened;
  bool _opening = false;
  bool _failed = false;
  bool _painted = false;
  bool _measured = false;
  late final _extent = widget.extent ?? ValueNotifier<double?>(null);
  MethodChannel? _channel;

  @override
  void didUpdateWidget(_LiveRichHtml oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.opened != widget.opened && _opened != widget.opened) {
      _opened = widget.opened;
      unawaited(_sendOpenState());
    }
  }

  Future<void> _sendOpenState() async {
    try {
      await _channel?.invokeMethod<void>(
        _opened ? 'opened' : 'closed',
        _opened ? widget.message.amount : null,
      );
    } on Exception {
      return;
    }
  }

  void _created(int id) {
    if (!mounted) return;
    final channel = MethodChannel('$richHtmlViewType/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'height') {
        final height = call.arguments;
        if (height is! int || height < 1 || height > 4096) return;
        _extent.value = height.toDouble();
        if (!_measured && _painted) widget.onVisualState?.call(true);
        _measured = true;
        return;
      }
      if (call.method == 'failed' || call.method == 'ready') {
        _visualState(call.method);
        return;
      }
      if (call.method != 'open' ||
          _action == RichCardAction.none ||
          (_opened && !_action.reopens) ||
          _opening)
        return;
      _opening = true;
      try {
        final accepted = await widget.onOpen?.call() ?? true;
        if (!accepted || _opened) return;
        _opened = true;
        if (mounted) await _sendOpenState();
      } on Exception {
        if (mounted) showChatError(context, '无法打开卡片');
      } finally {
        _opening = false;
      }
    });
    if (_opened != _initialOpened) unawaited(_sendOpenState());
    unawaited(
      channel
          .invokeMethod<String>('watchReady')
          .then(
            _visualState,
            onError: (Object error) {
              if (error is! MissingPluginException) _visualState('failed');
            },
          ),
    );
  }

  void _visualState(String? state) {
    if (!mounted) return;
    if (state == 'ready' && !_painted) {
      _painted = true;
      if (_measured) widget.onVisualState?.call(true);
    }
    if (state == 'failed') {
      if (widget.onVisualState case final listener?) {
        listener(false);
      } else {
        setState(() => _failed = true);
      }
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    if (widget.extent == null) _extent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed
      ? _RichCardText(message: widget.message, opened: _opened)
      : ValueListenableBuilder<double?>(
          valueListenable: _extent,
          // A platform view needs nonzero bounds to start. The loading
          // summary sizes the row until the document reports its extent.
          builder: (_, height, view) => SizedBox(
            width: double.infinity,
            height: height ?? 1,
            child: view,
          ),
          child: AndroidView(
            viewType: richHtmlViewType,
            creationParams: _document,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: _created,
          ),
        );
}

class _RichCardText extends StatelessWidget {
  const _RichCardText({
    required this.message,
    required this.opened,
    this.preparing = false,
  });
  final bool preparing;
  final RichMessage message;
  final bool opened;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    heightFactor: 1,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          message.summary,
          style: Theme.of(context).textTheme.titleMedium,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (message.note.isNotEmpty)
          Text(message.note, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (message.reveal && !preparing)
          Text(
            opened ? '已打开' : (message.templateId == 'gift' ? '拆礼物' : '打开'),
            style: TextStyle(color: context.secondaryText),
          ),
      ],
    ),
  );
}

class RichCardHtmlPreview extends StatelessWidget {
  const RichCardHtmlPreview({
    super.key,
    required this.template,
    required this.style,
  });

  final RichTemplate template;
  final RichCardStyle style;

  @override
  Widget build(BuildContext context) {
    final draws = template.action == RichCardAction.coDraw;
    if (draws && style == defaultDrawStyle) return const _DrawHtmlPreview();
    final sample = RichMessage.card(
      id: 'preview-card',
      templateId: template.id,
      name: template.name.isEmpty ? '卡片' : template.name,
      title: template.example.isNotEmpty ? template.example : '卡片标题',
      note: '这里会显示角色填写的正文。',
      action: template.action,
      amount: template.action == RichCardAction.redPacket ? '52.00' : null,
      drawing: draws ? coDrawSample : null,
    );
    final key = ValueKey((
      style,
      sample.templateId,
      sample.name,
      sample.title,
      sample.action,
    ));
    return SizedBox(
      width: richCardStyleWidth(style),
      child: draws
          ? _DrawHtmlPreview(key: key, style: style, message: sample)
          : _LiveRichHtml(key: key, style: style, message: sample),
    );
  }
}

class _DrawHtmlPreview extends StatefulWidget {
  const _DrawHtmlPreview({super.key, this.style, this.message});
  final RichCardStyle? style;
  final RichMessage? message;

  @override
  State<_DrawHtmlPreview> createState() => _DrawHtmlPreviewState();
}

class _DrawHtmlPreviewState extends State<_DrawHtmlPreview> {
  final _relay = coDrawDemoRelay();
  CoDrawBoard _board = coDrawSample;

  RoleAvatar _partner(double size) =>
      RoleAvatar(name: 'TA', size: size, showBorder: false);
  RoleAvatar _mine(double size) => RoleAvatar(
    name: '我',
    size: size,
    showBorder: false,
    imageProvider: context
        .getInheritedWidgetOfExactType<UserProfileScope>()
        ?.profile
        .image,
  );

  Future<bool> _open() async {
    if (ModalRoute.isCurrentOf(context) == false) return false;
    final board = await showCoDrawRoom(
      context,
      board: _board,
      partnerName: 'TA',
      partner: _partner,
      mine: _mine,
      relay: _relay,
    );
    if (!mounted || board == null) return false;
    setState(() => _board = board);
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      switch ((widget.style, widget.message)) {
        (final style?, final message?) => _LiveRichHtml(
          key: ObjectKey(_board),
          style: style,
          message: message,
          drawing: _board,
          opened: _board.shared,
          onOpen: _open,
        ),
        _ => CoDrawCard(
          board: _board,
          partner: _partner(20),
          mine: _mine(20),
          onTap: () => unawaited(_open()),
        ),
      };
}

Future<void> openInteractiveTemplatePreview(
  BuildContext context, {
  required RichTemplate template,
  required RichCardStyle style,
  String? status,
}) async {
  if (!richHtmlSupported) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(uiLabel(context, '卡片预览'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 14),
              if (status != null && status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: RichCardCaption(status),
                ),
              RichCardHtmlPreview(template: template, style: style),
            ],
          ),
        ),
      ),
    ),
  );
}
