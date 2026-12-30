import 'dart:async';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'app_language.dart';
import 'model_account_cards.dart';
import 'model_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'controls.dart';
import 'credential_input.dart';
import 'reply_mode_segment.dart' show SettingsSegment;
import 'chat_state.dart';
import 'cloud_host.dart';
import 'cloud_login.dart';
import 'cloud_ssh.dart';
import 'companion_chrome.dart';

class CloudConnectionRow extends StatelessWidget {
  const CloudConnectionRow(this.chat, this.role, {super.key});
  final ChatState chat;
  final String role;
  @override
  Widget build(BuildContext context) {
    final hosts = CloudHosts.of(chat.cloudParent ?? chat);
    return ValueListenableBuilder(
      valueListenable: hosts,
      builder: (_, link, _) => companionRow(
        '连接云主机',
        hosts.forRole(role) == null ? '未连接' : '已连接',
        (ctx) {
          _openCloudSheet<void>(ctx, _Connect(hosts, role));
        },
      ),
    );
  }
}

Future<T?> _openCloudSheet<T>(BuildContext context, Widget child) {
  final navigator = Navigator.of(context);
  final labels = MaterialLocalizations.of(context);
  return navigator.push(_CloudRoute<T>(context, navigator, labels, child));
}

class _CloudRoute<T> extends ModalBottomSheetRoute<T> {
  _CloudRoute(
    BuildContext context,
    NavigatorState navigator,
    MaterialLocalizations labels,
    Widget child,
  ) : super(
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: navigator.context,
        ),
        barrierLabel: labels.scrimLabel,
        barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: false,
        constraints: const BoxConstraints(maxWidth: 500),
        backgroundColor: CompanionColors(context).elevated,
        modalBarrierColor: const Color(0x4d0a0c12),
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        clipBehavior: Clip.antiAlias,
        sheetAnimationStyle: context.reducedMotion
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Duration(milliseconds: 300),
                reverseDuration: Duration(milliseconds: 230),
              ),
        builder: (_) => _SheetViewport(
          child: RepaintBoundary(
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 16),
              child: child,
            ),
          ),
        ),
      );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _SheetInsets(
    child: super.buildPage(context, animation, secondaryAnimation),
  );
}

class _SheetInsets extends StatelessWidget {
  const _SheetInsets({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: ScaffoldKeyboardInsets(child: child),
    );
  }
}

class _SheetViewport extends SingleChildRenderObjectWidget {
  const _SheetViewport({required super.child});
  @override
  RenderProxyBox createRenderObject(BuildContext context) => _PanelLayout();
}

class _PanelLayout extends RenderProxyBox {
  double? _looseHeight;
  @override
  void performLayout() {
    final panel = child!;
    final max = constraints.maxHeight;
    // SSH sheet reuses its panel when the keyboard fits. Keep the last loose
    // constraint until content hits the viewport or needs more room.
    final limit = _looseHeight ?? max;
    panel.layout(constraints.copyWith(maxHeight: limit), parentUsesSize: true);
    if (panel.size.height > max ||
        (limit < max && panel.size.height == limit)) {
      panel.layout(constraints, parentUsesSize: true);
      _looseHeight = panel.size.height < max ? max : null;
    } else {
      _looseHeight = panel.size.height < limit ? limit : null;
    }
    size = panel.size;
  }
}

class _CloudPanel extends StatelessWidget {
  const _CloudPanel({
    required this.title,
    required this.body,
    required this.action,
    required this.onTap,
    this.busy = false,
    this.destructive = false,
    this.onClose,
  });
  final String title, action;
  final Widget body;
  final VoidCallback? onTap, onClose;
  final bool busy, destructive;

  static const _cloud =
      '''<svg viewBox="0 0 40 36" xmlns="http://www.w3.org/2000/svg">
  <defs><linearGradient id="sky" x1="0" y1="0" x2="0.32" y2="1"><stop stop-color="#70C3FF"/><stop offset="1" stop-color="#306AF7"/></linearGradient></defs>
  <path fill="url(#sky)" d="M10 31a9.5 9.5 0 0 1-1.3-18.91A12.3 12.3 0 0 1 32.55 14 8.6 8.6 0 0 1 31 31Z"/>
  <path d="m13 15 4 4-4 4m7 0h6" fill="none" stroke="white" stroke-width="2.55" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>''';

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 4,
            margin: const EdgeInsets.only(top: 9, bottom: 8),
            decoration: BoxDecoration(
              color: c.subtle.withValues(alpha: .18),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              key: ValueKey(title),
              child: RepaintBoundary(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        SvgPicture.string(
                          _cloud,
                          width: 34,
                          height: 32,
                          excludeFromSemantics: true,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              uiLabel(context, title),
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                                color: c.fg,
                              ),
                            ),
                          ),
                        ),
                        if (!busy)
                          CompanionPress(
                            label: '关闭',
                            tap: onClose ?? () => Navigator.maybePop(context),
                            child: SizedBox.square(
                              dimension: 44,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: c.surface,
                                  ),
                                  child: companionIcon('close', 19, c.muted),
                                ),
                              ),
                            ),
                          )
                        else
                          const SizedBox(height: 44),
                      ],
                    ),
                    const SizedBox(height: 14),
                    body,
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                backgroundColor: destructive ? c.surface : accent,
                foregroundColor: destructive
                    ? Theme.of(context).colorScheme.error
                    : Colors.white,
                disabledBackgroundColor: accent.withValues(alpha: .10),
                disabledForegroundColor: accent,
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
              onPressed: onTap,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy) ...[
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        color: accent,
                        strokeWidth: 2,
                      ),
                    ),
                    const SizedBox(width: 9),
                  ],
                  Flexible(
                    child: Text(
                      uiLabel(context, action),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Connect extends StatefulWidget {
  const _Connect(this.hosts, this.role);
  final CloudHosts hosts;
  final String role;
  @override
  State<_Connect> createState() => _ConnectState();
}

class _ConnectState extends State<_Connect> {
  final host = TextEditingController(),
      port = TextEditingController(text: '22'),
      user = TextEditingController(),
      password = CredentialController(),
      key = CredentialController();
  bool busy = false, private = false;
  CloudLogin? savedLogin;
  CloudLink? connectingAccount;
  ({String endpoint, String fingerprint, Completer<bool> answer})? verification;
  String step = '', error = '';
  @override
  void initState() {
    super.initState();
    final id = widget.hosts.parent.existingRoleId(widget.role);
    if (id != null)
      CloudLogin.load(id).then((saved) {
        if (saved == null ||
            !mounted ||
            busy ||
            widget.hosts.parent.existingRoleId(widget.role) != id ||
            host.text.isNotEmpty ||
            user.text.isNotEmpty ||
            port.text != '22')
          return;
        host.text = saved.endpoint.host;
        port.text = saved.endpoint.port.toString();
        user.text = saved.endpoint.user;
        if (saved.remembered) setState(() => savedLogin = saved);
      });
  }

  void _addressChanged(String _) {
    if (savedLogin != null) setState(() => savedLogin = null);
  }

  Future<void> _forget() async {
    final login = savedLogin;
    if (busy || login == null) return;
    setState(() => savedLogin = null);
    try {
      await login.forget();
    } catch (_) {
      if (mounted) setState(() => error = '未能清除已存密码，请重试');
    }
  }

  @override
  void dispose() {
    _answer(false);
    for (final c in [host, port, user, password, key]) {
      c.dispose();
    }
    super.dispose();
  }

  void _answer(bool trust) {
    final prompt = verification;
    if (prompt != null && !prompt.answer.isCompleted)
      prompt.answer.complete(trust);
  }

  Future<void> _connect() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      step = '准备连接';
      error = '';
    });
    try {
      final ep = CloudEndpoint(
        host.text,
        int.tryParse(port.text) ?? 0,
        user.text,
      );
      if (private
          ? key.text.trim().isEmpty
          : password.text.isEmpty && savedLogin == null)
        throw CloudFailure(private ? '请输入 SSH 私钥' : '请输入 SSH 密码');
      final loginSaved = await widget.hosts.connect(
        widget.role,
        ep,
        password.text,
        private ? key.text.trim() : null,
        (fingerprint) async {
          if (!mounted || ModalRoute.isCurrentOf(context) != true) return false;
          final answer = Completer<bool>();
          setState(
            () => verification = (
              endpoint: ep.label,
              fingerprint: fingerprint,
              answer: answer,
            ),
          );
          try {
            return await answer.future;
          } finally {
            if (mounted) setState(() => verification = null);
          }
        },
        (stage) {
          if (mounted && step != stage) setState(() => step = stage);
        },
        savedLogin: private ? null : savedLogin,
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        password.clear();
        key.clear();
        if (!loginSaved) {
          ScaffoldMessenger.maybeOf(
            context,
          )?.showSnackBar(const SnackBar(content: Text('已连接，但未能加密保存 SSH 密码')));
        }
        final link = widget.hosts.value;
        if (link != null && link.models.usesDeepSeekAccount) {
          connectingAccount = link;
        } else {
          Navigator.pop(context);
        }
      }
    } catch (e) {
      if (mounted)
        setState(
          () => error = e is CloudFailure
              ? e.message
              : step == '连接 SSH'
              ? '连接失败，请检查主机地址、端口和登录凭证'
              : '$step 失败，请检查网络和云主机状态',
        );
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          verification = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy || verification != null,
    child: ValueListenableBuilder(
      valueListenable: widget.hosts,
      builder: (context, link, _) {
        if (link != null && link == connectingAccount) {
          return _CloudAccountPanel(link.chat, closeOnLogin: true);
        }
        if (link != null && !busy) return _Connected(link, widget.hosts);
        final c = CompanionColors(context);
        if (verification case final request?) {
          return _CloudPanel(
            title: '确认主机指纹',
            onClose: () => _answer(false),
            action: '信任并同步',
            onTap: () => _answer(true),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        request.endpoint,
                        style: TextStyle(
                          color: c.fg,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        request.fingerprint,
                        style: TextStyle(
                          color: context.secondaryText,
                          fontSize: 13,
                          height: 1.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  uiLabel(
                    context,
                    '请核对主机指纹。确认后会自动部署 Relink，同步模型配置和 API 密钥。断开后，密钥、云端聊天和文件仍保留在主机上。',
                  ),
                  style: TextStyle(
                    color: context.secondaryText,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          );
        }
        return _CloudPanel(
          title: '连接云主机',
          action: busy ? step : '一键部署并连接',
          busy: busy,
          onTap: busy ? null : _connect,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                ignoring: busy,
                child: SettingsSegment<bool>(
                  options: const [false, true],
                  label: (isKey) => isKey ? '私钥登录' : '密码登录',
                  value: private,
                  onChanged: (value) {
                    if (private == value || busy) return;
                    FocusScope.of(context).unfocus();
                    setState(() {
                      private = value;
                      password.clear();
                      key.clear();
                      error = '';
                    });
                  },
                ),
              ),
              const SizedBox(height: 14),
              companionGroup(context, [
                _LoginField(
                  '主机',
                  'IP 地址或域名',
                  host,
                  busy,
                  onChanged: _addressChanged,
                ),
                _LoginField(
                  '端口',
                  '22',
                  port,
                  busy,
                  number: true,
                  onChanged: _addressChanged,
                ),
                _LoginField(
                  '用户名',
                  '登录账号',
                  user,
                  busy,
                  onChanged: _addressChanged,
                ),
                if (private)
                  _LoginField(
                    '私钥',
                    '粘贴 SSH 私钥',
                    key,
                    busy,
                    multiline: true,
                    key: const ValueKey('pem'),
                  ),
                _LoginField(
                  private ? '口令' : '密码',
                  private
                      ? '可选'
                      : savedLogin == null
                      ? '输入 SSH 密码'
                      : '已保存，留空使用',
                  password,
                  busy,
                  submit: _connect,
                  forget: private || savedLogin == null ? null : _forget,
                  key: const ValueKey('password'),
                ),
              ]),
              const SizedBox(height: 12),
              if (error.isNotEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    uiLabel(context, error),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  uiLabel(context, '仅连接可信的 Linux 主机。连接后，模型配置和 API 密钥会自动同步。'),
                  style: TextStyle(color: c.muted, fontSize: 12.5, height: 1.5),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _LoginField extends StatelessWidget {
  const _LoginField(
    this.label,
    this.hint,
    this.controller,
    this.busy, {
    this.number = false,
    this.multiline = false,
    this.submit,
    this.forget,
    this.onChanged,
    super.key,
  });
  final String label, hint;
  final TextEditingController controller;
  final bool busy, number, multiline;
  final VoidCallback? submit, forget;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final text = TextStyle(color: c.fg, fontSize: 14.5, height: 1.4);
    final decoration = InputDecoration(
      isDense: true,
      filled: false,
      constraints: const BoxConstraints(minHeight: 46),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      hintText: uiLabel(context, hint),
      hintStyle: TextStyle(fontSize: 14, color: c.muted),
      contentPadding: const EdgeInsets.symmetric(vertical: 13),
    );
    final input = controller;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(
            width: 68,
            child: Text(
              uiLabel(context, label),
              style: TextStyle(color: c.fg, fontSize: 14.5),
            ),
          ),
          Expanded(
            child: Semantics(
              label: uiLabel(context, label),
              child: input is CredentialController
                  ? CredentialInput(
                      controller: input,
                      readOnly: busy,
                      textAlign: TextAlign.end,
                      maxLines: multiline ? 3 : 1,
                      textInputAction: multiline
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onSubmitted: submit == null ? null : (_) => submit!(),
                      cursorColor: accent,
                      style: text,
                      decoration: decoration,
                    )
                  : TextField(
                      controller: input,
                      onChanged: onChanged,
                      readOnly: busy,
                      textAlign: TextAlign.end,
                      autocorrect: false,
                      enableIMEPersonalizedLearning: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      keyboardType: number
                          ? TextInputType.number
                          : TextInputType.text,
                      textInputAction: TextInputAction.next,
                      cursorColor: accent,
                      style: text,
                      decoration: decoration,
                    ),
            ),
          ),
          if (forget != null)
            TextButton(
              onPressed: busy ? null : forget,
              child: Text(uiLabel(context, '忘记')),
            ),
        ],
      ),
    );
  }
}

class _Connected extends StatelessWidget {
  const _Connected(this.link, this.hosts);
  final CloudLink link;
  final CloudHosts hosts;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: link.status,
    builder: (context, status, _) => _CloudPanel(
      title: '云主机',
      action: '断开连接',
      destructive: true,
      onTap: () {
        hosts.disconnect();
        Navigator.pop(context);
      },
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            link.endpoint.label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: context.foreground),
          ),
          const SizedBox(height: 6),
          Text(
            '${link.role} · ${uiLabel(context, status)}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: status == '模型同步失败'
                  ? Theme.of(context).colorScheme.error
                  : context.secondaryText,
              fontSize: 13,
            ),
          ),
          if (status == '模型同步失败')
            TextButton(
              onPressed: link.retrySync,
              style: TextButton.styleFrom(foregroundColor: accent),
              child: Text(uiLabel(context, '重试')),
            ),
          if (!link.closed) ...[
            const SizedBox(height: 16),
            _cloudAccount(context, link.chat),
          ],
        ],
      ),
    ),
  );
}

Widget _cloudAccount(
  BuildContext context,
  ChatState chat, {
  ValueChanged<bool>? changed,
}) {
  final host = chat.dshConnection;
  return ModelAccountCards(
    key: ObjectKey(host),
    host: host,
    deepSeekOnly: true,
    readVersion: (chat.cloudParent ?? chat).store.version,
    onSignedInChanged: changed,
    onAccountChanged: () {
      if (context.mounted && host != null && chat.dshConnection == host) {
        refreshModelSettings(
          ProviderScope.containerOf(context, listen: false),
          host,
        );
      }
    },
  );
}

Future<bool?> showCloudAccount(
  BuildContext context,
  ChatState chat, {
  required bool canRetry,
}) => _openCloudSheet<bool>(
  context,
  _CloudAccountPanel(chat, canRetry: canRetry),
);

class _CloudAccountPanel extends StatefulWidget {
  const _CloudAccountPanel(
    this.chat, {
    this.closeOnLogin = false,
    this.canRetry = false,
  });
  final ChatState chat;
  final bool closeOnLogin, canRetry;
  @override
  State<_CloudAccountPanel> createState() => _CloudAccountPanelState();
}

class _CloudAccountPanelState extends State<_CloudAccountPanel> {
  bool ready = false;
  void _changed(bool value) {
    if (!mounted || ready == value) return;
    if (value &&
        widget.closeOnLogin &&
        ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
      return;
    }
    setState(() => ready = value);
  }

  @override
  Widget build(BuildContext context) {
    final retry = ready && widget.canRetry;
    return _CloudPanel(
      title: '云主机账号',
      action: retry ? '重新生成' : '关闭',
      onTap: () => Navigator.pop(context, retry ? true : null),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            ready
                ? '云主机已登录 DeepSeek。'
                : '请在下方登录 DeepSeek，授权这台云主机使用你的账号。手机上的登录不受影响。',
            style: TextStyle(
              color: CompanionColors(context).muted,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          _cloudAccount(context, widget.chat, changed: _changed),
        ],
      ),
    );
  }
}

Future<void> createCloudFolder(
  BuildContext context,
  CloudLink link,
  ValueChanged<String> select,
) async {
  var entered = '';
  final name = await _openCloudSheet<String>(
    context,
    Builder(
      builder: (ctx) {
        void create(String input) {
          if (input.trim().isNotEmpty) Navigator.pop(ctx, input.trim());
        }

        return _CloudPanel(
          title: '新建云端工作区',
          action: '创建',
          onTap: () => create(entered),
          body: TextField(
            onChanged: (value) => entered = value,
            onSubmitted: create,
            autofocus: true,
            cursorColor: accent,
            maxLength: 60,
            style: TextStyle(fontSize: 15, color: ctx.foreground),
            decoration: InputDecoration(
              hintText: uiLabel(ctx, '工作区名称'),
              hintStyle: TextStyle(color: CompanionColors(ctx).muted),
              filled: true,
              fillColor: CompanionColors(ctx).surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
            ),
          ),
        );
      },
    ),
  );
  if (name == null || name.isEmpty || link.closed || !context.mounted) return;
  try {
    final folder = await link.createFolder(name);
    if (context.mounted && !link.closed)
      select(link.chat.startWork(link.role, folder));
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('创建云端工作区失败')));
  }
}
