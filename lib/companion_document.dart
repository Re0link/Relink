import 'app_language.dart';
import 'dart:io';
import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'relink_dialog.dart';
import 'chat_state.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'design_widgets.dart';
import 'dsh_remote.dart';
import 'role_catalog.dart';

part 'companion_document_editor.dart';

Future<void> openMemoryDay(
  BuildContext context,
  ChatState chat,
  DshRemote? remote,
  String roleId,
  String path,
) async {
  if (remote == null || remote != chat.dshConnection) {
    designNotice(context, '连接对话后可查看日常点滴');
    return;
  }
  try {
    final data = await remote.memoryArchive(roleId, path);
    if (!context.mounted ||
        remote != chat.dshConnection ||
        ModalRoute.of(context)?.isCurrent == false)
      return;
    final day = int.parse(path.split('/').last.split('.').first);
    await openDocumentPreview(context, '$day日.md', data['text'] as String);
  } on Exception {
    if (context.mounted) designNotice(context, '日常点滴读取失败');
  }
}

enum CompanionDocument {
  persona('人设'),
  opening('开场白'),
  memory('记忆');

  const CompanionDocument(this.title);
  final String title;
}

Future<void> openCompanionDocument(
  BuildContext context,
  ChatState chat,
  ChatRole role, {
  CompanionDocument kind = CompanionDocument.persona,
  Future<String?> Function(String)? saveDraft,
}) => _openDocument(
  context,
  _Document((chat: chat, role: role), kind, saveDraft),
);

Future<void> openDocumentPreview(
  BuildContext context,
  String name,
  String text,
) => _openDocument(context, _Document.preview((name: name, text: text)));

Future<void> _openDocument(BuildContext context, _Document document) async {
  final speed = Duration(milliseconds: context.reducedMotion ? 0 : 340);
  await Navigator.push(
    context,
    PageRouteBuilder<void>(
      transitionDuration: speed,
      reverseTransitionDuration: speed,
      pageBuilder: (_, _, _) => document,
      transitionsBuilder: (_, a, _, child) => SlideTransition(
        position: a
            .drive(CurveTween(curve: companionEase))
            .drive(Tween(begin: const Offset(1.02, 0), end: Offset.zero)),
        child: FadeTransition(
          opacity: a.drive(
            CurveTween(curve: const Interval(0, .71, curve: Curves.ease)),
          ),
          child: child,
        ),
      ),
    ),
  );
}

typedef _Json = Map<String, Object?>;
String memoryMarkdown(List entries) {
  final pages = <(String, int), List<String>>{};
  for (final row in entries.cast<_Json>()) {
    final key = (row['section'] as String, row['page'] as int? ?? 0);
    (pages[key] ??= []).add(row['text'] as String);
  }
  final lines = <String>[];
  for (final section in const ['关于我', '关于你']) {
    final numbers = <int>{
      0,
      for (final key in pages.keys)
        if (key.$1 == section) key.$2,
    }.toList()..sort();
    for (final page in numbers) {
      lines.add(page == 0 ? '## $section' : '## $section · ${page + 1}');
      final paragraphs = pages[(section, page)];
      if (paragraphs != null) lines.add(paragraphs.join('\n'));
    }
  }
  return lines.join('\n\n');
}

List<_Json> memoryPages(String source) {
  final pages = <(String, int), List<String>>{};
  var key = ('关于你', 0);
  final header = RegExp(r'^## (关于我|关于你)(?: · (\d+))?$');
  for (final raw in source.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line == '# MEMORY.md') continue;
    final heading = header.firstMatch(line);
    if (heading != null) {
      key = (heading[1]!, int.parse(heading[2] ?? '1') - 1);
      continue;
    }
    (pages[key] ??= []).add(line);
  }
  return [
    for (final entry in pages.entries)
      {
        'section': entry.key.$1,
        'page': entry.key.$2,
        'text': entry.value.join('\n'),
      },
  ];
}

class _Document extends StatefulWidget {
  const _Document(this.owner, this.kind, this.saveDraft) : preview = null;
  const _Document.preview(this.preview)
    : owner = null,
      kind = null,
      saveDraft = null;
  final ({ChatState chat, ChatRole role})? owner;
  final Future<String?> Function(String)? saveDraft;
  final ({String name, String text})? preview;
  final CompanionDocument? kind;
  bool get memory => kind == CompanionDocument.memory;
  bool get opening => kind == CompanionDocument.opening;
  @override
  State<_Document> createState() => _DocumentState();
}

class _DocumentState extends State<_Document> {
  String get title => widget.preview?.name ?? widget.kind!.title;
  String get name =>
      widget.preview?.name ?? (widget.memory ? 'MEMORY.md' : '$title.md');
  String roleText(ChatRole role) =>
      widget.opening ? role.opening : role.description;
  late final remote = widget.owner!.chat.dshConnection;
  late final roleId = widget.owner!.chat.roleIdFor(widget.owner!.role.name);
  String? source;
  int revision = 0;
  bool busy = false;
  late bool editing = widget.saveDraft != null;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (!widget.memory) {
      source = widget.preview?.text ?? roleText(widget.owner!.role);
      return;
    }
    final connection = remote;
    if (connection == null) {
      error = '连接对话后可查看长期记忆';
      return;
    }
    try {
      final core = await connection.memoryCore(roleId);
      if (!mounted) return;
      setState(() {
        source = memoryMarkdown(core['entries'] as List);
        revision = core['revision'] as int;
      });
    } catch (_) {
      if (mounted && source == null) setState(() => error = '记忆读取失败');
    }
  }

  Future<String?> save(String next) async {
    final owner = widget.owner;
    if (owner == null) return '只读文件';
    if (busy) return '正在保存';
    if (next == source) return null;
    setState(() => busy = true);
    try {
      final (:chat, :role) = owner;
      if (chat.activeRole != role.name &&
          !chat.roles.any((r) => r.name == role.name))
        throw const DshRemoteError('role', '当前角色已变化');
      if (widget.memory) {
        if (chat.roleIdFor(role.name, bindStore: true) != roleId ||
            chat.dshConnection != remote)
          throw const DshRemoteError('role', '当前角色或连接已变化');
        final result = await remote!.saveMemoryDocument(
          roleId,
          revision,
          memoryPages(next),
        );
        source = memoryMarkdown(result['entries'] as List);
        revision = result['revision'] as int;
      } else {
        final current = chat.role(role.name);
        if (roleText(current) != source)
          throw DshRemoteError('conflict', '$title已变化，请重新打开');
        final failure = await chat.saveRole(
          widget.opening
              ? current.copyWith(opening: next)
              : current.copyWith(description: next),
          previousName: current.name,
          preserveDescription: true,
        );
        if (failure != null) throw DshRemoteError('save', failure);
        source = next;
      }
      TouchCue.success.play();
      return null;
    } catch (e) {
      TouchCue.error.play();
      return e is DshRemoteError ? e.message : '保存失败，原内容已保留';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> more(BuildContext anchor) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final y = box.localToGlobal(Offset(0, box.size.height)).dy + 11;
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: uiLabel(anchor, '关闭菜单'),
      barrierColor: Colors.transparent,
      transitionDuration: Duration(
        milliseconds: context.reducedMotion ? 0 : 210,
      ),
      pageBuilder: (context, _, _) => Stack(
        children: [
          Positioned(
            top: y,
            right: 16,
            width: 180,
            child: _FileMenu(readOnly: widget.preview != null),
          ),
        ],
      ),
      transitionBuilder: (context, a, _, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          alignment: Alignment.topRight,
          scale: a
              .drive(CurveTween(curve: companionEase))
              .drive(Tween(begin: .82, end: 1)),
          child: child,
        ),
      ),
    );
    if (!mounted || result == null) return;
    final text = source!;
    try {
      switch (result) {
        case 'copy':
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) designNotice(context, '已复制');
        case 'share':
          if (text.isNotEmpty)
            await SharePlus.instance.share(
              ShareParams(text: text, subject: name),
            );
        case 'download':
          final mime = switch (name.split('.').last.toLowerCase()) {
            'md' || 'markdown' => 'text/markdown',
            'json' => 'application/json',
            _ => 'text/plain',
          };
          if (Platform.isAndroid) {
            await companionPlatform.invokeMethod<bool>('exportMarkdown', {
              'text': text,
              'name': name,
              'mime': mime,
            });
          } else if (Platform.isIOS) {
            await SharePlus.instance.share(
              ShareParams(
                files: [
                  XFile.fromData(
                    Uint8List.fromList(const Utf8Encoder().convert(text)),
                    mimeType: mime,
                  ),
                ],
                fileNameOverrides: [name],
              ),
            );
          } else {
            final dest = await getSaveLocation(suggestedName: name);
            if (dest != null) await File(dest.path).writeAsString(text);
          }
        case 'trash':
          final clear = await confirmRelink(
            context,
            title: '清空$title？',
            action: '清空',
            destructive: true,
          );
          if (clear == true && mounted) {
            final failure = await save('');
            if (mounted && failure != null) designNotice(context, failure);
          }
      }
    } catch (_) {
      if (mounted) designNotice(context, '操作未完成');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final data = source;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          // Scaffold handles keyboard insets without rebuilding the editor.
          child: editing && data != null
              ? _DocumentEditor(
                  title,
                  data,
                  widget.saveDraft ?? save,
                  onClose: () {
                    if (widget.saveDraft != null) {
                      Navigator.pop(context);
                    } else {
                      setState(() => editing = false);
                    }
                  },
                )
              : _reader(context, c, data),
        ),
      ),
    );
  }

  Widget _reader(BuildContext context, CompanionColors c, String? data) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 5, 16, 1),
          child: SizedBox(
            height: 48,
            child: NavigationToolbar(
              middleSpacing: 4,
              leading: SizedBox(
                width: widget.preview == null && data != null ? 102 : 48,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: companionButton(
                    context,
                    'back',
                    '返回',
                    () => Navigator.maybePop(context),
                  ),
                ),
              ),
              middle: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: c.fg,
                  letterSpacing: -.165,
                ),
              ),
              trailing: busy
                  ? const Center(
                      widthFactor: 1,
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : data == null
                  ? null
                  : Builder(
                      builder: (anchor) {
                        final menu = companionButton(
                          context,
                          'ellipsis',
                          '更多操作',
                          () => more(anchor),
                          circle: widget.preview != null,
                          size: widget.preview == null ? 20 : 24,
                        );
                        if (widget.preview != null) return menu;
                        return companionPair(
                          context,
                          companionButton(
                            context,
                            'compose',
                            '编辑文件',
                            () => setState(() => editing = true),
                            circle: false,
                            size: 20,
                          ),
                          menu,
                        );
                      },
                    ),
            ),
          ),
        ),
        Expanded(
          child: data == null
              ? Center(
                  child: error == null
                      ? const CircularProgressIndicator()
                      : Text(uiLabel(context, error!)),
                )
              : SingleChildScrollView(
                  key: const PageStorageKey('document-body'),
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 42),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.memory)
                        Container(
                          margin: const EdgeInsets.only(bottom: 18),
                          padding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(width: 2.2, color: c.line),
                            ),
                          ),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '关于长期记忆',
                                  style: TextStyle(
                                    color: c.fg,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const TextSpan(
                                  text:
                                      '：「关于我」记录我对自己的认识，「关于你」记录我对你的了解。随着相处，这两部分会慢慢更新。',
                                ),
                              ],
                            ),
                            style: TextStyle(
                              fontStyle: FontStyle.italic,
                              fontSize: 13.5,
                              height: 1.65,
                              color: c.muted,
                            ),
                          ),
                        ),
                      if (widget.preview != null &&
                          !RegExp(
                            r'\.(md|markdown)$',
                            caseSensitive: false,
                          ).hasMatch(name))
                        SelectableText(
                          data,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13.5,
                            height: 1.45,
                            color: c.fg,
                          ),
                        )
                      else
                        MarkdownBody(
                          data: data,
                          selectable: true,
                          imageBuilder: (_, _, alt) => Text(alt ?? ''),
                          styleSheet: MarkdownStyleSheet(
                            p: TextStyle(
                              fontSize: 14.5,
                              height: 1.68,
                              color: c.dark
                                  ? const Color(0xffcfd2dc)
                                  : const Color(0xff3b3e46),
                            ),
                            h1: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.4,
                              color: c.fg,
                            ),
                            h2: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: c.fg,
                            ),
                            strong: TextStyle(
                              color: c.fg,
                              fontWeight: FontWeight.w600,
                            ),
                            blockSpacing: 14,
                            listIndent: 18,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _FileMenu extends StatelessWidget {
  const _FileMenu({required this.readOnly});
  final bool readOnly;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    Widget action(String icon, String title, {bool danger = false}) {
      final color = danger ? const Color(0xffdf3f3a) : c.fg;
      return CompanionPress(
        tap: () => Navigator.pop(context, icon),
        scale: .97,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 11,
            children: [
              companionIcon(icon, 18, color),
              Text(
                title,
                style: TextStyle(
                  fontSize: 14.5,
                  color: color,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: c.elevated,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Color(c.dark ? 0xb8000000 : 0x330e1220),
              blurRadius: 44,
              spreadRadius: -14,
              offset: const Offset(0, 18),
            ),
            BoxShadow(color: c.soft, spreadRadius: .8),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            action('share', '分享'),
            action('copy', '复制'),
            action('download', '导出文件'),
            if (!readOnly)
              Container(
                height: .6,
                color: c.soft,
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
            if (!readOnly) action('trash', '清空文件', danger: true),
          ],
        ),
      ),
    );
  }
}
