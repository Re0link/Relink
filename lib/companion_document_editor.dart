part of 'companion_document.dart';

class _DocumentEditor extends StatefulWidget {
  const _DocumentEditor(
    this.title,
    this.source,
    this.save, {
    required this.onClose,
  });
  final VoidCallback onClose;
  final String title, source;
  final Future<String?> Function(String) save;

  @override
  State<_DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<_DocumentEditor> {
  late final draft = TextEditingController(text: widget.source);
  final focus = FocusNode();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    focus.dispose();
    draft.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final text = draft.text;
    if (text == widget.source) {
      widget.onClose();
      return;
    }
    setState(() => busy = true);
    String? failure;
    try {
      failure = await widget.save(text);
    } catch (_) {
      failure = '保存失败，请重试';
    }
    if (!mounted) return;
    if (failure == null) {
      widget.onClose();
    } else {
      setState(() {
        busy = false;
        error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final actions = TextButton.styleFrom(
      foregroundColor: c.fg,
      minimumSize: const Size(64, 48),
      textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || busy) return;
        if (draft.text != widget.source &&
            await confirmDiscardRoleChanges(context) != true)
          return;
        if (context.mounted) widget.onClose();
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 10, 1),
            child: Row(
              children: [
                TextButton(
                  style: actions,
                  onPressed: busy ? null : widget.onClose,
                  child: Text(uiLabel(context, '取消')),
                ),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                ),
                TextButton(
                  style: actions,
                  onPressed: busy ? null : submit,
                  child: Text(uiLabel(context, '保存')),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
              child: TextField(
                controller: draft,
                focusNode: focus,
                contextMenuBuilder: roleTextMenu,
                autofocus: true,
                readOnly: busy,
                expands: true,
                maxLines: null,
                minLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(fontSize: 16, height: 1.65, color: c.fg),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                ),
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                uiLabel(context, error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          IgnorePointer(ignoring: busy, child: _WritingBar(draft, focus)),
        ],
      ),
    );
  }
}

class _WritingBar extends StatelessWidget {
  const _WritingBar(this.draft, this.focus);
  final TextEditingController draft;
  final FocusNode focus;

  static final marker = RegExp(r'^(?:#{1,6}|[-+*]|\d+\.)[ \t]+');
  static final numbered = RegExp(r'^\d+\. ');

  void edit(String action) {
    final value = draft.value;
    final text = value.text;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: text.length);
    var start = selection.start, end = selection.end;
    String replacement;
    int from, to;
    if (action.startsWith('{{')) {
      replacement = action;
      from = to = start + action.length;
    } else if (action == '*' || action == '**') {
      final content = text.substring(start, end);
      final wrapped =
          start >= action.length &&
          text.startsWith(action, start - action.length) &&
          text.startsWith(action, end);
      if (wrapped) {
        start -= action.length;
        end += action.length;
        replacement = content;
        from = start;
        to = start + content.length;
      } else {
        replacement = action + content + action;
        from = start + action.length;
        to = end + action.length;
      }
    } else {
      // Only touch the selected lines on an explicit formatting action.
      if (start < end && text[end - 1] == '\n') end--;
      start = start == 0 ? 0 : text.lastIndexOf('\n', start - 1) + 1;
      final newline = text.indexOf('\n', end);
      end = newline < 0 ? text.length : newline;
      final lines = text.substring(start, end).split('\n');
      final remove = lines.every(
        (line) =>
            action == '1. ' ? numbered.hasMatch(line) : line.startsWith(action),
      );
      replacement = [
        for (final (index, line) in lines.indexed)
          (remove
                  ? ''
                  : action == '1. '
                  ? '${index + 1}. '
                  : action) +
              line.replaceFirst(marker, ''),
      ].join('\n');
      to = start + replacement.length;
      from = selection.isCollapsed
          ? (selection.start + to - end).clamp(start, to)
          : start;
      if (selection.isCollapsed) to = from;
    }
    draft.value = value
        .replaced(TextRange(start: start, end: end), replacement)
        .copyWith(
          selection: TextSelection(
            baseOffset: selection.baseOffset <= selection.extentOffset
                ? from
                : to,
            extentOffset: selection.baseOffset <= selection.extentOffset
                ? to
                : from,
          ),
          composing: TextRange.empty,
        );
    focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    Widget tool(
      String label,
      String action,
      Widget glyph, {
      double width = 33,
    }) => Tooltip(
      message: label,
      child: InkWell(
        onTap: () => edit(action),
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: width,
          height: 46,
          child: Center(child: glyph),
        ),
      ),
    );
    Widget divider() => Container(
      height: 17,
      width: 1,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      color: c.line,
    );
    return TextFieldTapRegion(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.line, width: .6)),
        ),
        child: IconTheme(
          data: IconThemeData(size: 21, color: c.fg),
          child: DefaultTextStyle(
            style: TextStyle(
              fontSize: 13,
              color: c.fg,
              fontWeight: FontWeight.w500,
            ),
            child: Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Row(
                  children: [
                    tool('加粗', '**', const Icon(Icons.format_bold)),
                    tool('斜体', '*', const Icon(Icons.format_italic)),
                    divider(),
                    for (var level = 1; level <= 3; level++)
                      tool('$level 级标题', '#' * level + ' ', Text('H$level')),
                    divider(),
                    tool('无序列表', '- ', const Icon(Icons.format_list_bulleted)),
                    tool('有序列表', '1. ', const Icon(Icons.format_list_numbered)),
                    divider(),
                    for (final token in const ['{{user}}', '{{char}}'])
                      tool(
                        token == '{{user}}' ? '插入用户名' : '插入角色名',
                        token,
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            token,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        width: 52,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
