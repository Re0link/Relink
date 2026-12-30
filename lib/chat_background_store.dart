import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show SynchronousFuture, ValueListenable, Uint8List;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

typedef ChatBackgroundLook = ({String source, int shade, int blur});

const maxBackgroundShade = 85;
const maxBackgroundBlur = 24;
const pureChatBackground = (source: 'pure', shade: 0, blur: 0);

class ChatBackgroundImage {
  ChatBackgroundImage(this.file)
    : id = file.uri.pathSegments.last,
      image = _BackgroundFileImage(file),
      thumbnail = ResizeImage(_BackgroundFileImage(file), width: 300);

  final File file;
  final String id;
  final FileImage image;
  final ImageProvider thumbnail;
}

class _BackgroundFileImage extends FileImage {
  const _BackgroundFileImage(super.file);

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: key.file.readAsBytes().then((bytes) async {
          return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
        }),
        scale: key.scale,
        debugLabel: key.file.path,
      );
}

class ChatBackgroundLibrary {
  ChatBackgroundLibrary({Future<Directory> Function()? directory})
    : _directory = directory ?? _defaultDirectory;

  static Future<Directory> _defaultDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory.fromUri(support.uri.resolve('chat-backgrounds/'));
  }

  final Future<Directory> Function() _directory;
  final _gallery = ValueNotifier<List<ChatBackgroundImage>>(const []);
  final _scopes = <String, ValueNotifier<ChatBackgroundLook>>{};
  final _names = <String, ChatBackgroundImage>{};
  Map<String, List<String>> _previousScopes = const {};
  final _random = Random.secure();
  static final _imageName = RegExp(r'^wall-\d+-\d+\.img$');
  Future<Directory>? _load;
  Directory? _loadedDirectory;
  Future<void> _writes = Future.value();
  bool _disposed = false;

  ValueListenable<List<ChatBackgroundImage>> get gallery => _gallery;
  ValueListenable<ChatBackgroundLook> lookOf(String scope) => _look(scope);
  ChatBackgroundImage? image(String id) => _names[id];

  ValueNotifier<ChatBackgroundLook> _look(String scope) =>
      _scopes.putIfAbsent(scope, () => ValueNotifier(pureChatBackground));

  Future<Directory> load() {
    if (_loadedDirectory case final directory?) {
      return SynchronousFuture(directory);
    }
    return _load ??= _read();
  }

  Future<Directory> _read() async {
    try {
      final directory = await (await _directory()).create(recursive: true);
      final pictures = <ChatBackgroundImage>[];
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (_imageName.hasMatch(name)) {
          pictures.add(ChatBackgroundImage(entry));
        } else if (name == 'settings.tmp' ||
            (name.endsWith('.tmp') &&
                _imageName.hasMatch(name.substring(0, name.length - 4)))) {
          await entry.delete();
        }
      }
      pictures.sort((a, b) => b.id.compareTo(a.id));
      final state = File.fromUri(directory.uri.resolve('settings.json'));
      final raw = await state.exists()
          ? jsonDecode(await state.readAsString()) as Map<String, dynamic>
          : const <String, dynamic>{};
      if (_disposed) return directory;
      _publishImages(pictures);
      for (final MapEntry(:key, :value) in raw.entries) {
        if (value case {
          'source': final String source,
          'shade': final int shade,
          'blur': final int blur,
        } when source == 'cover' || _names.containsKey(source)) {
          _look(key).value = (
            source: source,
            shade: shade.clamp(0, maxBackgroundShade),
            blur: blur.clamp(0, maxBackgroundBlur),
          );
        }
      }
      _loadedDirectory = directory;
      _reusePreviousSelections();
      return directory;
    } catch (_) {
      _load = null;
      rethrow;
    }
  }

  void _publishImages(List<ChatBackgroundImage> items) {
    _names
      ..clear()
      ..addEntries(items.map((item) => MapEntry(item.id, item)));
    _gallery.value = List.unmodifiable(items);
  }

  Future<T> _write<T>(Future<T> Function(Directory) operation) {
    final run = _writes.then((_) async {
      final directory = await load();
      if (_disposed) throw StateError('Chat backgrounds are closed');
      return operation(directory);
    });
    _writes = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return run;
  }

  Future<void> _save(Directory directory) async {
    final destination = File.fromUri(directory.uri.resolve('settings.json'));
    final temporary = File.fromUri(directory.uri.resolve('settings.tmp'));
    await temporary.writeAsString(
      jsonEncode({
        for (final MapEntry(:key, :value) in _scopes.entries)
          if (value.value.source != 'pure')
            key: {
              'source': value.value.source,
              'shade': value.value.shade,
              'blur': value.value.blur,
            },
      }),
      flush: true,
    );
    await temporary.rename(destination.path);
  }

  Future<void> save() => _write(_save);

  void preview(String scope, ChatBackgroundLook value) {
    if (_disposed) return;
    _look(scope).value = switch (value.source) {
      'pure' => pureChatBackground,
      'cover' => value,
      _ => _names.containsKey(value.source) ? value : pureChatBackground,
    };
  }

  Future<void> add(
    String scope,
    List<Uint8List> files, {
    int shade = 0,
    int blur = 0,
  }) => _write((directory) async {
    final added = <ChatBackgroundImage>[];
    try {
      for (final bytes in files) {
        final id =
            'wall-${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}.img';
        final image = File.fromUri(directory.uri.resolve(id));
        final temporary = File('${image.path}.tmp');
        try {
          await temporary.writeAsBytes(bytes, flush: true);
          await temporary.rename(image.path);
          added.add(ChatBackgroundImage(image));
        } finally {
          if (await temporary.exists()) await temporary.delete();
        }
      }
    } finally {
      if (added.isNotEmpty && !_disposed) {
        _publishImages([...added, ..._gallery.value]);
        preview(scope, (source: added.first.id, shade: shade, blur: blur));
        await _save(directory);
      }
    }
  });

  Future<void> delete(ChatBackgroundImage item) => _write((directory) async {
    if (!identical(_names[item.id], item)) return;
    if (await item.file.exists()) await item.file.delete();
    await item.image.evict();
    await item.thumbnail.evict();
    if (_disposed) return;
    _names.remove(item.id);
    for (final preference in _scopes.values) {
      if (preference.value.source == item.id) {
        preference.value = pureChatBackground;
      }
    }
    _publishImages(
      _gallery.value.where((image) => image.id != item.id).toList(),
    );
    await _save(directory);
  });

  void usePreviousSelections(Map<String, List<String>> scopes) {
    _previousScopes = scopes;
    if (_loadedDirectory != null) _reusePreviousSelections();
  }

  void _reusePreviousSelections() {
    final scopes = _previousScopes;
    _previousScopes = const {};
    var changed = false;
    for (final MapEntry(key: scope, value: previous) in scopes.entries) {
      ChatBackgroundLook? selected;
      for (final source in previous) {
        final old = _scopes[source];
        if (old == null || old.value.source == 'pure') continue;
        selected ??= old.value;
        old.value = pureChatBackground;
        changed = true;
      }
      if (selected != null && _look(scope).value.source == 'pure') {
        preview(scope, selected);
      }
    }
    if (changed)
      unawaited(save().catchError((Object error) => debugPrint('$error')));
  }

  void move(String from, String? to) {
    if (_loadedDirectory == null) {
      unawaited(
        load().then<void>((_) {
          if (!_disposed) move(from, to);
        }, onError: (Object _) {}),
      );
      return;
    }
    final value = _scopes[from]?.value;
    if (value == null || value.source == 'pure') return;
    if (to != null) preview(to, value);
    preview(from, pureChatBackground);
    unawaited(save().catchError((Object error) => debugPrint('$error')));
  }

  void dispose() {
    _disposed = true;
    for (final value in _scopes.values) {
      value.dispose();
    }
    _gallery.dispose();
  }
}
