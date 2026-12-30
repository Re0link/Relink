import 'app_language.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'app_branding.dart';
import 'companion_orb.dart';
import 'chat_display.dart';
import 'controls.dart';
import 'role_photo.dart';

class DesignHeader extends StatelessWidget {
  const DesignHeader({
    super.key,
    this.title,
    required this.leading,
    this.trailing,
    this.titleSize = 18,
    this.sidePadding = 14,
    this.height = 60,
  });

  final Widget leading;
  final Widget? title, trailing;
  final double titleSize, sidePadding, height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: sidePadding),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (title case final title?)
            DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: titleSize,
                fontWeight: FontWeight.w600,
                letterSpacing: -.18,
              ),
              child: title,
            ),
          Align(alignment: AlignmentDirectional.centerStart, child: leading),
          if (trailing != null)
            Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
        ],
      ),
    ),
  );
}

class LobbyHeader extends StatelessWidget {
  const LobbyHeader(
    this.title, {
    super.key,
    required this.actions,
    required this.onDrawer,
    this.dividerVisible,
    this.showDivider = true,
    this.whiteForeground = false,
  });

  final String? title;
  final List<LobbyHeaderAction> actions;
  final VoidCallback onDrawer;
  final ValueListenable<bool>? dividerVisible;
  final bool showDivider;
  final bool whiteForeground;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      DesignHeader(
        // The 44 dp target and the SVG already inset the visible glyph by 13 dp.
        sidePadding: 0,
        title: switch (title) {
          final title? => Semantics(
            header: true,
            child: Text(
              uiLabel(context, title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: whiteForeground
                  ? const TextStyle(color: Colors.white)
                  : null,
            ),
          ),
          _ => null,
        },
        leading: RoundAction(
          'header_badge_sidebar',
          '侧边栏',
          onDrawer,
          tint: whiteForeground ? Colors.white : null,
          style: RoundStyle.lobby,
          hitSize: 44,
          discSize: 44,
          iconSize: 25,
          activeFill: Colors.transparent,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            for (final action in actions)
              action.buildButton(
                bare: true,
                tint: whiteForeground ? Colors.white : null,
              ),
          ],
        ),
      ),
      if (showDivider) _headerLine(context, dividerVisible),
    ],
  );
}

Widget _headerLine(
  BuildContext context, [
  ValueListenable<bool>? dividerVisible,
]) => Positioned(
  left: 0,
  right: 0,
  bottom: 0,
  height: .5,
  child: IgnorePointer(
    child: RepaintBoundary(
      key: const ValueKey('lobby-header-divider'),
      child: CustomPaint(
        painter: LobbyDividerPainter.forTheme(
          context.dark,
          visible: dividerVisible,
        ),
      ),
    ),
  ),
);

typedef LobbySearchResults =
    Widget Function(ValueListenable<String> query, VoidCallback close);

class InlineSearchBar extends StatefulWidget {
  const InlineSearchBar({
    super.key,
    required this.hint,
    required this.onChanged,
    required this.onCancel,
    this.height = 60,
  });
  final String hint;
  final double height;
  final VoidCallback onCancel;
  final ValueChanged<String> onChanged;
  @override
  State<InlineSearchBar> createState() => _InlineSearchBarState();
}

class _InlineSearchBarState extends State<InlineSearchBar> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: Padding(
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(
        children: [
          Expanded(
            child: DecoratedBox(
              key: const ValueKey('library-search-field'),
              decoration: BoxDecoration(
                color: Color(context.dark ? 0xff222327 : 0xfff1f2f4),
                borderRadius: BorderRadius.circular(24),
              ),
              child: SizedBox(
                height: 40,
                child: Row(
                  children: [
                    const SizedBox(width: 13),
                    RpIcon('contact_search', size: 16, color: context.subtle),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        autofocus: true,
                        onChanged: widget.onChanged,
                        textInputAction: TextInputAction.search,
                        textAlignVertical: TextAlignVertical.center,
                        style: TextStyle(
                          fontSize: 15,
                          color: context.foreground,
                        ),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          hintText: uiLabel(context, widget.hint),
                          hintStyle: TextStyle(color: context.subtle),
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _text,
                      builder: (_, value, _) => value.text.isEmpty
                          ? const SizedBox(width: 12)
                          : IconButton(
                              tooltip: uiLabel(context, '清空搜索'),
                              icon: Icon(
                                Icons.cancel,
                                size: 17,
                                color: context.subtle,
                              ),
                              onPressed: () {
                                _text.clear();
                                widget.onChanged('');
                                _focus.requestFocus();
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: context.foreground,
              minimumSize: const Size(56, 44),
            ),
            onPressed: () {
              _focus.unfocus();
              widget.onCancel();
            },
            child: Text(
              uiLabel(context, '取消'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    ),
  );
}

class LobbyPage extends StatefulWidget {
  const LobbyPage(
    this.title, {
    super.key,
    required this.actions,
    required this.onDrawer,
    required this.child,
    this.dividerFollowsScroll = true,
    this.cover,
    this.searchHint,
    this.searchLabel,
    this.searchResults,
    this.onQuery,
  });

  final String title;
  final List<LobbyHeaderAction> actions;
  final VoidCallback onDrawer;
  final Widget child;
  final bool dividerFollowsScroll;
  final ({double extent, ValueListenable<Object?> image})? cover;
  final String? searchHint, searchLabel;
  final LobbySearchResults? searchResults;
  final ValueChanged<String?>? onQuery;

  @override
  State<LobbyPage> createState() => _LobbyPageState();
}

class _LobbyPageState extends State<LobbyPage> {
  final _atTop = ValueNotifier(true);
  final _query = ValueNotifier('');
  bool _open = false;
  void _change(String value) {
    final key = value.trim().toLowerCase();
    if (key == _query.value) return;
    _query.value = key;
    widget.onQuery?.call(key);
  }

  void _toggle() {
    if (_open) FocusScope.of(context).unfocus();
    setState(() => _open = !_open);
    _query.value = '';
    widget.onQuery?.call(_open ? '' : null);
  }

  @override
  void dispose() {
    _atTop.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The header listens only to opening/closing. Input goes directly to
    // the active result set and keeps the page and dock mounted.
    final searching = _open && widget.searchHint != null;
    final results = searching ? widget.searchResults : null;
    final cover = widget.cover;
    Widget header(bool transparent, {bool white = false}) => searching
        ? Stack(
            children: [
              InlineSearchBar(
                hint: widget.searchHint!,
                onChanged: _change,
                onCancel: _toggle,
              ),
              _headerLine(context),
            ],
          )
        : LobbyHeader(
            widget.title,
            actions: [
              if (widget.searchLabel != null)
                LobbyHeaderAction(
                  'search',
                  widget.searchLabel!,
                  widget.searchHint == null ? null : _toggle,
                ),
              ...widget.actions,
            ],
            onDrawer: widget.onDrawer,
            whiteForeground: white,
            showDivider: !transparent,
            dividerVisible: cover == null && widget.dividerFollowsScroll
                ? _atTop
                : null,
          );
    final content = Offstage(
      offstage: results != null,
      child: widget.dividerFollowsScroll
          ? _LobbyScrollScope(
              _atTop,
              threshold: cover?.extent ?? 0,
              child: widget.child,
            )
          : widget.child,
    );
    return PopScope(
      canPop: !searching,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && searching) _toggle();
      },
      child: cover == null
          ? Column(
              children: [
                header(false),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      content,
                      if (results != null) results(_query, _toggle),
                    ],
                  ),
                ),
              ],
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                content,
                if (results != null)
                  SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 60),
                      child: results(_query, _toggle),
                    ),
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder(
                    valueListenable: _atTop,
                    builder: (context, overCover, _) {
                      final transparent = !searching && overCover;
                      Widget bar(bool white) =>
                          AnnotatedRegion<SystemUiOverlayStyle>(
                            value: white || context.dark
                                ? SystemUiOverlayStyle.light
                                : SystemUiOverlayStyle.dark,
                            child: ColoredBox(
                              color: transparent
                                  ? Colors.transparent
                                  : context.lobbyBackground,
                              child: SafeArea(
                                bottom: false,
                                child: header(transparent, white: white),
                              ),
                            ),
                          );
                      if (!transparent) return bar(false);
                      return ValueListenableBuilder(
                        valueListenable: cover.image,
                        builder: (_, photo, _) => bar(photo != null),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _LobbyScrollScope extends InheritedWidget {
  const _LobbyScrollScope(
    this.atTop, {
    required this.threshold,
    required super.child,
  });

  final double threshold;

  final ValueNotifier<bool> atTop;

  @override
  bool updateShouldNotify(_LobbyScrollScope oldWidget) =>
      atTop != oldWidget.atTop || threshold != oldWidget.threshold;
}

class LobbyList extends StatefulWidget {
  const LobbyList({super.key, required this.child});

  final Widget child;

  @override
  State<LobbyList> createState() => _LobbyListState();
}

class _LobbyListState extends State<LobbyList> {
  ValueNotifier<bool>? _atTop;
  double _threshold = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context
        .dependOnInheritedWidgetOfExactType<_LobbyScrollScope>();
    _atTop = scope?.atTop;
    _threshold = scope?.threshold ?? 0;
  }

  @override
  void deactivate() {
    if (_threshold == 0) _atTop?.value = true;
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    final atTop = _atTop;
    if (atTop == null) return widget.child;
    return NotificationListener<Notification>(
      onNotification: (notice) {
        final metrics = switch (notice) {
          ScrollUpdateNotification(depth: 0, :final metrics) ||
          ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
          _ => null,
        };
        if (metrics != null && metrics.axis == Axis.vertical) {
          // 滚动只在跨过封面或列表顶端时通知顶栏，封面和服务列表不订阅逐帧位置。
          atTop.value = metrics.pixels <= metrics.minScrollExtent + _threshold;
        }
        return false;
      },
      child: widget.child,
    );
  }
}

class LobbyDividerPainter extends CustomPainter {
  LobbyDividerPainter._(Color color, {this.visible})
    : _paint = (Paint()
        ..color = color
        ..isAntiAlias = false
        ..strokeWidth = 0),
      super(repaint: visible);

  static const _lightColor = Color(0x110d0d0d);
  static const _darkColor = Color(0x20ffffff);
  static final _light = LobbyDividerPainter._(_lightColor);
  static final _dark = LobbyDividerPainter._(_darkColor);

  factory LobbyDividerPainter.forTheme(
    bool dark, {
    ValueListenable<bool>? visible,
  }) => visible == null
      ? (dark ? _dark : _light)
      : LobbyDividerPainter._(
          dark ? _darkColor : _lightColor,
          visible: visible,
        );

  final Paint _paint;
  final ValueListenable<bool>? visible;

  @override
  void paint(Canvas canvas, Size size) {
    if (visible?.value == false) return;
    final center = size.height / 2;
    canvas.drawLine(Offset(0, center), Offset(size.width, center), _paint);
  }

  @override
  bool shouldRepaint(LobbyDividerPainter previous) =>
      _paint.color != previous._paint.color || visible != previous.visible;
}

class LobbyHeaderAction extends StatelessWidget {
  const LobbyHeaderAction(this.icon, this.label, this.onTap, {super.key});

  final String icon, label;
  final VoidCallback? onTap;

  Widget buildButton({bool bare = false, Color? tint}) => RoundAction(
    switch ((bare, icon)) {
      (true, 'search' || 'plus') => 'header_badge_$icon',
      (true, 'more_h_wide') => 'header_badge_more',
      _ => icon,
    },
    label,
    onTap,
    key: bare ? key : null,
    tint: tint,
    style: bare ? RoundStyle.lobby : RoundStyle.group,
    hitSize: bare ? 44 : 40,
    discSize: bare ? 44 : 40,
    activeFill: bare ? Colors.transparent : null,
    iconSize: switch ((bare, icon)) {
      (true, 'search' || 'plus') => 25,
      (true, 'more_h_wide') => 23,
      (true, _) => 27,
      (false, 'search') => 19,
      (false, 'retry') => 18,
      (false, _) => 20,
    },
  );

  @override
  Widget build(BuildContext context) => buildButton();
}

class ActionGroup extends StatelessWidget {
  const ActionGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: controlSurface(context.dark),
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class SettingsRows extends StatelessWidget {
  const SettingsRows(this.items, {super.key, this.rowRadius});

  final List<Widget> items;
  final double? rowRadius;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 2,
    children: [
      for (final (index, item) in items.indexed)
        Material(
          color: context.panel,
          borderRadius: switch (rowRadius) {
            final double radius => BorderRadius.circular(radius),
            null => BorderRadius.vertical(
              top: Radius.circular(index == 0 ? 22 : 4),
              bottom: Radius.circular(index == items.length - 1 ? 22 : 4),
            ),
          },
          clipBehavior: Clip.antiAlias,
          child: item,
        ),
    ],
  );
}

class RoleAvatar extends StatelessWidget {
  const RoleAvatar({
    super.key,
    required this.name,
    required this.size,
    this.image,
    this.imageProvider,
    this.photo,
    this.shape = AvatarShape.circle,
    this.radius,
    this.showBorder = true,
    this.animateCloud = false,
  });

  final String name;
  final String? image;
  final ImageProvider? imageProvider;
  final ValueListenable<RolePhoto?>? photo;
  final double size;
  final double? radius;
  final AvatarShape shape;
  final bool showBorder;
  final bool animateCloud;

  @override
  Widget build(BuildContext context) {
    final photo = this.photo;
    return photo == null
        ? _avatar(context)
        : ValueListenableBuilder(
            valueListenable: photo,
            builder: (context, selected, _) =>
                _avatar(context, selected?.image),
          );
  }

  Widget _avatar(BuildContext context, [ImageProvider? selected]) {
    final corners = BorderRadius.circular(radius ?? size * shape.radius);
    final source =
        selected ??
        imageProvider ??
        (image == null ? null : AssetImage('assets/characters/$image'));
    final face = animateCloud && image == assistantAvatarAsset &&
            selected == null && imageProvider == null
        ? const CloudPortrait()
        : source == null
        ? ColoredBox(
            color: context.bubble,
            child: Center(
              child: Text(
                name.characters.firstOrNull ?? 'AI',
                style: TextStyle(
                  fontSize: size * .4,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          )
        // Returning to the inbox re-resolves paused images. Keep the painted
        // frame on cache misses only while this is still the same avatar.
        : Image(
            key: ValueKey(source),
            image: source,
            gaplessPlayback: true,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          );
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: corners,
        child: showBorder
            ? DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: corners,
                  border: Border.all(
                    color: context.foreground.withValues(
                      alpha: context.dark ? .14 : .09,
                    ),
                    width: .75,
                  ),
                ),
                position: DecorationPosition.foreground,
                child: face,
              )
            : face,
      ),
    );
  }
}

class DesignSearchField extends StatelessWidget {
  const DesignSearchField({
    super.key,
    required this.hint,
    this.onChanged,
    this.onTap,
    this.autofocus = false,
    this.height = 44,
  });

  final String hint;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final bool autofocus;
  final double height;

  @override
  Widget build(BuildContext context) => Material(
    color: context.bubble,
    borderRadius: const BorderRadius.all(Radius.circular(10)),
    child: InkWell(
      borderRadius: const BorderRadius.all(Radius.circular(10)),
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            spacing: 8,
            children: [
              RpIcon('search', size: 17, color: context.secondaryText),
              Expanded(
                child: onTap != null
                    ? Text(
                        uiLabel(context, hint),
                        style: TextStyle(
                          color: context.secondaryText,
                          fontSize: 14,
                        ),
                      )
                    : TextField(
                        autofocus: autofocus,
                        onChanged: onChanged,
                        cursorColor: accent,
                        style: TextStyle(
                          fontSize: height == 44 ? 15 : 14,
                          color: context.foreground,
                        ),
                        decoration: InputDecoration(
                          hintText: uiLabel(context, hint),
                          hintStyle: TextStyle(color: context.secondaryText),
                          border: InputBorder.none,
                          isCollapsed: true,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ChatSheetHeader extends StatelessWidget {
  const ChatSheetHeader(this.title, {super.key, this.onBack,this.trailing});
  final Widget? trailing;
  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => DesignHeader(
    height: 48,
    sidePadding: 8,
    titleSize: 17,
    trailing:trailing,
    title: Semantics(
      header: true,
      child: Text(uiLabel(context, title), style: TextStyle(color: context.foreground)),
    ),
    leading: onBack == null
        ? const SizedBox.shrink()
        : RoundAction('back', '返回工具箱', onBack!, iconSize: 19),
  );
}

Future<T?> designSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  double horizontalInset = 20,
}) => showModalBottomSheet<T>(
  context: context,
  backgroundColor: context.drawer,
  barrierColor: const Color(0x73000000),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
  ),
  isScrollControlled: true,
  builder: (context) => SafeArea(
    top: false,
    minimum: EdgeInsets.fromLTRB(horizontalInset, 12, horizontalInset, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.foreground.withValues(alpha: .25),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 14),
        Flexible(child: builder(context)),
      ],
    ),
  ),
);

void designNotice(BuildContext context, String content) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(uiLabel(context, content), textAlign: TextAlign.center),
      behavior: SnackBarBehavior.floating,
      width: 240,
      shape: const StadiumBorder(),
      duration: const Duration(milliseconds: 1700),
    ),
  );
}

class MessageEntryContent extends StatelessWidget {
  static const _leadingInset = 13.0;
  static const _trailingInset = 16.0;
  static const _avatarSize = 50.0;
  static const _gap = 11.0;
  static const _topInset = 10.0;
  static const _bottomInset = 11.0;
  static const minimumHeight = _topInset + _avatarSize + _bottomInset;

  const MessageEntryContent({
    super.key,
    required this.name,
    required this.image,
    required this.photo,
    required this.hasDivider,
    required this.title,
    this.updatedAt,
    this.preview,
    this.motion,
    this.animateCloud = false,
  });
  final String name, title;
  final String? image;
  final ValueListenable<RolePhoto?> photo;
  final bool hasDivider;
  final DateTime? updatedAt;
  final Widget? preview;
  final Widget Function(Widget)? motion;
  final bool animateCloud;
  static TextStyle previewStyle(BuildContext context) =>
      TextStyle(fontSize: 13.5, height: 1.38, color: context.secondaryText);

  @override
  Widget build(BuildContext context) {
    final date = updatedAt?.toLocal();
    final time = date == null ? null : _activityLabel(context, date);
    final avatar = RoleAvatar(
      name: name,
      image: image,
      photo: photo,
      radius: 5,
      size: _avatarSize,
      animateCloud: animateCloud && motion == null,
      showBorder: false,
    );
    final row = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        _leadingInset,
        _topInset,
        _trailingInset,
        _bottomInset,
      ),
      child: Row(
        spacing: _gap,
        children: [
          if (motion == null)
            avatar
          else
            SizedBox.square(
              dimension: _avatarSize,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: motion!(avatar),
              ),
            ),
          Expanded(child: _entryDetails(context, time)),
        ],
      ),
    );
    return Stack(
      children: [
        row,
        if (hasDivider)
          PositionedDirectional(
            start: _leadingInset + _avatarSize + _gap,
            end: 0,
            top: 0,
            height: .5,
            child: IgnorePointer(
              child: CustomPaint(
                key: const ValueKey('message-entry-divider'),
                painter: LobbyDividerPainter.forTheme(context.dark),
              ),
            ),
          ),
      ],
    );
  }

  Widget _entryDetails(BuildContext context, String? time) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 2,
    children: [
      Row(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                height: 1.375,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (time != null)
            Text(
              time,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: context.subtle,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
      if (preview != null) preview!,
    ],
  );
}

String _activityLabel(BuildContext context, DateTime date) {
  final now = DateTime.now();
  final today = DateTime.utc(now.year, now.month, now.day);
  final day = DateTime.utc(date.year, date.month, date.day);
  final elapsed = today.difference(day).inDays;
  if (elapsed == 0) {
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );
  }
  if (elapsed == 1) return uiLabel(context,'昨天');
  if (elapsed > 1 && elapsed < 7) return uiLabel(context,'{0} 天前',[elapsed]);
  if (elapsed >= 7 && elapsed < 14) return uiLabel(context,'上周');
  if (elapsed >= 14 && elapsed < 21) return uiLabel(context,'两周前');
  if (AppLanguage.of(context)!=AppLanguage.zh) return MaterialLocalizations.of(context).formatShortDate(date);
  return date.year == now.year
      ? '${date.month}月${date.day}日'
      : '${date.year}/${date.month}/${date.day}';
}
