part of 'role_profile.dart';

Future<void> _openRoleOptions(
  _RoleProfileState profile,
  BuildContext anchor,
) async {
  if (profile._busy) return;
  final selected = await companionMenu(anchor, const [
    ('share', 'share', '分享角色'),
    ('download', 'download', '下载角色卡'),
    ('group', 'folder', '分组'),
    ('delete', 'trash', '删除角色'),
  ]);
  if (!profile.mounted || profile._busy) return;
  switch (selected) {
    case 'share':
      await _exportRole(profile);
    case 'download':
      await _exportRole(profile, download: true);
    case 'group':
      await _selectRoleGroup(profile);
    case 'delete':
      await _deleteRole(profile);
  }
}

Future<void> _selectRoleGroup(_RoleProfileState profile) async {
  final groups = profile.widget.chat.roleGroups.value;
  final group = await companionSheet<String>(
    profile.context,
    '分组',
    Builder(
      builder: (context) => companionGroup(context, [
        for (final group in [...groups, ''])
          Semantics(
            selected: profile._role.category == group,
            child: companionRow(
              group.isEmpty ? '未分组' : group,
              '',
              (_) => Navigator.pop(context, group),
              customLabel: group.isNotEmpty,
              trailing: profile._role.category == group
                  ? companionIcon('check', 16, CompanionColors(context).fg)
                  : null,
            ),
          ),
      ]),
    ),
  );
  if (group != null && profile.mounted && group != profile._role.category) {
    await profile._change(profile._role.copyWith(category: group));
  }
}

Future<void> openCompanionWorkspace(
  BuildContext context,
  ChatState chat,
  ChatRole role,
) async {
  final next = await chooseWorkspace(
    context,
    current: WorkspaceLocation.decode(role.residence),
  );
  if (next == null || !context.mounted) return;
  try {
    await next.workingDirectory();
    if (!context.mounted) return;
    final error = await chat.saveRole(
      chat.role(role.name).copyWith(residence: next.encode()),
      previousName: role.name,
    );
    if (context.mounted && error != null) designNotice(context, error);
  } catch (_) {
    if (context.mounted) designNotice(context, '无法打开工作区');
  }
}

Future<bool> _downloadRoleCard(Uint8List contents, String name) async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    // The existing document picker streams the original PNG on its file
    // worker. An image-library re-encode would strip the character data.
    final temp = await Directory.systemTemp.createTemp('relink-card-');
    final file = File('${temp.path}/card.png');
    try {
      await file.writeAsBytes(contents);
      return await workspaceChannel.invokeMethod<bool>('exportResource', {
            'path': file.path,
            'name': name,
            'mime': 'image/png',
          }) ==
          true;
    } finally {
      if (await file.exists()) await file.delete();
      await temp.delete();
    }
  }
  final location = await files.getSaveLocation(suggestedName: name);
  if (location == null) return false;
  await File(location.path).writeAsBytes(contents);
  return true;
}

Future<void> _exportRole(
  _RoleProfileState profile, {
  bool download = false,
}) async {
  if (profile._busy) return;
  profile._exporting = true;
  final role = profile._role;
  try {
    final avatar = profile.widget.chat.rolePhoto(role.name).value;
    final cover = profile.widget.chat.roleCover(role.name).value;
    final contents = await exportRoleCard(role, avatar, cover);
    if (!profile.mounted) return;
    final safeName = role.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .characters
        .take(48)
        .toString();
    final name = '$safeName.png';
    if (download && defaultTargetPlatform != TargetPlatform.iOS) {
      final saved = await _downloadRoleCard(contents, name);
      if (profile.mounted && saved) designNotice(profile.context, '角色卡已保存');
      return;
    }
    final box = profile.context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(contents, mimeType: 'image/png')],
        fileNameOverrides: [name],
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  } catch (_) {
    if (profile.mounted) designNotice(profile.context, '角色导出失败，请重试');
  } finally {
    profile._exporting = false;
  }
}

Future<void> _deleteRole(_RoleProfileState profile) async {
  final name = profile._role.name;
  final confirmed = await confirmRelink(
    profile.context,
    title: '删除角色？',
    detail: '「$name」的头像、封面、对话、长期记忆、日常点滴和默认工作区都会删除。自行选择的目录会保留。',
    action: '删除',
    destructive: true,
  );
  if (!profile.mounted || confirmed != true) return;
  profile._deleting = true;
  try {
    await profile.widget.chat.deleteRole(name);
    if (profile.mounted) {
      profile.widget.onDeleted?.call();
    }
  } catch (error) {
    if (profile.mounted)
      designNotice(
        profile.context,
        error is DshRemoteError ? error.message : '角色删除失败，请重试',
      );
  } finally {
    profile._deleting = false;
  }
}
