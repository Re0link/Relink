part of 'chat.dart';

Future<void> _avatarMenu(BuildContext context, _CompanionStage stage) async {
  final action = await companionMenu(context, [
    ('avatar', 'circleUser', '更换虚拟形象'),
    ('name', 'textFormat', '编辑名称'),
  ], pencil: true);
  if (!context.mounted) return;
  if (action == 'name')
    await _editIdentity(context, stage);
  else if (action == 'avatar') {
    final prompt = await Navigator.of(
      context,
    ).push(libraryRoute<String>(context, (_) => _AvatarEditor(stage)));
    if (context.mounted && prompt != null) stage.onPortrait(prompt);
  }
}

Future<void> _editIdentity(BuildContext context, _CompanionStage stage) =>
    showRelinkDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => KeyboardAnchoredDialog(
        anchor: const Alignment(0, -.24),
        margin: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
        child: _RoleNameDialog(stage),
      ),
    );

class _RoleNameDialog extends StatefulWidget {
  const _RoleNameDialog(this.stage);
  final _CompanionStage stage;

  @override
  State<_RoleNameDialog> createState() => _RoleNameDialogState();
}

class _RoleNameDialogState extends State<_RoleNameDialog> {
  late final _input = TextEditingController(text: widget.stage.role.name);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _input.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入角色名称');
      return;
    }
    _saving = true;
    final stage = widget.stage;
    try {
      final error = await stage.save(stage.role.copyWith(name: name));
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (error == null) {
        Navigator.pop(context);
      } else {
        setState(() => _error = error);
      }
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return RelinkDialog(
      title: '编辑名称',
      anchored: true,
      content: TextFormField(
        controller: _input,
        autofocus: true,
        contextMenuBuilder: (context, field) =>
            roleTextMenu(context, field, variables: false),
        forceErrorText: _error == null ? null : uiLabel(context, _error!),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _save(),
        style: TextStyle(color: c.fg, fontSize: 16, height: 1.4),
        decoration: InputDecoration(
          hintText: uiLabel(context, '名称'),
          hintStyle: TextStyle(color: c.muted),
          filled: true,
          fillColor: c.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      actions: [
        RelinkDialogAction('取消', () => Navigator.pop(context)),
        RelinkDialogAction('保存', _save),
      ],
    );
  }
}
