import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'lobby_tab.dart';
import 'space_icons.dart';

const spaceLimit = 2 * 1024 * 1024;
String checkSpace(List<int> bytes) {
  if (bytes.length > spaceLimit) throw const FormatException('空间网页不能超过 2 MB');
  final html = utf8.decode(bytes);
  if (!RegExp(r'<html[\s>]', caseSensitive: false).hasMatch(html))
    throw const FormatException('请选择完整的 HTML 网页');
  return html;
}

class SpaceLibrary extends ChangeNotifier {
  SpaceLibrary({Future<Directory> Function()? root})
    : _root = root ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _root;
  late final Future<void> ready = _init();
  late final Directory _dir;
  Map<String, Map<String, String>> _items = {};
  final _versions = <String, ValueNotifier<int>>{};
  ValueListenable<int> version(String id) =>
      _versions.putIfAbsent(id, () => ValueNotifier(0));
  String? originalIcon(String id) => _items[id]?['design'];
  String _glyph(Map<String, String> item) =>
      item['icon'] ?? item['design'] ?? 'home';
  LobbyTab? tab(String id) {
    final item = _items[id];
    return item == null
        ? null
        : LobbyTab.space(id, item['title']!, _glyph(item));
  }

  final _labels = <String, ValueNotifier<({String title, String icon})?>>{};
  ({String title, String icon})? _label(String id) {
    final item = _items[id];
    return item == null ? null : (title: item['title']!, icon: _glyph(item));
  }

  ValueListenable<({String title, String icon})?> label(String id) =>
      _labels.putIfAbsent(id, () => ValueNotifier(_label(id)));
  Iterable<LobbyTab> get tabs => all.where((t) => isInSidebar(t.spaceId!));
  bool isInSidebar(String id) => _items[id]?['sidebar'] == '1';
  Map<String, Object?>? metadata(String id) {
    final item = _items[id];
    if (item == null) return null;
    return {
      'id': id,
      'title': item['title'],
      'icon':
          item['icon'] ?? (item.containsKey('design') ? 'original' : 'home'),
      'sidebar': isInSidebar(id),
    };
  }

  Future<bool> editMetadata(
    String id,
    Map<String, Object?> before,
    Map<String, Object?> changes,
  ) => _queue(() async {
    final current = metadata(id);
    if (current == null || !mapEquals(current, before)) return false;
    if (changes.keys.any(
      (key) => !const {'icon', 'title', 'sidebar'}.contains(key),
    ))
      return false;
    final next = {...current, ...changes};
    final title = (next['title'] as String).trim();
    if (title.isEmpty ||
        (changes.containsKey('icon') &&
            !icons.contains(next['icon']) &&
            !(next['icon'] == 'original' && originalIcon(id) != null)) ||
        next['sidebar'] is! bool)
      return false;
    if (!mapEquals(current, next)) {
      final updated = {..._items[id]!};
      if (next['icon'] == 'original') updated.remove('icon');
      await _commit(
        [id],
        {
          ..._items,
          id: {
            ...updated,
            'title': title,
            if (next['icon'] != 'original') 'icon': next['icon'] as String,
            'sidebar': next['sidebar'] == true ? '1' : '0',
          },
        },
      );
    }
    return true;
  });
  Future<void> setSidebar(String id, bool selected) => _queue(() async {
    if (isInSidebar(id) == selected) return;
    await _commit(
      [id],
      {
        ..._items,
        id: {..._items[id]!, 'sidebar': selected ? '1' : '0'},
      },
    );
  });
  File file(String id) {
    if (!_items.containsKey(id)) throw StateError('找不到空间');
    return File(_path('$id.html'));
  }

  Iterable<LobbyTab> get all => _items.entries.map(
    (e) => LobbyTab.space(e.key, e.value['title']!, _glyph(e.value)),
  );
  String title(String id) => _items[id]!['title']!;
  String _path(String name) => '${_dir.path}/$name';
  Future<void> _init() async {
    _dir = await Directory(
      '${(await _root()).path}/spaces',
    ).create(recursive: true);
    final file = File(_path('index.json'));
    if (!await file.exists()) return;
    final raw = jsonDecode(await file.readAsString()) as Map;
    for (final entry in (raw['items'] as Map).entries) {
      final id = entry.key as String;
      if (RegExp(r'^[a-f0-9]{32}$').hasMatch(id) &&
          await File(_path('$id.html')).exists()) {
        _items[id] = Map<String, String>.from(entry.value as Map);
      }
    }
  }

  Future<void> _write(String name, String text) async {
    final temp = File(_path('$name.tmp'));
    await temp.writeAsString(text, flush: true);
    await temp.rename(_path(name));
  }

  Future<void> _commit(
    Iterable<String> changed,
    Map<String, Map<String, String>> items,
  ) async {
    await _write('index.json', jsonEncode({'items': items}));
    _items = items;
    for (final id in changed) {
      _labels[id]?.value = _label(id);
    }
    notifyListeners();
  }

  Future<void> _tail = Future.value();
  Future<T> _queue<T>(Future<T> Function() task) {
    final result = _tail.then((_) => ready).then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // Only explicit DSH publications arrive here. Gallery search, work folder
  // edits and normal file writes never enumerate or import a workspace.
  Future<void> receivePublished() => _queue(() async {
    final inbox = Directory(_path('incoming'));
    if (!await inbox.exists()) return;
    final entries = await inbox
        .list(followLinks: false)
        .where((f) => f is File)
        .cast<File>()
        .toList();
    if (entries.isEmpty) return;
    entries.sort((a, b) => a.path.compareTo(b.path));
    final pattern = RegExp(
      r'^([a-f0-9]{32})\.([0-9]{13}-[a-f0-9]{32})\.([A-Za-z0-9_-]+)\.html$',
    );
    final artwork = {
      for (final file in entries)
        if (file.path.endsWith('.icon')) file.uri.pathSegments.last: file,
    };
    final latest = <String, (File, String, File?)>{};
    final received = <File>[];
    for (final file in entries) {
      final parts = pattern.firstMatch(file.uri.pathSegments.last);
      if (parts == null) continue;
      try {
        final title = utf8.decode(
          base64Url.decode(base64Url.normalize(parts[3]!)),
        );
        final icon = artwork['${parts[2]}.icon'];
        latest[parts[1]!] = (file, title, icon);
        received.add(file);
        if (icon != null) received.add(icon);
      } on FormatException {
        continue;
      }
    }
    final added = <String, Map<String, String>>{};
    for (final entry in latest.entries) {
      final id = entry.key;
      final (file, title, icon) = entry.value;
      if (await file.length() > spaceLimit) continue;
      final tmp = await file.copy(_path('$id.html.tmp'));
      await tmp.rename(_path('$id.html'));
      final existing = _items[id];
      final design = icon == null ? null : await icon.readAsString();
      if (existing == null ||
          (design != null && design != existing['design'])) {
        added[id] = {
          'title': title,
          ...?existing,
          if (design != null) 'design': design,
        };
      }
      if (existing != null) {
        final version = _versions[id];
        if (version != null) version.value++;
      }
    }
    if (added.isNotEmpty) await _commit(added.keys, {..._items, ...added});
    for (final file in received) {
      await file.delete();
    }
  });

  Future<String> install(String name, String html, {String? sourceKey}) =>
      _queue(() async {
        checkSpace(utf8.encode(html));
        final existing = sourceKey == null
            ? null
            : _items.keys
                  .where((id) => _items[id]?['source'] == sourceKey)
                  .firstOrNull;
        final rng = Random.secure();
        final id =
            existing ??
            List.generate(
              16,
              (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
            ).join();
        await _write('$id.html', html);
        if (existing != null) {
          final version = _versions[id];
          if (version != null) version.value++;
          return id;
        }
        await _commit(
          [id],
          {
            ..._items,
            id: {'title': name, if (sourceKey != null) 'source': sourceKey},
          },
        );
        return id;
      });
  Future<String> source(String id) async {
    await ready;
    if (!_items.containsKey(id)) throw StateError('找不到空间');
    return File(_path('$id.html')).readAsString();
  }

  Future<void> rename(String id, String name) => _queue(() async {
    final title = name.trim();
    if (title.isEmpty) throw const FormatException('请填写名称');
    if (title == this.title(id)) return;
    await _commit(
      [id],
      {
        ..._items,
        id: {..._items[id]!, 'title': title},
      },
    );
  });

  Future<void> changeIcon(String id, String icon) => _queue(() async {
    final current = _items[id]!;
    if (_glyph(current) == icon) return;
    final updated = {...current};
    if (icon == current['design']) {
      updated.remove('icon');
    } else {
      updated['icon'] = icon;
    }
    await _commit([id], {..._items, id: updated});
  });
  static final icons = List<String>.unmodifiable(
    spaceIconPages.values.expand((page) => page),
  );

  Future<void> remove(String id) => _queue(() async {
    if (!_items.containsKey(id)) throw StateError('无法删除');
    await _commit([id], {..._items}..remove(id));
    _versions.remove(id)?.dispose();
    for (final suffix in ['html', 'json']) {
      final file = File(_path('$id.$suffix'));
      if (await file.exists()) await file.delete();
    }
  });
  Future<void> save(String id, Object? value) => _queue(() async {
    if (!_items.containsKey(id)) throw StateError('找不到空间');
    final text = jsonEncode(value);
    if (utf8.encode(text).length > 128 * 1024)
      throw const FormatException('存档超过 128 KB');
    await _write('$id.json', text);
  });
  Future<Object?> load(String id) => _queue(() async {
    if (!_items.containsKey(id)) throw StateError('找不到空间');
    final file = File(_path('$id.json'));
    return await file.exists() ? jsonDecode(await file.readAsString()) : null;
  });
}
