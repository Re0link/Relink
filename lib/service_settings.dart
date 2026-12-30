part of 'settings.dart';

Color _alert(BuildContext context) =>
    context.dark ? const Color(0xffff9388) : const Color(0xffc23e32);

void _openService(BuildContext context, ChatState chat) =>
    _openSetting(context, '/settings/service', _ServicePage(chat));

Future<void> _recover(
  BuildContext context,
  ChatState chat,
  LocalAction action,
) async {
  final message = await chat.recoverLocalDsh(action);
  if (message != null && context.mounted) designNotice(context, message);
}

class _ServiceStatus extends StatelessWidget {
  const _ServiceStatus(this.chat);
  final ChatState chat;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.localService,
    builder: (context, s, _) {
      final label = switch (s) {
        LocalService.idle => '未启动',
        LocalService.connected => '运行正常',
        LocalService.starting || LocalService.slow => '启动中',
        LocalService.reconnecting => '重连中',
        LocalService.repairing => '修复中',
        LocalService.restarting => '重启中',
        LocalService.storage => '空间不足',
        LocalService.unsupported => '暂不支持',
        LocalService.files || LocalService.package => '文件异常',
        _ => '已断开',
      };
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.failed) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: _alert(context),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
          ],
          Text(
            uiLabel(context, label),
            style: TextStyle(
              color: s.failed ? _alert(context) : context.secondaryText,
            ),
          ),
        ],
      );
    },
  );
}

class ServiceNotice extends StatelessWidget {
  const ServiceNotice(this.chat, {super.key});
  final ChatState chat;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.localService,
    builder: (context, state, _) {
      final loading = state.busy;
      final retry =
          state == LocalService.disconnected ||
          state == LocalService.startFailed;
      final color = loading ? context.secondaryText : _alert(context);
      final label = switch (state) {
        LocalService.slow => '本机服务正在启动，可以先看聊天记录',
        LocalService.reconnecting => '正在重新连接本机服务…',
        LocalService.restarting => '正在重启本机服务…',
        LocalService.repairing => '正在修复本机服务…',
        LocalService.retryFailed => '重连失败，暂时无法发送消息',
        LocalService.startFailed => '本机服务启动失败',
        LocalService.restartFailed => '本机服务重启失败',
        LocalService.repairFailed => '本机服务修复失败',
        LocalService.timeout => '本机服务启动超时',
        LocalService.package => '本机服务安装包校验失败',
        LocalService.files => '运行文件不完整，无法启动服务',
        LocalService.storage => '存储空间不足，无法启动服务',
        LocalService.unsupported => '当前设备无法启动本机服务',
        LocalService.disconnected => '本机服务已断开，暂时无法发送',
        LocalService.starting ||
        LocalService.idle ||
        LocalService.connected => null,
      };
      if (label == null) return const SizedBox.shrink();
      return Material(
        color: loading
            ? context.settings
            : context.dark
            ? const Color(0xff321f1e)
            : const Color(0xfffff0ed),
        child: InkWell(
          onTap: () => _openService(context, chat),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.fromLTRB(15, 0, 13, 0),
            child: Row(
              children: [
                if (loading)
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.7,
                      strokeCap: StrokeCap.round,
                      color: color,
                    ),
                  )
                else
                  Icon(Icons.error_outline_rounded, color: color, size: 20),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    uiLabel(context, label),
                    style: TextStyle(color: color, fontSize: 14),
                  ),
                ),
                if (!loading)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: color,
                      backgroundColor: context.dark
                          ? const Color(0xff4c2e2b)
                          : Colors.white,
                      minimumSize: const Size(61, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () {
                      if (retry) {
                        _recover(context, chat, LocalAction.retry);
                      } else {
                        _openService(context, chat);
                      }
                    },
                    child: Text(
                      uiLabel(context, retry ? '重试' : '去处理'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                if (loading) companionIcon('chevR', 15, context.subtle),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _ServicePage extends StatelessWidget {
  const _ServicePage(this.chat);
  final ChatState chat;

  static const _channel = MethodChannel('app.rp.preview/platform');

  Future<void> _export(BuildContext context) async {
    if (!await confirmRelink(
      context,
      title: '导出诊断日志？',
      detail: '包含机型、系统版本、剩余空间和本机服务的运行记录。不含聊天内容或密钥。文件由你选择保存位置。',
      action: '导出',
    ))
      return;
    if (!context.mounted) return;
    try {
      final saved = await _channel.invokeMethod<bool>('exportDshDiagnostics', {
        'phase': chat.localService.value.name,
        'mime': 'text/plain',
        'name': 'Relink-DSH-${DateTime.now().millisecondsSinceEpoch}.txt',
      });
      if (context.mounted && saved == true) designNotice(context, '诊断日志已保存');
    } on Exception {
      if (context.mounted) designNotice(context, '无法保存日志，请检查存储空间或换个位置');
    }
  }

  Future<void> _settings(BuildContext context, String key) async {
    bool? opened;
    try {
      opened = await _channel.invokeMethod<bool>('openAndroidSettings', key);
    } on Exception {
      opened = false;
    }
    if (context.mounted && opened != true)
      designNotice(
        context,
        key == 'storage' ? '请在系统设置中打开存储空间' : '请在系统设置中打开关于手机',
      );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chat.localService,
    builder: (context, s, _) {
      final ok = s == LocalService.connected;
      final busy = s.busy;
      final (title, body, button) = switch (s) {
        LocalService.idle => ('本机服务未启动', '启动后就可以发送消息。', '启动服务'),
        LocalService.restartFailed => ('重启失败', '可以尝试重新安装运行文件。', '修复服务'),
        LocalService.repairFailed => ('修复失败', '请导出诊断日志用于反馈，也可以稍后重试。', '再次修复'),
        LocalService.package => ('安装包校验失败', '请重新下载完整安装包，覆盖安装后再试。', '导出诊断日志'),
        LocalService.timeout => ('启动超时', '本机服务长时间没有响应，请重启服务后再试。', '重启服务'),
        LocalService.connected => ('本机服务运行正常', '可以正常发送消息和使用工具。', '重启服务'),
        LocalService.starting ||
        LocalService.slow => ('正在启动本机服务', '首次启动需要准备运行文件，请稍候。', '正在准备…'),
        LocalService.storage => ('手机存储空间不足', '请先腾出一些空间，再回来重试。', '管理存储空间'),
        LocalService.unsupported => (
          '设备暂不支持本机服务',
          '这台设备无法运行当前版本。你仍可查看已保存的聊天记录。',
          '查看设备信息',
        ),
        LocalService.files => ('运行文件不完整', '请修复本机服务。聊天记录、角色和模型配置都会保留。', '修复服务'),
        LocalService.repairing => ('正在修复本机服务', '正在重新准备运行文件，请稍候。', '正在修复…'),
        LocalService.restarting => ('正在重启本机服务', '服务恢复后就可以继续发送消息。', '正在重启…'),
        LocalService.reconnecting => ('正在重新连接', '可以返回消息页，连接会在后台继续。', '正在连接…'),
        _ => ('无法连接本机服务', '请重启服务后再试，聊天记录仍可查看。', '重启服务'),
      };
      final needsRepair =
          s == LocalService.files ||
          s == LocalService.restartFailed ||
          s == LocalService.repairFailed;
      final color = ok
          ? const Color(0xff229866)
          : busy
          ? accent
          : _alert(context);
      final icon = s == LocalService.storage
          ? Icons.storage_rounded
          : s == LocalService.unsupported
          ? Icons.phone_android_rounded
          : ok
          ? Icons.check_rounded
          : Icons.priority_high_rounded;

      Future<void> repair() async {
        if (await confirmRelink(
              context,
              title: '修复本机服务？',
              detail: '将重新安装运行文件，保留聊天记录、角色和模型配置。',
              action: '修复',
            ) &&
            context.mounted &&
            s == chat.localService.value)
          await _recover(context, chat, LocalAction.repair);
      }

      return Scaffold(
        backgroundColor: _menuBackground(context),
        body: SafeArea(
          child: Column(
            children: [
              const SettingsTopBar('本机服务'),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 22),
                  children: [
                    Material(
                      color: context.panel,
                      borderRadius: BorderRadius.circular(18),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 30, 20, 20),
                        child: Column(
                          children: [
                            Container(
                              width: 62,
                              height: 62,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: color.withValues(
                                  alpha: context.dark ? .15 : .095,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: busy
                                  ? SizedBox.square(
                                      dimension: 27,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        strokeCap: StrokeCap.round,
                                        color: color,
                                      ),
                                    )
                                  : Icon(icon, color: color, size: 34),
                            ),
                            const SizedBox(height: 15),
                            Text(
                              uiLabel(context, title),
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: context.foreground,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              uiLabel(context, body),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                height: 1.58,
                                fontSize: 14,
                                color: context.secondaryText,
                              ),
                            ),
                            const SizedBox(height: 25),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(46),
                                shape: const StadiumBorder(),
                                backgroundColor: ok
                                    ? context.highlight
                                    : accent,
                                foregroundColor: ok
                                    ? context.foreground
                                    : Colors.white,
                              ),
                              onPressed: busy
                                  ? null
                                  : () {
                                      if (needsRepair) {
                                        repair();
                                      } else if (s == LocalService.storage ||
                                          s == LocalService.unsupported) {
                                        _settings(
                                          context,
                                          s == LocalService.storage
                                              ? 'storage'
                                              : 'device',
                                        );
                                      } else if (s == LocalService.package) {
                                        _export(context);
                                      } else {
                                        _recover(
                                          context,
                                          chat,
                                          s == LocalService.idle
                                              ? LocalAction.start
                                              : LocalAction.restart,
                                        );
                                      }
                                    },
                              child: Text(
                                uiLabel(context, button),
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (s != LocalService.package) ...[
                      const SizedBox(height: 23),
                      _SettingsGroup([
                        if (!busy &&
                            !needsRepair &&
                            ![
                              LocalService.unsupported,
                              LocalService.storage,
                              LocalService.idle,
                            ].contains(s))
                          _SettingsEntry(
                            '修复服务',
                            leading: Icon(
                              Icons.build_outlined,
                              size: 22,
                              color: context.foreground,
                            ),
                            value: companionIcon('chevR', 16, context.subtle),
                            onTap: repair,
                          ),
                        _SettingsEntry(
                          '导出诊断日志',
                          leading: companionIcon(
                            'download',
                            22,
                            context.foreground,
                          ),
                          value: companionIcon('chevR', 16, context.subtle),
                          onTap: () => _export(context),
                        ),
                      ]),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(13, 11, 13, 0),
                        child: Text(
                          uiLabel(context, s == LocalService.idle
                              ? '启动后就可以使用聊天和工具。'
                              : s == LocalService.unsupported
                              ? '反馈问题时，可以附上诊断日志。'
                              : s == LocalService.storage
                              ? '腾出空间后，返回应用将自动重试。'
                              : needsRepair
                              ? '修复失败时，可以导出诊断日志用于反馈。'
                              : ok
                              ? '修复服务会保留聊天记录和角色资料。'
                              : busy
                              ? '可以返回消息页，服务会在后台继续处理。'
                              : '重启无效时可修复服务，聊天记录会保留。'),
                          style: TextStyle(
                            color: context.secondaryText,
                            fontSize: 13,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
