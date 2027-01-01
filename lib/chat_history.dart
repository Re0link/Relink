import 'app_language.dart';
import 'cloud_ui.dart';
import 'cloud_host.dart';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show RenderProxySliver, SliverGeometry;
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ConsumerState, ConsumerStatefulWidget, ProviderListenableSelect;
import 'relink_dialog.dart';
import 'chat_failure_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace_location.dart';
import 'work_folder_sheet.dart';
import 'chat_screen_provider.dart';
import 'chat_state.dart';
import 'companion_chrome.dart';
import 'controls.dart';
import 'state_providers.dart';

class ChatHistory extends ConsumerStatefulWidget {
  const ChatHistory({
    super.key,
    required this.chat,
    this.activeCloud,
    this.onCloud,
    this.onCloudDelete,
    required this.onOpen,
    required this.onNew,
    this.onWork,
    this.onMode,
    this.onTemplate,
    this.onActiveFolderRemoved,
    required this.onDelete,
  });

  final CloudLink? activeCloud;
  final void Function(CloudLink, String)? onCloud, onCloudDelete;
  final ChatState chat;
  final ValueChanged<WorkFolder>? onWork;
  final ValueChanged<bool>? onMode;
  final void Function(WorkFolder, int)? onTemplate;
  final ValueChanged<String> onOpen, onDelete;
  final VoidCallback onNew;
  final VoidCallback? onActiveFolderRemoved;

  @override
  ConsumerState<ChatHistory> createState() => _ChatHistoryState();
}

class _ChatHistoryState extends ConsumerState<ChatHistory> {
  final _work = <(String, String), _HistoryGroup>{};
  String? _activeFolder;

  Future<void> _manageFolder(BuildContext anchor, WorkFolder folder) async {
    final chat = widget.chat;
    if (chat.cloudOrigin != null) return;
    final active = chat.current?.workId == folder.id;
    await manageWorkFolder(anchor, chat, chat.activeRole, folder);
    if (mounted && active && !chat.workFolders.value.contains(folder) &&
        chat.current?.workId != folder.id) {
      widget.onActiveFolderRemoved?.call();
    }
  }

  List<Conversation>? _indexedChats;
  final _chats = <String, _HistoryGroup>{};
  final _search = TextEditingController();
  final _query = ValueNotifier('');

  @override
  void initState() {
    super.initState();
    _search.addListener(_updateQuery);
  }

  String _lastText = '';
  void _updateQuery() {
    if (_search.text == _lastText) return;
    _lastText = _search.text;
    _query.value = _lastText.trim().toLowerCase();
  }

  @override
  void dispose() {
    _search.dispose();
    _query.dispose();
    super.dispose();
  }

  void _index(List<Conversation> records) {
    if (identical(_indexedChats, records)) return;
    _indexedChats = records;
    _chats.clear();
    _work.clear();
    for (final entry in records) {
      final group = entry.workId == null
          ? (_chats[entry.role] ??= _HistoryGroup())
          : (_work[(entry.role, entry.workId!)] ??= _HistoryGroup());
      group.add(_HistoryRecord(entry));
    }
  }

  @override
  Widget build(BuildContext context) {
    _index(ref.watch(conversationsProvider(widget.chat)));
    final active = widget.activeCloud;
    final (selectedRole, currentId, workMode) = ref.watch(
      chatScreenProvider(
        active?.chat ?? widget.chat,
      ).select((value) => (value.roleName, value.conversationId, value.work)),
    );
    final selectedId = active == null ? currentId : null;
    final c = CompanionColors(context);
    return Material(
      color: c.bg,
      child: _HistoryViewport(
        child: SafeArea(
          minimum: const EdgeInsets.only(top: 54, bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                child: Text(
                  uiLabel(context, '聊天记录'),
                  style: TextStyle(
                    color: c.fg,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    letterSpacing: -.6,
                  ),
                ),
              ),
              Container(
                height: 38,
                margin: const EdgeInsets.fromLTRB(17, 0, 17, 12),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    for (final work in [false, true])
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            if (workMode == work) return;
                            _search.clear();
                            FocusScope.of(context).unfocus();
                            (widget.onMode ?? widget.chat.switchWorkMode)(work);
                          },
                          child: Container(
                            alignment: Alignment.center,
                            decoration: workMode == work
                                ? BoxDecoration(
                                    color: c.elevated,
                                    borderRadius: BorderRadius.circular(22),
                                    boxShadow: c.pill,
                                  )
                                : null,
                            child: Text(
                              uiLabel(context, work ? '创造' : '聊天'),
                              style: TextStyle(
                                color: workMode == work ? c.fg : c.muted,
                                fontSize: 14,
                                fontWeight: workMode == work
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: _query,
                  builder: (context, query, _) {
                    if (workMode)
                      return ValueListenableBuilder(
                        valueListenable: widget.chat.workFolders,
                        builder: (_, folders, _) =>
                            _tree(selectedRole, selectedId, query, c),
                      );
                    final group = _chats[selectedRole]?.matching(query);
                    if (group == null || group.length == 0) {
                      return CustomScrollView(
                        slivers: [
                          _cloud(selectedRole, query: query, only: true),
                        ],
                      );
                    }
                    return CustomScrollView(
                      key: PageStorageKey('history-of-$selectedRole'),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        _cloud(selectedRole, query: query),
                        if (group.pinned.isNotEmpty)
                          ..._section('置顶', group.pinned, selectedId, c),
                        if (group.pinned.isNotEmpty && group.recent.isNotEmpty)
                          SliverToBoxAdapter(
                            child: Divider(
                              height: 21,
                              thickness: 1,
                              indent: 20,
                              endIndent: 20,
                              color: Color(c.dark ? 0x1affffff : 0x13111112),
                            ),
                          ),
                        if (group.recent.isNotEmpty)
                          ..._section('最近', group.recent, selectedId, c),
                        const SliverToBoxAdapter(child: SizedBox(height: 20)),
                      ],
                    );
                  },
                ),
              ),
              _HistoryDock(
                search: _search,
                query: _query,
                work: workMode,
                onNew: !workMode ? widget.onNew : () => _start(selectedRole),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _start(String role, {int? template}) async {
    final preferred = _activeFolder ?? widget.chat.current?.workId;
    final folder =
        widget.chat
            .foldersFor(role)
            .where((f) => f.id == preferred)
            .firstOrNull ??
        widget.chat.defaultFolderFor(role);
    if (!mounted || widget.chat.activeRole != role) return;
    if (template != null && widget.onTemplate != null) {
      widget.onTemplate!(folder, template);
    } else {
      widget.onWork?.call(folder);
    }
  }

  Future<void> _add(String role) async {
    final folder = await addWorkFolderSheet(context, widget.chat, role);
    if (!mounted ||
        folder == null ||
        widget.chat.activeRole != role ||
        !(widget.activeCloud?.chat ?? widget.chat).workMode)
      return;
    _search.clear();
    widget.onWork?.call(folder);
  }

  Widget _cloud(String role, {bool work = false, String query = '', bool only = false}) =>
      CloudHistory(
        widget.chat,
        role,
        work: work,
        query: query,
        empty: only ? SliverFillRemaining(
          hasScrollBody: false,
          child: _HistoryHint(query.isEmpty ? '暂无聊天记录' : '没有找到相关对话'),
        ) : const SliverToBoxAdapter(child: SizedBox.shrink()),
        active: widget.activeCloud,
        onOpen: widget.onCloud,
        onDelete: widget.onCloudDelete,
      );

  Widget _tree(String role, String? selected, String query, CompanionColors c) {
    final folders = widget.chat.foldersFor(role);
    if (query.isNotEmpty) {
      // Search cached labels independently of the tree. A match must remain
      // reachable even when its folder is closed. See "long work search".
      final results = <_HistoryRecord>[];
      for (final folder in folders) {
        final group = _work[(role, folder.id)];
        if (group == null) continue;
        final all = folder.keyword.contains(query);
        for (var i = 0; i < group.length; i++) {
          final row = group.at(i);
          if (all || row.keyword.contains(query)) results.add(row);
        }
      }
      return CustomScrollView(
        key: ValueKey('work-search-$role'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          _cloud(role, work: true, query: query, only: results.isEmpty),
          if (results.isNotEmpty) ..._section('搜索结果', results, selected, c),
        ],
      );
    }
    final pinned = <Widget>[], normal = <Widget>[];
    for (final folder in folders) {
      (folder.pinned ? pinned : normal).add(
        _folderRow(
          folder,
          selected,
          widget.chat.workFolderExpanded(folder),
          _work[(role, folder.id)],
          c,
        ),
      );
    }
    Widget section(String text, bool add) => Padding(
      padding: const EdgeInsets.only(left: 10, right: 4, top: 4, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              uiLabel(context, text),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: c.muted,
              ),
            ),
          ),
          if (add && widget.chat.cloudOrigin == null)
            CompanionPress(
              label: uiLabel(context, '添加工作区'),
              tap: () => _add(role),
              child: SizedBox.square(
                dimension: 32,
                child: Center(child: companionIcon('folderPlus', 17, c.muted)),
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: CustomScrollView(
        key: PageStorageKey('work-$role'),

        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (query.isEmpty)
            SliverList.list(
              children: [
                CompanionPress(
                  tap: () async {
                    final index = await chooseWorkTemplate(context);
                    if (mounted && index != null)
                      await _start(role, template: index);
                  },
                  child: SizedBox(
                    height: 42,
                    child: Row(
                      children: [
                        const SizedBox(width: 10),
                        companionIcon('grid4', 19, c.fg),
                        const SizedBox(width: 11),
                        Text(
                          uiLabel(context, '模板'),
                          style: TextStyle(
                            fontSize: 15,
                            color: c.fg,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 24,
                  indent: 10,
                  endIndent: 10,
                  color: c.soft,
                  thickness: .7,
                ),
              ],
            ),
          _cloud(role, work: true),
          if (pinned.isNotEmpty) ...[
            SliverToBoxAdapter(child: section('置顶', true)),
            ...pinned,
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
          if (normal.isNotEmpty || pinned.isEmpty)
            SliverToBoxAdapter(child: section('工作区', pinned.isEmpty)),
          ...normal,
        ],
      ),
    );
  }

  Widget _folderRow(
    WorkFolder folder,
    String? selected,
    bool open,
    _HistoryGroup? group,
    CompanionColors c,
  ) {
    final id = folder.id;
    final count = group?.length ?? 0;
    final duration = context.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    return SliverMainAxisGroup(
      key: ValueKey(id),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Builder(
              builder: (ctx) => InkWell(
                borderRadius: BorderRadius.circular(12),
                hoverColor: c.soft,
                onLongPress: folder.isDefault
                    ? null
                    : () => _manageFolder(ctx, folder),
                onTap: () => setState(() {
                  _activeFolder = id;
                  widget.chat.setWorkFolderExpanded(folder, !open);
                }),
                child: SizedBox(
                  height: 42,
                  child: Row(
                    children: [
                      const SizedBox(width: 10),
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: open ? 1.0 : 0.0),
                        duration: duration,
                        curve: _folderEase,
                        builder: (_, t, _) => CustomPaint(
                          size: const Size.square(19),
                          painter: _FolderPainter(
                            t,
                            c.fg.withValues(alpha: .86),
                            c.bg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          folder.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: c.fg,
                          ),
                        ),
                      ),
                      if (!folder.isDefault)
                        Builder(
                          builder: (anchor) => CompanionPress(
                            label: uiLabel(context, '工作区选项'),
                            tap: () => _manageFolder(anchor, folder),
                            child: SizedBox(
                              width: 32,
                              height: 42,
                              child: Center(
                                child: companionIcon('ellipsis', 16, c.subtle),
                              ),
                            ),
                          ),
                        ),
                      IconButton(
                        tooltip: uiLabel(context, '新建创造'),
                        onPressed: () => widget.onWork?.call(folder),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 42,
                        ),
                        padding: EdgeInsets.zero,
                        icon: companionIcon('plus', 15, c.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        SliverAnimatedOpacity(
          opacity: open ? 1 : 0,
          duration: context.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.ease,
          sliver: TweenAnimationBuilder<double>(
            tween: Tween(end: open ? 1.0 : 0.0),
            duration: duration,
            curve: _folderEase,
            builder: (_, t, child) =>
                t == 0 ? const SliverToBoxAdapter() : _FolderReveal(t, child!),
            child: SliverPadding(
              padding: const EdgeInsets.fromLTRB(30, 2, 0, 4),
              sliver: SliverFixedExtentList.builder(
                itemExtent: count == 0 ? 34 : 42,
                itemCount: count == 0 ? 1 : count,
                itemBuilder: (_, index) {
                  final record = count == 0 ? null : group!.at(index);
                  return Padding(
                    key: ValueKey(record?.entry.id),
                    padding: const EdgeInsets.only(bottom: 2),
                    child: record == null
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Text(
                                uiLabel(context, '暂无对话'),
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          )
                        : _HistoryItem(
                            chat: widget.chat,
                            entry: record.entry,
                            title: record.title,
                            selected: record.entry.id == selected,
                            onOpen: () => widget.onOpen(record.entry.id),
                            onDelete: () => widget.onDelete(record.entry.id),
                          ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _section(
    String label,
    List<_HistoryRecord> records,
    String? selectedId,
    CompanionColors c,
  ) => [
    _historyHeading(context, label, c),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      sliver: SliverFixedExtentList.builder(
        itemExtent: 44,
        itemCount: records.length,
        itemBuilder: (context, index) {
          final record = records[index];
          final id = record.entry.id;
          return _HistoryItem(
            key: ValueKey(id),
            chat: widget.chat,
            entry: record.entry,
            title: record.title,
            selected: id == selectedId,
            onOpen: () => widget.onOpen(id),
            onDelete: () => widget.onDelete(id),
          );
        },
      ),
    ),
  ];
}

class _HistoryHint extends StatelessWidget {
  const _HistoryHint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Text(
        uiLabel(context, text),
        textAlign: TextAlign.center,
        style: TextStyle(color: CompanionColors(context).subtle, fontSize: 14),
      ),
    ),
  );
}

class _HistoryViewport extends StatelessWidget {
  const _HistoryViewport({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

const _folderEase = Cubic(.22, 1, .36, 1);

class _FolderPainter extends CustomPainter {
  const _FolderPainter(this.progress, this.ink, this.paper);
  final double progress;
  final Color ink, paper;

  static final _back = Path()
    ..moveTo(2.6, 7.4)
    ..arcToPoint(const Offset(5.4, 4.6), radius: const Radius.circular(2.8))
    ..lineTo(8.8, 4.6)
    ..lineTo(10.8, 6.7)
    ..lineTo(18.6, 6.7)
    ..arcToPoint(const Offset(21.4, 9.5), radius: const Radius.circular(2.8))
    ..lineTo(21.4, 17.2)
    ..arcToPoint(const Offset(18.6, 20), radius: const Radius.circular(2.8))
    ..lineTo(5.4, 20)
    ..arcToPoint(const Offset(2.6, 17.2), radius: const Radius.circular(2.8))
    ..close();
  static final _front = RRect.fromLTRBAndCorners(
    2.6,
    8.4,
    21.4,
    20,
    topLeft: const Radius.circular(2.2),
    topRight: const Radius.circular(2.2),
    bottomLeft: const Radius.circular(2.8),
    bottomRight: const Radius.circular(2.8),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.8;
    canvas.save();
    canvas.scale(size.width / 24);
    canvas.drawPath(_back, pen);
    canvas.translate(0, 20);
    canvas.skew(-.268 * progress, 0);
    canvas.scale(1, 1 - .28 * progress);
    canvas.translate(0, -20 + .8 * progress);
    canvas.drawRRect(_front, Paint()..color = paper);
    canvas.drawRRect(_front, pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FolderPainter old) =>
      progress != old.progress || ink != old.ink || paper != old.paper;
}

// The reveal only changes the visible height. Keep fixed row extents so
// animation frames never need to build or measure the entire history.
class _FolderReveal extends SingleChildRenderObjectWidget {
  const _FolderReveal(this.progress, Widget child) : super(child: child);
  final double progress;
  @override
  _RenderFolderReveal createRenderObject(BuildContext context) =>
      _RenderFolderReveal(progress);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFolderReveal renderObject,
  ) {
    renderObject.progress = progress;
  }
}

class _RenderFolderReveal extends RenderProxySliver {
  _RenderFolderReveal(this._progress);
  double _progress;
  set progress(double next) {
    if (_progress == next) return;
    _progress = next;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (_progress == 1 || geometry!.scrollOffsetCorrection != null) return;
    final extent = geometry!.scrollExtent * _progress;
    geometry = SliverGeometry(
      scrollExtent: extent,
      maxPaintExtent: extent,
      paintExtent: calculatePaintOffset(constraints, from: 0, to: extent),
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      hasVisualOverflow: true,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_progress == 1) {
      super.paint(context, offset);
    } else {
      context.pushClipRect(
        needsCompositing,
        offset,
        Rect.fromLTWH(0, 0, constraints.crossAxisExtent, geometry!.paintExtent),
        super.paint,
      );
    }
  }
}

class _HistoryRecord {
  _HistoryRecord(this.entry);
  final Conversation entry;
  late final title = entry.title;
  late final keyword = title.toLowerCase();
}

class _HistoryGroup {
  final pinned = <_HistoryRecord>[];
  final recent = <_HistoryRecord>[];
  int get length => pinned.length + recent.length;

  _HistoryRecord at(int index) =>
      index < pinned.length ? pinned[index] : recent[index - pinned.length];

  void add(_HistoryRecord record) =>
      (record.entry.pinned ? pinned : recent).add(record);

  _HistoryGroup matching(String query) {
    if (query.isEmpty) return this;
    final result = _HistoryGroup();
    result.pinned.addAll(pinned.where((r) => r.keyword.contains(query)));
    result.recent.addAll(recent.where((r) => r.keyword.contains(query)));
    return result;
  }
}

class _HistoryDock extends StatelessWidget {
  final bool work;
  const _HistoryDock({
    required this.work,
    required this.search,
    required this.query,
    required this.onNew,
  });
  final TextEditingController search;
  final ValueListenable<String> query;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final fill = Color(c.dark ? 0xff1c1c1e : 0xfff0f0f2);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: 10,
        children: [
          Expanded(
            child: Container(
              height: 44,
              decoration: ShapeDecoration(
                color: fill,
                shape: const StadiumBorder(),
              ),
              child: TextField(
                controller: search,
                textInputAction: TextInputAction.search,
                textAlignVertical: TextAlignVertical.center,
                style: TextStyle(fontSize: 15.5, color: c.fg),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: uiLabel(context, work ? '搜索创造记录' : '搜索'),
                  hintStyle: TextStyle(
                    color: Color(c.dark ? 0x7af2f7ff : 0x80000409),
                  ),
                  prefixIconConstraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.only(left: 14, right: 10),
                    child: Center(
                      child: companionIcon(
                        'search',
                        20,
                        Color(c.dark ? 0x9ef2f7ff : 0x9e000409),
                      ),
                    ),
                  ),
                  suffixIconConstraints: const BoxConstraints(maxHeight: 44),
                  suffixIcon: ValueListenableBuilder(
                    valueListenable: query,
                    builder: (_, value, _) => value.isEmpty
                        ? const SizedBox(width: 12)
                        : RoundAction(
                            'close',
                            '清空搜索',
                            search.clear,
                            hitSize: 42,
                            discSize: 22,
                            glyphBuilder: (_, color) => Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(c.dark ? 0x24ffffff : 0x14000000),
                              ),
                              child: companionIcon('close', 12, color),
                            ),
                            tint: c.muted,
                          ),
                  ),
                ),
              ),
            ),
          ),
          CompanionPress(
            label: uiLabel(context, '新建对话'),
            tap: onNew,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
              child: companionIcon('compose', 20, c.fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryItem extends StatefulWidget {
  const _HistoryItem({
    super.key,
    required this.title,
    required this.chat,
    required this.entry,
    required this.selected,
    required this.onOpen,
    required this.onDelete,
  });
  final ChatState chat;
  final Conversation entry;
  final String title;
  final bool selected;
  final VoidCallback onOpen, onDelete;

  @override
  State<_HistoryItem> createState() => _HistoryItemState();
}

class _HistoryItemState extends State<_HistoryItem> {
  bool _menuOpen = false;

  Future<void> _useTranscript(
    BuildContext context,
    Future<void> Function(String) use,
  ) async {
    try {
      final transcript = await widget.chat.readTranscript(widget.entry);
      if (context.mounted) await use(transcript);
    } catch (_) {
      if (!context.mounted) return;
      showChatError(context, '暂时无法读取完整对话');
    }
  }

  Future<void> _showMenu() async {
    if (_menuOpen) return;
    setState(() => _menuOpen = true);
    final entry = widget.entry;
    final chat = widget.chat;
    final action = await companionMenu<String>(
      context,
      [
        ('pin', entry.pinned ? 'unpin' : 'pin', entry.pinned ? '取消置顶' : '置顶'),
        ('rename', 'pencil', '重命名'),
        ('copy', 'copy', '复制对话'),
        ('export', 'share', '导出记录'),
        ('delete', 'trash', '删除对话'),
      ],
      separateBefore: const {'delete'},
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    switch (action) {
      case 'pin':
        chat.togglePin(entry.id);
      case 'rename':
        final name = await showRelinkDialog<String>(
          context: context,
          builder: (_) => _RenameRecord(widget.title),
        );
        if (name != null) chat.rename(entry.id, name);
      case 'copy':
        await _useTranscript(
          context,
          (text) => Clipboard.setData(ClipboardData(text: text)),
        );
      case 'export':
        await _useTranscript(context, chat.store.share);
      case 'delete':
        widget.onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final highlighted = widget.selected || _menuOpen;
    final radius = BorderRadius.circular(12);
    return Semantics(
      selected: widget.selected,
      child: Material(
        color: highlighted ? Color(c.dark ? 0xff1f1f1f : 0xffe9eaeb) : c.bg,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          hoverColor: c.soft,
          onTap: widget.onOpen,
          onSecondaryTap: _showMenu,
          onLongPress: _showMenu,
          child: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Row(
              children: [
                if (widget.entry.pinned) ...[
                  SizedBox.square(
                    dimension: 20,
                    child: Center(
                      child: companionIcon(
                        'pin',
                        17,
                        highlighted ? c.fg : c.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.entry.workId == null ? 15.5 : 14.5,
                      fontWeight: FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                ),
                if (widget.selected)
                  RoundAction(
                    'more_h',
                    '更多操作',
                    _showMenu,
                    glyphBuilder: (_, color) =>
                        companionIcon('ellipsis', 18, color),
                    hitSize: 44,
                    discSize: 28,
                    tint: Color(c.dark ? 0x7af2f7ff : 0x73000409),
                  )
                else
                  const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RenameRecord extends StatefulWidget {
  const _RenameRecord(this.title);
  final String title;
  @override
  State<_RenameRecord> createState() => _RenameRecordState();
}

class _RenameRecordState extends State<_RenameRecord> {
  late final _input = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.title,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.title.length,
      ),
    ),
  );
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RelinkDialog(
    title: '重命名对话',
    content: TextField(
      autofocus: true,
      controller: _input,
      style: const TextStyle(fontSize: 15),
      onSubmitted: (value) => Navigator.pop(context, value),
      decoration: InputDecoration(
        filled: true,
        fillColor: context.bubble,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    actions: [
      RelinkDialogAction('取消', () => Navigator.pop(context)),
      RelinkDialogAction('保存', () => Navigator.pop(context, _input.text)),
    ],
  );
}

Widget _historyHeading(
  BuildContext context,
  String label,
  CompanionColors c, {
  VoidCallback? add,
}) {
  final color = Color(c.dark ? 0x66f1f6ff : 0x59000711);
  return SliverToBoxAdapter(
    child: Stack(
      alignment: Alignment.centerRight,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              uiLabel(context, label),
              style: TextStyle(
                color: color,
                fontSize: 13,
                height: 1.25,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        if (add != null)
          Positioned(
            right: 10,
            top: 0,
            bottom: 0,
            width: 44,
            child: CompanionPress(
              label: uiLabel(context, '新建云主机聊天'),
              tap: add,
              child: Icon(Icons.add, size: 18, color: c.muted),
            ),
          ),
      ],
    ),
  );
}

class CloudHistory extends StatelessWidget {
  const CloudHistory(
    this.parent,
    this.role, {
    super.key,
    this.work = false,
    this.query = '',
    this.empty = const SliverToBoxAdapter(child: SizedBox.shrink()),
    this.active,
    this.onOpen,
    this.onDelete,
  });
  final ChatState parent;
  final String role, query;
  final bool work;
  final Widget empty;
  final CloudLink? active;
  final void Function(CloudLink, String)? onOpen, onDelete;

  @override
  Widget build(BuildContext context) {
    if (parent.cloudOrigin != null) return empty;
    final hosts = CloudHosts.of(parent);
    return ValueListenableBuilder(
      valueListenable: hosts,
      builder: (context, _, _) {
        final link = hosts.forRole(role);
        if (link == null) return empty;
        return _CloudRows(
          key: ObjectKey(link),
          link: link,
          work: work,
          query: query,
          empty: empty,
          selected: active == link ? link.chat.openId : null,
          open: (id) => onOpen?.call(link, id),
          remove: (id) => onDelete?.call(link, id),
        );
      },
    );
  }
}

class _CloudRows extends StatefulWidget {
  const _CloudRows({
    super.key,
    required this.link,
    required this.empty,
    required this.work,
    required this.query,
    required this.selected,
    required this.open,
    required this.remove,
  });
  final CloudLink link;
  final Widget empty;
  final bool work;
  final String query;
  final String? selected;
  final ValueChanged<String> open, remove;
  @override
  State<_CloudRows> createState() => _CloudRowsState();
}

class _CloudRowsState extends State<_CloudRows> {
  List<Conversation>? indexed;
  final groups = <String?, _HistoryGroup>{};

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final chat = link.chat;
    final c = CompanionColors(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        chat.conversationChanges,
        if (widget.work) chat.workFolders,
      ]),
      builder: (context, _) {
        // Search and selection reuse the index. Streamed tokens never need to regroup history.
        final rows = chat.conversations;
        if (!identical(indexed, rows)) {
          indexed = rows;
          groups.clear();
          for (final row in rows) {
            (groups[row.workId] ??= _HistoryGroup()).add(_HistoryRecord(row));
          }
        }
        Widget entries(String? folder, {_HistoryGroup? matches}) {
          final group = matches ?? groups[folder]?.matching(widget.query);
          return SliverPadding(
            padding: EdgeInsets.only(
              left: folder == null ? 10 : 30,
              right: folder == null ? 10 : 0,
            ),
            sliver: SliverFixedExtentList.builder(
              itemExtent: 44,
              itemCount: group?.length ?? 0,
              itemBuilder: (context, i) {
                final record = group!.at(i);
                final id = record.entry.id;
                return _HistoryItem(
                  key: ValueKey(id),
                  chat: chat,
                  entry: record.entry,
                  title: record.title,
                  selected: widget.selected == id,
                  onOpen: () => widget.open(id),
                  onDelete: () => widget.remove(id),
                );
              },
            ),
          );
        }

        if (widget.query.isNotEmpty) {
          final matches = _HistoryGroup();
          if (widget.work) {
            for (final folder in chat.foldersFor(link.role)) {
              final group = groups[folder.id]?.matching(
                folder.keyword.contains(widget.query) ? '' : widget.query,
              );
              if (group == null) continue;
              matches.pinned.addAll(group.pinned);
              matches.recent.addAll(group.recent);
            }
          }
          final result = widget.work
              ? matches
              : groups[null]?.matching(widget.query);
          if (result == null || result.length == 0) return widget.empty;
          return SliverMainAxisGroup(
            slivers: [
              _historyHeading(context, widget.work ? '云端工作区' : '云主机聊天', c),
              entries(null, matches: result),
            ],
          );
        }
        if (!widget.work) {
          return SliverMainAxisGroup(
            slivers: [
              _historyHeading(context, '云主机聊天', c, add: () => widget.open('')),
              entries(null),
            ],
          );
        }
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 4, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        uiLabel(context, '云端工作区'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: c.muted,
                        ),
                      ),
                    ),
                    CompanionPress(
                      label: uiLabel(context, '新建云端工作区'),
                      tap: () => createCloudFolder(context, link, widget.open),
                      child: SizedBox.square(
                        dimension: 32,
                        child: Center(
                          child: companionIcon('folderPlus', 17, c.muted),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            for (final folder in chat.foldersFor(link.role)) ...[
              SliverToBoxAdapter(
                child: InkWell(
                  onTap: () => widget.open(chat.startWork(link.role, folder)),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 20, color: c.fg),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.fg, fontSize: 15),
                          ),
                        ),
                        Icon(Icons.add, size: 18, color: c.muted),
                      ],
                    ),
                  ),
                ),
              ),
              entries(folder.id),
            ],
          ],
        );
      },
    );
  }
}
