part of 'interactive_cards.dart';

const _blankHtml = '''<article style="padding: 16px">
  <strong>{{title}}</strong>
  <p>{{note}}</p>
</article>''';

class _InteractiveTemplateEditor extends StatefulWidget {
  const _InteractiveTemplateEditor({
    required this.library,
    this.template,
    this.imported,
  });

  final RichTemplateLibrary library;
  final RichTemplate? template;
  final ({
    String name,
    String description,
    String html,
    RichCardAction action,
    String pendingStatus,
  })?
  imported;

  @override
  State<_InteractiveTemplateEditor> createState() =>
      _InteractiveTemplateEditorState();
}

class _InteractiveTemplateEditorState
    extends State<_InteractiveTemplateEditor> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _html = TextEditingController();
  final _pendingStatus = TextEditingController();
  bool _previewing = false;
  String? _checkedSource;
  bool _validSource = false;
  bool _loading = false;
  bool _failed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final imported = widget.imported;
    final template = widget.template;
    if (imported != null) {
      _name.text = imported.name;
      _description.text = imported.description;
      _html.text = imported.html;
      _pendingStatus.text = imported.pendingStatus;
    } else if (template != null) {
      _name.text = template.name;
      _description.text = template.description;
      _pendingStatus.text = template.pendingStatus;
      if (template.style case final style?) {
        _html.text = style.html;
      } else {
        unawaited(_load(template.id));
      }
    } else {
      _html.text = _blankHtml;
    }
  }

  Future<void> _load(String id) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final loaded = await widget.library.load(id);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = loaded?.style == null;
      if (loaded?.style case final style?) {
        _html.text = style.html;
      }
    });
  }

  // Validate up to 256 KB only on preview/save. Typing must never run the HTML.
  RichCardStyle? _style() {
    final source = _html.text;
    if (_checkedSource != source) {
      _checkedSource = source;
      _validSource =
          source.length <= maxRichHtmlBytes &&
          source.trim().isNotEmpty &&
          utf8.encode(source).length <= maxRichHtmlBytes;
    }
    if (!_validSource) {
      designNotice(context, '请输入 HTML，最多 256 KB');
    } else {
      return (html: source);
    }
    return null;
  }

  RichTemplate _draft(RichCardStyle style) => RichTemplate(
    id: widget.template?.id ?? '',
    name: _name.text.trim(),
    description: _description.text.trim(),
    example: widget.template?.example ?? '',
    style: style,
    action:
        widget.template?.action ??
        widget.imported?.action ??
        RichCardAction.none,
    pendingStatus: _pendingStatus.text.trim(),
  );

  Future<void> _preview() async {
    final style = _style();
    if (style == null || !richHtmlSupported || _previewing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _previewing = true;
    try {
      await openInteractiveTemplatePreview(
        context,
        template: _draft(style),
        style: style,
        status: _pendingStatus.text.trim(),
      );
    } finally {
      _previewing = false;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final style = _style();
    if (style == null) return;
    final draft = _draft(style);
    if (draft.name.isEmpty) {
      designNotice(context, '请输入模板名称');
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await widget.library.save({
        if (widget.template case final original?) 'id': original.id,
        'name': draft.name,
        'description': draft.description,
        'html': style.html,
        if (widget.imported case final imported?
            when imported.action != RichCardAction.none)
          'action': imported.action.id,
        'pendingStatus': draft.pendingStatus,
      });
      if (mounted) Navigator.pop(context, saved);
    } on DshRemoteError catch (error) {
      if (mounted) designNotice(context, error.message);
    } on Exception {
      if (mounted) designNotice(context, '无法保存卡片模板');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    for (final field in [_name, _description, _html, _pendingStatus]) {
      field.dispose();
    }
    super.dispose();
  }

  Widget _field(
    LibraryColors c,
    String label,
    TextEditingController controller,
    int limit,
    String hint,
  ) => Row(
    children: [
      SizedBox(
        width: 96,
        child: Text(uiLabel(context, label), style: c.text(14, FontWeight.w500)),
      ),
      Expanded(
        child: TextField(
          controller: controller,
          maxLength: limit,
          textInputAction: TextInputAction.next,
          style: c.text(14, FontWeight.w400),
          decoration: InputDecoration(
            hintText: uiLabel(context, hint),
            hintStyle: c.text(14, FontWeight.w400, c.muted),
            counterText: '',
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 15),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
      ),
    ],
  );

  Widget _editor(LibraryColors c) {
    final code = ColoredBox(
      color: c.card,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 14, end: 6),
            child: Row(
              children: [
                LibraryIcon(LibraryGlyph.code, size: 18, color: c.soft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'HTML / CSS / JavaScript',
                    style: c.text(13, FontWeight.w500, c.soft),
                  ),
                ),
                if (richHtmlSupported)
                  TextButton(
                    onPressed: _preview,
                    child: Text(uiLabel(context, '实时预览'), style: c.text(14, FontWeight.w600)),
                  )
                else
                  const SizedBox(height: 48),
              ],
            ),
          ),
          Divider(height: 1, thickness: .5, color: c.line),
          Expanded(
            child: TextField(
              controller: _html,
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              autocorrect: false,
              enableSuggestions: true,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              style: c
                  .text(14, FontWeight.w400)
                  .copyWith(fontFamily: 'monospace', height: 1.55),
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.all(14),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Container(
            margin: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: c.panel(18),
            child: Column(
              children: [
                _field(c, '模板名称', _name, 32, '给卡片起个名字'),
                Divider(height: 1, thickness: .5, color: c.line),
                _field(c, '什么时候发', _description, 120, '告诉角色何时使用'),
                Divider(height: 1, thickness: .5, color: c.line),
                _field(c, '准备时显示', _pendingStatus, 48, '选填'),
              ],
            ),
          ),
        ),
        // A short viewport can scroll the metadata away instead of squeezing
        // the editor. Keep the same field (and selection) across inset changes.
        SliverLayoutBuilder(
          builder: (_, constraints) => SliverToBoxAdapter(
            child: SizedBox(
              height:
                  (constraints.viewportMainAxisExtent -
                          constraints.precedingScrollExtent)
                      .clamp(264.0, double.infinity),
              child: code,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    return Scaffold(
      backgroundColor: c.page,
      body: SafeArea(
        child: Column(
          children: [
            LibraryHeader(
              widget.template == null ? '新建模板' : '编辑模板',
              actions: [
                TextButton(
                  onPressed: _loading || _failed || _saving ? null : _save,
                  child: Text(
                    '保存',
                    style: c.text(
                      14,
                      FontWeight.w600,
                      _saving ? c.muted : c.ink,
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _failed
                  ? Center(
                      child: TextButton(
                        onPressed: () => _load(widget.template!.id),
                        child: Text(uiLabel(context, '无法读取模板 · 重试')),
                      ),
                    )
                  : _editor(c),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _redPacketTrial(
  BuildContext context,
  ChatState chat,
  RichTemplate template,
  ValueNotifier<DateTime?> claimed,
) async {
  final role = _trialPartner(chat);
  final name = role?.name ?? appDisplayName;
  final avatar = _CardPartnerAvatar(chat, role, 26, radius: 6);
  if (claimed.value == null) {
    final opened = await showRedPacketEnvelope(
      context,
      senderName: name,
      senderAvatar: avatar,
      blessing: template.example,
    );
    if (!opened || !context.mounted) return;
    claimed.value = DateTime.now();
  }
  await showRedPacketReceipt(
    context,
    senderName: name,
    senderAvatar: avatar,
    recipientAvatar: _CardAvatar(chat, 38, radius: 8),
    blessing: template.example,
    amount: _trialPacketAmount,
    receivedAt: claimed.value,
  );
}
