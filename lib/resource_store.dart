import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'lobby_tab.dart';
import 'space_library.dart';
import 'video_formats.dart';

enum ResourceType {
  image('图片'),
  video('视频'),
  audio('声音'),
  space('空间'),
  file('文件');

  const ResourceType(this.label);
  final String label;
  static ResourceType of(String name) =>
      switch (name.split('.').last.toLowerCase()) {
        'jpg' || 'jpeg' || 'png' || 'webp' || 'gif' || 'bmp' || 'heic' => image,
        final ext when videoMimeByExtension.containsKey(ext) => video,
        'mp3' || 'ogg' || 'flac' || 'm4a' || 'wav' || 'aac' || 'opus' => audio,
        _ => file,
      };
}

class ResourceItem {
  ResourceItem(
    this.id,
    this.file,
    this.name,
    this.stat,
    this.pinned, {
    this.space,
  });
  final String id, name;
  final File file;
  final FileStat stat;
  final bool pinned;
  final LobbyTab? space;
  late final type = space != null
      ? ResourceType.space
      : ResourceType.of(file.path);
  late final keyword = name.toLowerCase();
  late final exportName = () {
    final leaf = file.uri.pathSegments.last;
    final dot = leaf.lastIndexOf('.');
    final suffix = dot < 0 ? '' : leaf.substring(dot);
    return keyword.endsWith(suffix.toLowerCase()) ? name : '$name$suffix';
  }();
  String get info {
    final n = stat.size;
    final label = n < 1024
        ? '$n B'
        : n < 1048576
        ? '${(n / 1024).ceil()} KB'
        : '${(n / 1048576).toStringAsFixed(1)} MB';
    return space == null ? label : '空间 · $label';
  }
}

class ResourceStore {
  ResourceStore(this.spaces, {Future<Directory> Function()? root})
    : _root = root ?? getApplicationSupportDirectory;
  final SpaceLibrary spaces;
  final Future<Directory> Function() _root;
  late final Future<void> _ready = _init();
  late Directory _dir;
  late File _index;
  Map<String, dynamic> _data = {};
  Future<void> _init() async {
    await spaces.ready;
    _dir = await Directory(
      '${(await _root()).path}/resources',
    ).create(recursive: true);
    _index = File('${_dir.path}/index.json');
    if (await _index.exists())
      _data = jsonDecode(await _index.readAsString()) as Map<String, dynamic>;
  }

  Future<void> _save() async {
    final tmp = await File(
      '${_index.path}.tmp',
    ).writeAsString(jsonEncode(_data), flush: true);
    await tmp.rename(_index.path);
  }

  static String _version(FileStat stat) =>
      '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  Future<void> upload(XFile file) async {
    await _ready;
    final name = file.name.split(RegExp(r'[/\\]')).last;
    if (name.isEmpty || name == '.' || name == '..')
      throw const FormatException('文件名无效');
    final dest = await _dir.createTemp('upload-');
    try {
      await file.saveTo('${dest.path}/$name');
    } catch (_) {
      await dest.delete(recursive: true);
      rethrow;
    }
  }

  // Only page entry or a deliberate refresh lists files. Search, scroll and
  // thumbnail completion never pull an Android directory or sort again.
  Future<List<ResourceItem>> scan() async {
    await _ready;
    final result = <ResourceItem>[];
    await spaces.receivePublished();
    Future<void> add(String id, File file, {LobbyTab? space}) async {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file ||
          _data[id]?['hidden'] == _version(stat))
        return;
      final name =
          space?.label ??
          (_data[id]?['name'] as String?) ??
          file.uri.pathSegments.last;
      result.add(
        ResourceItem(
          id,
          file,
          name,
          stat,
          _data[id]?['pin'] == true,
          space: space,
        ),
      );
    }

    await for (final dir in _dir.list(followLinks: false)) {
      if (dir is! Directory) continue;
      final id = dir.uri.pathSegments.where((e) => e.isNotEmpty).last;
      if (!id.startsWith('upload-') && !id.startsWith('media-')) continue;
      await for (final file in dir.list(followLinks: false)) {
        if (file is File) await add(id, file);
      }
    }
    for (final tab in spaces.all) {
      final id = tab.spaceId!;
      await add(id, spaces.file(id), space: tab);
    }
    return result;
  }

  Future<void> update(ResourceItem item, {String? name, bool? pin}) async {
    final id = item.id;
    _data[id] = {
      ...?_data[id] as Map?,
      if (name != null) 'name': name,
      if (pin != null) 'pin': pin,
    };
    await _save();
  }

  Future<void> remove(ResourceItem item) async {
    if (item.space != null) {
      await spaces.remove(item.id);
    } else {
      await item.file.delete();
      await item.file.parent.delete();
    }
    _data.remove(item.id);
    await _save();
  }
}

enum ResourceSort {
  recent('最近更新'),
  name('名称排序'),
  size('文件大小');

  const ResourceSort(this.label);
  final String label;
}

class ResourceResults {
  List<ResourceItem> _items = const [];
  ResourceSort _order = ResourceSort.recent;
  int sorts = 0;
  void reset(List<ResourceItem> items, ResourceSort order) {
    if (identical(items, _items) && order == _order) return;
    _items = items;
    _order = order;
    sorts++;
    items.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final by = switch (order) {
        ResourceSort.recent => b.stat.modified.compareTo(a.stat.modified),
        ResourceSort.name => a.keyword.compareTo(b.keyword),
        ResourceSort.size => b.stat.size.compareTo(a.stat.size),
      };
      return by != 0 ? by : a.id.compareTo(b.id);
    });
  }

  List<ResourceItem> filter(ResourceType? type, String input) {
    final query = input.trim().toLowerCase();
    if (query.isEmpty && type == null) return _items;
    return [
      for (final item in _items)
        if ((type == null || type == item.type) && item.keyword.contains(query))
          item,
    ];
  }
}
