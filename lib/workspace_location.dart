import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const workspaceChannel = MethodChannel('app.rp.preview/platform');
const _linkedStorage = 'linked';
final _workspaceRandom = math.Random.secure();

String _newWorkspaceToken() => List.generate(
  16,
  (_) => _workspaceRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

bool isManagedWorkspaceName(String name) => name == _linkedStorage;

Stream<FileSystemEntity> listWorkspaceFiles(
  Directory folder, {
  required bool atRoot,
}) => folder.list(followLinks: false).where((entry) {
  if (entry is Link) return false;
  final name = _leaf(entry);
  return !name.startsWith('.') && !(atRoot && isManagedWorkspaceName(name));
});

class WorkspaceLocation {
  const WorkspaceLocation.internal(this.path, this.label)
    : uri = null,
      binding = null;
  WorkspaceLocation.external(this.uri, this.label, {String? binding})
    : path = null,
      binding = binding ?? _newWorkspaceToken();

  final String label;
  final String? path, uri, binding;

  static bool get hasSystemPicker =>
      defaultTargetPlatform == TargetPlatform.android;

  static Future<Directory> systemDirectory() async {
    if (!hasSystemPicker) return getApplicationSupportDirectory();
    final path = await workspaceChannel.invokeMethod<String>('systemFilesPath');
    if (path == null || path.isEmpty) throw const FileSystemException();
    return Directory(path);
  }

  static Future<Directory> appDirectory() async {
    final path = hasSystemPicker
        ? await workspaceChannel.invokeMethod<String>('workspacePath')
        : (await getApplicationSupportDirectory()).path;
    return Directory(path!);
  }

  // The picker exposes only this role's application files. A workspace
  // title is display text and never participates in a filesystem path.
  static Future<Directory> workDirectory(String owner) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(owner))
      throw StateError('无效的角色标识');
    final base = await appDirectory();
    final root = Directory.fromUri(base.uri.resolve('.work-roles/$owner/'));
    await root.create(recursive: true);
    return root;
  }

  bool belongsTo(String owner) {
    if (uri != null) return true;
    final parts = Directory(path!).absolute.uri.normalizePath().pathSegments;
    final i = parts.indexOf('.work-roles');
    if (i < 0) return false;
    return i + 1 < parts.length && parts[i + 1] == owner;
  }

  bool overlapsTree(WorkspaceLocation other) {
    if (uri == null || other.uri == null) return false;
    final a = Uri.parse(uri!), b = Uri.parse(other.uri!);
    if (a.authority != b.authority) return false;
    String tree(Uri u) {
      final parts = u.pathSegments;
      final id = parts.length >= 2 && parts.first == 'tree' ? parts[1] : u.path;
      return id.endsWith('/') || id.endsWith(':') ? id : '$id/';
    }

    final left = tree(a), right = tree(b);
    return left.startsWith(right) || right.startsWith(left);
  }

  static Future<WorkspaceLocation?> pickExternal() async {
    final data = await workspaceChannel.invokeMapMethod<String, String>(
      'pickWorkspaceTree',
    );
    return data == null
        ? null
        : WorkspaceLocation.external(data['uri']!, data['label']!);
  }

  factory WorkspaceLocation.fromMap(Map data) => data['uri'] is String
      ? WorkspaceLocation.external(
          data['uri'] as String,
          data['label'] as String,
          binding: data['binding'] as String,
        )
      : WorkspaceLocation.internal(
          data['path'] as String,
          data['label'] as String,
        );

  Map<String, String> toMap() => {
    'label': label,
    if (uri case final uri?) ...{
      'uri': uri,
      'binding': binding!,
    } else
      'path': path!,
  };

  String encode() => uri == null ? path! : jsonEncode(toMap());

  static WorkspaceLocation? decode(String? saved) {
    if (saved == null || saved.isEmpty) return null;
    return saved.startsWith('{')
        ? WorkspaceLocation.fromMap(jsonDecode(saved) as Map)
        : WorkspaceLocation.internal(
            saved,
            Directory(
                  saved,
                ).uri.pathSegments.where((e) => e.isNotEmpty).lastOrNull ??
                '应用内工作区',
          );
  }

  Future<Directory> workingDirectory({bool pull = true}) async {
    if (path case final path?) return Directory(path);
    if (!pull)
      return Directory(
        '${(await appDirectory()).path}/$_linkedStorage/$binding/files',
      );
    final mirrored = await workspaceChannel.invokeMethod<String>(
      'pullWorkspaceTree',
      toMap(),
    );
    return Directory(mirrored!);
  }

  Future<void> publish() async {
    if (uri != null)
      await workspaceChannel.invokeMethod<void>('pushWorkspaceTree', toMap());
  }
}

String workspaceLeaf(Directory directory) => _leaf(directory);

String _leaf(FileSystemEntity entity) =>
    entity.uri.pathSegments.where((segment) => segment.isNotEmpty).last;

class WorkFolder {
  WorkFolder(
    this.id,
    this.roleId,
    WorkspaceLocation location, {
    String? title,
    this.extra = const [],
    this.pinned = false,
  }) : location = location,
       _title = title;

  WorkFolder.forRole(this.roleId)
    : id = 'default-$roleId',
      location = null,
      _title = '默认工作区',
      extra = const [],
      pinned = false;

  final String id, roleId;
  final String? _title;
  final WorkspaceLocation? location;
  bool get isDefault => location == null;
  final List<WorkspaceLocation> extra;
  final bool pinned;
  String get name => _title ?? location!.label;
  late final String? root = location?.encode();
  late final bool scoped = directories.every((d) => d.belongsTo(roleId));
  late final String keyword = name.toLowerCase();
  Iterable<WorkspaceLocation> get directories sync* {
    if (location case final dir?) yield dir;
    yield* extra;
  }

  WorkFolder updated({
    String? title,
    List<WorkspaceLocation>? directories,
    bool? pinned,
  }) => WorkFolder(
    id,
    roleId,
    directories?.first ?? location!,
    title: title ?? name,
    extra: directories == null ? extra : List.unmodifiable(directories.skip(1)),
    pinned: pinned ?? this.pinned,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'roleId': roleId,
    'title': name,
    'pinned': pinned,
    'location': location!.toMap(),
    if (extra.isNotEmpty) 'extra': [for (final dir in extra) dir.toMap()],
  };
  static List<WorkFolder> decode(String? raw) {
    if (raw == null) return const [];
    return List.unmodifiable(
      (jsonDecode(raw) as List).map((item) {
        final paths = (item['extra'] as List? ?? const []).cast<Map>().map(
          WorkspaceLocation.fromMap,
        );
        return WorkFolder(
          item['id'] as String,
          item['roleId'] as String,
          WorkspaceLocation.fromMap(item['location'] as Map),
          extra: List.unmodifiable(paths),
          title: item['title'] as String?,
          pinned: item['pinned'] == true,
        );
      }),
    );
  }
}
