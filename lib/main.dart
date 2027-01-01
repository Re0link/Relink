import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_diagnostics.dart';
import 'app_language.dart';
import 'app_branding.dart';
import 'app_update.dart';
import 'app_update_dialog.dart';
import 'chat.dart';
import 'chat_beauty.dart';
import 'font_library.dart';
import 'chat_state.dart';
import 'cloud_host.dart';
import 'controls.dart';
import 'lobby.dart';
import 'lobby_tab.dart';
import 'plugins.dart';
import 'rich_message_html.dart' show prepareNextRichHtmlView;
import 'state_providers.dart';
import 'space_library.dart';
import 'user_profile.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    AppDiagnostics.record('framework', AppDiagnostics.reason(details.exception));
    report?.call(details);
  };
  final dispatcher = binding.platformDispatcher;
  final unhandled = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    AppDiagnostics.record('async', AppDiagnostics.reason(error));
    return unhandled?.call(error, stack) ?? false;
  };
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'ZCOOL KuaiLe',
    ], await rootBundle.loadString('assets/fonts/ZCOOLKuaiLe-OFL.txt'));
  });
  const store = PreviewStore();
  final mobile =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final spaces = SpaceLibrary();
  final (_, saved, version, _) = await (
    spaces.ready.catchError((Object error) {
      debugPrint('Space index: $error');
    }),
    store.load(),
    store.version(),
    mobile
        ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
        : Future<void>.value(),
  ).wait;
  final chat = await ChatState.restore(
    store,
    saved,
    spaces: spaces,
    localDshEnabled: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
  );
  final initialInbox = Lobby.prepareInitialInbox(
    chat,
    WidgetsBinding.instance.platformDispatcher.views.firstOrNull,
  );
  unawaited(chat.backgrounds.load().then<void>((_) {}, onError: (Object _) {}));
  unawaited(chat.startLocalDsh());
  runApp(RelinkApp(chat: chat, version: version, initialInbox: initialInbox));
}

class RelinkApp extends StatefulWidget {
  const RelinkApp({
    super.key,
    required this.chat,
    required this.version,
    this.initialInbox,
    this.embedded = false,
  });

  final ChatState chat;
  final String version;

  final Future<void>? initialInbox;
  final bool embedded;

  @override
  State<RelinkApp> createState() => _RelinkAppState();
}

class _RelinkAppState extends State<RelinkApp> {
  final _draft = TextEditingController();
  final _lobby = GlobalKey<LobbyState>();
  final _approvals = ApprovalNavigation();
  final _lobbySurface = SnapshotController();
  final _focus = FocusNode();
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _draft.addListener(_prepareDshDraft);
    if (!widget.embedded) {
      if (!kIsWeb && Platform.isAndroid) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(
            AppUpdates.instance.attach(() {
              final lobby = _lobby.currentContext;
              if (lobby != null) showAppUpdate(lobby, AppUpdates.instance);
            }),
          );
        });
      }
      if (widget.chat.localDshEnabled) {
        const MethodChannel('app.rp.preview/platform').setMethodCallHandler((
          call,
        ) async {
          if (call.method == 'openApproval' ||
              call.method == 'rejectApproval') {
            return _handleApproval(call);
          }
          if (call.method == 'localDshExited')
            await widget.chat.localDshExited();
          return null;
        });
      }
      _lifecycle = AppLifecycleListener(
        onHide: () => widget.chat.pauseDshPolling(),
        onResume: () => unawaited(widget.chat.resumeDshPolling()),
      );
    }
  }

  void _prepareDshDraft() => widget.chat.prepareDshDraft(_draft.text);

  Future<bool> _handleApproval(MethodCall call) async {
    if (call.arguments case {
      'source': final String source,
      'owner': final String owner,
      'sessionId': final String session,
      'id': final String request,
    }) {
      final local = widget.chat;
      final link = source == 'local' ? null : CloudHosts.of(local).value;
      if (source != 'local' &&
          (link == null ||
              link.closed ||
              link.owner != owner ||
              link.chat.cloudOrigin != source))
        return false;
      final chat = link?.chat ?? local;
      final remote = link == null
          ? local.localDshConnection
          : chat.dshConnection;
      if (remote == null) return false;
      final record = chat.conversations
          .where(
            (row) =>
                row.dshSession == session &&
                row.dshOrigin == chat.dshOrigin &&
                local.existingRoleId(row.role) == owner,
          )
          .firstOrNull;
      if (record == null) return false;
      if (call.method == 'rejectApproval') {
        try {
          await remote.answerReview(session, request, false);
          return true;
        } catch (_) {
          return false;
        }
      }
      if (_approvals.open(record.id, link)) return true;
      final lobby = _lobby.currentContext;
      if (lobby == null) return false;
      Navigator.of(lobby).popUntil((route) => route.isFirst);
      if (link != null) {
        chat.open(record.id);
        _approvals.initialCloud = link;
      }
      unawaited(
        _openLobbyChat(
          lobby,
          id: link == null ? record.id : null,
          role: record.role,
        ),
      );
      return true;
    }
    return false;
  }

  Future<void> _openLobbyChat(
    BuildContext context, {
    String? id,
    String? role,
    String? prompt,
    bool call = false,
  }) async {
    final chat = widget.chat;
    if (id != null) {
      chat.open(id);
      if (chat.prepareLocalChat() case final history?) await history;
      if (!context.mounted || chat.openId != id) return;
    } else {
      final target = role ?? chat.activeRole;
      chat.newConversation(target, work: chat.pendingWork(target));
      chat.restoreInboxEntry(chat.activeRole);
    }
    _draft.value = chat.readComposer(prompt: prompt);
    final route = _conversationRoute(
      context,
      const RouteSettings(name: '/chat'),
      call: call,
    );
    final popped = Navigator.of(context).push(route);
    if (prompt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && route.isCurrent && chat.openId == id) {
          _focus.requestFocus();
        }
      });
    }
    // Only the foreground chat moves. Reuse the stationary lobby including
    // its glass dock until the slide finishes, then release the raster.
    final animation = route.animation!;
    void updateSurface(AnimationStatus status) {
      if (mounted) _lobbySurface.allowSnapshotting = status.isAnimating;
    }

    animation.addStatusListener(updateSurface);
    updateSurface(animation.status);
    unawaited(
      route.completed.whenComplete(() {
        animation.removeStatusListener(updateSurface);
        if (mounted) prepareNextRichHtmlView();
      }),
    );
    await popped;
  }

  @override
  void dispose() {
    if (!widget.embedded && !kIsWeb && Platform.isAndroid) {
      AppUpdates.instance.detach();
    }
    _lifecycle?.dispose();
    if (!widget.embedded && widget.chat.localDshEnabled) {
      const MethodChannel('app.rp.preview/platform').setMethodCallHandler(null);
    }
    _lobbySurface.dispose();
    _draft.dispose();
    _focus.dispose();

    super.dispose();
  }

  Route<void>? _route(BuildContext context, RouteSettings settings) {
    if (settings.name == '/plugins') {
      return pageRoute<void>(
        context,
        (_) => PluginsPage(chat: widget.chat),
        settings: settings,
      );
    }
    if (settings.name == '/') {
      return PageRouteBuilder<void>(
        pageBuilder: (_, _, nextRouteAnimation) => SnapshotWidget(
          controller: _lobbySurface,
          mode: SnapshotMode.permissive,
          autoresize: true,
          child: LobbyShell(
            lobby: _lobby,
            child: Lobby(
              key: _lobby,
              chat: widget.chat,
              initialInbox: widget.initialInbox,
              version: widget.version,
              onOpenChat: _openLobbyChat,
              onOpenCall: (context, {id, role}) =>
                  _openLobbyChat(context, id: id, role: role, call: true),
              nextRouteAnimation: nextRouteAnimation,
            ),
          ),
        ),
        settings: settings,
      );
    }
    if (settings.name != '/chat') return null;
    return _conversationRoute(context, settings);
  }

  PageRoute<void> _conversationRoute(
    BuildContext context,
    RouteSettings settings, {
    bool call = false,
  }) => conversationPageRoute<void>(
    context,
    (_) => ChatPage(
      chat: widget.chat,
      approvals: _approvals,
      draft: _draft,
      focus: _focus,
      startCall: call,
    ),
    settings: settings,
  );

  ThemeData _theme(Brightness brightness, String id) {
    final dark = brightness == Brightness.dark;
    final foreground = dark
        ? RelinkDarkColors.foreground
        : const Color(0xff0d0d0d);
    final background = dark
        ? RelinkDarkColors.background
        : const Color(0xfffbfbfb);
    return ThemeData(
      useMaterial3: true,
      fontFamily: id == 'system' ? null : FontLibrary.family(id),
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      brightness: brightness,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: accent,
            brightness: brightness,
          ).copyWith(
            primary: dark
                ? RelinkDarkColors.foreground
                : const Color(0xff171717),
            onPrimary: dark ? RelinkDarkColors.background : Colors.white,
            secondary: accent,
            onSecondary: Colors.white,
            surface: background,
            surfaceContainerLowest: dark ? RelinkDarkColors.background : null,
            surfaceContainerLow: dark ? RelinkDarkColors.surface : null,
            surfaceContainer: dark ? RelinkDarkColors.surface : null,
            surfaceContainerHigh: dark ? RelinkDarkColors.panel : null,
            surfaceContainerHighest: dark ? RelinkDarkColors.control : null,
            outline: dark ? RelinkDarkColors.muted : null,
            outlineVariant: dark ? RelinkDarkColors.outline : null,
            onSurface: foreground,
            onSurfaceVariant: dark
                ? RelinkDarkColors.secondary
                : const Color(0xff646464),
          ),
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.standard,
    );
  }

  @override
  Widget build(BuildContext context) => ProviderScope(
    child: ValueListenableBuilder(
      valueListenable: widget.chat.fonts.ui,
      builder: (context, id, _) {
        final lightTheme = _theme(Brightness.light, id);
        final darkTheme = _theme(Brightness.dark, id);
        return ProviderView(
          provider: appearanceProvider(widget.chat),
          builder: (context, appearance) => ValueListenableBuilder(
            valueListenable: widget.chat.languageChanges,
            builder: (context, language, _) => MaterialApp(
              locale: language.locale,
              supportedLocales: AppLanguage.locales,
              // Dialogs and menus use material_ui's own localization types.
              localizationsDelegates: const [
                AppLanguage.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              title: appDisplayName,
              debugShowCheckedModeBanner: false,
              theme: lightTheme,
              darkTheme: darkTheme,
              themeAnimationDuration: Duration.zero,
              themeMode: switch (appearance) {
                Appearance.light => ThemeMode.light,
                Appearance.dark => ThemeMode.dark,
                Appearance.system => ThemeMode.system,
              },
              initialRoute: widget.embedded ? '/chat' : null,
              onGenerateInitialRoutes: (route) => [
                if (!widget.embedded)
                  _route(context, const RouteSettings(name: '/'))!,
                if (widget.embedded || route == '/chat')
                  _route(context, const RouteSettings(name: '/chat'))!,
                if (!widget.embedded && route == '/plugins')
                  _route(context, const RouteSettings(name: '/plugins'))!,
              ],
              onGenerateRoute: (settings) => _route(context, settings),
              builder: (context, navigator) =>
                  AnnotatedRegion<SystemUiOverlayStyle>(
                    value:
                        (context.dark
                                ? SystemUiOverlayStyle.light
                                : SystemUiOverlayStyle.dark)
                            .copyWith(
                              statusBarColor: Colors.transparent,
                              systemNavigationBarColor: Colors.transparent,
                              systemNavigationBarContrastEnforced: false,
                            ),
                    child: ProviderView(
                      provider: userProfileProvider(widget.chat),
                      builder: (context, profile) => UserProfileScope(
                        profile: profile,
                        child: Material(
                          color: context.background,
                          child: ListenableBuilder(
                            listenable: widget.chat.beauty,
                            child: NotificationListener<OpenLobbyTab>(
                              onNotification: (request) {
                                _lobby.currentState?.returnToTab(request.tab);
                                return true;
                              },
                              child: ValueListenableBuilder(
                                valueListenable: widget.chat.fonts.chat,
                                child: navigator!,
                                builder: (_, choice, child) =>
                                    MessageFonts(choice, child: child!),
                              ),
                            ),
                            builder: (_, child) => ChatBeautyScope(
                              styles: {
                                for (final part in BeautyPart.values)
                                  part: widget.chat.beauty.style(part),
                              },
                              child: child!,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
            ),
          ),
        );
      },
    ),
  );
}
