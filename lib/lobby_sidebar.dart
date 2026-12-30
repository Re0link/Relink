part of 'lobby.dart';

class _SpaceReorderListener extends StatelessWidget {
  const _SpaceReorderListener({
    super.key,
    required this.index,
    required this.showMenu,
    required this.child,
  });
  final int index;
  final ValueChanged<Rect> showMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Rect anchor() {
      final box = context.findRenderObject()! as RenderBox;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    return Semantics(
      onLongPress: () => showMenu(anchor()),
      child: Listener(
        onPointerDown: (event) {
          final list = SliverReorderableList.of(context);
          final settings = MediaQuery.maybeGestureSettingsOf(context);
          list.startItemDragReorder(
            index: index,
            event: event,
            recognizer: _SpaceReorderGesture(anchor, showMenu)
              ..gestureSettings = settings,
          );
        },
        child: child,
      ),
    );
  }
}

class _SpaceReorderGesture extends gestures.DelayedMultiDragGestureRecognizer {
  _SpaceReorderGesture(this.anchor, this.showMenu);
  final Rect Function() anchor;
  final ValueChanged<Rect> showMenu;
  Timer? _hold;

  @override
  void addAllowedPointer(gestures.PointerDownEvent event) {
    final start = onStart!;
    final slop = gestures.computeHitSlop(event.kind, gestureSettings);
    onStart = (position) {
      final rect = anchor();
      final drag = start(position);
      if (drag == null) return null;
      _hold = Timer(const Duration(milliseconds: 300), () {
        drag.cancel();
        TouchCue.threshold.play();
        showMenu(rect);
      });
      return _SpaceDrag(drag, _hold!, slop * slop);
    };
    super.addAllowedPointer(event);
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }
}

class _SpaceDrag extends gestures.Drag {
  _SpaceDrag(this.drag, this.hold, this.slopSquared);
  final gestures.Drag drag;
  final Timer hold;
  Offset? _lift;
  final double slopSquared;

  @override
  void update(gestures.DragUpdateDetails details) {
    // MultiDrag's first update carries the down position and all pre-lift
    // motion. Once outside the lift radius, returning cannot reopen the menu.
    if (hold.isActive) {
      final lift = _lift;
      if (lift == null) {
        _lift = details.globalPosition + details.delta;
      } else if ((details.globalPosition - lift).distanceSquared >
          slopSquared) {
        hold.cancel();
      }
    }
    drag.update(details);
  }

  @override
  void end(gestures.DragEndDetails details) {
    hold.cancel();
    drag.end(details);
  }

  @override
  void cancel() {
    hold.cancel();
    drag.cancel();
  }
}

class LobbyShell extends StatelessWidget {
  const LobbyShell({super.key, required this.lobby, required this.child});
  final GlobalKey<LobbyState> lobby;
  final Widget child;

  @override
  Widget build(BuildContext context) => PushSidebar(
    panel: (close, leave) => _LobbySidebar(lobby.currentState!, close, leave),
    child: child,
  );
}

class _LobbySidebar extends StatelessWidget {
  const _LobbySidebar(this.lobby, this.close, this.leave);
  final LobbyState lobby;
  final VoidCallback close;
  final void Function(VoidCallback) leave;
  @override
  Widget build(BuildContext context) {
    final chat = lobby.widget.chat;
    final c = CompanionColors(context);
    void library(WidgetBuilder page) =>
        Navigator.of(context).push(libraryRoute<void>(context, page));
    Widget section(String title, {bool first = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 7, vertical: 12),
            height: 1 / MediaQuery.devicePixelRatioOf(context),
            color: c.soft,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(7, 0, 7, 5),
          child: Text(
            uiLabel(context, title),
            style: TextStyle(
              color: c.subtle,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
    Widget glyph(LibraryGlyph icon) => LibraryIcon(icon, size: 23, color: c.fg);
    Widget link(
      Widget icon,
      String label,
      VoidCallback tap, {
      bool selected = false,
      bool custom=false,
      Widget? trailing,
    }) => Semantics(
      selected: selected ? true : null,
      child: CompanionPress(
        tap: tap,
        scale: .985,
        duration: 120,
        fill: c.pressed,
        radius: 13,
        child: Container(
          height: 44,
          decoration: selected
              ? BoxDecoration(
                  color: c.pressed,
                  borderRadius: BorderRadius.circular(13),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Row(
            spacing: 14,
            children: [
              SizedBox.square(dimension: 27, child: Center(child: icon)),
              Expanded(
                child: Text(
                  custom ? label : uiLabel(context, label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: c.fg,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
    Widget util(
      Widget icon,
      String label,
      VoidCallback tap, {
      TouchCue cue = TouchCue.tap,
    }) => CompanionPress(
      label: uiLabel(context, label),
      tap: tap,
      cue: cue,
      fill: c.surface,
      scale: .9,
      duration: 120,
      child: SizedBox(width: 42, height: 38, child: Center(child: icon)),
    );
    return Material(
      key: const ValueKey('lobby-sidebar'),
      color: c.bg,
      child: Semantics(
        label: uiLabel(context, '侧边栏导航'),
        onDismiss: close,
        child: SafeArea(
          minimum: const EdgeInsets.fromLTRB(18, 52, 18, 26),
          child: Column(
            children: [
              Expanded(
                child: CustomScrollView(
                  primary: false,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 8, 12, 22),
                        child: Row(
                          children: [
                            Text(
                              appDisplayName,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.756,
                                color: c.fg,
                                height: 1.2,
                              ),
                            ),
                            Flexible(
                              fit: FlexFit.loose,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: RepaintBoundary(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: UpdateBadge(AppUpdates.instance, () {
                                      leave(() {
                                        if (lobby.mounted) {
                                          showAppUpdate(
                                            lobby.context,
                                            AppUpdates.instance,
                                          );
                                        }
                                      });
                                    }),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(child: section('导航栏', first: true)),
                    ValueListenableBuilder(
                      valueListenable: chat.sidebarOrder,
                      builder: (_, order, _) {
                        final boundary = LobbyTab.values.length;
                        // The section heading occupies one sliver slot, never a navigation slot.
                        int item(int slot) => slot > boundary ? slot - 1 : slot;
                        return SliverReorderableList(
                          itemCount: order.length + 1,
                          onReorderItem: (from, to) => chat.moveDockTab(
                            item(from),
                            to == boundary && from > boundary
                                ? boundary - 1
                                : item(to),
                          ),
                          onReorderStart: (_) => TouchCue.threshold.play(),
                          proxyDecorator: (child, index, animation) => Material(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(13),
                            child: child,
                          ),
                          itemBuilder: (_, index) {
                            if (index == boundary)
                              return KeyedSubtree(
                                key: const ValueKey('sidebar-more'),
                                child: section('更多'),
                              );
                            final tab = order[item(index)];
                            final active = tab.name == lobby._tab.name;
                            void open() {
                              if (index > boundary && tab == LobbyTab.plugins)
                                return library((_) => PluginsPage(chat: chat));
                              if (index > boundary &&
                                  tab == LobbyTab.connectors)
                                return library(
                                  (_) => ConnectorsPage(chat: chat),
                                );
                              leave(() => lobby._selectTab(tab));
                            }

                            final menu = tab.spaceId == null
                                ? null
                                : SpaceMenu(tab: tab, library: chat.spaces);
                            final row = link(
                              dockGlyph(tab, active, c.fg, 27),
                              tab.label,
                              open,
                              selected: active,
                              custom: tab.spaceId!=null,
                              trailing: active && menu != null
                                  ? Builder(
                                      builder: (anchor) => CompanionPress(
                                        key: ValueKey((
                                          'sidebar-space-menu',
                                          tab.spaceId,
                                        )),
                                        label: uiLabel(context, '管理空间'),
                                        tap: () => menu.show(anchor),
                                        child: SizedBox(
                                          width: 36,
                                          height: 44,
                                          child: Center(
                                            child: companionIcon(
                                              'ellipsis',
                                              22,
                                              c.subtle,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  : null,
                            );
                            final key = ValueKey(('sidebar-tab', tab));
                            if (menu == null) {
                              return ReorderableDelayedDragStartListener(
                                key: key,
                                index: index,
                                child: row,
                              );
                            }
                            return _SpaceReorderListener(
                              key: key,
                              index: index,
                              showMenu: (anchor) {
                                if (context.mounted)
                                  menu.show(context, anchorRect: anchor);
                              },
                              child: row,
                            );
                          },
                        );
                      },
                    ),
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          section('玩法'),
                          link(
                            glyph(LibraryGlyph.cards),
                            '互动卡片',
                            () => library(
                              (_) => InteractiveCardsDestination(chat: chat),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CompanionPress(
                      key: const ValueKey('lobby-sidebar-profile'),
                      tap: lobby._settings,
                      child: ProviderView(
                        provider: userProfileProvider(chat),
                        builder: (_, profile) => Semantics(
                          label: profile.displayName,
                          excludeSemantics: true,
                          child: Container(
                            decoration: c.ring().copyWith(boxShadow: const []),
                            child: RoleAvatar(
                              name: profile.displayName,
                              imageProvider: profile.image,
                              size: 42,
                              showBorder: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Container(
                      key: const ValueKey('lobby-sidebar-footer'),
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: c.ring().copyWith(boxShadow: const []),
                      child: Row(
                        spacing: 4,
                        children: [
                          util(
                            AppearanceGlyph(size: 23, color: c.fg),
                            '切换外观',
                            () => chat.setAppearance(
                              c.dark ? Appearance.light : Appearance.dark,
                            ),
                            cue: c.dark ? TouchCue.disable : TouchCue.enable,
                          ),
                          util(
                            companionIcon('settings', 20, c.fg),
                            '设置',
                            lobby._settings,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
