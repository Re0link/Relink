import 'app_language.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import 'chat_failure_ui.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'message_choices.dart' show ReplyOutline;
import 'message_frame.dart' show SelectableMessage;
import 'message_menu.dart' show MessageMenu;
import 'relink_dialog.dart';
import 'rich_message.dart';

class PromptFormCard extends StatefulWidget {
  const PromptFormCard({
    super.key,
    required this.message,
    required this.role,
    this.chat,
    this.hasDraft,
    this.menu,
  });
  final RichMessage message;
  final MessageMenu? menu;
  final String role;
  final ChatState? chat;
  final bool Function()? hasDraft;
  @override
  State<PromptFormCard> createState() => _PromptFormCardState();
}

Future<int?> _promptSelect(
  BuildContext context,
  String title,
  List<String> labels, {
  int? selected,
}) => showRelinkDialog<int>(
  context: context,
  builder: (dialog) => RelinkDialog(
    title: title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, label) in labels.indexed)
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 46),
              foregroundColor: dialog.foreground,
            ),
            onPressed: () => Navigator.pop(dialog, i),
            child: Row(
              children: [
                Expanded(child: Text(uiLabel(context, label))),
                if (i == selected)
                  const Icon(Icons.check_rounded, color: accent, size: 20),
              ],
            ),
          ),
      ],
    ),
    actions: [
      RelinkDialogAction('取消', () => Navigator.pop(dialog)),
      RelinkDialogAction('自己输入', () => Navigator.pop(dialog, -1)),
    ],
  ),
);

class _PromptFormCardState extends State<PromptFormCard>
    with AutomaticKeepAliveClientMixin {
  late final _room = widget.chat?.current?.id;
  late final _form = widget.message.form!;
  late final _edits = [
    for (final f in _form.fields) TextEditingController(text: f.initial),
  ];
  late final _focus = [
    for (final field in _form.fields)
      field.options == null ? null : FocusNode(),
  ];
  TextEditingController? _customEditor;
  TextEditingController get _full => _customEditor ??= TextEditingController();
  String? _base;
  bool _custom = false, _sent = false, _dirty = false;
  bool get _current =>
      mounted &&
      widget.chat != null &&
      widget.chat!.activeRole == widget.role &&
      _room != null &&
      widget.chat!.current?.id == _room;
  @override
  bool get wantKeepAlive => _dirty || _sent;
  void _changed() {
    if (_dirty) return;
    _dirty = true;
    updateKeepAlive();
  }

  @override
  void dispose() {
    for (final c in _edits) {
      c.dispose();
    }
    for (final node in _focus) {
      node?.dispose();
    }
    _customEditor?.dispose();
    super.dispose();
  }

  // Only explicit mode changes, copy and submission join the fields. Typing
  // updates the active editor alone (prompt form keeps sibling editors).
  String _compose() => [
    if (_form.prompt && _form.intro != null) _form.intro!,
    for (final (i, f) in _form.fields.indexed)
      if (_edits[i].text.trim().isNotEmpty)
        '${f.label}：${_edits[i].text.trim()}',
    if (_form.prompt && _form.outro != null) _form.outro!,
  ].join('\n');

  Future<void> _switchMode() async {
    if (!_custom) {
      final source = _compose();
      if (_base != source) {
        if (_base != null && _full.text != _base) {
          final replace = await confirmRelink(
            context,
            title: '更新自定义全文？',
            detail: '表单已经修改。可用最新填写内容更新全文，或保留上次编辑的版本。',
            cancel: '保留全文',
            action: '更新全文',
          );
          if (!mounted) return;
          if (!replace) {
            setState(() => _custom = true);
            return;
          }
        }
        _base = source;
        _full.text = source;
      }
    }
    _changed();
    setState(() => _custom = !_custom);
  }

  Future<void> _choose(int i) async {
    final field = _form.fields[i];
    final options = [...field.options!, if (field.optional) '不填写'];
    final index = await _promptSelect(
      context,
      field.label,
      options,
      selected: options.indexOf(_edits[i].text),
    );
    if (!mounted || index == null || _sent) return;
    if (index == -1) {
      _focus[i]!.requestFocus();
      _edits[i].selection = TextSelection(
        baseOffset: 0,
        extentOffset: _edits[i].text.length,
      );
      return;
    }
    _changed();
    final value = index == field.options!.length ? '' : options[index];
    _edits[i].value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  String? _prompt({bool requireFields = true}) {
    if (!_custom && requireFields) {
      for (final (i, f) in _form.fields.indexed) {
        if (!f.optional && _edits[i].text.trim().isEmpty) {
          showChatError(context, '请填写${f.label}');
          return null;
        }
      }
    }
    final text = _custom ? _full.text : _compose();
    if (text.trim().isEmpty) {
      showChatError(context, _form.prompt ? '请填写提示词' : '请填写表单');
      return null;
    }
    return text;
  }

  Future<void> _copy() async {
    final text = _prompt(requireFields: false);
    if (text == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showChatError(context, '提示词已复制');
    } catch (_) {
      if (mounted) showChatError(context, '复制失败，请重试');
    }
  }

  void _submit() {
    if (_sent || !_current) return;
    final text = _prompt();
    if (text == null) return;
    if (widget.chat!.send(text, hasDraft: widget.hasDraft)) {
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      setState(() => _sent = true);
      updateKeepAlive();
    } else {
      showChatError(context, '暂时无法发送，请稍后重试');
    }
  }

  // Only static text gets the message menu. An ancestor long press would
  // claim the gesture before TextField can select a word or show Paste.
  Widget _caption(String text, TextStyle style) {
    final content = SelectableMessage(child: Text(text, style: style));
    return widget.menu?.wrap(content) ?? content;
  }

  Widget _field(int i, PromptField field, Color ink) {
    final controller = _edits[i];
    final style = TextStyle(fontSize: 15, height: 1.4, color: ink);
    return CustomPaint(
      foregroundPainter: ReplyOutline(ink.withValues(alpha: .26)),
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: field.options == null ? 12 : 2,
        ),
        child: TextField(
          key: ValueKey(i),
          controller: controller,
          focusNode: _focus[i],
          readOnly: _sent,
          onChanged: (_) => _changed(),
          minLines: 1,
          maxLines: null,
          style: style,
          decoration: InputDecoration(
            floatingLabelBehavior: FloatingLabelBehavior.always,
            labelText: field.label,
            suffixIcon: field.options == null
                ? null
                : IconButton(
                    tooltip: '${field.label}建议',
                    onPressed: _sent ? null : () => _choose(i),
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: ink,
                      size: 21,
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints.tightFor(
              width: 44,
              height: 44,
            ),
            hintText: field.hint,
            hintMaxLines: 3,
            hintStyle: style.copyWith(color: ink.withValues(alpha: .5)),
            floatingLabelStyle: style.copyWith(
              color: ink.withValues(alpha: .72),
            ),
            border: InputBorder.none,
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final ink = DefaultTextStyle.of(context).style.color ?? context.foreground;
    final style = TextStyle(fontSize: 15, height: 1.5, color: ink);
    final secondary = OutlinedButton.styleFrom(
      foregroundColor: ink,
      backgroundColor: context.background,
      side: BorderSide(color: ink.withValues(alpha: .17)),
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      shape: const StadiumBorder(),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 9,
        children: [
          RepaintBoundary(
            child: _caption(
              _form.title,
              style.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          if (_custom)
            CustomPaint(
              foregroundPainter: ReplyOutline(ink.withValues(alpha: .3)),
              child: TextField(
                key: const ValueKey('full'),
                controller: _full,
                readOnly: _sent,
                minLines: 5,
                maxLines: null,
                style: style,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  filled: false,
                  hintText: uiLabel(context, '输入完整提示词'),
                  contentPadding: EdgeInsets.all(12),
                ),
              ),
            )
          else ...[
            if (_form.intro != null) _caption(_form.intro!, style),
            for (final (i, field) in _form.fields.indexed)
              RepaintBoundary(child: _field(i, field, ink)),
            if (_form.outro != null) _caption(_form.outro!, style),
          ],
          if (_form.prompt)
            OutlinedButton.icon(
              onPressed: _sent ? null : _switchMode,
              icon: Icon(
                _custom ? Icons.list_alt_rounded : Icons.edit_outlined,
                size: 17,
              ),
              label: Text(uiLabel(context, _custom ? '返回填空' : '完全自定义')),
              style: secondary,
            ),
          Row(
            children: [
              if (_form.prompt) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: _copy,
                    style: secondary,
                    child: Text(uiLabel(context, '复制提示词')),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: _sent || widget.chat == null ? null : _submit,
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    backgroundColor: context.foreground,
                    foregroundColor: context.background,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    uiLabel(
                      context,
                      _form.prompt
                          ? (_sent ? '已发送' : '发送')
                          : (_sent ? '已提交' : '提交给助手'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
