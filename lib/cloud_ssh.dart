import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';

class CloudFailure implements Exception {
  const CloudFailure(this.message, [this.reason = 'failed']);
  final String reason;
  final String message;
  @override
  String toString() => message;
}

class CloudEndpoint {
  CloudEndpoint(String host, this.port, String user)
    : host = host.trim().toLowerCase(),
      user = user.trim() {
    if (this.host.isEmpty ||
        this.host.contains(RegExp(r'[\s/@?#]')) ||
        this.user.isEmpty ||
        this.user.contains(RegExp(r'[\s@/]')) ||
        port < 1 ||
        port > 65535) {
      throw const CloudFailure('请检查主机地址、SSH 端口和用户名');
    }
  }
  final String host, user;
  final int port;
  String get label => '$user@$host:$port';
  String get id => sha256.convert(utf8.encode(label)).toString();
}

class CloudTunnel {
  CloudTunnel._(
    this._client,
    this._forward,
    this.invitation,
    this.fingerprint,
    this.workspace,
  );
  final SSHClient _client;
  final SSHPortForward _forward;
  final Uri invitation;
  final String fingerprint, workspace;
  Future<void> get done => _client.done;
  Future<String> createDirectory(String owner, String token) async {
    for (final part in [owner, token]) {
      if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(part))
        throw const CloudFailure('工作区标识无效');
    }
    final path = '.work-roles/$owner/$token';
    final result = await _client.runWithResult(
      'umask 077; mkdir -p "\$HOME/.relink/cloud/workspaces/$path"',
    );
    if (result.exitCode != 0) throw const CloudFailure('无法创建云端目录');
    return '$workspace/$path';
  }

  void close() {
    _forward.close().ignore();
    _client.close();
  }

  static String deploymentCommand(String revision) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(revision)) {
      throw const CloudFailure('无效的云端安装包版本');
    }
    return 'rev=$revision\n' +
        r'''
set -eu
umask 077
case "$(uname -sm)" in "Linux x86_64"|"Linux aarch64") ;; *) exit 20;; esac
command -v getconf >/dev/null && getconf GNU_LIBC_VERSION >/dev/null || exit 20
for tool in flock sha256sum tar curl xz; do command -v "$tool" >/dev/null || exit 21; done
mkdir -p "$HOME/.relink/cloud/versions"
cd "$HOME/.relink/cloud"
exec flock -o -w 90 install.lock sh -ec '
rev=$1
dir=versions/$rev
if [ -f "$dir/.ready" ] && [ -f "$dir/cloud-install.sh" ]; then
  echo ready
else
  echo upload
  tmp=$(mktemp ./bundle.XXXXXXXX)
  stage=$(mktemp -d ./versions/.stage.XXXXXXXX)
  cleanup() { rm -f "$tmp"; rm -rf "$stage"; }
  trap cleanup EXIT
  cat > "$tmp"
  echo "$rev  $tmp" | sha256sum -c - >/dev/null
  tar -xzf "$tmp" -C "$stage"
  if [ ! -d "$dir" ]; then mv -T "$stage" "$dir"; fi
  cleanup
  trap - EXIT
fi
exec sh "$dir/cloud-install.sh" "$rev"
' relink "$rev"
''';
  }

  static Future<Map<String, dynamic>?> deploymentReply(
    Stream<String> lines,
    StreamSink<Uint8List> input,
    Future<Uint8List?> Function() loadBundle,
    void Function(String) progress, {
    void Function(String)? diagnostic,
  }) async {
    Map<String, dynamic>? reply;
    var sent = false;
    await for (final line in lines) {
      if (line == 'ready' || line == 'upload') {
        if (sent) throw const CloudFailure('云端重复请求安装包');
        sent = true;
        // 重连只传打包时生成的摘要。只有持有安装锁的服务器请求上传时才读取整个压缩包。
        if (line == 'upload') {
          diagnostic?.call('cloudUpload');
          progress('上传安装包');
          final bundle = await loadBundle();
          if (bundle == null || bundle.isEmpty)
            throw const CloudFailure('缺少云端安装包');
          input.add(bundle);
        } else {
          diagnostic?.call('cloudReuse');
          progress('连接已安装的服务');
        }
        await input.close();
      }
      if (line == 'runtime') {
        diagnostic?.call('cloudRuntime');
        progress('下载并校验 Node.js');
      }
      if (line == 'dependencies') {
        diagnostic?.call('cloudDependencies');
        progress('安装云端依赖');
      }
      if (line == 'start') {
        diagnostic?.call('cloudStart');
        progress('启动云端 DSH');
      }
      if (line == 'fallback') {
        diagnostic?.call('cloudFallback');
        progress('更新失败，继续使用原版本');
      }
      if (line.startsWith('{"revision":')) {
        reply = jsonDecode(line) as Map<String, dynamic>;
      }
    }
    return reply;
  }

  static Future<CloudTunnel> connect({
    required CloudEndpoint endpoint,
    required String password,
    required String revision,
    required Future<Uint8List?> Function() loadBundle,
    required String? knownKey,
    required Future<bool> Function(String) trust,
    required void Function(String) progress,
    String? privateKey,
    void Function(String)? diagnostic,
  }) async {
    final command = deploymentCommand(revision);
    final keys = privateKey == null
        ? null
        : SSHKeyPair.fromPem(privateKey, password.isEmpty ? null : password);
    diagnostic?.call('cloudSsh');
    progress('连接 SSH');
    String? fingerprint;
    CloudFailure? refusal;
    final socket = await SSHSocket.connect(
      endpoint.host,
      endpoint.port,
      timeout: const Duration(seconds: 15),
    );
    diagnostic?.call('cloudAuth');
    final client = SSHClient(
      socket,
      username: endpoint.user,
      identities: keys,
      onPasswordRequest: keys == null ? () => password : null,
      onVerifyHostKeyBlob: (type, _, blob) async {
        final value =
            'SHA256:' +
            base64.encode(sha256.convert(blob).bytes).replaceAll('=', '');
        if (knownKey != null && knownKey != value) {
          refusal = const CloudFailure(
            '主机指纹已变化，已停止连接。请先向服务器管理员核对',
            'fingerprint',
          );
          return false;
        }
        if (knownKey == null && !await trust(value)) {
          refusal = const CloudFailure('没有确认主机身份，连接已取消', 'cancelled');
          return false;
        }
        fingerprint = value;
        return true;
      },
      handshakeTimeout: const Duration(minutes: 2),
      authTimeout: const Duration(seconds: 30),
    );
    client.done.ignore();
    try {
      await client.authenticated;
      if (fingerprint == null) throw const CloudFailure('未验证主机身份');
      diagnostic?.call('cloudCheck');
      progress('检查系统和已安装版本');
      final session = await client.execute(command);
      final errors = session.stderr.drain<void>();
      final response = deploymentReply(
        session.stdout
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
        session.stdin,
        loadBundle,
        progress,
        diagnostic: diagnostic,
      );
      await Future.wait<void>([
        response.then<void>((_) {}),
        errors,
        session.done,
      ], eagerError: true).timeout(const Duration(minutes: 15));
      final reply = await response;
      switch (session.exitCode) {
        case 20:
          throw const CloudFailure(
            '需要 Linux x64 或 ARM64，使用 glibc',
            'unsupported',
          );
        case 21:
          throw const CloudFailure(
            '主机缺少 curl、xz、tar、flock 或 sha256sum',
            'dependency',
          );
        case 22:
          throw const CloudFailure('云端任务运行中，请在任务结束后重新连接', 'busy');
      }
      if (session.exitCode != 0 || reply == null) {
        throw const CloudFailure(
          '部署失败，请检查服务器联网、剩余空间和 ~/.relink/cloud/install.log',
        );
      }
      if (reply['revision'] != revision && reply['fallback'] != true)
        throw const CloudFailure('云主机仍运行其他版本，请在任务结束后重启云端服务');
      final url = Uri.parse(reply['invite'] as String);
      if (url.scheme != 'http' ||
          url.host != '127.0.0.1' ||
          url.path != '/connect' ||
          !url.hasPort ||
          url.userInfo.isNotEmpty) {
        throw const CloudFailure('云端服务返回了无效的本机地址');
      }
      diagnostic?.call('cloudForward');
      final forward = await client.forwardLocalPort('127.0.0.1', url.port);
      return CloudTunnel._(
        client,
        forward,
        url.replace(port: forward.port),
        fingerprint!,
        reply['workspace'] as String,
      );
    } catch (e) {
      client.close();
      if (refusal != null) throw refusal!;
      rethrow;
    }
  }
}
