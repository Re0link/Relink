import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerDownEvent, PointerUpEvent, kTouchSlop;
import 'chat_failure_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'chat_attachment.dart';
import 'chat_beauty.dart';
import 'chat_mist.dart';
import 'companion_chrome.dart';
import 'chat_model_picker.dart';
import 'chat_state.dart';
import 'composer_attachments.dart';
import 'composer_geometry.dart';
import 'composer_plan.dart';
import 'composer_plus_tray.dart';
import 'controls.dart';
import 'local_feature.dart';
import 'dsh_chat.dart' show DshChat, DshContextMeter;
import 'token_stats.dart';
import 'dsh_remote.dart' show DshModelSelection, VoiceReadiness;
import 'plugins.dart' show showVoiceDownload;

import 'ime_trace.dart';
import 'voice_input.dart';
import 'voice_call.dart' show VoiceCallScope;

export 'composer_geometry.dart' show KeyboardFrame;

const composerHint = '发消息…';
const composerActionInset = 6.0;

TextStyle composerTextStyle(BuildContext context) => Theme.of(context)
    .textTheme
    .bodyLarge!
    .copyWith(fontSize: 16, height: 1.5, color: context.foreground);

const keyboardChannel = EventChannel('app.rp.preview/keyboard');
final _keyboardFrames = keyboardChannel
    .receiveBroadcastStream(ImeTrace.enabled)
    .where((event) => event is List<Object?> && event.length == 5)
    .cast<List<Object?>>()
    .map<NativeKeyboardFrame>(
      (event) => (
        current: (event[0] as num).toDouble(),
        resting: (event[1] as num).toDouble(),
        open: (event[2] as num).toDouble(),
        moving: event[3] == true,
        timeUs: (event[4] as num).toInt(),
      ),
    );

typedef KeyboardMotion = ({bool animating, bool visible});

Stream<KeyboardMotion> get androidKeyboardMotion => _keyboardFrames
    .map(
      (frame) =>
          (animating: frame.moving, visible: frame.current > frame.resting),
    )
    .distinct();

bool _usesSoftKeyboard(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };

bool shouldRestoreComposerFocus(BuildContext context, FocusNode focus) =>
    focus.hasFocus &&
    (!_usesSoftKeyboard(context) || View.of(context).viewInsets.bottom > 0);

class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.draft,
    required this.focus,
    required this.chat,
    required this.generatingHere,
    this.allowSendWhileGenerating = false,
    required this.busy,
    required this.availableTextHeight,
    this.onSend,
    this.onStop,
    this.onAttach,
    this.plus,
    this.onCancelEdit,
    this.editing = false,
    this.quote,
    this.attachments = const [],
    this.onRemoveAttachment,
    this.loadAttachmentImage,
    this.onModel,
    this.modelCatalog,
    this.contextMeter,
    this.session,
    this.readModelSelection,
    this.embedded = false,
    this.textHeightExcludesKeyboard = false,
  });

  final TextEditingController draft;
  final FocusNode focus;
  final ChatState chat;
  final bool generatingHere;
  final bool allowSendWhileGenerating;
  final bool busy;
  final double availableTextHeight;
  final bool Function(String)? onSend;
  final VoidCallback? onStop, onAttach;
  final ComposerPlusActions? plus;
  final VoidCallback? onCancelEdit;
  final bool editing;
  final Widget? quote;
  final List<ChatAttachment> attachments;
  final ValueChanged<ChatAttachment>? onRemoveAttachment;
  final LoadAttachmentImage? loadAttachmentImage;
  final ValueChanged<ChatModelAnchor>? onModel;
  final Future<ChatModelCatalog>? modelCatalog;
  final ValueListenable<DshContextMeter?>? contextMeter;
  final DshChat? session;
  final DshModelSelection? Function()? readModelSelection;
  final bool embedded;
  final bool textHeightExcludesKeyboard;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _modelLink = LayerLink();
  final _modelTarget = GlobalKey();
  PointerDownEvent? _outsideDown;
  late final _draftText = ValueNotifier(widget.draft.text);
  late final _keyboard = ComposerKeyboard(
    onVisibilityChanged: _keyboardVisibilityChanged,
    ownsInput: () => widget.focus.hasFocus || widget.plus?.open.value == true,
  );
  bool get _hasAccessories =>
      widget.editing || widget.quote != null || widget.attachments.isNotEmpty;
  bool get _showSubmit =>
      widget.generatingHere ||
      widget.attachments.isNotEmpty ||
      _draftText.value.trim().isNotEmpty;
  final _scrollEdges = ValueNotifier((top: false, bottom: false));
  StreamSubscription<NativeKeyboardFrame>? _keyboardSubscription;
  bool _expanded = false;
  late ComposerPlanController _plan;
  final _imeVisible = ValueNotifier(false);
  bool _softKeyboard = false;
  bool _dictating = false;
  bool _voiceMode = false;
  bool _restoreVoiceFocus = false;
  bool _voiceInline = false;
  bool _restorePlusFocus = false;
  int? _voicePointer;
  Offset? _voiceOrigin, _voicePosition;
  VoiceHold? _voiceHold;

  void _voiceDown(PointerDownEvent event) {
    if (_voicePointer != null || _dictating) return;
    _voicePointer = event.pointer;
    _voiceOrigin = _voicePosition = event.position;
  }

  void _holdVoice() {
    final origin = _voiceOrigin;
    if (origin == null || _dictating) return;
    final hold = _voiceHold = VoiceHold(origin)..move(_voicePosition ?? origin);
    unawaited(_dictate(hold: hold));
  }

  void _voiceUp(PointerEvent event, {bool interrupted = false}) {
    if (event.pointer != _voicePointer) return;
    _voicePointer = null;
    _voiceOrigin = _voicePosition = null;
    _voiceHold?.release(interrupted: interrupted);
  }

  Widget _voiceGesture(Widget child) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _voiceDown,
    onPointerMove: (event) {
      if (event.pointer != _voicePointer) return;
      _voicePosition = event.position;
      _voiceHold?.move(event.position);
    },
    onPointerUp: _voiceUp,
    onPointerCancel: (event) => _voiceUp(event, interrupted: true),
    child: child,
  );

  // Only mount the extra tools at the IME boundary. The layout follows
  // KeyboardFrame.progress directly, including a reversal before dismissal.
  void _keyboardVisibilityChanged(bool visible) {
    if (!visible && _expanded && _softKeyboard) {
      setState(() => _expanded = false);
    }
    _imeVisible.value = visible;
  }

  void _focusChanged() {
    _keyboard.metricsChanged();
    if (widget.focus.hasFocus) widget.plus?.open.value = false;
    if ((!_softKeyboard) || _voiceMode && widget.focus.hasFocus) {
      setState(() {
        if (widget.focus.hasFocus) _voiceMode = false;
      });
    }
  }

  void _togglePlus() {
    TouchCue.tap.play();
    final open = widget.plus!.open;
    if (open.value) {
      FocusScope.of(context).unfocus();
      open.value = false;
    } else {
      _restorePlusFocus = shouldRestoreComposerFocus(context, widget.focus);
      widget.focus.unfocus();
      open.value = true;
    }
  }

  void _enterVoiceMode() {
    _restoreVoiceFocus = shouldRestoreComposerFocus(context, widget.focus);
    widget.focus.unfocus();
    setState(() => _voiceMode = true);
  }

  void _exitVoiceMode() {
    setState(() => _voiceMode = false);
    if (_restoreVoiceFocus) widget.focus.requestFocus();
  }

  bool _scrollUpdateScheduled = false;
  ({
    String text,
    double width,
    TextStyle style,
    TextDirection direction,
    TextScaler scaler,
  })?
  _lastMeasure;
  double _lineHeight = 24;
  bool _overflows = false;

  @override
  void initState() {
    super.initState();
    _plan = ComposerPlanController(widget.session);
    WidgetsBinding.instance.addObserver(this);
    if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) {
      _keyboardSubscription = _keyboardFrames.listen(
        _receiveKeyboard,
        onError: (Object _) {
          if (mounted) _keyboard.androidBounds(moving: false, open: 0);
        },
      );
    }
    _scroll.addListener(_updateScroll);
    widget.draft.addListener(_readDraft);
    widget.focus.addListener(_focusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _softKeyboard = _usesSoftKeyboard(context);
    _keyboard.useView(View.of(context));
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) {
      _plan.dispose();
      _plan = ComposerPlanController(widget.session);
    }
    if (oldWidget.focus != widget.focus) {
      _restoreVoiceFocus = false;
      oldWidget.focus.removeListener(_focusChanged);
      widget.focus.addListener(_focusChanged);
      _focusChanged();
    }
    if (oldWidget.draft != widget.draft) {
      oldWidget.draft.removeListener(_readDraft);
      widget.draft.addListener(_readDraft);
      _readDraft();
    }
  }

  void _readDraft() {
    final text = widget.draft.text;
    if (_draftText.value == text) return;
    _draftText.value = text;
  }

  @override
  void didChangeMetrics() => _keyboard.metricsChanged();

  void _receiveKeyboard(NativeKeyboardFrame frame) {
    if (!mounted) return;
    if (ImeTrace.enabled) {
      ImeTrace.keyboard(
        moving: frame.moving,
        bottom: frame.current,
        resting: frame.resting,
        nativeTimeUs: frame.timeUs,
      );
    }
    // Only the animation bound comes through EventChannel. The height used
    // for layout comes through FlutterView's own window metrics.
    _keyboard.androidBounds(moving: frame.moving, open: frame.open);
  }

  void _updateScrollAfterLayout() {
    if (_scrollUpdateScheduled) return;
    _scrollUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollUpdateScheduled = false;
      if (mounted) _updateScroll();
    });
  }

  void _updateScroll() {
    _scrollEdges.value = (
      top: _scroll.hasClients && _scroll.position.extentBefore > .5,
      bottom: _scroll.hasClients && _scroll.position.extentAfter > .5,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_keyboardSubscription?.cancel());
    widget.draft.removeListener(_readDraft);
    widget.focus.removeListener(_focusChanged);
    _scroll.dispose();
    _plan.dispose();
    _draftText.dispose();
    _imeVisible.dispose();

    _keyboard.dispose();
    _scrollEdges.dispose();
    if (_voiceHold case final hold?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(_voiceHold, hold)) hold.release(interrupted: true);
      });
    }
    super.dispose();
  }

  Future<void> _dictate({VoiceHold? hold, bool enterVoiceMode = false}) async {
    if (_dictating) return;

    (hold == null ? TouchCue.tap : TouchCue.threshold).play();
    setState(() => _dictating = true);
    try {
      final textOwner = widget.draft;
      final inputTarget = (widget.chat.openId, widget.chat.activeRole);
      final remote = widget.chat.localDshConnection;
      final inline = hold != null;
      if (inline || enterVoiceMode) {
        if (!await LocalFeature.voiceInput.enabled()) {
          if (mounted) showChatError(context, '请在插件中启用语音输入');
          return;
        }
        if (!mounted || (hold?.interrupted ?? false)) return;
        if (remote == null) {
          showChatError(context, '语音服务尚未连接，请稍后再试');
          return;
        }
        try {
          final status = await remote.voiceStatus();
          if (mounted && status.phase == 'cloud-unavailable') {
            showChatError(context, '请先登录 DeepSeek 或配置 API Key');
            return;
          }
          if (!mounted ||
              (hold != null &&
                  (hold.interrupted || hold.cancelling && hold.released)) ||
              !identical(remote, widget.chat.localDshConnection) ||
              ModalRoute.of(context)?.isCurrent == false)
            return;
          if (!status.ready) {
            final ready = await showVoiceDownload(context, remote, status);
            if (mounted &&
                ready &&
                identical(remote, widget.chat.localDshConnection)) {
              _enterVoiceMode();
            }
            return;
          }
        } on Exception {
          if (mounted) {
            showChatError(context, '无法读取语音插件状态，请重试');
          }
          return;
        }
        if (hold == null) {
          _enterVoiceMode();
          return;
        }
        if (hold.released) return;
      }
      final available = !inline || await hasInlineVoice();
      if (!mounted || hold?.released == true) return;
      if (!available) {
        showChatError(context, '这台设备没有可用的语音输入服务');
        return;
      }
      if (inline) {
        widget.focus.unfocus();
        setState(() => _voiceInline = true);
      }
      final dictated = hold == null
          ? await widget.chat.store.dictate()
          : await openVoiceInput(context, hold: hold, remote: remote!);
      if (!mounted ||
          !identical(widget.draft, textOwner) ||
          (inline && !identical(remote, widget.chat.localDshConnection)) ||
          (widget.chat.openId, widget.chat.activeRole) != inputTarget)
        return;
      final speech = dictated?.trim();
      if (speech == null || speech.isEmpty) return;
      final usesDraft = _hasAccessories;
      if (inline && !usesDraft && _send(speech)) return;
      final value = widget.draft.value;
      final start = value.selection.isValid
          ? value.selection.start
          : value.text.length;
      final end = value.selection.isValid
          ? value.selection.end
          : value.text.length;
      final text = value.text.replaceRange(start, end, speech);
      widget.draft.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: start + speech.length),
      );
      if (inline && usesDraft && _send(text)) widget.draft.clear();
    } on PlatformException {
      if (mounted) {
        showChatError(context, '这台设备没有可用的语音输入服务');
      }
    } finally {
      if (identical(_voiceHold, hold)) _voiceHold = null;
      hold?.dispose();
      if (mounted) {
        setState(() {
          _dictating = false;
          _voiceInline = false;
        });
      }
    }
  }

  bool _send(String text) => (widget.onSend ?? widget.chat.send)(text);

  void _measureDraft(
    BuildContext context,
    String text,
    double width,
    TextStyle style,
  ) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final key = (
      text: text,
      width: width,
      style: style,
      direction: direction,
      scaler: scaler,
    );
    // IME position and caret motion do not change this one-line fit probe.
    // The editable still lays out when its actual animated width changes.
    if (key == _lastMeasure) return;
    _lastMeasure = key;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    );
    void layout() => painter.layout(maxWidth: width);
    if (ImeTrace.enabled) {
      ImeTrace.measure('composer draft measure', layout);
    } else {
      layout();
    }
    _lineHeight = painter.preferredLineHeight;
    _overflows = painter.didExceedMaxLines || painter.maxIntrinsicWidth > width;
    painter.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inCall = VoiceCallScope.activeOf(context);
    final voiceMode = _voiceMode && !inCall;
    final look = ChatBeautyScope.of(context, BeautyPart.composer);
    final plus = widget.plus;
    final panelColor = look.fill(context) ?? context.panel;
    final fieldColor = look.fill(context, editor: true) ?? panelColor;
    final submitColor = context.dark ? const Color(0xff497eff) : accent;
    final fieldRadius = BorderRadius.circular(8);
    final fieldPadding = look.field == null ? 0.0 : 8.0;
    final readSelection = widget.readModelSelection;
    final selection = readSelection == null
        ? widget.chat.modelSelection
        : readSelection();
    // Keep this listener outside draft updates and keyboard animation ticks.
    final meter = widget.contextMeter;
    // Keep the plan subtree outside draft and IME builders. Only session
    // projections and explicit expansion change its contents.
    final session = widget.session;
    final dock = session == null
        ? const SizedBox.shrink()
        : ComposerPlanDock(_plan, key: ObjectKey(session));
    final meterButton = meter == null
        ? null
        : ContextMeterButton(meter, groupId: widget.focus);
    final modelBadge = ChatModelBadge(
      widget.modelCatalog,
      selection,
      iconOnly: true,
    );
    final style = composerTextStyle(context);
    Widget plusTray(Widget anchor) => ComposerPlusTray(
      key: const ValueKey('composer-plus-tray'),
      actions: plus!,
      anchor: anchor,
      commands: plus.onCommands == null
          ? null
          : () {
              final target = _modelTarget.currentContext;
              if (target == null) return;
              plus.open.value = false;
              plus.onCommands!((
                context: target,
                target: target,
                link: _modelLink,
                keyboard: null,
              ), _restorePlusFocus);
            },
      pick: plus.onPick == null
          ? null
          : (source) {
              plus.open.value = false;
              plus.onPick!(source, _restorePlusFocus);
            },
      toolbox: plus.onToolbox == null
          ? null
          : () {
              plus.open.value = false;
              plus.onToolbox!(_restorePlusFocus);
            },
    );
    Widget inputSurface(bool trayVisible) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: LayoutBuilder(
          builder: (context, box) => ValueListenableBuilder(
            valueListenable: _draftText,
            builder: (context, text, _) {
              final showSubmit = _showSubmit;
              final stop =
                  widget.generatingHere &&
                  (!widget.allowSendWhileGenerating ||
                      widget.attachments.isEmpty && text.trim().isEmpty);
              final hasMic = !inCall && widget.chat.store.canDictate;
              const mistStart = mistActionSize + mistTextGap;
              final mistEnd = hasMic || showSubmit ? mistStart : 12.0;
              final compactWidth = math.max(
                1.0,
                box.maxWidth - (2 * mistSideGap + mistStart + mistEnd),
              );
              if (text.isEmpty) _expanded = false;
              final multiline = _expanded || text.contains('\n');
              // RenderEditable reserves the cursor width plus 1 dp. Only probe
              // the compact layout when the toolbar still depends on text.
              const cursorWidth = 2.0;
              _measureDraft(
                context,
                multiline ? '' : text,
                math.max(
                  1.0,
                  compactWidth - 2 * fieldPadding - cursorWidth - 1,
                ),
                style,
              );
              final canExpand = multiline || _overflows;
              final wantsToolbar =
                  canExpand ||
                  _hasAccessories ||
                  ((widget.focus.hasFocus || trayVisible));
              final field = Semantics(
                label: uiLabel(context, '消息输入框'),
                child: TextField(
                  groupId: widget.focus,
                  controller: widget.draft,
                  focusNode: widget.focus,
                  onTapOutside: _softKeyboard
                      ? (event) => _outsideDown = event
                      : null,
                  onTapUpOutside: _softKeyboard ? _finishOutsideTap : null,
                  readOnly:
                      widget.busy &&
                      (widget.editing || widget.chat.submittingAttachment),
                  scrollController: _scroll,
                  cursorColor: accent,
                  autofocus: false,
                  style: style,
                  textInputAction: TextInputAction.newline,
                  keyboardType: TextInputType.multiline,
                  cursorWidth: cursorWidth,
                  expands: _expanded,
                  minLines: _expanded ? null : 1,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  scrollPadding: EdgeInsets.zero,
                  decoration: InputDecoration(
                    hintText: uiLabel(context, composerHint),
                    hintStyle: style.copyWith(
                      color: CompanionColors(context).subtle,
                    ),
                    border: InputBorder.none,
                    isCollapsed: true,
                  ),
                ),
              );
              final action = stop ? 'stop' : 'send';
              final followsIme =
                  _softKeyboard &&
                  !voiceMode &&
                  !trayVisible &&
                  !_hasAccessories;
              final accessoryHeight =
                  (widget.editing || widget.quote != null ? 42.0 : 0.0) +
                  (widget.attachments.isNotEmpty ? 98.0 : 0.0) +
                  (fieldPadding == 0 ? 0.0 : 12.0);
              final modelKeyboard = (followsIme ? _keyboard : null);
              final expandAction = canExpand
                  ? RoundAction(
                      _expanded ? 'collapse' : 'expand',
                      _expanded ? '缩小编辑框' : '展开编辑框',
                      () => setState(() => _expanded = !_expanded),
                      active: _expanded,
                      hitSize: mistActionSize,
                      iconSize: 22,
                      style: RoundStyle.composer,
                    )
                  : null;
              final modelAction = ComposerModelReveal(
                keyboard: modelKeyboard,
                child: Builder(
                  builder: (anchor) => Semantics(
                    container: true,
                    label: uiLabel(context, '选择模型和推理强度'),
                    child: TextButton(
                      onPressed: widget.busy || widget.onModel == null
                          ? null
                          : () {
                              plus?.open.value = false;
                              widget.onModel!((
                                context: anchor,
                                target: _modelTarget.currentContext!,
                                link: _modelLink,
                                keyboard: modelKeyboard,
                              ));
                            },
                      style: TextButton.styleFrom(
                        foregroundColor: context.foreground,
                        splashFactory: NoSplash.splashFactory,
                        overlayColor: Colors.transparent,
                        minimumSize: const Size.square(mistActionSize),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 85),
                        child: modelBadge,
                      ),
                    ),
                  ),
                ),
              );
              final holdToSpeak =
                  !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
              Widget? micAction;
              if (hasMic) {
                final mic = RoundAction(
                  voiceMode ? 'beauty_keyboard' : 'beauty_ring_voice',
                  voiceMode ? '切换到键盘' : '语音输入',
                  _dictating
                      ? null
                      : voiceMode
                      ? _exitVoiceMode
                      : holdToSpeak
                      ? () => _dictate(enterVoiceMode: true)
                      : _dictate,
                  onLongPress: holdToSpeak && !voiceMode && !_dictating
                      ? _holdVoice
                      : null,
                  active: _dictating,
                  activeFill: CompanionColors(context).pressed,
                  tint: CompanionColors(context).fg,
                  glyphBuilder: !voiceMode
                      ? (_, color) =>
                            mistIcon('voice', composerTrailingIconSize, color)
                      : null,
                  style: RoundStyle.composer,
                  hitSize: mistActionSize,
                  iconSize: mistIconSize,
                );
                micAction = holdToSpeak ? _voiceGesture(mic) : mic;
              }
              final submitAction = AnimatedSwitcher(
                switchInCurve: Curves.fastOutSlowIn,
                switchOutCurve: const FlippedCurve(Curves.fastOutSlowIn),
                layoutBuilder: (current, outgoing) => Stack(
                  alignment: Alignment.center,
                  children: [
                    for (final previous in outgoing)
                      ExcludeSemantics(child: IgnorePointer(child: previous)),
                    if (current != null) current,
                  ],
                ),
                duration: Duration(
                  milliseconds:
                      context.reducedMotion ||
                          stop && widget.allowSendWhileGenerating
                      ? 0
                      : 140,
                ),
                reverseDuration: Duration(
                  milliseconds: context.reducedMotion ? 0 : 90,
                ),
                child: RoundAction(
                  key: ValueKey(action),
                  action,
                  stop
                      ? '停止回复'
                      : widget.editing
                      ? '发送修改'
                      : '发送消息',
                  stop
                      ? widget.onStop ?? widget.chat.stop
                      : widget.busy && showSubmit
                      ? null
                      : () {
                          if (_send(widget.draft.text)) {
                            TouchCue.tap.play();
                            widget.draft.clear();
                          }
                        },
                  style: RoundStyle.composer,
                  discSize: 34,
                  tint: submitColor,
                  glyphBuilder: (_, color) => Container(
                    key: const ValueKey('mist-submit'),
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                    child: stop
                        ? const Icon(
                            Icons.stop_rounded,
                            size: 18,
                            color: Colors.white,
                          )
                        : const Icon(
                            Icons.arrow_upward_rounded,
                            size: 24,
                            color: Colors.white,
                          ),
                  ),
                  hitSize: mistActionSize,
                ),
              );
              final attachment = plus != null
                  ? ComposerPlusButton(plus, _togglePlus)
                  : RoundAction(
                      'beauty_ring_plus',
                      '添加附件',
                      widget.onAttach,
                      activeFill: CompanionColors(context).pressed,
                      tint: CompanionColors(context).fg,
                      glyphBuilder: (_, color) =>
                          companionIcon('plus', mistIconSize, color),
                      style: RoundStyle.composer,
                      hitSize: mistActionSize,
                      iconSize: mistIconSize,
                    );
              Widget buildEditor(
                BuildContext context,
                bool visible,
                Widget? _,
              ) {
                final expandable =
                    !voiceMode && (followsIme ? visible : wantsToolbar);
                final rightTools = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (expandable && expandAction != null)
                      if (followsIme)
                        ComposerModelReveal(
                          keyboard: _keyboard,
                          child: expandAction,
                        )
                      else
                        expandAction,
                    ...[
                      if (expandable) ExcludeFocus(child: modelAction),
                      if (expandable && meterButton != null)
                        ComposerModelReveal(
                          keyboard: modelKeyboard,
                          child: meterButton,
                        ),
                      if (showSubmit) submitAction else ?micAction,
                    ],
                  ],
                );
                final editable =
                    NotificationListener<ScrollMetricsNotification>(
                      onNotification: (_) {
                        _updateScrollAfterLayout();
                        return false;
                      },
                      child: Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (widget.focus.hasFocus) {
                                unawaited(
                                  SystemChannels.textInput.invokeMethod<void>(
                                    'TextInput.show',
                                  ),
                                );
                              } else {
                                widget.focus.requestFocus();
                              }
                            },
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: fieldPadding == 0 ? null : fieldColor,
                                borderRadius: fieldRadius,
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: fieldPadding,
                                  vertical: fieldPadding == 0 ? 0 : 6,
                                ),
                                child: ValueListenableBuilder(
                                  valueListenable: _plan.reserve,
                                  child: Opacity(
                                    opacity: voiceMode ? 0 : 1,
                                    child: field,
                                  ),
                                  builder: (_, reserve, child) =>
                                      ComposerEditorLimit(
                                        keyboard: widget.textHeightExcludesKeyboard
                                            ? null
                                            : _keyboard,
                                        followCapsule: followsIme,
                                        lineHeight: _lineHeight,
                                        availableHeight: widget.availableTextHeight -
                                            accessoryHeight - reserve,
                                        lines: _expanded
                                            ? null
                                            : expandable
                                            ? 7
                                            : 1,
                                        child: child!,
                                      ),
                                ),
                              ),
                            ),
                          ),
                          if (expandable)
                            Positioned.fill(
                              child: ValueListenableBuilder(
                                valueListenable: _scrollEdges,
                                builder: (context, edges, _) => Stack(
                                  children: [
                                    if (edges.top)
                                      Positioned(
                                        top: 0,
                                        left: 0,
                                        right: 0,
                                        child: _fade(fieldColor, true),
                                      ),
                                    if (edges.bottom)
                                      Positioned(
                                        bottom: 0,
                                        left: 0,
                                        right: 0,
                                        child: _fade(fieldColor, false),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (voiceMode) ...[
                            SizedBox(height: mistInputHeight),
                            Positioned.fill(
                              child: _voiceGesture(
                                Semantics(
                                  button: true,
                                  enabled: !_dictating,
                                  child: Material(
                                    color: fieldPadding == 0
                                        ? Colors.transparent
                                        : fieldColor,
                                    borderRadius: fieldRadius,
                                    child: InkWell(
                                      borderRadius: fieldRadius,
                                      onLongPress: _dictating
                                          ? null
                                          : _holdVoice,
                                      splashFactory: NoSplash.splashFactory,
                                      child: Center(
                                        child: Text(
                                          uiLabel(context, '按住说话'),
                                          style: style.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                return Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Center(
                        child: CompositedTransformTarget(
                          key: _modelTarget,
                          link: _modelLink,
                          child: const SizedBox.square(dimension: 1),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.focus.requestFocus,
                      ),
                    ),
                    ...[
                      ComposerCapsuleLayout(
                        keyboard: followsIme ? _keyboard : null,
                        expanded: expandable,
                        start: mistStart,
                        end: mistEnd,
                        child: editable,
                      ),
                      Positioned(
                        left: composerActionInset,
                        right: composerActionInset,
                        bottom: 0,
                        height: mistInputHeight,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [attachment, rightTools],
                        ),
                      ),
                    ],
                  ],
                );
              }

              final editor = ValueListenableBuilder(
                valueListenable: _imeVisible,
                builder: buildEditor,
              );
              final contents = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: dock),
                  _revealAccessory(
                    context,
                    widget.editing
                        ? Container(
                            margin: const EdgeInsets.fromLTRB(5, 5, 5, 0),
                            padding: const EdgeInsetsDirectional.only(
                              start: 10,
                            ),
                            decoration: BoxDecoration(
                              color: context.foreground.withValues(
                                alpha: context.dark ? .08 : .045,
                              ),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(19),
                                bottom: Radius.circular(4),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  uiLabel(context, '修改输入'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: context.secondaryText,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    end: 1,
                                  ),
                                  child: IconButton(
                                    tooltip: uiLabel(context, '取消修改输入'),
                                    onPressed: widget.onCancelEdit,
                                    icon: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: context.foreground.withValues(
                                          alpha: context.dark ? .10 : .06,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: SizedBox.square(
                                        dimension: 25,
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 17,
                                          color: context.foreground,
                                        ),
                                      ),
                                    ),
                                    style: IconButton.styleFrom(
                                      fixedSize: const Size.square(36),
                                      minimumSize: Size.zero,
                                      padding: EdgeInsets.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : widget.quote,
                  ),
                  _revealAccessory(
                    context,
                    widget.attachments.isNotEmpty
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                            child: AttachmentStrip(
                              files: widget.attachments,
                              loadImage: widget.loadAttachmentImage,
                              onRemove: widget.onRemoveAttachment,
                            ),
                          )
                        : null,
                  ),
                  editor,
                ],
              );
              // Give the editor and attachments their natural height first.
              // The remaining space bounds the scrollable plan, including
              // when a long draft occupies the entire editor allowance.
              final panel = ValueListenableBuilder(
                valueListenable: _plan.reserve,
                child: contents,
                builder: (_, reserve, child) => ComposerEditorLimit(
                  keyboard: reserve == 0 || widget.textHeightExcludesKeyboard
                      ? null
                      : _keyboard,
                  followCapsule: followsIme,
                  lineHeight: mistInputHeight + 15 + _lineHeight +
                      accessoryHeight + planHeaderHeight,
                  availableHeight: reserve == 0
                      ? double.infinity
                      : widget.availableTextHeight + mistInputHeight + 15 +
                          planHeaderHeight,
                  lines: null,
                  child: child!,
                ),
              );
              // Render objects handle per-frame edge geometry. The editor and
              // surrounding controls keep the same widgets during IME motion.
              final bar = ComposerInputSurface(
                surfaceKey: const ValueKey('composer-input'),
                color: look.fill(context),
                child: panel,
              );
              final input = TextFieldTapRegion(
                groupId: widget.focus,
                child: Opacity(
                  opacity: _voiceInline ? 0 : 1,
                  child: plus == null ? bar : plusTray(bar),
                ),
              );
              if (widget.embedded) {
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: input,
                );
              }
              return ComposerInsets(
                keyboard: _keyboard,
                // The capsule handles its own height inside this boundary.
                child: RepaintBoundary(child: input),
              );
            },
          ),
        ),
      ),
    );
    return plus == null
        ? inputSurface(false)
        : ValueListenableBuilder(
            valueListenable: plus.open,
            child: null,
            builder: (_, open, input) => PopScope<Object?>(
              canPop: !open,
              onPopInvokedWithResult: (popped, _) {
                if (!popped && plus.open.value) _togglePlus();
              },
              child: TapRegion(
                enabled: open,
                consumeOutsideTaps: true,
                onTapOutside: (_) => plus.open.value = false,
                child: inputSurface(open),
              ),
            ),
          );
  }

  void _finishOutsideTap(PointerUpEvent event) {
    final down = _outsideDown;
    _outsideDown = null;
    if (down != null &&
        down.pointer == event.pointer &&
        (event.position - down.position).distanceSquared <=
            kTouchSlop * kTouchSlop) {
      widget.focus.unfocus();
    }
  }

  Widget _revealAccessory(BuildContext context, Widget? child) =>
      AnimatedSwitcher(
        duration: Duration(milliseconds: context.reducedMotion ? 0 : 180),
        reverseDuration: Duration(
          milliseconds: context.reducedMotion ? 0 : 130,
        ),
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, outgoing) => Stack(
          alignment: AlignmentDirectional.topStart,
          children: [
            for (final child in outgoing) IgnorePointer(child: child),
            if (current != null) current,
          ],
        ),
        transitionBuilder: (child, progress) => SizeTransition(
          sizeFactor: progress,
          alignment: AlignmentDirectional.topStart,
          child: child,
        ),
        child: child,
      );

  Widget _fade(Color color, bool fromTop) => IgnorePointer(
    child: Container(
      height: 24,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
          end: fromTop ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [color, color.withValues(alpha: 0)],
        ),
      ),
    ),
  );
}

class ComposerInputSurface extends StatelessWidget {
  const ComposerInputSurface({
    super.key,
    this.surfaceKey,
    required this.color,
    required this.child,
  });
  final Key? surfaceKey;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final wallpaper = WallpaperMist.of(context);
    final c = CompanionColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        mistSideGap,
        0,
        mistSideGap,
        mistKeyboardGap,
      ),
      child: MistSurface(
        key: surfaceKey,
        radius: mistInputRadius,
        color: color ?? (wallpaper ? c.chatControl : c.surface),
        shadow: wallpaper ? c.pill : const [],
        child: child,
      ),
    );
  }
}
