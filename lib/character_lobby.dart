part of 'lobby.dart';

enum _CharacterSort {
  recent('最近聊过'),
  added('最近添加'),
  name('按名称排序');

  const _CharacterSort(this.label);
  final String label;
}

typedef _ContactEntry = (
  ChatRole role,
  String name,
  String title,
  String group,
);

class _CharacterLobby extends StatefulWidget {
  const _CharacterLobby({
    required this.chat,
    required this.group,
    required this.sort,
    required this.searchQuery,
    required this.bottomPadding,
    required this.onEdit,
    required this.onChat,
    required this.onCall,
  });

  final ChatState chat;
  final ValueNotifier<String> group;
  final ValueNotifier<_CharacterSort> sort;
  final ValueListenable<String?> searchQuery;
  final double bottomPadding;
  final ValueChanged<ChatRole> onEdit;
  final _OpenConversation onChat;
  final _OpenConversation? onCall;

  @override
  State<_CharacterLobby> createState() => _CharacterLobbyState();
}

class _CharacterLobbyState extends State<_CharacterLobby> {
  final _sortRegion = Object();
  final _name = TextEditingController();
  late final _changes = Listenable.merge([widget.group, widget.sort]);
  bool _groupsOpen = false;
  bool _sortOpen = false;

  bool _editing = false;
  String get _query => widget.searchQuery.value ?? '';
  String? _editingName;
  List<Conversation>? _history;
  Map<String, int> _lastChat = {};
  Map<String, String> _latestIds = {};
  List<String> _recordedNames = const [];
  (List<ChatRole>, List<String>, Map<String, int>?, _CharacterSort)?
  _catalogInputs;
  List<_ContactEntry> _ordered = const [];
  (List<_ContactEntry>, String, String)? _filterInputs;
  List<ChatRole> _visible = const [];
  (List<ChatRole>, String, bool, bool, double)? _resultsInputs;
  late Widget _results;
  List<ChatRole>? _rowInputs;
  late Widget _rows;

  @override
  void initState() {
    super.initState();
    widget.searchQuery.addListener(_toggleSearch);
  }

  @override
  void didUpdateWidget(covariant _CharacterLobby oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchQuery != widget.searchQuery) {
      oldWidget.searchQuery.removeListener(_toggleSearch);
      widget.searchQuery.addListener(_toggleSearch);
    }
  }

  @override
  void dispose() {
    widget.searchQuery.removeListener(_toggleSearch);
    _name.dispose();

    super.dispose();
  }

  void _toggleSearch() => setState(() {
    _groupsOpen = _sortOpen = _editing = false;
    _editingName = null;
  });

  void _selectView(bool list) {
    if (_groupsOpen) {
      _toggleGroups();
    } else if (_sortOpen) {
      _closeSort();
    }
    widget.chat.setContactListView(list);
  }

  void _refreshCatalog(
    String selected,
    List<Conversation> history,
    List<ChatRole> registered,
  ) {
    if (!identical(history, _history)) {
      _history = history;
      final next = <String, int>{};
      final ids = <String, String>{};
      for (final entry in history) {
        final time = entry.updatedAt?.millisecondsSinceEpoch ?? -1;
        if (!next.containsKey(entry.role) || time > next[entry.role]!) {
          next[entry.role] = time;
          ids[entry.role] = entry.id;
        }
      }
      _latestIds = ids;
      if (next.length != _lastChat.length ||
          next.entries.any((entry) => _lastChat[entry.key] != entry.value)) {
        if (next.length != _lastChat.length ||
            next.keys.any((name) => !_lastChat.containsKey(name))) {
          _recordedNames = next.keys.toList(growable: false);
        }
        _lastChat = next;
      }
    }

    final sort = widget.sort.value;
    final catalogInputs = (
      registered,
      _recordedNames,
      sort == _CharacterSort.recent ? _lastChat : null,
      sort,
    );
    if (_catalogInputs != catalogInputs) {
      _catalogInputs = catalogInputs;
      final names = {for (final role in registered) role.name};
      final roles = [
        ...(sort == _CharacterSort.added ? registered.reversed : registered),
        for (final name in _recordedNames)
          if (!names.contains(name)) ChatRole(name, '', category: ''),
      ];
      // Search keystrokes only filter this index. Sort and normalize names when
      // the catalog, recent chat times, or selected sort actually change.
      final indexed = [
        for (final (index, role) in roles.indexed)
          (
            index,
            (
              role,
              role.name.toLowerCase(),
              role.title?.toLowerCase() ?? '',
              role.category.toLowerCase(),
            ),
          ),
      ];
      if (sort != _CharacterSort.added) {
        indexed.sort((a, b) {
          final result = sort == _CharacterSort.recent
              ? (_lastChat[b.$2.$1.name] ?? -1).compareTo(
                  _lastChat[a.$2.$1.name] ?? -1,
                )
              : a.$2.$2.compareTo(b.$2.$2);
          return result == 0 ? a.$1.compareTo(b.$1) : result;
        });
      }
      _ordered = [for (final (_, entry) in indexed) entry];
    }

    final filterInputs = (_ordered, selected, _query);
    if (_filterInputs == filterInputs) return;
    _filterInputs = filterInputs;
    final visible = [
      for (final (role, name, title, group) in _ordered)
        if ((selected == '全部' || role.category == selected) &&
            (_query.isEmpty ||
                name.contains(_query) ||
                title.contains(_query) ||
                group.contains(_query)))
          role,
    ];
    if (!listEquals(visible, _visible)) _visible = visible;
  }

  void _toggleGroups() {
    FocusScope.of(context).unfocus();
    setState(() {
      _groupsOpen = !_groupsOpen;
      _sortOpen = false;
      _editing = false;
      _editingName = null;
    });
  }

  void _closeSort() {
    if (_sortOpen) setState(() => _sortOpen = false);
  }

  void _toggleSort() {
    if (_groupsOpen) FocusScope.of(context).unfocus();
    setState(() {
      _sortOpen = !_sortOpen;
      _groupsOpen = false;
      _editing = false;
      _editingName = null;
    });
  }

  void _editGroup(String name) {
    _name.text = name;
    _name.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _name.text.length,
    );
    setState(() => _editingName = name);
  }

  void _saveGroup() {
    final previous = _editingName!;
    final name = _name.text.trim();
    final error = widget.chat.saveRoleGroup(
      name,
      previous: previous.isEmpty ? null : previous,
    );
    if (error != null) {
      designNotice(context, error);
      return;
    }
    if (previous.isEmpty || widget.group.value == previous) {
      widget.group.value = name;
    }
    FocusScope.of(context).unfocus();
    setState(() => _editingName = null);
  }

  void _deleteGroup(String name) {
    if (_editingName == name) setState(() => _editingName = null);
    if (widget.group.value == name) widget.group.value = '全部';
    widget.chat.deleteRoleGroup(name);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) => Consumer(
      builder: (context, ref, _) {
        final groups = ref.watch(roleGroupsProvider(widget.chat));
        final history = ref.watch(conversationsProvider(widget.chat));
        final registered = ref.watch(galleryRolesProvider(widget.chat));
        final requested = widget.group.value;
        final group = groups.contains(requested) ? requested : '全部';
        _refreshCatalog(group, history, registered);
        final listView = ref.watch(contactListViewProvider(widget.chat));
        final inputs = (
          _visible,
          group,
          listView,
          _visible.isEmpty && _query.isNotEmpty,
          widget.bottomPadding,
        );
        if (_resultsInputs != inputs) {
          _resultsInputs = inputs;
          _results = _buildResults(group, listView: listView);
        }
        return PopScope(
          canPop: !_groupsOpen && !_sortOpen,
          onPopInvokedWithResult: (popped, _) {
            if (popped) return;
            if (_sortOpen) {
              _closeSort();
            } else if (_groupsOpen) {
              _toggleGroups();
            }
          },
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Column(
                      children: [
                        _toolbar(groups, group, listView),
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _results,
                              if (_groupsOpen)
                                ModalBarrier(
                                  color: context.dark
                                      ? const Color(0x85000000)
                                      : const Color(0x3d0c0c10),
                                  semanticsLabel: uiLabel(context, '关闭分组'),
                                  onDismiss: _toggleGroups,
                                ),
                              Align(
                                alignment: Alignment.topCenter,
                                child: IgnorePointer(
                                  ignoring: !_groupsOpen,
                                  child: AnimatedSwitcher(
                                    duration: context.reducedMotion
                                        ? Duration.zero
                                        : const Duration(milliseconds: 240),
                                    switchInCurve: const Cubic(.22, 1, .36, 1),
                                    transitionBuilder: (child, animation) =>
                                        ClipRect(
                                          child: SizeTransition(
                                            alignment: Alignment.topCenter,
                                            sizeFactor: animation,
                                            child: FadeTransition(
                                              opacity: animation,
                                              child: child,
                                            ),
                                          ),
                                        ),
                                    child: _groupsOpen
                                        ? _groupPanel(groups, group)
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_sortOpen)
                      Positioned(
                        top: 40,
                        right: 14,
                        width: 184,
                        child: TapRegion(
                          groupId: _sortRegion,
                          onTapOutside: (_) => _closeSort(),
                          child: _CharacterSortPanel(
                            selected: widget.sort.value,
                            onGroups: _toggleGroups,
                            onSelected: (value) {
                              _closeSort();
                              widget.sort.value = value;
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _toolbar(List<String> groups, String group, bool listView) => SizedBox(
    height: 44,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                colors: [Colors.white, Colors.white, Colors.transparent],
                stops: [0, .92, 1],
              ).createShader(rect),
              child: _ContactGroups(['全部', ...groups], group, (next) {
                widget.group.value = next;
                if (_groupsOpen) _toggleGroups();
              }, onManageGroups: _toggleGroups),
            ),
          ),
          _ContactViewSwitch(list: listView, onSelect: _selectView),
          TapRegion(
            groupId: _sortRegion,
            child: CompanionPress(
              label: uiLabel(context, '排序方式'),
              tap: _toggleSort,
              duration: 120,
              child: SizedBox(
                width: 34,
                height: 44,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: CompanionColors(context).surface,
                    ),
                    child: SizedBox.square(
                      dimension: 34,
                      child: Center(
                        child: companionIcon(
                          'sortChev',
                          16,
                          _contactSecondary(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildResults(String group, {required bool listView}) {
    if (_visible.isEmpty) {
      return _contactEmpty(
        _query.isNotEmpty
            ? '没有匹配的联系人'
            : group == '全部'
            ? '暂无联系人'
            : '该分组暂无联系人',
      );
    }
    final roles = _visible;
    if (listView && identical(roles, _rowInputs)) return _contactList(group);
    if (listView) {
      final indexes = {
        for (final (index, role) in roles.indexed) ValueKey(role.name): index,
      };
      _rowInputs = roles;
      _rows = SliverList.builder(
        itemCount: roles.length,
        findChildIndexCallback: (key) => indexes[key],
        itemBuilder: (_, index) {
          final role = roles[index];
          return _ContactRow(
            key: ValueKey(role.name),
            role: role,
            chat: widget.chat,
            onOpen: () => _conversation(role.name),
            onProfile: () => _openContact(role.name),
            onCall: widget.onCall == null
                ? null
                : () => _conversation(role.name, call: true),
          );
        },
      );
      return _contactList(group);
    }
    _PortraitGrid? grid;
    late GridView gallery;
    return LobbyList(
      key: ValueKey((group, false)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.max(0.0, constraints.maxWidth - 28);
          final rtl = Directionality.of(context) == TextDirection.rtl;
          // 键盘逐帧改变可用高度时，列宽和方向未变就复用整张画廊。
          if (grid?.extent == width && grid?.rtl == rtl) return gallery;
          final layout = grid = _PortraitGrid(roles, width, rtl);
          return gallery = GridView.builder(
            key: PageStorageKey('lobby-roles-$group'),
            padding: EdgeInsets.fromLTRB(14, 8, 14, widget.bottomPadding),
            gridDelegate: layout,
            itemCount: roles.length,
            findChildIndexCallback: (key) => layout.indexes[key],
            itemBuilder: (_, index) {
              final role = layout.ordered[index];
              return _PortraitCard(
                key: ValueKey(role.name),
                role: role,
                chat: widget.chat,
                onOpen: () => _openContact(role.name),
              );
            },
          );
        },
      ),
    );
  }

  void _conversation(String name, {bool call = false}) {
    FocusScope.of(context).unfocus();
    final id =
        widget.chat.preferredConversations.value[name] ?? _latestIds[name];
    final open = call ? widget.onCall! : widget.onChat;
    unawaited(open(context, id: id, role: name));
  }

  Widget _contactList(String group) => LobbyList(
    key: ValueKey((group, true)),
    child: CustomScrollView(
      key: PageStorageKey('lobby-contact-list-$group'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(top: 2, bottom: widget.bottomPadding),
          sliver: _rows,
        ),
      ],
    ),
  );

  Widget _contactEmpty(String message) => Builder(
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      child: Center(
        child: Text(
          uiLabel(context, message),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: context.secondaryText),
        ),
      ),
    ),
  );

  void _openContact(String name) {
    FocusScope.of(context).unfocus();
    widget.onEdit(widget.chat.role(name));
  }

  Widget _groupPanel(List<String> groups, String selected) => Material(
    color: context.background,
    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
    clipBehavior: Clip.antiAlias,
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Text(
                uiLabel(context, '我的分组'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              TextButton(
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  setState(() {
                    _editing = !_editing;
                    _editingName = null;
                  });
                },
                child: Text(uiLabel(context, _editing ? '完成' : '编辑')),
              ),
            ],
          ),
          if (_editingName case final name?)
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey(name),
                    controller: _name,
                    autofocus: true,
                    onSubmitted: (_) => _saveGroup(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: uiLabel(context, name.isEmpty ? '输入新分组名称…' : '输入新名称…'),
                      filled: true,
                      fillColor: context.assistantBubble,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                TextButton(onPressed: _saveGroup, child: Text(uiLabel(context, '保存'))),
              ],
            ),
          LayoutBuilder(
            builder: (context, box) {
              final width = (box.maxWidth - 20) / 3;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final group in ['全部', ...groups])
                    SizedBox(
                      width: width,
                      child: _groupTile(group, width, selected),
                    ),
                  SizedBox(
                    width: width,
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: () => _editGroup(''),
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        foregroundColor: context.secondaryText,
                        side: BorderSide(color: context.outline),
                      ),
                      icon: const RpIcon('plus', size: 15),
                      label: Text(uiLabel(context, '新建')),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Widget _groupTile(String group, double width, String selected) {
    final all = group == '全部';
    final active = !_editing && group == selected;
    final face = Container(
      height: 44,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: active ? context.background : context.assistantBubble,
        borderRadius: BorderRadius.circular(12),
        border: active ? Border.all(color: context.foreground) : null,
      ),
      child: Text(
        group,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          color: active ? context.foreground : context.secondaryText,
          fontWeight: active ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
    );
    final button = InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _editing
          ? all
                ? null
                : () => _editGroup(group)
          : () {
              widget.group.value = group;
              _toggleGroups();
            },
      child: face,
    );
    if (!_editing || all) return Semantics(selected: active, child: button);
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != group,
      onAcceptWithDetails: (details) =>
          widget.chat.moveRoleGroup(details.data, group),
      builder: (_, hovering, _) => LongPressDraggable<String>(
        data: group,
        feedback: Material(
          type: MaterialType.transparency,
          child: SizedBox(width: width, child: face),
        ),
        childWhenDragging: Opacity(opacity: .4, child: button),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Opacity(opacity: hovering.isEmpty ? 1 : .6, child: button),
            Positioned(
              top: -6,
              right: -6,
              child: Semantics(
                button: true,
                label: uiLabel(context, '删除分组 {0}', [group]),
                child: GestureDetector(
                  onTap: () => _deleteGroup(group),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: context.foreground,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: RpIcon(
                        'close',
                        size: 10,
                        color: context.background,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CharacterSortPanel extends StatelessWidget {
  const _CharacterSortPanel({
    required this.selected,
    required this.onSelected,
    required this.onGroups,
  });
  final VoidCallback onGroups;

  final _CharacterSort selected;
  final ValueChanged<_CharacterSort> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    const radius = BorderRadius.all(Radius.circular(18));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: context.reducedMotion ? 1 : 0, end: 1),
      duration: context.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: const Cubic(.2, .8, .2, 1),
      builder: (context, progress, child) => Transform.translate(
        offset: Offset(0, -4 * (1 - progress)),
        child: Transform.scale(
          alignment: Alignment.topRight,
          scale: .92 + .08 * progress,
          child: Opacity(opacity: progress, child: child),
        ),
      ),
      child: Container(
        key: const ValueKey('character-sort-panel'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: context.panel,
          borderRadius: radius,
          border: dark ? Border.all(color: context.outline, width: .65) : null,
          boxShadow: [
            BoxShadow(
              color: dark ? const Color(0x85000000) : const Color(0x1f000000),
              offset: Offset(0, dark ? 14 : 12),
              blurRadius: dark ? 36 : 32,
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in _CharacterSort.values)
                Semantics(
                  button: true,
                  selected: option == selected,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(9),
                    splashFactory: NoSplash.splashFactory,
                    onTap: () => onSelected(option),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          spacing: 6,
                          children: [
                            Expanded(
                              child: Text(
                                uiLabel(context, option.label),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  height: 20 / 14.5,
                                  fontWeight: selected == option
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: selected == option
                                      ? context.foreground
                                      : context.secondaryText,
                                ),
                              ),
                            ),
                            if (selected == option)
                              const RpIcon('contact_check', size: 16),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              InkWell(
                onTap: onGroups,
                child: SizedBox(
                  height: 44,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(uiLabel(context, '我的分组'), style: TextStyle(fontSize: 14.5)),
                        ),
                        RpIcon('contact_chevron', size: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _contactSecondary(BuildContext context) =>
    Color(context.dark ? 0xffcfd2dc : 0xff3b3e46);

class _ContactGroups extends StatelessWidget {
  const _ContactGroups(
    this.values,
    this.selected,
    this.onSelect, {
    required this.onManageGroups,
  });

  final List<String> values;
  final String selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onManageGroups;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          for (final value in values)
            Semantics(
              selected: selected == value,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                splashFactory: NoSplash.splashFactory,
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                onTap: () => onSelect(value),
                onLongPress: onManageGroups,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: Duration(
                        milliseconds: context.reducedMotion ? 0 : 160,
                      ),
                      style: TextStyle(
                        fontFamily: DefaultTextStyle.of(
                          context,
                        ).style.fontFamily,
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: selected == value
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected == value
                            ? context.foreground
                            : CompanionColors(context).muted,
                      ),
                      child: Text(value=="全部"||value=="自建"?uiLabel(context,value):value),
                    ),
                    if (selected == value)
                      Positioned(
                        bottom: 5,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(
                            begin: context.reducedMotion ? 1 : 0,
                            end: 1,
                          ),
                          duration: Duration(
                            milliseconds: context.reducedMotion ? 0 : 200,
                          ),
                          curve: companionEase,
                          builder: (context, progress, child) => Opacity(
                            opacity: progress.clamp(0.0, 1.0),
                            child: Transform.scale(
                              scaleX: .25 + .75 * progress,
                              child: child,
                            ),
                          ),
                          child: Container(
                            key: const ValueKey('lobby-filter-indicator'),
                            width: 16,
                            height: 2,
                            decoration: BoxDecoration(
                              color: context.foreground,
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _ContactViewSwitch extends StatelessWidget {
  const _ContactViewSwitch({required this.list, required this.onSelect});
  final bool list;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return SizedBox(
      width: 74,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 34,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(99),
            ),
            alignment: Alignment.centerLeft,
            child: AnimatedSlide(
              offset: Offset(list ? 1 : 0, 0),
              duration: Duration(milliseconds: context.reducedMotion ? 0 : 220),
              curve: companionEase,
              child: Container(
                key: const ValueKey('contact-thumb'),
                width: 34,
                height: 28,
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(99),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000),
                      offset: Offset(0, 1),
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final option in [false, true])
                Expanded(
                  child: Semantics(
                    label: uiLabel(context, option ? '列表视图' : '画廊视图'),
                    selected: option == list,
                    button: true,
                    child: InkWell(
                      overlayColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      splashFactory: NoSplash.splashFactory,
                      onTap: () => onSelect(option),
                      child: Padding(
                        padding: option
                            ? const EdgeInsets.only(right: 3)
                            : const EdgeInsets.only(left: 3),
                        child: Center(
                          child: companionIcon(
                            option ? 'list' : 'grid4',
                            17,
                            option == list ? c.fg : c.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PortraitCard extends StatelessWidget {
  const _PortraitCard({
    super.key,
    required this.role,
    required this.chat,
    required this.onOpen,
  });
  final ChatRole role;
  final ChatState chat;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => CompanionPress(
    tap: onOpen,
    longPress: onOpen,
    scale: .975,
    duration: 150,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _PortraitImage(role, chat),
          const Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              widthFactor: 1,
              heightFactor: .34,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Color(0x7a0c0e14),
                      Color(0x240c0e14),
                      Color(0x000c0e14),
                    ],
                    stops: [0, .56, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 11,
            right: 11,
            bottom: 9,
            child: Text(
              role.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                height: 1.25,
                fontWeight: FontWeight.w600,
                letterSpacing: -.145,
                color: Colors.white,
                shadows: [
                  Shadow(
                    color: Color(0x40000000),
                    offset: Offset(0, 1),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _PortraitImage extends StatelessWidget {
  const _PortraitImage(this.role, this.chat);
  final ChatRole role;
  final ChatState chat;
  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Color(context.dark ? 0xff17181d : 0xfff4f5f7),
      child: Center(
        child: ExcludeSemantics(
          child: Text(
            role.name.characters.firstOrNull ?? 'AI',
            style: const TextStyle(fontSize: 42),
          ),
        ),
      ),
    );
    Widget artwork(ImageProvider? image) => image == null
        ? placeholder
        : Image(
            image: image,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => placeholder,
          );
    return ValueListenableBuilder(
      valueListenable: chat.roleCover(role.name),
      builder: (context, cover, _) {
        final source = cover?.image;
        if (source != null) return artwork(source);
        if (role.card case final asset?)
          return artwork(AssetImage('assets/characters/$asset'));
        return ValueListenableBuilder(
          valueListenable: chat.rolePhoto(role.name),
          builder: (_, avatar, _) {
            if (avatar?.image case final image?) return artwork(image);
            final asset = role.image;
            if (asset == null) return placeholder;
            if (role.isBuiltInAssistant && role.motion != 'static') {
              return const CloudPortrait();
            }
            return artwork(AssetImage('assets/characters/$asset'));
          },
        );
      },
    );
  }
}

class _PortraitGrid extends SliverGridDelegate {
  _PortraitGrid(List<ChatRole> roles, this.extent, this.rtl) {
    // 奇偶项固定分列。按两列下一张卡的顶边合并，滚动时才能二分定位可见卡片。
    const gap = 11.0;
    final width = math.max(0.0, (extent - gap) / 2);
    final ends = [0.0, 0.0];
    final next = [0, 1];
    final tiles = <SliverGridGeometry>[];
    final furthest = <double>[];
    while (ordered.length < roles.length) {
      final left =
          next[0] < roles.length &&
          (next[1] >= roles.length || ends[0] <= ends[1]);
      final column = left ? 0 : 1;
      final role = roles[next[column]];
      next[column] += 2;
      indexes[ValueKey(role.name)] = ordered.length;
      ordered.add(role);
      final height = width / role.portraitRatio;
      tiles.add(
        SliverGridGeometry(
          scrollOffset: ends[column],
          crossAxisOffset: left != rtl ? 0 : width + gap,
          mainAxisExtent: height,
          crossAxisExtent: width,
        ),
      );
      final bottom = ends[column] + height;
      furthest.add(math.max(bottom, furthest.lastOrNull ?? 0));
      ends[column] = bottom + 12;
    }
    _layout = _PortraitLayout(tiles, furthest);
  }

  final double extent;
  final bool rtl;
  final ordered = <ChatRole>[];
  final indexes = <Key, int>{};
  late final _PortraitLayout _layout;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => _layout;

  @override
  bool shouldRelayout(_PortraitGrid oldDelegate) => this != oldDelegate;
}

class _PortraitLayout extends SliverGridLayout {
  const _PortraitLayout(this.tiles, this.furthest);

  final List<SliverGridGeometry> tiles;
  final List<double> furthest;

  int _firstWhere(bool Function(int) test) {
    var low = 0, high = tiles.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (test(mid)) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low;
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) => math.min(
    tiles.length - 1,
    _firstWhere((i) => furthest[i] >= scrollOffset),
  );

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      math.max(0, _firstWhere((i) => tiles[i].scrollOffset > scrollOffset) - 1);

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) => tiles[index];

  @override
  double computeMaxScrollOffset(int childCount) =>
      childCount == 0 ? 0 : furthest[childCount - 1];
}

// 名单滚动时只取当前行的设定。单改人设不会刷新用于排序的画廊目录。
final _contactDescriptions = Provider.autoDispose.family((ref, ChatState chat) {
  final roles = ref.watch(savedRolesProvider(chat));
  return {for (final role in roles) role.name: role.description};
});

class _ContactSummary extends ConsumerWidget {
  const _ContactSummary(this.chat, this.name);

  final ChatState chat;
  final String name;
  static final _spaces = RegExp(r'\s+');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final description = ref.watch(
      _contactDescriptions(chat).select((entries) => entries[name] ?? ''),
    );
    final excerpt = description.trim().characters.take(100).toString();
    return Text(
      excerpt.isEmpty ? '暂无设定' : excerpt.replaceAll(_spaces, ' '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        height: 1.35,
        fontWeight: FontWeight.w400,
        color: context.dark ? const Color(0xff7c818c) : const Color(0xff8e929b),
      ),
    );
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    super.key,
    required this.role,
    required this.chat,
    required this.onOpen,
    required this.onProfile,
    required this.onCall,
  });
  final ChatRole role;
  final ChatState chat;
  final VoidCallback onOpen, onProfile;
  final VoidCallback? onCall;

  Future<void> _more(BuildContext context) async {
    final action = await companionMenu<String>(context, [
      ('chat', 'bubbles', '发消息'),
      if (onCall != null) ('call', 'phone', '语音通话'),
      ('profile', 'circleUser', '角色资料'),
    ], center: true);
    if (!context.mounted) return;
    if (action == 'chat') onOpen();
    if (action == 'profile') onProfile();
    if (action == 'call') onCall?.call();
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onOpen,
    onLongPress: () => _more(context),
    onSecondaryTap: () => _more(context),
    splashFactory: NoSplash.splashFactory,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: Row(
        children: [
          CompanionPress(
            label: uiLabel(context, '{0}的资料', [role.name]),
            tap: onProfile,
            child: ExcludeSemantics(
              child: RoleAvatar(
                name: role.name,
                photo: chat.rolePhoto(role.name),
                image: role.image,
                animateCloud: role.motion != 'static',
                size: 44,
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  role.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    height: 1.32,
                    letterSpacing: -.15,
                    color: CompanionColors(context).fg,
                  ),
                ),
                const SizedBox(height: 2),
                _ContactSummary(chat, role.name),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
