import 'app_language.dart';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderListenableSelect;
import 'package:material_ui/material_ui.dart';

import 'state_providers.dart';
import 'chat_display.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'message_frame.dart';
import 'reply_mode_segment.dart';
import 'role_catalog.dart';
import 'settings.dart' show SettingsSection, SettingsTopBar;

Future<void> openDisplaySettings(
  BuildContext context,
  ChatState chat, {
  ChatRole? role,
  ReplyMode? initialMode,
}) {
  final preview =
      role ??
      (chat.current == null
          ? chat.savedRole(chat.activeRole)
          : chat.role(chat.activeRole));
  final mode =
      initialMode ??
      (preview == null
          ? ReplyMode.assistant
          : chat.replyModeForRole(preview.name));
  return Navigator.of(context).push(
    pageRoute<void>(
      context,
      (_) => _DisplayPage(chat, preview ?? const ChatRole('', ''), mode),
    ),
  );
}

class _DisplayPage extends StatefulWidget {
  const _DisplayPage(this.chat, this.role, this.mode);
  final ChatState chat;
  final ChatRole role;
  final ReplyMode mode;

  @override
  State<_DisplayPage> createState() => _DisplayPageState();
}

class _DisplayPageState extends State<_DisplayPage> {
  late ReplyMode _mode = widget.mode;
  ChatState get chat => widget.chat;
  ChatDisplay get _display => chat.displayFor(_mode).value;
  final _previewTime = DateTime.now();

  void _selectMode(ReplyMode mode) {
    if (_mode == mode) return;
    FocusScope.of(context).unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    setState(() => _mode = mode);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.settings,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            SettingsTopBar(
              '聊天显示',
              trailing: TextButton(
                onPressed: () {
                  final defaults = _mode == ReplyMode.companion
                      ? ChatDisplay.companionDefault
                      : const ChatDisplay();
                  chat.setShowChatAvatars(defaults.showAvatars);
                  chat.setDisplay(
                    defaults.copyWith(social: _display.social),
                    mode: _mode,
                  );
                  designNotice(context, '已恢复默认聊天显示');
                },
                style: TextButton.styleFrom(
                  foregroundColor: context.secondaryText,
                ),
                child: Text(uiLabel(context, '重置'), style: TextStyle(fontSize: 13.5)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ReplyModeSegment(mode: _mode, onChanged: _selectMode),
            ),
            Flexible(
              flex: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(0, (box.maxHeight - 108) * .53),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.background,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        width: .75,
                        color: context.foreground.withValues(alpha: .065),
                      ),
                    ),
                    child: ProviderView(
                      provider: chatModeDisplayProvider((chat, _mode)),
                      builder: (context, display) => SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          spacing: 12,
                          children: [
                            MessageFrame(
                              display: display,
                              role: widget.role,
                              companion: _mode == ReplyMode.companion,
                              user: true,
                              mini: true,
                              time: _previewTime,
                              timeAnchor:
                                  display.timeMode == MessageTimeMode.smart
                                  ? MessageTimeAnchor(
                                      _previewTime,
                                      companion: _mode == ReplyMode.companion,
                                    )
                                  : null,
                              body: Text(
                                uiLabel(context, _mode == ReplyMode.companion
                                    ? '你在吗？'
                                    : '能帮我整理一下吗？'),
                                textAlign: TextAlign.end,
                                style: messageTextStyle(
                                  context,
                                  display,
                                  mini: true,
                                  user: true,
                                ),
                              ),
                            ),
                            MessageFrame(
                              display: display,
                              role: widget.role,
                              rolePhoto: widget.role.name.isEmpty
                                  ? null
                                  : chat.rolePhoto(widget.role.name),
                              companion: _mode == ReplyMode.companion,
                              user: false,
                              mini: true,
                              actions:
                                  _mode == ReplyMode.assistant &&
                                      display.replyToolbar
                                  ? ExcludeSemantics(
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          top: 8,
                                          left: 4,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          spacing: 15,
                                          children: [
                                            for (final icon in [
                                              'copy',
                                              'retry',
                                              'read_aloud',
                                              'more_h_wide',
                                            ])
                                              RpIcon(
                                                icon,
                                                size: 14,
                                                color: context.secondaryText,
                                              ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : null,
                              time: _previewTime.add(
                                const Duration(minutes: 1),
                              ),
                              body: Text(
                                uiLabel(context, _mode == ReplyMode.companion
                                    ? '在呀，慢慢说。'
                                    : '可以。我先把重点列出来。'),
                                style: messageTextStyle(
                                  context,
                                  display,
                                  mini: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                key: ValueKey(_mode),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  SettingsSection('版式', [
                    if (_mode == ReplyMode.assistant)
                      _DisplayRow(
                        'AI 消息气泡',
                        subtitle: '关闭后适合长文阅读',
                        trailing: _toggle(
                          'AI 消息气泡',
                          (d) => d.bubbles,
                          (d, v) => d.copyWith(bubbles: v),
                        ),
                      ),
                    _DisplayRow(
                      '气泡轮廓',
                      trailing: _DisplayValue(
                        chat,
                        _mode,
                        (display) => display.bubbleShape,
                        (context, shape) {
                          final options = _mode == ReplyMode.companion
                              ? BubbleShape.companionOptions
                              : BubbleShape.assistantOptions;
                          return _Segments(
                            [for (final option in options) option.label],
                            options.contains(shape)
                                ? options.indexOf(shape)
                                : 0,
                            (i) => chat.setDisplay(
                              _display.copyWith(bubbleShape: options[i]),
                              mode: _mode,
                            ),
                          );
                        },
                      ),
                    ),
                    if (_mode == ReplyMode.assistant)
                      _DisplayRow(
                        '回复功能栏',
                        subtitle: '关闭后，长按回复可使用这些功能',
                        trailing: _toggle(
                          '回复功能栏',
                          (d) => d.replyToolbar,
                          (d, v) => d.copyWith(replyToolbar: v),
                        ),
                      ),
                    _DisplayRow(
                      '显示昵称',
                      trailing: _toggle(
                        '显示昵称',
                        (d) => d.names,
                        (d, v) => d.copyWith(names: v),
                      ),
                    ),
                    _DisplayRow(
                      '消息时间',
                      trailing: _DisplayValue(
                        chat,
                        _mode,
                        (display) => display.timeMode,
                        (context, mode) => _Segments(
                          [
                            for (final value in MessageTimeMode.values)
                              value == MessageTimeMode.inline &&
                                      _mode == ReplyMode.assistant
                                  ? '昵称下'
                                  : value.label,
                          ],
                          mode.index,
                          (i) => chat.setDisplay(
                            _display.copyWith(
                              timeMode: MessageTimeMode.values[i],
                            ),
                            mode: _mode,
                          ),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  SettingsSection('头像', [
                    _DisplayRow(
                      '显示头像',
                      trailing: _DisplayValue(
                        chat,
                        _mode,
                        (d) => d.showAvatars,
                        (context, value) => _displaySwitch(
                          '显示头像',
                          value,
                          () => chat.setShowChatAvatars(!value),
                        ),
                      ),
                    ),
                    _DisplayRow(
                      '形状',
                      trailing: _DisplayValue(
                        chat,
                        _mode,
                        (d) => d.shape,
                        (context, shape) => _Segments(
                          [
                            for (final option in AvatarShape.values)
                              option.label,
                          ],
                          shape.index,
                          (i) => chat.setDisplay(
                            _display.copyWith(shape: AvatarShape.values[i]),
                            mode: _mode,
                          ),
                        ),
                      ),
                    ),
                    _MetricInput(chat, _mode, DisplayMetric.avatarSize),
                  ]),
                  const SizedBox(height: 24),
                  SettingsSection('阅读', [
                    for (final metric in DisplayMetric.values.skip(1))
                      _MetricInput(chat, _mode, metric),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _toggle(
    String label,
    bool Function(ChatDisplay) select,
    ChatDisplay Function(ChatDisplay, bool) update,
  ) => _DisplayValue(
    chat,
    _mode,
    select,
    (context, value) => _displaySwitch(
      label,
      value,
      () => chat.setDisplay(update(_display, !value), mode: _mode),
    ),
  );

  Widget _displaySwitch(String label, bool value, VoidCallback onTap) =>
      RelinkToggle(label, value: value, onTap: onTap, hitHeight: 32);
}

class _DisplayRow extends StatelessWidget {
  const _DisplayRow(this.label, {required this.trailing, this.subtitle});
  final String label;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            spacing: 2,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(uiLabel(context, label), style: const TextStyle(fontSize: 15)),
              if (subtitle != null)
                Text(
                  uiLabel(context, subtitle!),
                  style: TextStyle(fontSize: 12, color: context.secondaryText),
                ),
            ],
          ),
        ),
        trailing,
      ],
    ),
  );
}

class _DisplayValue<T> extends StatelessWidget {
  const _DisplayValue(this.chat, this.mode, this.select, this.builder);
  final ChatState chat;
  final ReplyMode mode;
  final T Function(ChatDisplay) select;
  final Widget Function(BuildContext, T) builder;

  @override
  Widget build(BuildContext context) => ProviderView(
    provider: chatModeDisplayProvider((chat, mode)).select(select),
    builder: builder,
  );
}

class _Segments extends StatelessWidget {
  const _Segments(this.labels, this.selected, this.onSelect);
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2.5),
    decoration: BoxDecoration(
      color: context.bubble,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < labels.length; i++)
          Semantics(
            selected: i == selected,
            button: true,
            child: Material(
              color: i == selected ? context.panel : Colors.transparent,
              borderRadius: BorderRadius.circular(9.5),
              animationDuration: Duration.zero,
              elevation: i == selected ? 1 : 0,
              shadowColor: const Color(0x14000000),
              surfaceTintColor: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(9.5),
                overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                splashFactory: NoSplash.splashFactory,
                onTap: () => onSelect(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  child: Text(
                    uiLabel(context, labels[i]),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: i == selected
                          ? context.foreground
                          : context.secondaryText,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _MetricInput extends StatefulWidget {
  const _MetricInput(this.chat, this.mode, this.metric);
  final ChatState chat;
  final ReplyMode mode;
  final DisplayMetric metric;

  @override
  State<_MetricInput> createState() => _MetricInputState();
}

class _MetricInputState extends State<_MetricInput> {
  late final _display = widget.chat.displayFor(widget.mode);
  double get _value => _display.value.metric(widget.metric);
  late final _text = TextEditingController(text: _formatted);
  final _focus = FocusNode();
  String get _formatted => _value.toStringAsFixed(widget.metric.decimals);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
    _display.addListener(_syncText);
  }

  void _syncText() {
    if (!_focus.hasFocus && _text.text != _formatted) _text.text = _formatted;
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    } else {
      final value = double.tryParse(_text.text.trim().replaceAll(',', '.'));
      if (value != null) _change(value);
      _syncText();
    }
  }

  void _change(double value, {bool persist = true}) => widget.chat.setDisplay(
    _display.value.withMetric(widget.metric, value),
    mode: widget.mode,
    persist: persist,
  );

  @override
  void dispose() {
    _display.removeListener(_syncText);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metric = widget.metric;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 9),
      child: Column(
        spacing: 5,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(uiLabel(context, metric.label), style: const TextStyle(fontSize: 15)),
              Container(
                height: 30,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: context.bubble,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Row(
                  spacing: 1,
                  children: [
                    RoundAction(
                      'step_minus',
                      '减少${metric.label}',
                      () => _change(_value - metric.step),
                      hitSize: 26,
                      discSize: 26,
                      iconSize: 13,
                    ),
                    SizedBox(
                      width: 46,
                      child: TextField(
                        focusNode: _focus,
                        controller: _text,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        keyboardType: TextInputType.numberWithOptions(
                          decimal: metric.decimals != 0,
                        ),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _focus.unfocus(),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: context.foreground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 4,
                          ),
                          border: InputBorder.none,
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                              color: accent,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    RoundAction(
                      'step_plus',
                      '增加${metric.label}',
                      () => _change(_value + metric.step),
                      hitSize: 26,
                      discSize: 26,
                      iconSize: 13,
                    ),
                  ],
                ),
              ),
            ],
          ),
          _DisplayValue(
            widget.chat,
            widget.mode,
            (d) => d.metric(metric),
            (context, value) => RelinkSlider(
              min: metric.min,
              max: metric.max,
              divisions: ((metric.max - metric.min) / metric.step).round(),
              value: value,
              onChanged: (value) => _change(value, persist: false),
              onChangeEnd: (_) => widget.chat.commitDisplay(widget.mode),
              semanticFormatterCallback: (value) =>
                  '${metric.label} ${value.toStringAsFixed(metric.decimals)}',
            ),
          ),
        ],
      ),
    );
  }
}
