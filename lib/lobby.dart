import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart' as gestures;
import 'package:flutter/rendering.dart'
    show SliverConstraints, SliverGridGeometry, SliverGridLayout;
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show
        Consumer,
        ConsumerWidget,
        FutureProvider,
        Provider,
        ProviderListenableSelect,
        WidgetRef;
import 'package:material_ui/material_ui.dart';

import 'app_branding.dart';
import 'app_update.dart';
import 'app_update_dialog.dart';
import 'chat.dart' show inboxPortrait;
import 'chat_state.dart';
import 'companion_reply.dart' show companionInboxPreview;
import 'controls.dart';
import 'community_page.dart';
import 'resource_library.dart';
import 'work_folder_sheet.dart';
import 'design_widgets.dart';
import 'dsh_chat.dart' show DshChatNodes;
import 'glass_dock.dart';
import 'interactive_cards.dart';
import 'library_chrome.dart';
import 'spaces.dart';
import 'model_settings.dart';
import 'plugins.dart';
import 'role_catalog.dart';
import 'role_photo.dart';
import 'role_profile.dart';
import 'library_icons.dart';
import 'search.dart';
import 'settings.dart';
import 'sidebar_presentation.dart';
import 'companion_chrome.dart';
import 'companion_orb.dart';
import 'state_providers.dart';

part 'character_lobby.dart';
part 'lobby_sidebar.dart';

typedef _OpenConversation =
    Future<void> Function(BuildContext, {String? id, String? role});

class Lobby extends StatefulWidget {
  const Lobby({
    super.key,
    required this.chat,
    required this.version,
    this.initialInbox,
    required this.onOpenChat,
    this.onOpenCall,
    this.nextRouteAnimation,
  });
  final ChatState chat;
  final String version;

  final Future<void>? initialInbox;
  final Future<void> Function(
    BuildContext, {
    String? id,
    String? role,
    String? prompt,
  })
  onOpenChat;
  final _OpenConversation? onOpenCall;
  final Animation<double>? nextRouteAnimation;

  static Future<void>? prepareInitialInbox(
    ChatState source,
    ui.FlutterView? view,
  ) {
    if (view == null) return null;
    final height = view.physicalSize.height / view.devicePixelRatio;
    return source.prepareInbox(
      (height / MessageEntryContent.minimumHeight).ceil(),
    );
  }

  @override
  State<Lobby> createState() => LobbyState();
}

class LobbyState extends State<Lobby> {
  LobbyTab _tab = LobbyTab.messages;
  final _characterGroup = ValueNotifier('全部');
  final _characterSort = ValueNotifier(_CharacterSort.recent);
  final _contactQuery = ValueNotifier<String?>(null);

  bool _settingsOpen = false;
  ValueNotifier<bool>? _loadingInitialInbox;

  @override
  void initState() {
    super.initState();
    widget.chat.sidebarOrder.addListener(_syncSelection);
    if (widget.initialInbox case final ready?) {
      final loading = _loadingInitialInbox = ValueNotifier(true);
      void showMessages() {
        if (mounted) loading.value = false;
      }

      unawaited(
        ready.then(
          (_) => showMessages(),
          onError: (Object _) => showMessages(),
        ),
      );
    }
  }

  @override
  void dispose() {
    _loadingInitialInbox?.dispose();
    _characterGroup.dispose();
    _characterSort.dispose();
    _contactQuery.dispose();
    widget.chat.sidebarOrder.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (_tab.spaceId == null) return;
    final current = widget.chat.sidebarOrder.value
        .where((tab) => tab.name == _tab.name)
        .firstOrNull;
    if (current == null) {
      _selectTab(LobbyTab.messages);
    } else {
      // The menu reads live metadata. Renaming must not recreate a space.
      _tab = current;
    }
  }

  void returnToTab(LobbyTab tab) {
    _selectTab(tab);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _selectTab(LobbyTab tab) {
    if (tab == LobbyTab.createSpace) {
      final id = widget.chat.startSpaceWork(spaceWorkTemplate.$1);
      unawaited(
        widget.onOpenChat(context, id: id, prompt: spaceWorkTemplate.$3),
      );
      return;
    }
    if (_tab == tab) return;
    if (_tab == LobbyTab.characters) _contactQuery.value = null;
    setState(() => _tab = tab);
  }

  Future<void> _settings() async {
    if (_settingsOpen) return;
    _settingsOpen = true;
    try {
      await openRelinkSettings(context, widget.chat, widget.version);
    } finally {
      _settingsOpen = false;
    }
  }

  Future<void> _openRoleChat(ChatRole role) {
    final existing = widget.chat.conversationForRole(role.name);
    return widget.onOpenChat(context, id: existing?.id, role: role.name);
  }

  void _openPortrait(ChatRole role, String prompt) {
    if (!mounted) return;
    final id = widget.chat.startPortraitWork(role.name, prompt: prompt);
    unawaited(widget.onOpenChat(context, id: id, prompt: prompt));
  }

  Future<void> _addRole() async {
    final groups = widget.chat.roleGroups.value;
    final role = await openRoleProfile(
      context,
      widget.chat,
      onPortrait: _openPortrait,
      initialGroup: groups.contains(_characterGroup.value)
          ? _characterGroup.value
          : groups.contains('自建')
          ? '自建'
          : '',
    );
    if (mounted && role != null) {
      _characterGroup.value = role.category.isEmpty ? '全部' : role.category;
    }
  }

  Future<void> _editRole(ChatRole role) => openRoleProfile(
    context,
    widget.chat,
    role: role,
    onChat: _openRoleChat,
    onPortrait: _openPortrait,
  );

  void _openDrawer() => PushSidebar.open(context);

  @override
  Widget build(BuildContext context) => _LobbyKeyboardScope(
    child: ScaffoldKeyboardInsets(child: Builder(builder: _buildScaffold)),
  );

  Widget _buildScaffold(BuildContext context) {
    if (_tab.spaceId case final id?) {
      void exit() => _selectTab(LobbyTab.messages);
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped &&
              context.findAncestorStateOfType<PushSidebarState>()?.active !=
                  true)
            exit();
        },
        child: _LobbyViewport(
          child: SpaceScreen(
            key: ValueKey(id),
            id: id,
            library: widget.chat.spaces,
            chat: widget.chat,
            onDrawer: _openDrawer,
            onExit: exit,
          ),
        ),
      );
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final dockHeight = GlassDock.heightFor(bottomInset);
    final content = RepaintBoundary(
      child: ColoredBox(
        color: context.lobbyBackground,
        child: SafeArea(
          top: _tab != LobbyTab.models,
          bottom: false,
          child: _tab == LobbyTab.messages
              ? _activePage(dockHeight)
              : _LobbyViewport(child: _activePage(dockHeight)),
        ),
      ),
    );
    final bar = ValueListenableBuilder(
      valueListenable: widget.chat.dockOrder,
      builder: (_, order, _) =>
          GlassDock(order: order, selected: _tab, onSelect: _selectTab),
    );
    return Scaffold(
      backgroundColor: context.lobbyBackground,
      body: Stack(
        fit: StackFit.expand,
        children: [
          content,
          Positioned(left: 0, right: 0, bottom: 0, child: bar),
        ],
      ),
    );
  }

  Widget _activePage(double dockHeight) {
    if (_tab == LobbyTab.models) {
      return ModelSettingsPage(
        widget.chat,
        onLobbyDrawer: _openDrawer,
        bottomPadding: dockHeight + 16,
      );
    }
    if (_tab == LobbyTab.plugins || _tab == LobbyTab.connectors) {
      return Padding(
        padding: EdgeInsets.only(bottom: dockHeight),
        child: _tab == LobbyTab.plugins
            ? PluginsPage(chat: widget.chat, onDrawer: _openDrawer)
            : ConnectorsPage(chat: widget.chat, onDrawer: _openDrawer),
      );
    }
    if (_tab == LobbyTab.library)
      return ResourceLibraryPage(
        chat: widget.chat,
        onDrawer: _openDrawer,
        bottom: dockHeight,
      );
    if (_tab == LobbyTab.community) {
      return CommunityPage(onDrawer: _openDrawer, dockHeight: dockHeight);
    }
    return LobbyPage(
      _tab.label,
      key: ValueKey(_tab),
      onDrawer: _openDrawer,
      searchLabel: switch (_tab) {
        LobbyTab.messages => '搜索',
        LobbyTab.characters => '搜索角色',
        _ => null,
      },
      searchHint: switch (_tab) {
        LobbyTab.messages => '搜索角色或聊天记录',
        LobbyTab.characters => '搜索联系人',
        _ => null,
      },
      onQuery: _tab == LobbyTab.characters
          ? (q) => _contactQuery.value = q
          : null,
      searchResults: _tab == LobbyTab.messages
          ? (query, close) => _LobbyViewport(
              child: HistorySearchResults(
                chat: widget.chat,
                query: query,
                bottom: dockHeight,
                onSelected: (id) {
                  close();
                  widget.onOpenChat(context, id: id);
                },
              ),
            )
          : null,
      actions: [
        if (_tab == LobbyTab.characters)
          LobbyHeaderAction('plus', '添加角色', _addRole),
      ],
      dividerFollowsScroll: _tab != LobbyTab.characters,
      child: switch (_tab) {
        LobbyTab.messages => widget.chat.localDshEnabled
            ? Column(
                children: [
                  ServiceNotice(widget.chat),
                  Expanded(child: _messages(dockHeight)),
                ],
              )
            : _messages(dockHeight),
        LobbyTab.characters => _CharacterLobby(
          chat: widget.chat,
          group: _characterGroup,
          sort: _characterSort,
          searchQuery: _contactQuery,
          bottomPadding: dockHeight + 16,
          onEdit: _editRole,
          onChat: widget.onOpenChat,
          onCall: widget.onOpenCall,
        ),
        _ => throw StateError('Unknown lobby tab'),
      },
    );
  }

  Widget _messages(double dockHeight) {
    final loading = _loadingInitialInbox;
    if (loading == null || !loading.value) return _messageList(dockHeight);
    return ValueListenableBuilder(
      valueListenable: loading,
      builder: (context, loading, _) => loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : _messageList(dockHeight),
    );
  }

  Widget _messageList(double dockHeight) => ProviderView(
    provider: messageEntriesProvider(widget.chat),
    builder: (context, chats) {
      if (chats.isEmpty) {
        return Padding(
          padding: EdgeInsets.only(bottom: dockHeight),
          child: Center(
            child: Text(
              uiLabel(context, '暂无对话'),
              style: TextStyle(fontSize: 13, color: context.secondaryText),
            ),
          ),
        );
      }
      // Keep the same portrait and player when pinning moves a visible row.
      late final positions = {
        for (final (i, entry) in chats.indexed) entry.role: i,
      };
      return LobbyList(
        child: ListView.builder(
          key: const PageStorageKey('lobby-messages'),
          findChildIndexCallback: (key) =>
              key is ValueKey<String> ? positions[key.value] : null,
          scrollCacheExtent: const ScrollCacheExtent.pixels(0),
          padding: EdgeInsets.only(bottom: dockHeight + 14),
          itemCount: chats.length,
          itemBuilder: (context, index) {
            final chat = chats[index];
            return _RoleEntry(
              key: ValueKey(chat.role),
              chat: chat,
              source: widget.chat,
              photo: widget.chat.rolePhoto(chat.role),
              hasDivider: index > 0,
              nextRouteAnimation: widget.nextRouteAnimation,
              onTap: () => chat.id.isEmpty || widget.chat.pendingMode(chat.role)
                  ? widget.onOpenChat(context, role: chat.role)
                  : widget.onOpenChat(context, id: chat.id),
            );
          },
        ),
      );
    },
  );
}

class _LobbyKeyboardScope extends StatelessWidget {
  const _LobbyKeyboardScope({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => _LobbyInset(
    ModalRoute.isCurrentOf(context) == false
        ? 0
        : MediaQuery.viewInsetsOf(context).bottom,
    child: child,
  );
}

class _LobbyInset extends InheritedWidget {
  const _LobbyInset(this.height, {required super.child});
  final double height;

  @override
  bool updateShouldNotify(_LobbyInset old) => height != old.height;
}

class _LobbyViewport extends StatelessWidget {
  const _LobbyViewport({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      bottom: context.dependOnInheritedWidgetOfExactType<_LobbyInset>()!.height,
    ),
    child: child,
  );
}

final _inboxPreview = FutureProvider.autoDispose.family((
  ref,
  (ChatState, String, String?, String?, Message, bool) input,
) {
  final (source, id, session, origin, message, _) = input;
  return source.resolveInboxPreview(id, session, origin, message);
});

final _inboxRoles = Provider.autoDispose.family(
  (ref, ChatState source) => {
    for (final role in ref.watch(savedRolesProvider(source))) role.name: role,
  },
);

// Only session handoffs and busy edges affect this row. Stream fragments
// stay in the timeline. See "inbox portrait follows the active room".
final _inboxRun = Provider.autoDispose.family((
  ref,
  (ChatState, Conversation) input,
) {
  final (source, chat) = input;
  (DshChatNodes?, bool) read() {
    final session = source.officialChat(chat.dshSession);
    final nodes = session?.nodes ?? source.coldHistory(chat.dshSession);
    final busy =
        source.reply?.conversation == chat.id ||
        source.companionReplyQueuedFor(chat) ||
        source.retryingDshTurn(session) != null ||
        source.submittingAttachment &&
            source.attachmentInputFor(chat)?.conversationId == chat.id;
    return (nodes, busy);
  }

  final current = read();
  void update() {
    if (read() != current) ref.invalidateSelf();
  }

  source.addListener(update);
  ref.onDispose(() => source.removeListener(update));
  return current;
});

class _RoleEntry extends StatelessWidget {
  const _RoleEntry({
    super.key,
    required this.chat,
    required this.source,
    required this.photo,
    required this.hasDivider,
    required this.nextRouteAnimation,
    required this.onTap,
  });
  final Conversation chat;
  final ChatState source;
  final ValueListenable<RolePhoto?> photo;
  final bool hasDivider;
  final Animation<double>? nextRouteAnimation;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    final preview = chat.assistantPreview;
    return _MessageEntryPress(
      source: source,
      role: chat.role,
      nextRouteAnimation: nextRouteAnimation,
      onTap: onTap,
      child: Consumer(
        builder: (context, ref, _) {
          final role =
              ref.watch(
                _inboxRoles(source).select((roles) => roles[chat.role]),
              ) ??
              ChatRole(chat.role, '', category: '');
          final (nodes, generating) = chat.id.isEmpty
              ? (null, false)
              : ref.watch(_inboxRun((source, chat)));
          if (preview == null && role.opening.contains('{{user}}')) {
            ref.watch(userProfileProvider(source).select((p) => p.displayName));
          }
          final summary = preview ?? source.roleOpening(role);
          return inboxPortrait(
            context: context,
            chat: source,
            room: chat.id,
            role: role,
            nodes: nodes,
            generating: generating,
            builder: (label, motion) {
              final pinned = source.inboxPinned(chat.role);
              final previewLine = label != null
                    ? Text(
                        uiLabel(context, label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MessageEntryContent.previewStyle(context),
                      )
                    : summary == null
                    ? null
                    : _previewLine(context, summary);
              return MessageEntryContent(
                name: role.name,
                image: role.image,
                photo: photo,
                motion: motion,
                animateCloud: role.motion != 'static',
                hasDivider: hasDivider,
                title: role.name,
                updatedAt: chat.updatedAt,
                preview: pinned
                    ? Row(
                        spacing: 8,
                        children: [
                          Expanded(child: previewLine ?? const SizedBox.shrink()),
                          Semantics(
                            label: uiLabel(context, '已置顶'),
                            child: companionIcon('inboxPin', 14, context.subtle),
                          ),
                        ],
                      )
                    : previewLine,
              );
            },
          );
        },
      ),
    );
  }

  Widget _previewLine(BuildContext context, Message message) {
    final style = MessageEntryContent.previewStyle(context);
    Widget line(String? text) => ExcludeSemantics(
      excluding: text == null,
      child: Text(
        text ?? ' ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );

    if (source.cachedInboxPreview(chat, message) case final preview?)
      return line(preview);
    if (message.companionBubble == null && message.dshReply == null) {
      return line(companionInboxPreview(message.text));
    }
    final waiting = line(null);
    return Consumer(
      builder: (_, ref, _) {
        final connected = ref.watch(
          hostStatusProvider(source).select(
            (status) => status == DshHostStatus.connected,
          ),
        );
        if (!connected && !source.canReadLocalHistory(chat.dshOrigin)) {
          return waiting;
        }
        final result = ref.watch(
          _inboxPreview((
            source,
            chat.id,
            chat.dshSession,
            chat.dshOrigin,
            message,
            connected,
          )),
        );
        final text = result.value;
        return text == null ? waiting : line(text);
      },
    );
  }
}

class _MessageEntryPress extends StatefulWidget {
  const _MessageEntryPress({
    required this.source,
    required this.role,
    required this.nextRouteAnimation,
    required this.onTap,
    required this.child,
  });

  final ChatState source;
  final String role;
  final Animation<double>? nextRouteAnimation;
  final Future<void> Function() onTap;
  final Widget child;

  @override
  State<_MessageEntryPress> createState() => _MessageEntryPressState();
}

class _MessageEntryPressState extends State<_MessageEntryPress> {
  bool _pressed = false;
  bool _opening = false;
  bool _menuOpen = false;
  Offset? _touch;
  Animation<double>? _incoming;

  Future<void> _more() async {
    if (_opening || _menuOpen) return;
    final pinned = widget.source.inboxPinned(widget.role);
    final box = context.findRenderObject()! as RenderBox;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    final anchor = Rect.fromCenter(
      center: Offset(_touch?.dx ?? bounds.center.dx, bounds.center.dy),
      width: 0,
      height: bounds.height,
    );
    setState(() => _menuOpen = true);
    final result = await companionMenu<String>(
      context,
      [
        ('pin', pinned ? 'unpin' : 'inboxPin', pinned ? '取消置顶' : '置顶'),
        ('hide', 'hideChat', '隐藏会话'),
      ],
      center: true,
      anchorRect: anchor,
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    if (result == 'pin') widget.source.toggleInboxPin(widget.role);
    if (result == 'hide') widget.source.hideInboxEntry(widget.role);
  }

  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    _incoming = widget.nextRouteAnimation
      ?..addStatusListener(_onTransitionStatus);
    try {
      await widget.onTap();
    } finally {
      if (mounted) _finishOpening();
    }
  }

  void _onTransitionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.reverse) {
      _finishOpening();
    }
  }

  void _finishOpening() {
    if (!_opening) return;
    _incoming?.removeStatusListener(_onTransitionStatus);
    _incoming = null;
    setState(() => _opening = false);
  }

  @override
  void dispose() {
    _incoming?.removeStatusListener(_onTransitionStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: _pressed || _opening || _menuOpen
        ? context.highlight
        : widget.source.inboxPinned(widget.role)
        ? Color(context.dark ? 0xff1b1b1e : 0xfff5f6f8)
        : Colors.transparent,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: _open,
        onTapDown: (event) => _touch = event.globalPosition,
        onSecondaryTapDown: (event) => _touch = event.globalPosition,
        onLongPress: _more,
        onSecondaryTap: _more,
        onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
        highlightColor: Colors.transparent,
        hoverColor: context.highlight,
        splashFactory: NoSplash.splashFactory,
        child: widget.child,
      ),
    ),
  );
}
