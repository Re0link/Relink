import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cloud_ssh.dart';
import 'workspace_location.dart';

class CloudLogin {
  const CloudLogin._(this.owner, this.endpoint, this._sealed);
  final String owner;
  final CloudEndpoint endpoint;
  final String? _sealed;
  bool get remembered => _sealed != null;

  static Future<CloudLogin?> load(String owner) async {
    final raw = await SharedPreferencesAsync().getString('ssh.last.$owner');
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      if (data case [String host, int port, String user, ...final rest]) {
        final sealed = switch (rest.firstOrNull) {
          {'password': String value} when value.isNotEmpty => value,
          _ => null,
        };
        return CloudLogin._(owner, CloudEndpoint(host, port, user), sealed);
      }
    } on FormatException {
      return null;
    } on CloudFailure {
      return null;
    }
    return null;
  }

  static Future<String?> _transform(
    String method,
    String owner,
    CloudEndpoint endpoint,
    String fingerprint,
    String value,
  ) async {
    try {
      return await workspaceChannel.invokeMethod<String>(method, {
        'binding': jsonEncode([owner, endpoint.id, fingerprint]),
        'value': value,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> save(
    String owner,
    CloudEndpoint endpoint,
    String fingerprint,
    String? password,
  ) async {
    final sealed = password == null
        ? null
        : await _transform(
            'sealCloudPassword',
            owner,
            endpoint,
            fingerprint,
            password,
          );
    await CloudLogin._(owner, endpoint, sealed)._store();
    return password == null || sealed != null;
  }

  Future<void> _store() => SharedPreferencesAsync().setString(
    'ssh.last.$owner',
    jsonEncode([
      endpoint.host,
      endpoint.port,
      endpoint.user,
      if (_sealed != null) {'password': _sealed},
    ]),
  );

  Future<void> forget() => CloudLogin._(owner, endpoint, null)._store();

  Future<String> unlock(
    String roleId,
    CloudEndpoint target,
    String? fingerprint,
  ) async {
    final sealed = _sealed;
    if (sealed != null &&
        roleId == owner &&
        endpoint.id == target.id &&
        fingerprint != null &&
        fingerprint.isNotEmpty) {
      final value = await _transform(
        'openCloudPassword',
        owner,
        endpoint,
        fingerprint,
        sealed,
      );
      if (value != null && value.isNotEmpty) return value;
    }
    throw const CloudFailure('已存密码不可用，请重新输入 SSH 密码');
  }
}
