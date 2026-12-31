import 'app_language.dart';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_state.dart';
import 'font_library.dart';
import 'chat_failure_ui.dart';
import 'beauty_settings.dart' show creatorBeautyPreview;
import 'plugins.dart' show openMcpDraft;
import 'rich_message_html.dart';
import 'rich_message_widgets.dart' show openInteractiveTemplatePreview;
import 'dsh_chat.dart';
import 'dsh_remote.dart';
import 'phone_choice_card.dart';
import 'controls.dart';

class CreatorReview extends StatelessWidget {
  const CreatorReview({
    super.key,
    required this.session,
    this.chat,
    this.composer,
    this.availableHeight,
  });
  final ChatState? chat;
  final DshChat? session;
  final Widget? composer;
  final double? availableHeight;

  static const _empty = AlwaysStoppedAnimation<DshJson?>(null);

  @override
  Widget build(BuildContext context) {
    final active = session;
    // Only review changes replace the input. Keep its editor, draft and
    // subscriptions mounted across requests and option taps.
    return ValueListenableBuilder<DshJson?>(
      valueListenable: session?.review ?? _empty,
      child: composer,
      builder: (context, request, composer) {
        final phone = request?['kind'] == 'phoneChoice';
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active != null && request != null)
              if (phone)
                PhoneChoiceCard(
                  key: ValueKey((active, request['id'])),
                  session: active,
                  request: request,
                  availableHeight: availableHeight,
                  onStop: chat?.stop,
                )
              else if (request['kind'] == 'approval')
                Flexible(
                  child: _ApprovalCard(
                    key: ValueKey((active, request['id'])),
                    session: active,
                    request: request,
                    availableHeight: availableHeight,
                  ),
                )
              else
                _Decision(
                  key: ValueKey((active, request['id'])),
                  session: active,
                  chat: chat,
                  request: request,
                ),
            if (composer != null)
              Visibility(
                key: const ValueKey('review-composer'),
                visible: !phone,
                maintainState: true,
                child: composer,
              ),
          ],
        );
      },
    );
  }
}

class _ApprovalCard extends StatefulWidget {
  const _ApprovalCard({
    super.key,
    required this.session,
    required this.request,
    this.availableHeight,
  });
  final DshChat session;
  final DshJson request;
  final double? availableHeight;

  @override
  State<_ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<_ApprovalCard> {
  bool _busy = false;

  Future<void> _answer(bool allow) async {
    final session = widget.session;
    final request = widget.request;
    if (!mounted || _busy || session.review.value != request) return;
    setState(() => _busy = true);
    try {
      await session.remote.answerReview(
        session.sessionId,
        request['id'] as String,
        allow,
      );
      // The next host packet removes or replaces this card. Keep both
      // actions locked between acknowledgement and that packet.
    } catch (_) {
      if (mounted && session.review.value == request) {
        setState(() => _busy = false);
        showChatError(context, '未能提交决定，请检查连接');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final tool = request['tool'] as String;
    final reason = (request['reason'] as String?)?.trim() ?? '';
    final command = request['command'] as String?;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Row(
          children: [
            const Icon(Icons.shield_outlined, color: accent, size: 19),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                uiLabel(context, '请求批准'),
                style: TextStyle(
                  color: context.foreground,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        Text(
          reason.isEmpty ? uiLabel(context, '允许这次操作？') : reason,
          style: TextStyle(
            color: context.foreground,
            height: 1.4,
            fontSize: 14,
          ),
        ),
        if (tool == 'plugin_manager')
          Text(
            uiLabel(context, '插件变更影响当前主机的所有会话，安装的代码可在工作区外运行。'),
            style: TextStyle(
              color: context.secondaryText,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: context.assistantBubble,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText(
            command == null || command.trim().isEmpty ? tool : command,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.4,
              color: context.foreground,
            ),
          ),
        ),
      ],
    );
    Widget button(bool allow) => Expanded(
      child: FilledButton(
        onPressed: _busy ? null : () => _answer(allow),
        style: FilledButton.styleFrom(
          backgroundColor: allow ? accent : context.assistantBubble,
          foregroundColor: allow ? Colors.white : context.foreground,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
        ),
        child: Text(
          uiLabel(context, allow ? '允许一次' : '拒绝'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
    );
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: context.dark ? const Color(0xff454545) : context.outline,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0e091120),
            blurRadius: 16,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          // Only the viewport depends on the IME. Keep the selectable
          // command and both actions mounted as it moves.
          Flexible(
            child: Builder(
              builder: (context) {
                final height =
                    widget.availableHeight ??
                    MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom;
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (height - 236).clamp(58.0, 214.0),
                  ),
                  child: SingleChildScrollView(primary: false, child: details),
                );
              },
            ),
          ),
          Row(spacing: 10, children: [button(false), button(true)]),
        ],
      ),
    );
  }
}

class _Decision extends StatefulWidget {
  const _Decision({
    super.key,
    required this.session,
    required this.request,
    required this.chat,
  });
  final ChatState? chat;
  final DshChat session;
  final DshJson request;

  @override
  State<_Decision> createState() => _DecisionState();
}

class _DecisionState extends State<_Decision> {
  bool _busy = false;
  PortraitChange? _portrait;

  Future<DshJson> _apply(DshChat session, DshJson request) async {
    final chat = widget.chat;
    bool active() =>
        mounted &&
        session.review.value == request &&
        chat?.canHandleCreator(session, request) == true;
    if (!active()) return {'status': 'conflict'};
    final draft = request['draft'] as DshJson;
    switch (request['tool']) {
      case 'plugin.run':
      case 'resource.import':
      case 'sticker.createFolder':
      case 'sticker.import':
      case 'sticker.rename':
      case 'sticker.move':
        return {'status': 'approved'};
      case 'mcp.add':
        final saved = await openMcpDraft(context, session.remote, {
          ...draft,
          'transport': draft['command'] == null ? 'streamable-http' : 'stdio',
        }, active);
        if (saved == null) return {'status': 'cancelled'};
        return {
          'status': 'applied',
          'name': saved,
          'tested': false,
          'message': '已保存。请在连接器测试连接，再在目标角色工具箱授权。',
        };
      case 'card.save':
        final item = await RichTemplateLibrary.of(session.remote).save(draft);
        return {'status': 'applied', 'id': item.id, 'active': item.active};
      case 'card.setEnabled':
        await session.remote.setRichCardTemplateActive(
          draft['id'] as String,
          draft['active'] as bool,
          expectedRevision: draft['expectedRevision'] as String,
        );
        return {
          'status': 'applied',
          'id': draft['id'],
          'active': draft['active'],
        };
      case 'card.preview':
        return {'status': 'previewed'};
      default:
        return chat!.applyCreator(session, request, portrait: _portrait);
    }
  }

  Future<void> _commit(DshChat session, DshJson request) async {
    final id = request['id'] as String;
    final token = await session.remote.claimCreator(session.sessionId, id);
    DshJson result;
    try {
      result = mounted
          ? await _apply(session, request)
          : {'status': 'cancelled'};
    } on DshRemoteError catch (error) {
      result = {
        'status': error.code.endsWith('/conflict') ? 'conflict' : 'unknown',
      };
    } catch (_) {
      result = {'status': 'unknown'};
    }
    await session.remote.finishCreator(
      session.sessionId,
      id,
      result,
      token: token,
    );
    if (mounted &&
        !const {
          'applied',
          'approved',
          'previewed',
          'cancelled',
        }.contains(result['status'])) {
      showChatError(
        context,
        result['message'] as String? ??
            (result['status'] == 'conflict'
                ? '原内容已变更，请重新核对'
                : '未确认保存结果，请先核对当前内容'),
      );
    }
  }

  String _summary(DshJson request) {
    final draft = request['draft'] as DshJson;
    final before = request['before'] as DshJson?;
    final changes = draft['changes'] as DshJson? ?? draft;
    if (request['tool'].toString().startsWith('font.')) {
      final fonts = widget.chat!.fonts;
      final target = draft['target'];
      final download = fontDownloads[draft['id']];
      final added = download?.name ?? draft['path']?.toString().split('/').last;
      final ui = target == 'ui' || target == 'both'
          ? added
          : fonts.name((changes['ui'] ?? before!['ui']) as String);
      final selected = target == 'both'
          ? 'inherit'
          : (changes['chat'] ?? before!['chat']) as String;
      final chat = target == 'reply' || target == 'chat'
          ? added
          : fonts.name(selected);
      final only =
          target == 'reply' ||
          target != 'chat' &&
              selected != 'inherit' &&
              (changes['repliesOnly'] ?? before!['repliesOnly']) == true;
      return [
        if (download != null) '下载 ${download.name} · ${download.size}',
        if (draft['path'] != null) '从当前工作区导入 ${draft['path']}',
        if (target == 'library')
          '仅添加到字体库'
        else ...[
          '全局界面　$ui',
          if (only) '我的消息　跟随界面',
          only ? '角色回复　$chat' : '双方聊天　$chat',
        ],
      ].join('\n');
    }
    if (request['tool'] == 'settings.patch') {
      String theme(Object? id) => Appearance.values.byName(id as String).label;
      return '应用主题从${theme(before!['theme'])}改为${theme(changes['theme'])}';
    }
    const labels = {
      'owner': '插件',
      'capability_id': '操作',
      'arguments': '参数',
      'name': '名称',
      'original': '原名称',
      'folder': '目标文件夹',
      'resourceId': '资源编号',
      'title': '名称',
      'description': '描述',
      'opening': '开场白',
      'html': '源码',
      'command': '本机命令',
      'args': '参数',
      'url': '地址',
      'sidebar': '侧栏入口',
      'icon': '图标',
      'active': '开启',
      'action': '动作',
      'timeMode': '时间显示',
      'example': '示例',
      'pendingStatus': '待处理状态',
      'fontSize': '字号',
      'lineHeight': '行距',
      'avatarSize': '头像大小',
      'letterSpacing': '字距',
      'bubbles': '气泡',
      'replyToolbar': '回复功能栏',
      'names': '显示名字',
    };
    String show(Object? v) => switch (v) {
      true => '是',
      false => '否',
      '' => '（空）',
      List _ => jsonEncode(v),
      Map _ => jsonEncode(v),
      _ => v.toString(),
    };
    return [
      if (before != null)
        (before['name'] ??
                before['title'] ??
                (before['mode'] == 'companion' ? '所有陪伴对话' : '所有助手对话'))
            as String,
      for (final entry in changes.entries)
        if (labels.containsKey(entry.key))
          [
            request['tool'].toString().startsWith('role.') &&
                    entry.key == 'description'
                ? '人设'
                : labels[entry.key],
            if (before?[entry.key] != null) '原文  ${show(before![entry.key])}',
            show(entry.value),
          ].join('\n'),
    ].join('\n\n');
  }

  Widget _portraitPreview(PortraitChange plan) {
    final bytes = plan.preview;
    final alignment = Alignment(plan.pose.x, plan.pose.y);
    final image = bytes == null
        ? null
        : Image.memory(bytes, fit: BoxFit.cover, alignment: alignment);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (image != null) ...[
          SizedBox(
            width: 128,
            height: plan.cover ? 128 / plan.role.portraitRatio : 128,
            child: plan.cover
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: image,
                  )
                : ClipOval(
                    child: plan.sprite
                        ? FractionallySizedBox(
                            widthFactor: 4,
                            heightFactor: 4,
                            alignment: Alignment.topLeft,
                            child: image,
                          )
                        : plan.file == null
                        ? image
                        : Transform.scale(
                            scale: plan.pose.zoom,
                            alignment: alignment,
                            child: image,
                          ),
                  ),
          ),
          const SizedBox(height: 12),
        ],
        Text(plan.summary, textAlign: TextAlign.center),
      ],
    );
  }

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    final session = widget.session;
    final request = widget.request;
    try {
      final tool = request['tool'] as String;
      final preview = tool == 'card.preview';
      if (tool == 'portrait.apply') {
        try {
          _portrait = await widget.chat!.preparePortrait(session, request);
        } catch (error) {
          if (!mounted || session.review.value != request) return;
          final message = error is FormatException
              ? error.message
              : error is StateError
              ? '角色形象已变更，请重新读取'
              : '无法读取角色素材';
          showChatError(context, message);
          final id = request['id'] as String;
          final token = await session.remote.claimCreator(
            session.sessionId,
            id,
          );
          await session.remote.finishCreator(session.sessionId, id, {
            'status': error is StateError ? 'conflict' : 'failed',
            'message': message,
          }, token: token);
          return;
        }
        if (!mounted || session.review.value != request) return;
      }
      final details = _portrait != null
          ? _portraitPreview(_portrait!)
          : tool == 'beauty.apply' && widget.chat != null
          ? creatorBeautyPreview(
              widget.chat!,
              (request['draft'] as DshJson)['changes'] as DshJson,
            )
          : SelectableText(_summary(request));
      final template = richHtmlSupported && (preview || tool == 'card.save')
          ? RichTemplate.read({
              'id': 'preview',
              'action': 'none',
              ...request['draft'] as DshJson,
            }, source: true)
          : null;
      final allow = await showRelinkDialog<bool>(
        context: context,
        builder: (dialog) => RelinkDialog(
          title: _titles[tool] ?? '允许这次操作？',
          content: details,
          actions: [
            if (template != null && template.style != null)
              RelinkDialogAction('预览', () async {
                await openInteractiveTemplatePreview(
                  dialog,
                  template: template,
                  style: template.style!,
                );
                if (preview && dialog.mounted) Navigator.pop(dialog, true);
              }),
            RelinkDialogAction('拒绝', () => Navigator.pop(dialog, false)),
            if (!preview)
              RelinkDialogAction(
                tool == 'mcp.add' ? '打开连接器' : '确认保存',
                () => Navigator.pop(dialog, true),
              ),
          ],
        ),
      );
      if (allow == null || !mounted || session.review.value != request) return;
      if (allow) return await _commit(session, request);
      await session.remote.answerReview(
        session.sessionId,
        request['id'] as String,
        allow,
      );
    } catch (_) {
      if (mounted) showChatError(context, '未能提交决定，请检查连接');
    } finally {
      final bytes = _portrait?.preview;
      if (bytes != null) MemoryImage(bytes).evict();
      _portrait = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    return TextButton.icon(
      onPressed: _busy ? null : _open,
      icon: const Icon(Icons.lock_outline, size: 18),
      label: Text(uiLabel(context, _titles[request['tool']] ?? '查看权限请求')),
    );
  }
}

const _titles = {
  'portrait.apply': '核对角色形象',
  'font.apply': '核对字体设置',
  'font.download': '下载字体',
  'font.import': '导入字体',
  'beauty.apply': '预览聊天美化',
  'settings.patch': '核对应用主题',
  'plugin.run': '核对插件操作',
  'resource.import': '导入资源库',
  'sticker.createFolder': '新建表情包文件夹',
  'sticker.import': '导入当前角色表情包',
  'sticker.rename': '修改表情包名称',
  'sticker.move': '移动表情包',
  'role.create': '创建角色',
  'role.patch': '核对角色修改',
  'display.patch': '核对聊天外观',
  'space.patch': '核对空间修改',
  'card.save': '核对互动卡片',
  'card.preview': '预览互动卡片',
  'card.setEnabled': '核对卡片开关',
  'mcp.add': '添加 MCP 服务器',
};
