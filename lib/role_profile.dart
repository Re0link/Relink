import 'app_language.dart';
import 'dart:async';
import 'dart:io' show Directory, File;

import 'package:file_selector/file_selector.dart' as files;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'relink_dialog.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'workspace_location.dart';
import 'design_widgets.dart';
import 'dsh_remote.dart';
import 'lobby_tab.dart';
import 'role_catalog.dart';
import 'role_card.dart';
import 'chat.dart' show companionRolePage, discardPortraitClips;
import 'companion_chrome.dart';
import 'library_icons.dart';
import 'role_photo.dart';
import 'voice_account.dart';
import 'voice_output.dart';
import 'voice_output_widgets.dart';
import 'workspace_picker.dart';

part 'role_profile_options.dart';
part 'role_profile_voice.dart';

Widget companionVoice(
  ChatState chat,
  ChatRole role,
  Future<String?> Function(ChatRole) save,
) => _RoleVoicePage(role, chat, save);

Future<ChatRole?> openRoleProfile(
  BuildContext context,
  ChatState chat, {
  ChatRole? role,
  String initialGroup = '自建',
  Future<void> Function(ChatRole)? onChat,
  void Function(ChatRole, String)? onPortrait,
  VoidCallback? onDeleted,
}) => Navigator.of(context).push(
  pageRoute<ChatRole>(
    context,
    (_) => RoleProfile(
      chat,
      role: role,
      initialGroup: initialGroup,
      onChat: onChat,
      onPortrait: onPortrait,
      onDeleted: onDeleted,
    ),
  ),
);

class RoleProfile extends StatefulWidget {
  const RoleProfile(
    this.chat, {
    super.key,
    this.role,
    this.actionsOnly = false,
    this.initialGroup = '自建',
    this.onChat,
    this.onPortrait,
    this.onDeleted,
  });

  final ChatState chat;
  final ChatRole? role;
  final bool actionsOnly;
  final String initialGroup;
  final Future<void> Function(ChatRole)? onChat;
  final void Function(ChatRole, String)? onPortrait;
  final VoidCallback? onDeleted;

  @override
  State<RoleProfile> createState() => _RoleProfileState();
}

typedef RoleDraft = ({
  ValueListenable<RolePhoto?> photo,
  RolePhoto? Function() cover,
  Future<String?> Function(ChatRole, {RolePhoto? photo, RolePhoto? cover}) save,
  VoidCallback importCard,
  VoidCallback create,
  VoidCallback leave,
});

class _RoleProfileState extends State<RoleProfile> {
  late final _initialRole =
      widget.role ?? ChatRole('', '', category: widget.initialGroup);
  late ChatRole _role = _initialRole;
  final _photo = ValueNotifier<RolePhoto?>(null);
  RolePhoto? _cover;
  bool _deleting = false, _saving = false, _leaving = false;
  bool get _creating => widget.role == null;
  bool _importing = false, _exporting = false;
  bool get _busy =>
      _deleting || _saving || _leaving || _importing || _exporting;
  bool get _hasDraft =>
      !_role.hasSameDetails(_initialRole) ||
      _photo.value != null ||
      _cover != null;

  @override
  void dispose() {
    if (_creating && !_saving) {
      _photo.value?.evict();
      _cover?.evict();
      unawaited(discardPortraitClips(_role.clips.values));
    }
    _photo.dispose();
    super.dispose();
  }

  Future<String?> _commit(
    ChatRole next, {
    RolePhoto? photo,
    RolePhoto? cover,
  }) async {
    if (!mounted || _busy) return '正在保存，请稍后再试';
    if (_creating) {
      if (photo != null) {
        _photo.value?.evict();
        _photo.value = photo;
      }
      if (cover != null) {
        _cover?.evict();
        _cover = cover;
      }
      if (!identical(next.clips, _role.clips)) {
        unawaited(
          discardPortraitClips(
            _role.clips.values.where((p) => !next.clips.containsValue(p)),
          ),
        );
      }
      if (!_role.hasSameDetails(next)) setState(() => _role = next);
      return null;
    }
    _saving = true;
    try {
      return await widget.chat.saveRole(
        next,
        previousName: _role.name,
        preserveDescription: true,
      );
    } catch (_) {
      return '角色保存失败，请重试';
    } finally {
      _saving = false;
    }
  }

  Future<void> _change(ChatRole next) async {
    final error = await _commit(next);
    if (mounted && error != null) designNotice(context, error);
  }

  Future<void> _leave({OpenLobbyTab? destination}) async {
    if (_busy) return;
    _leaving = true;
    try {
      if (_hasDraft) {
        final discard = await confirmDiscardRoleChanges(context);
        if (discard != true) return;
      }
      if (!mounted) return;
      if (destination == null) {
        Navigator.pop(context);
      } else {
        destination.dispatch(context);
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _importCard() async {
    if (_busy || !_creating) return;
    _importing = true;
    try {
      final file = await files.openFile(
        acceptedTypeGroups: [
          files.XTypeGroup(
            label: uiLabel(context, '角色卡'),
            extensions: ['png', 'json'],
            mimeTypes: ['image/png', 'application/json'],
            uniformTypeIdentifiers: ['public.png', 'public.json'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      if (await file.length() > maxRoleCardBytes) {
        if (mounted) designNotice(context, '请选择 32 MB 以内的角色卡');
        return;
      }
      final card = await importRoleCard(
        await file.readAsBytes(),
        widget.initialGroup,
      );
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (_hasDraft &&
          !await confirmRelink(
            context,
            title: '替换当前草稿？',
            detail: '导入「${card.role.name}」会替换还没保存的角色资料。',
            action: '替换',
          ))
        return;
      if (!mounted) return;
      final next = card.role.copyWith(
        name: widget.chat.newRoleName(card.role.name),
      );
      _photo.value?.evict();
      _cover?.evict();
      unawaited(discardPortraitClips(_role.clips.values));
      setState(() {
        _role = next;
        _photo.value = card.photo;
        _cover = card.cover;
      });
    } catch (_) {
      if (mounted) designNotice(context, '无法读取角色资料，请选择原始 PNG 角色卡或角色 JSON 文件');
    } finally {
      _importing = false;
    }
  }

  Future<void> _create([String? prompt]) async {
    if (_busy) return;
    _saving = true;
    final name = widget.chat.newRoleName(_role.name);
    String? error;
    try {
      error = await widget.chat.saveRole(
        _role.copyWith(name: name),
        photo: _photo.value,
        cover: _cover,
        preserveDescription: true,
      );
    } catch (_) {
      error = '角色保存失败，请重试';
    }
    if (!mounted) return;
    if (error != null) {
      _saving = false;
      designNotice(context, error);
      return;
    }
    _finish(widget.chat.role(name), prompt);
  }

  void _finish(ChatRole role, String? prompt) {
    final onPortrait = widget.onPortrait;
    Navigator.pop(context, role);
    if (prompt != null) onPortrait?.call(role, prompt);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.actionsOnly) {
      _role = widget.role!;
      final onChat = widget.onChat;
      final more = Builder(
        builder: (ctx) => companionButton(
          ctx,
          'ellipsis',
          '更多角色操作',
          () => _openRoleOptions(this, ctx),
          circle: onChat == null,
        ),
      );
      if (onChat == null) return more;
      return companionPair(
        context,
        companionButton(
          context,
          'bubbles',
          '发消息',
          () {
            if (!_busy) onChat(_role);
          },
          circle: false,
          size: 21,
        ),
        more,
      );
    }
    if (_creating) {
      return NotificationListener<OpenLobbyTab>(
        onNotification: (request) {
          unawaited(_leave(destination: request));
          return true;
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: companionRolePage(
            widget.chat,
            _role,
            onPortrait: _create,
            draft: (
              photo: _photo,
              cover: () => _cover,
              save: _commit,
              importCard: _importCard,
              create: _create,
              leave: _leave,
            ),
          ),
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: widget.chat.customRoles,
      builder: (_, roles, _) {
        final role =
            roles.where((r) => r.name == _role.name).firstOrNull ?? _role;
        return Scaffold(
          resizeToAvoidBottomInset: false,
          body: companionRolePage(
            widget.chat,
            role,
            onPortrait: (prompt) => _finish(role, prompt),
            onSaved: (next) {
              if (mounted && _role.name != next.name)
                setState(() => _role = next);
            },
            onChat: widget.onChat == null ? null : () => widget.onChat!(role),
            onDelete: () {
              if (mounted) {
                Navigator.pop(context);
                widget.onDeleted?.call();
              }
            },
          ),
        );
      },
    );
  }
}
