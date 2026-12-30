import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';

class CloudFailure implements Exception {
  const CloudFailure(this.message);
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

  static const _prepare = r'''
set -eu
umask 077
case "$(uname -sm)" in "Linux x86_64"|"Linux aarch64") ;; *) exit 20;; esac
command -v getconf >/dev/null && getconf GNU_LIBC_VERSION >/dev/null || exit 20
for tool in flock sha256sum tar curl xz; do command -v "$tool" >/dev/null || exit 21; done
mkdir -p "$HOME/.relink/cloud/versions"
cd "$HOME/.relink/cloud"
''';

  static Future<CloudTunnel> connect({
    required CloudEndpoint endpoint,
    required String password,
    required Uint8List bundle,
    required String? knownKey,
    required Future<bool> Function(String) trust,
    required void Function(String) progress,
    String? privateKey,
  }) async {
    if (bundle.isEmpty) throw const CloudFailure('缺少云端安装包，请更新 Relink');
    final revision = sha256.convert(bundle).toString();
    final keys = privateKey == null
        ? null
        : SSHKeyPair.fromPem(privateKey, password.isEmpty ? null : password);
    progress('连接 SSH');
    String? fingerprint;
    CloudFailure? refusal;
    final socket = await SSHSocket.connect(
      endpoint.host,
      endpoint.port,
      timeout: const Duration(seconds: 15),
    );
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
          refusal = const CloudFailure('主机指纹已变化，已停止连接。请先向服务器管理员核对');
          return false;
        }
        if (knownKey == null && !await trust(value)) {
          refusal = const CloudFailure('没有确认主机身份，连接已取消');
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
      progress('检查系统和已安装版本');
      final probe = await client.runWithResult(
        '$_prepare\nif test -f versions/$revision/.ready; then echo ready; else echo install; fi',
      );
      switch (probe.exitCode) {
        case 0:
          break;
        case 20:
          throw const CloudFailure('需要 Linux x64 或 ARM64，使用 glibc');
        case 21:
          throw const CloudFailure('主机缺少 curl、xz、tar、flock 或 sha256sum');
        default:
          throw const CloudFailure('无法创建 ~/.relink/cloud，请检查目录权限');
      }
      final installed = utf8.decode(probe.stdout).trim().endsWith('ready');
      progress(installed ? '连接已安装的服务' : '上传安装包');
      final cmd =
          '''
$_prepare
rev=$revision
''' +
          (installed
              ? ''
              : r'''
tmp=$(mktemp ./bundle.XXXXXXXX)
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
printf '%s  %s\n' "$rev" "$tmp" | sha256sum -c - >/dev/null
exec 8>unpack.lock
flock -w 30 8
if [ ! -f "versions/$rev/cloud-install.sh" ]; then
  stage=$(mktemp -d ./versions/.stage.XXXXXXXX)
  tar -xzf "$tmp" -C "$stage"
  mv -T "$stage" "versions/$rev"
fi
rm -f "$tmp"
flock -u 8
exec 8>&-
''') +
          r'''
flock -o -w 90 install.lock sh "versions/$rev/cloud-install.sh" "$rev"
''';
      final session = await client.execute(cmd);
      final errors = session.stderr.drain<void>();
      Map<String, dynamic>? result;
      final lines = session.stdout
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) {
            if (line == 'runtime') progress('下载并校验 Node.js');
            if (line == 'dependencies') progress('安装云端依赖，首次连接需要几分钟');
            if (line == 'start') progress('启动云端 DSH');
            if (line.startsWith('{"revision":'))
              result = jsonDecode(line) as Map<String, dynamic>;
          });
      if (!installed) session.stdin.add(bundle);
      await Future.wait([
        session.stdin.close(),
        lines,
        errors,
        session.done,
      ]).timeout(const Duration(minutes: 15));
      final reply = result;
      if (session.exitCode != 0 || reply == null) {
        throw const CloudFailure(
          '部署失败，请检查服务器联网、剩余空间和 ~/.relink/cloud/install.log',
        );
      }
      if (reply['revision'] != revision)
        throw const CloudFailure('云主机仍运行其他版本，请在任务结束后重启云端服务');
      final url = Uri.parse(reply['invite'] as String);
      if (url.scheme != 'http' ||
          url.host != '127.0.0.1' ||
          url.path != '/connect' ||
          !url.hasPort ||
          url.userInfo.isNotEmpty) {
        throw const CloudFailure('云端服务返回了无效的本机地址');
      }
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
