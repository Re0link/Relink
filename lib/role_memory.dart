import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_model_picker.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice, designSheet, ChatSheetHeader;
import 'dsh_models.dart' show ModelJson;

import 'dsh_remote.dart';
import 'library_chrome.dart';
import 'library_icons.dart';
import 'model_form_ui.dart';
import 'model_identity.dart';
import 'toolbox_sheet.dart' show ToolGroupSetting;

String memoryModelLabel(ModelJson settings) =>
    (settings['model'] as ModelJson?)?['model'] as String? ?? '跟随对话模型';

Future<void> openMemorySettings(
  BuildContext context,
  ChatState chat,
  String role,
) async {
  final remote = chat.dshConnection;
  if (remote == null) {
    designNotice(context, '请先连接对话服务');
    return;
  }
  try {
    final id = chat.roleIdFor(role, bindStore: true);
    await Navigator.of(context).push(
      pageRoute<void>(
        context,
        (_) => _Settings(
          remote,
          id,
          role == chat.activeRole && !chat.workMode
              ? chat.modelSelection
              : null,
        ),
      ),
    );
  } on DshRemoteError catch (error) {
    if (context.mounted) designNotice(context, error.message);
  }
}

class _Settings extends StatefulWidget {
  const _Settings(this.remote, this.roleId, this.model);
  final DshModelSelection? model;
  final DshRemote remote;
  final String roleId;
  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  late Future<ModelJson> request = widget.remote.memorySettings(
    widget.roleId,
    modelSelection: widget.model,
  );
  bool busy = false;
  Future<void> update(ModelJson patch) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final next = await widget.remote.configureMemory(widget.roleId, {
        ...patch,
        'modelSelection': ?widget.model?.toJson(),
      });
      if (mounted) request = Future.value(next);
    } on Exception {
      if (mounted) designNotice(context, '无法保存记忆设置');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> chooseModel(ModelJson settings) async {
    final current = DshModelSelectionJson.read(settings['model']);
    final catalog = ChatModelCatalog.load(widget.remote).then(
      (data) => [
        for (final group in data.groups)
          for (final row in group.models)
            (
              route: row.route,
              title: row.name,
              provider: data.providerNames[group.id] ?? group.name,
            ),
      ],
    );
    final choice = await showModelOverlay<ModelJson>(
      context,
      (sheet) => ModelSheet(
        '整理模型',
        FutureBuilder(
          future: catalog,
          builder: (context, result) {
            final models = result.data;
            final count = models?.length ?? 0;
            return ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
              itemCount: 2 + (count == 0 ? 1 : count),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Text(
                      uiLabel(context, '开启整理后，拟人和助手对话都会把待整理的记录和长期记忆发给所选提供商。请选择支持工具调用的模型。'),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.55,
                        color: context.modelMuted,
                      ),
                    ),
                  );
                }
                if (index == 1) {
                  return ModelSheetRow(
                    leading: RpIcon(
                      'settings_chat',
                      size: 24,
                      color: context.modelText,
                    ),
                    title: '跟随对话模型',
                    selected: current == null,
                    onTap: () => Navigator.pop(sheet, {'model': null}),
                  );
                }
                if (count == 0) {
                  if (models == null && !result.hasError) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: LibrarySkeleton(
                        iconSize: 24,
                        titleWidth: 132,
                        descriptionWidth: 82,
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      uiLabel(context, result.hasError ? '无法获取模型列表' : '暂无可用模型'),
                      style: TextStyle(fontSize: 14, color: context.modelMuted),
                    ),
                  );
                }
                final row = models![index - 2];
                final (provider, model) = row.route;
                final name = row.provider;
                return ModelSheetRow(
                  title: row.title,
                  subtitle: name,
                  leading: ModelIdentityIcon(
                    provider,
                    providerName: name,
                    model: model,
                    modelName: row.title,
                    size: 24,
                  ),
                  selected:
                      current?.provider == provider && current?.model == model,
                  onTap: () => Navigator.pop(sheet, {
                    'model': {'provider': provider, 'model': model},
                  }),
                );
              },
            );
          },
        ),
      ),
      sheetHeight: .78,
    );
    if (mounted &&
        choice != null &&
        DshModelSelectionJson.read(choice['model']) != current) {
      await update(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return Scaffold(
      backgroundColor: c.page,
      body: SafeArea(
        child: Column(
          children: [
            const LibraryHeader('角色记忆'),
            Expanded(
              child: FutureBuilder(
                future: request,
                builder: (context, state) {
                  if (state.hasError)
                    return Center(
                      child: TextButton(
                        onPressed: () => setState(() {
                          request = widget.remote.memorySettings(
                            widget.roleId,
                            modelSelection: widget.model,
                          );
                        }),
                        child: Text(uiLabel(context, '重新读取设置')),
                      ),
                    );
                  if (!state.hasData)
                    return const Center(child: CircularProgressIndicator());
                  final settings = state.requireData;
                  final autoOrganize = settings['enabled'] == true;
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Material(
                        color: c.card,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            ListTile(
                              title: Text(uiLabel(context, '自动整理记忆')),
                              trailing: RelinkToggle(
                                '自动整理记忆',
                                value: autoOrganize,
                                onTap: busy
                                    ? null
                                    : () => update({'enabled': !autoOrganize}),
                              ),
                            ),
                            Divider(height: 1, indent: 16, color: c.line),
                            ListTile(
                              title: Text(uiLabel(context, '整理模型')),
                              subtitle: Text(uiLabel(context, memoryModelLabel(settings))),
                              trailing: const LibraryIcon(LibraryGlyph.chev),
                              onTap: busy ? null : () => chooseModel(settings),
                            ),
                          ],
                        ),
                      ),
                      const _Hint(
                        '压缩聊天记录时，自动更新对彼此的认识，按日期归档日常点滴。关闭后，压缩时只生成摘要，已有记忆会保留。',
                      ),
                      Material(
                        color: c.card,
                        borderRadius: BorderRadius.circular(16),
                        child: ListTile(
                          title: Text(uiLabel(context, '允许角色查阅和修改记忆')),
                          trailing: ToolGroupSetting(
                            name: 'memory',
                            label: uiLabel(context, '长期记忆'),
                            initial: settings['tools'] == true,
                            save: (key, value) => widget.remote.setToolGroup(
                              key,
                              value,
                              work: false,
                              roleId: widget.roleId,
                              modelSelection: widget.model,
                            ),
                            builder: (enabled, toggle) => RelinkToggle(
                              '允许角色查阅和修改记忆',
                              value: enabled,
                              onTap: toggle,
                            ),
                          ),
                        ),
                      ),
                      const _Hint(
                        '与工具箱里的「长期记忆」同步，只对当前角色生效。关闭后仍会带上已有的长期认知。锁定的记忆只能由你修改。',
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 20),
      child: Text(
        uiLabel(context, text),
        style: c.text(13, FontWeight.w400, c.soft).copyWith(height: 1.6),
      ),
    );
  }
}

Future<bool> organizeConversationMemory(
  BuildContext context,
  ChatState chat, {
  void Function(String? archive)? onOpen,
}) async {
  if (chat.workMode) {
    designNotice(context, '创造记录不参与聊天记忆整理');
    return false;
  }
  final row = chat.current;
  final session = row?.dshSession;
  final remote = chat.dshConnection;
  if (remote == null || session == null || row?.dshOrigin != chat.dshOrigin) {
    designNotice(context, '先在这段对话里聊几句吧');
    return false;
  }
  if (chat.reply != null ||
      chat.rewritingDsh ||
      chat.companionReplyQueuedFor(row)) {
    designNotice(context, '请等当前回复结束');
    return false;
  }
  bool current() =>
      identical(remote, chat.dshConnection) &&
      chat.current?.dshSession == session &&
      chat.dshOrigin == row?.dshOrigin;
  final nodes = chat.officialChat(session)?.nodes;
  String? latestInput;
  if (nodes != null) {
    for (final key in nodes.order.value.reversed) {
      final input = nodes.row(key).value;
      if (input?.kind != 'user') continue;
      latestInput = input!.inputRequestId;
      break;
    }
  }
  if (latestInput == null) {
    final input = row!.messages.reversed.where((m) => m.user).firstOrNull;
    latestInput = input?.batch ?? input?.id;
  }
  final String roleId;
  try {
    roleId = chat.roleIdFor(row!.role, bindStore: true);
  } on DshRemoteError catch (error) {
    designNotice(context, error.message);
    return false;
  }
  final settings = remote.memorySettings(roleId);
  final accepted = await showRelinkDialog<bool>(
    context: context,
    builder: (context) => FutureBuilder(
      future: settings,
      builder: (context, state) => RelinkDialog(
        title: '整理记忆？',
        detail: state.hasError
            ? '无法读取记忆设置'
            : state.hasData
            ? '会将这段聊天和长期记忆发给整理模型（${memoryModelLabel(state.requireData)}），更新对彼此的认识、日常点滴和摘要。原聊天记录会保留，可能产生模型费用。'
            : null,
        content: state.connectionState == ConnectionState.waiting
            ? const LinearProgressIndicator()
            : null,
        actions: [
          RelinkDialogAction('取消', () => Navigator.pop(context)),
          if (state.hasData)
            RelinkDialogAction('开始整理', () => Navigator.pop(context, true)),
        ],
      ),
    ),
  );
  if (accepted != true || !context.mounted || !current()) return false;
  // Live compaction events already drive the portrait. No route, timer or
  // transcript row is needed while this request is pending.
  final Map<String, Object?> result;
  try {
    result = await remote.organizeMemory(
      session,
      DateTime.now().microsecondsSinceEpoch.toString(),
      latestInput,
      roleId,
      roleName: row.role,
      userName: chat.profile.value.displayName,
    );
  } on Exception catch (error) {
    if (context.mounted && current()) {
      designNotice(
        context,
        error is DshRemoteError ? error.message : '无法确认整理结果，请检查连接',
      );
    }
    return false;
  }
  if (!context.mounted || !current()) return false;
  final saved = result['organized'] == true;
  final changes = result['changes'] as int? ?? 0;
  final moments = result['moments'] as int? ?? 0;
  final message = !saved
      ? '只生成了摘要，模型未提交长期记忆'
      : changes == 0 && moments == 0
      ? '整理完成，没有新的认知或日常点滴'
      : [
          if (changes > 0) '更新 $changes 段认知',
          if (moments > 0) '归档 $moments 条日常点滴',
        ].join('，');
  if (saved && onOpen != null && (changes > 0 || moments > 0)) {
    final archive = changes == 0 ? result['day'] as String? ?? '' : null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(uiLabel(context, message)),
          behavior: SnackBarBehavior.floating,
          shape: const StadiumBorder(),
          action: SnackBarAction(
            label: uiLabel(context, '查看'),
            onPressed: () {
              if (context.mounted && current()) onOpen(archive);
            },
          ),
        ),
      );
  } else {
    designNotice(context, message);
  }
  return saved;
}

Future<String?> showMemoryCommands(BuildContext context) =>
    designSheet<String>(context, (ctx) {
      final c = LibraryColors(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ChatSheetHeader('指令'),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Column(
                children: [
                  for (final (label, key) in const [
                    ('整理记忆', '/compact'),
                    ('模型', '/model'),
                    ('权限', '/permission'),
                    ('下载日志', '/export'),
                  ]) ...[
                    if (key != '/compact') Divider(height: 1, color: c.line),
                    LibraryPress(
                      onTap: () => Navigator.pop(ctx, key),
                      pressedOpacity: .55,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                uiLabel(context, label),
                                style: c.text(16, FontWeight.w500),
                              ),
                            ),
                            Text(
                              key,
                              style: c.text(14, FontWeight.w400, c.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }, horizontalInset: 0);
