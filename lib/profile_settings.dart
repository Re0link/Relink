import 'app_language.dart';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

import 'avatar_crop.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'user_profile.dart';

class ProfileSettingsPage extends StatefulWidget {
  const ProfileSettingsPage(this.chat, {super.key});

  final ChatState chat;

  @override
  State<ProfileSettingsPage> createState() => _ProfileSettingsPageState();
}

class _ProfileSettingsPageState extends State<ProfileSettingsPage> {
  late UserProfile _saved = widget.chat.profile.value;
  late final _fullName = TextEditingController(text: _saved.fullName);
  late final _gender = TextEditingController(text: _saved.gender);
  late final _persona = TextEditingController(text: _saved.persona);
  late Uint8List? _photo = _saved.photo;
  final _dirty = ValueNotifier(false);
  bool _picking = false, _saving = false;

  // Selection moves never change the draft. Compare only on text or photo
  // changes, and trim the potentially long persona once at save time.
  void _readDirty() {
    _dirty.value =
        _fullName.text != _saved.fullName ||
        _gender.text != _saved.gender ||
        _persona.text != _saved.persona ||
        !identical(_photo, _saved.photo);
  }

  Future<void> _pick() async {
    if (_picking || _saving) return;
    _picking = true;
    try {
      final cropped = await pickCroppedAvatar(
        context,
        routeName: '/profile/avatar/crop',
      );
      if (cropped != null && mounted) {
        final discarded = _photo;
        setState(() => _photo = cropped);
        _evictDraft(discarded);
        _readDirty();
      }
    } finally {
      _picking = false;
    }
  }

  Future<void> _save() async {
    if (_saving || !_dirty.value) return;
    setState(() => _saving = true);
    try {
      final value = UserProfile(
        fullName: _fullName.text.trim(),
        gender: _gender.text.trim(),
        persona: _persona.text.trim(),
        photo: _photo,
      );
      await widget.chat.saveProfile(value);
      if (mounted) {
        _saved = value;
        if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        designNotice(context, '个人资料保存失败');
      }
    }
  }

  void _evictDraft(Uint8List? bytes) {
    if (!identical(bytes, _saved.photo)) UserProfile.evictPhoto(bytes);
  }

  @override
  void dispose() {
    _evictDraft(_photo);
    _fullName.dispose();
    _gender.dispose();
    _persona.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.settings,
    body: SafeArea(
      child: Column(
        children: [
          DesignHeader(
            title: Text(uiLabel(context, '个人资料')),
            leading: RoundAction(
              'back',
              '返回',
              () => Navigator.maybePop(context),
              style: RoundStyle.floating,
              iconSize: 20,
            ),
            trailing: ValueListenableBuilder(
              valueListenable: _dirty,
              builder: (context, dirty, _) => ProfileSaveButton(
                onPressed: dirty && !_saving ? _save : null,
              ),
            ),
            sidePadding: 12,
            titleSize: 19,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Column(
                  spacing: 12,
                  children: [
                    Semantics(
                      label: uiLabel(context, '头像'),
                      child: RoleAvatar(
                        name: _saved.displayName,
                        size: 96,
                        imageProvider: UserProfile(photo: _photo).image,
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _saving ? null : _pick,
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        side: BorderSide(color: context.outline),
                        foregroundColor: context.foreground,
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: Text(uiLabel(context, '编辑头像')),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                SettingsRows([
                  _ProfileField(
                    label: uiLabel(context, '名字'),
                    controller: _fullName,
                    hint: uiLabel(context, UserProfile.defaultDisplayName),
                    enabled: !_saving,
                    onChanged: (_) => _readDirty(),
                  ),
                  _ProfileField(
                    label: uiLabel(context, '性别'),
                    controller: _gender,
                    enabled: !_saving,
                    onChanged: (_) => _readDirty(),
                  ),
                ]),
                const SizedBox(height: 24),
                SettingsRows([
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Text(
                          uiLabel(context, '个人设定'),
                          style: TextStyle(
                            fontSize: 15,
                            color: context.secondaryText,
                          ),
                        ),
                        Semantics(
                          label: uiLabel(context, '个人设定'),
                          child: TextField(
                            controller: _persona,
                            enabled: !_saving,
                            onChanged: (_) => _readDirty(),
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            minLines: 4,
                            maxLines: 8,
                            style: const TextStyle(fontSize: 16, height: 1.5),
                            decoration: InputDecoration.collapsed(
                              hintText: uiLabel(context, '希望 AI 了解你的哪些事？'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _ProfileField extends StatelessWidget {
  const _ProfileField({
    required this.label,
    this.hint,
    required this.controller,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final String? hint;
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
    child: Row(
      spacing: 12,
      children: [
        SizedBox(
          width: 44,
          child: Text(
            uiLabel(context, label),
            style: TextStyle(fontSize: 15, color: context.secondaryText),
          ),
        ),
        Expanded(
          child: Semantics(
            label: uiLabel(context, label),
            child: TextField(
              controller: controller,
              enabled: enabled,
              maxLength: 48,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onChanged: onChanged,
              decoration: InputDecoration(
                hintText: uiOptional(context, hint),
                hintStyle: TextStyle(color: context.subtle),
                counterText: '',
                border: InputBorder.none,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
