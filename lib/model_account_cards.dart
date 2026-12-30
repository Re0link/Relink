import 'app_language.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'dsh_chat.dart' show DshJson;
import 'dsh_remote.dart';
import 'model_form_ui.dart';
import 'model_identity.dart';

class ModelAccountCards extends StatefulWidget {
  const ModelAccountCards({
    super.key,
    required this.host,
    required this.readVersion,
    this.onAccountChanged,
    this.deepSeekOnly = false,
    this.onSignedInChanged,
  });

  final DshRemote? host;
  final Future<String> Function() readVersion;
  final VoidCallback? onAccountChanged;
  final bool deepSeekOnly;
  final ValueChanged<bool>? onSignedInChanged;

  @override
  State<ModelAccountCards> createState() => _ModelAccountCardsState();
}

class _ModelAccountCardsState extends State<ModelAccountCards>
    with WidgetsBindingObserver {
  late final Future<String> _version = widget.readVersion().catchError(
    (_) => '',
  );
  bool _signingOut = false;
  bool _working = false;
  bool _following = false;
  bool _foreground = true;
  String? _openedAttempt;
  Timer? _poll;
  DshJson? _view;
  final _wallet = ValueNotifier<String?>(null);
  static final _initializedAttempt = Expando<String>();
  static final _lastSignedIn = Expando<({DshJson? links, String? wallet})>();

  bool get _signedIn => _view?['status'] == 'credential-stored';
  DshJson? get _attempt => _view?['attempt'] as DshJson?;

  @override
  void initState() {
    super.initState();
    if (widget.host case final host?) {
      if (_lastSignedIn[host] case final previous?) {
        _view = {'status': 'credential-stored', 'links': previous.links};
        _wallet.value = previous.wallet;
      }
    }
    WidgetsBinding.instance.addObserver(this);
    unawaited(_read());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      unawaited(_read());
    } else {
      _poll?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _wallet.dispose();
    super.dispose();
  }

  Future<DshJson> _client() async {
    final locale = Localizations.localeOf(context).toLanguageTag();
    return {
      'version': await _version,
      'locale': locale,
      'timezoneOffsetSeconds': DateTime.now().timeZoneOffset.inSeconds,
    };
  }

  Future<void> _read() async {
    final host = widget.host;
    if (host == null || _working || _signingOut || !_foreground) return;
    _working = true;
    final previous = _view;
    try {
      final view = await host.deepSeekAccountState();
      if (!_signingOut && identical(previous, _view)) await _accept(host, view);
    } catch (_) {
      if (_following && mounted) {
        setState(() => _following = false);
        _notice('暂时无法读取登录状态');
      }
    } finally {
      _working = false;
      _schedulePoll();
    }
  }

  Future<void> _signIn() async {
    final host = widget.host;
    if (host == null) {
      _notice('模型服务暂不可用');
      return;
    }
    if (_working) return;
    _working = true;
    setState(() {
      _following = true;
      _openedAttempt = null;
    });
    try {
      await _accept(host, await host.startDeepSeekSignIn(await _client()));
    } catch (_) {
      if (mounted) {
        setState(() => _following = false);
        _notice('暂时无法打开 DeepSeek 登录');
      }
    } finally {
      _working = false;
      _schedulePoll();
    }
  }

  Future<void> _accept(DshRemote host, DshJson view) async {
    if (!mounted) return;
    final wasSignedIn = _signedIn;
    final hadState = _view != null;
    final wasFollowing = _following;
    final attempt = view['attempt'] as DshJson?;
    final phase = attempt?['phase'];
    final waiting = const {
      'initializing',
      'waiting-browser',
      'exchanging',
      'committing',
    }.contains(phase);
    final signedIn = view['status'] == 'credential-stored';
    if (_view == null ||
        _view?['status'] != view['status'] ||
        view['links'] != null && _view?['links'] == null ||
        _attempt?['phase'] != phase ||
        _attempt?['id'] != attempt?['id'] ||
        (wasFollowing && !waiting)) {
      setState(() {
        _view = view;
        if (!signedIn) _wallet.value = null;
        _following = wasFollowing && waiting;
      });
    }
    if (signedIn) {
      _lastSignedIn[host] = (
        links: view['links'] as DshJson?,
        wallet: _wallet.value,
      );
    } else {
      _lastSignedIn[host] = null;
    }
    if (wasFollowing &&
        waiting &&
        _foreground &&
        attempt?['id'] != _openedAttempt &&
        attempt?['authorizeUrl'] is String) {
      _openedAttempt = attempt!['id'] as String;
      if (!await _openPlatform(
            attempt['authorizeUrl'] as String,
            authorize: true,
          ) &&
          mounted) {
        setState(() => _following = false);
        _notice('暂时无法打开 DeepSeek 登录');
      }
    }
    if (!mounted) return;
    if (wasFollowing && const {'failed', 'expired'}.contains(phase)) {
      _notice(phase == 'expired' ? '登录已过期，请重试' : 'DeepSeek 登录失败，请重试');
    }
    if (signedIn != wasSignedIn) {
      final attemptId = attempt?['id'] as String?;
      final freshLogin =
          signedIn &&
          phase == 'succeeded' &&
          attemptId != null &&
          _initializedAttempt[host] != attemptId;
      if (freshLogin) {
        _initializedAttempt[host] = attemptId;
        try {
          await host.initializeAccountModel();
        } catch (_) {}
      }
      if (mounted && _signedIn == signedIn && (hadState || freshLogin)) {
        widget.onAccountChanged?.call();
      }
    }
    if (mounted && signedIn == _signedIn)
      widget.onSignedInChanged?.call(signedIn);
    if (!mounted || !signedIn || !_signedIn || _signingOut) return;
    try {
      final balance = await host.deepSeekBalance(await _client());
      if (!mounted || !_signedIn || _signingOut) return;
      if (balance.isEmpty) {
        final current = await host.deepSeekAccountState();
        if (current['status'] == 'signed-out') await _accept(host, current);
        return;
      }
      final wallets = (balance['value'] as List? ?? const [])
          .whereType<DshJson>();
      final wallet =
          wallets.where((item) => item['currency'] == 'CNY').firstOrNull ??
          wallets.firstOrNull;
      final amount = double.tryParse('${wallet?['balance']}');
      final display = amount?.isFinite == true
          ? '${wallet?['currency'] == 'CNY' ? '¥' : r'$'} ${amount!.toStringAsFixed(2)}'
          : null;
      _wallet.value = display;
      _lastSignedIn[host] = (links: view['links'] as DshJson?, wallet: display);
    } catch (_) {}
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (mounted && _foreground && _following) {
      _poll = Timer(const Duration(seconds: 1), _read);
    }
  }

  Future<void> _cancelSignIn() async {
    final id = _attempt?['id'] as String?;
    final host = widget.host;
    if (_working || id == null || host == null) return;
    _working = true;
    try {
      await _accept(host, await host.cancelDeepSeekSignIn(id));
    } catch (_) {
      if (mounted) _notice('暂时无法取消登录');
    } finally {
      _working = false;
      _schedulePoll();
    }
  }

  Future<bool> _openPlatform(String? value, {bool authorize = false}) async {
    final url = Uri.tryParse(value ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'platform.deepseek.com' ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        (authorize && url.path != '/dsh/authorize'))
      return false;
    try {
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  void _notice(String text) => designNotice(context, text);

  Future<void> _signOut() async {
    final host = widget.host;
    if (_signingOut || !_signedIn || host == null) return;
    _signingOut = true;
    try {
      final view = await host.signOutDeepSeek(await _client());
      if (view['status'] != 'signed-out') throw StateError('Still signed in');
      _lastSignedIn[host] = null;
      await _accept(host, view);
    } catch (_) {
      if (mounted) _notice('退出 DeepSeek 登录失败');
    } finally {
      _signingOut = false;
    }
  }

  Future<void> _details() async {
    final action = await showModelOverlay<_AccountAction>(
      context,
      (_) => _DeepSeekSheet(_wallet),
      sheetHeight: .9,
      sheetRadius: 38,
      serviceSheet: true,
    );
    if (!mounted || action == null || !_signedIn) return;
    if (action == _AccountAction.signOut) return _signOut();
    final links = _view?['links'] as DshJson?;
    final field = action == _AccountAction.usage ? 'usageUrl' : 'topUpUrl';
    if (!await _openPlatform(links?[field] as String?) && mounted) {
      _notice('暂时无法打开 DeepSeek 开放平台');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _view?['status'] == 'signed-out';
    final action = _signedIn
        ? _details
        : _following
        ? _cancelSignIn
        : ready
        ? _signIn
        : null;
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            enabled: action != null,
            child: GestureDetector(
              key: const ValueKey('model-deepseek-card'),
              onTap: action,
              behavior: HitTestBehavior.opaque,
              child: _AccountTile(
                icon: const ModelIdentityIcon('deepseek', size: 14),
                name: 'DeepSeek',
                chevron: action != null,
                status: _signedIn
                    ? ValueListenableBuilder(
                        valueListenable: _wallet,
                        builder: (_, amount, _) =>
                            Text(uiLabel(context, amount ?? '已登录')),
                      )
                    : _following || ready
                    ? Text(uiLabel(context, _following ? '等待授权 · 取消' : '登录'))
                    : null,
              ),
            ),
          ),
        ),
        if (!widget.deepSeekOnly)
          Expanded(
            child: _AccountTile(
              key: ValueKey('model-relink-card'),
              icon: RpIcon('dock_models_fill', size: 14, color: accent),
              name: 'Relink',
              status: Text(uiLabel(context, '暂未开放')),
            ),
          ),
      ],
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    super.key,
    required this.icon,
    required this.name,
    required this.status,
    this.chevron = false,
  });

  final Widget icon;
  final String name;
  final Widget? status;
  final bool chevron;

  @override
  Widget build(BuildContext context) => Container(
    height: 52,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: context.dark ? context.modelCard : const Color(0xfff1f2f4),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              Row(
                spacing: 5,
                children: [
                  icon,
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        color: context.modelMuted,
                      ),
                    ),
                  ),
                ],
              ),
              if (status != null)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: context.modelText,
                      ),
                      child: status!,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (chevron) RpIcon('chevron', size: 14, color: context.modelSubtle),
      ],
    ),
  );
}

enum _AccountAction { usage, topUp, signOut }

class _DeepSeekSheet extends StatelessWidget {
  const _DeepSeekSheet(this.wallet);
  final ValueListenable<String?> wallet;

  @override
  Widget build(BuildContext context) {
    Widget group(List<Widget> rows) => Container(
      decoration: BoxDecoration(
        color: context.modelCard,
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          for (final row in rows) ...[
            if (row != rows.first)
              Divider(
                height: 0,
                thickness: 1,
                color: context.modelText.withValues(alpha: .09),
              ),
            row,
          ],
        ],
      ),
    );
    Widget item(String title, _AccountAction action) {
      final exit = action == _AccountAction.signOut;
      return Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.pop(context, action),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    uiLabel(context, title),
                    style: TextStyle(
                      color: exit ? const Color(0xffff3b30) : context.modelText,
                      fontSize: 15,
                    ),
                  ),
                ),
                if (!exit)
                  RpIcon('chevron', size: 14, color: context.modelSubtle),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 5,
            decoration: BoxDecoration(
              color: context.modelText.withValues(alpha: .22),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 16),
            child: Text(
              uiLabel(context, 'DeepSeek 官方账号'),
              style: TextStyle(
                fontSize: 17,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: context.modelText,
              ),
            ),
          ),
          group([
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                spacing: 12,
                children: [
                  const ModelIdentityIcon('deepseek', size: 20),
                  Text(
                    uiLabel(context, '可用额度'),
                    style: TextStyle(fontSize: 15, color: context.modelText),
                  ),
                  Expanded(
                    child: FittedBox(
                      alignment: Alignment.centerRight,
                      fit: BoxFit.scaleDown,
                      child: ValueListenableBuilder(
                        valueListenable: wallet,
                        builder: (_, amount, _) => Text(
                          uiLabel(context, amount ?? '暂时无法读取额度'),
                          style: TextStyle(
                            fontSize: amount == null ? 13 : 17,
                            fontWeight: FontWeight.w600,
                            color: context.modelText,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            item('用量', _AccountAction.usage),
            item('充值', _AccountAction.topUp),
          ]),
          const SizedBox(height: 12),
          group([item('退出 DeepSeek 登录', _AccountAction.signOut)]),
        ],
      ),
    );
  }
}
