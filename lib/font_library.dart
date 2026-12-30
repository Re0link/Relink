import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

const _limit = 32 * 1024 * 1024;
const _happyHash =
    '812a6fc1fe54b6d73a419245c32dfeba8aa33104d5be90d1cf6af082007cb71d';
const _google = 'https://raw.githubusercontent.com/google/fonts/main/ofl';
const fontDownloads = {
  'xiaolai': (
    name: '小赖字体',
    size: '22 MB',
    style: '圆润手写',
    url:
        'https://github.com/lxgw/kose-font/releases/download/v3.126/Xiaolai-Regular.ttf',
    digest: 'e2f68daf0e72777a8cf58bc83de1b98634b251e537ddbfca24b0ae50d1802da2',
  ),
  'wenkai': (
    name: '霞鹜文楷',
    size: '26 MB',
    style: '清秀楷书',
    url:
        'https://github.com/lxgw/LxgwWenKai/releases/download/v1.530/LXGWWenKai-Regular.ttf',
    digest: '2d73eea94ad808999d90c0000c239a84a33b09d4bc6ab6c5b8bbf1eda8a7fc8b',
  ),
  'mashan': (
    name: '马善政毛笔楷书',
    size: '5.9 MB',
    style: '毛笔手写',
    url: '$_google/mashanzheng/MaShanZheng-Regular.ttf',
    digest: '6d2546bb189c732a8ca29af9e22457b152387d158aa459e4ac2ce1e51788b7fb',
  ),
  'xiaowei': (
    name: '站酷小薇体',
    size: '6.3 MB',
    style: '文艺宋体',
    url: '$_google/zcoolxiaowei/ZCOOLXiaoWei-Regular.ttf',
    digest: 'a42b620140f493db42f741351dfbf343c0936d58588ee8004b8b2a218d997ff1',
  ),
};
const _builtIn = {'system': '系统默认', 'happy': '站酷快乐体'};
final _hashPattern = RegExp(r'^[a-f0-9]{64}$');

String _checkFont(Uint8List bytes) {
  const invalid = FormatException('请选择有效的 TTF 或 OTF 字体');
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 12 ||
      !{0x00010000, 0x4f54544f}.contains(data.getUint32(0)))
    throw invalid;
  final count = data.getUint16(4);
  if (count < 5 || count > 256 || bytes.length < 12 + 16 * count) throw invalid;
  final tables = <String>{};
  for (var i = 12; i < 12 + 16 * count; i += 16) {
    final tag = String.fromCharCodes(bytes, i, i + 4);
    final offset = data.getUint32(i + 8), size = data.getUint32(i + 12);
    if (offset < 12 + 16 * count ||
        offset + size > bytes.length ||
        !tables.add(tag))
      throw invalid;
    if (tag == 'head' &&
        (size < 54 || data.getUint32(offset + 12) != 0x5f0f3cf5))
      throw invalid;
    if (tag == 'maxp' && (size < 6 || data.getUint16(offset + 4) < 2))
      throw invalid;
  }
  if (!tables.containsAll(['cmap', 'head', 'name', 'maxp', 'hhea', 'hmtx']) ||
      !(tables.containsAll(['glyf', 'loca']) ||
          tables.contains('CFF ') ||
          tables.contains('CFF2')))
    throw invalid;
  return sha256.convert(bytes).toString();
}

Future<Uint8List> _read(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > _limit)
      throw const FormatException('字体不能超过 32 MB');
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Future<Uint8List> _download(String id) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final response = await (await client.getUrl(
      Uri.parse(fontDownloads[id]!.url),
    )).close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw const FormatException('字体下载失败，请稍后再试');
    return await _read(
      response.timeout(const Duration(seconds: 15)),
    ).timeout(const Duration(minutes: 2));
  } finally {
    client.close(force: true);
  }
}

Future<void> _register(String family, Uint8List bytes) => (FontLoader(
  family,
)..addFont(Future.value(ByteData.sublistView(bytes)))).load();

typedef ChatFont = ({String id, bool repliesOnly});

class FontLibrary extends ChangeNotifier {
  FontLibrary(
    String? source,
    this._save, {
    Directory? directory,
    Future<Uint8List> Function(String) download = _download,
    Future<void> Function(String, Uint8List) register = _register,
  }) : _directory = directory,
       _downloadFont = download,
       _registerFont = register {
    ready = _restore(source);
  }
  final Future<void> Function(String) _save;
  final Future<Uint8List> Function(String) _downloadFont;
  final Future<void> Function(String, Uint8List) _registerFont;
  Directory? _directory;
  late final Future<void> ready;
  final _ui = ValueNotifier('system');
  final _chat = ValueNotifier<ChatFont>((id: 'inherit', repliesOnly: false));
  ValueListenable<String> get ui => _ui;
  ValueListenable<ChatFont> get chat => _chat;
  final _files = <String, String>{};
  final _loaded = <String>{};
  int _version = 0;
  bool _busy = false, _disposed = false;

  Map<String, String> get installed => {..._builtIn, ..._files};
  String name(String id) => id == 'inherit'
      ? '跟随界面'
      : _builtIn[id] ?? _files[id] ?? fontDownloads[id]?.name ?? '未知字体';
  static String? family(String id) => switch (id) {
    'inherit' => null,
    'system' => 'Roboto',
    'happy' => 'RelinkHappy',
    _ => 'RelinkFont-$id',
  };
  String? preview(String id) =>
      _files.containsKey(id) && !_loaded.contains(id) ? null : family(id);
  Map<String, Object?> snapshot() => {
    'version': _version,
    'ui': ui.value,
    'chat': chat.value.id,
    'repliesOnly': chat.value.repliesOnly,
    'installed': installed,
    'downloads': {
      for (final e in fontDownloads.entries)
        if (!_files.containsKey(e.key))
          e.key: {
            'name': e.value.name,
            'style': e.value.style,
            'size': e.value.size,
          },
    },
  };

  Future<File> _file(String id) async {
    final dir = _directory ??= Directory(
      '${(await getApplicationSupportDirectory()).path}/fonts',
    );
    return File('${dir.path}/${fontDownloads[id]?.digest ?? id}.font');
  }

  Future<void> _load(String id, [Uint8List? data]) async {
    if (_loaded.contains(id) || id == 'inherit' || _builtIn.containsKey(id))
      return;
    if (data == null) {
      final file = await _file(id);
      data = await _read(file.openRead());
      if (await compute(_checkFont, data) != (fontDownloads[id]?.digest ?? id))
        throw const FormatException('字体文件已变化');
    }
    await _registerFont(family(id)!, data);
    _loaded.add(id);
  }

  Future<void> _restore(String? source) async {
    if (source == null) return;
    try {
      final saved = jsonDecode(source) as Map;
      for (final entry in (saved['files'] as Map).entries) {
        final key = entry.key as String;
        if ((fontDownloads.containsKey(key) || _hashPattern.hasMatch(key)) &&
            entry.value is String) {
          _files[key] = entry.value as String;
        }
      }
      final selected = installed;
      final a = selected.containsKey(saved['ui'])
          ? saved['ui'] as String
          : 'system';
      final b = selected.containsKey(saved['chat'])
          ? saved['chat'] as String
          : 'inherit';
      for (final id in {a, b}) {
        try {
          await _load(id);
        } catch (_) {
          _files.remove(id);
        }
      }
      if (_disposed) return;
      _ui.value = installed.containsKey(a) ? a : 'system';
      _chat.value = installed.containsKey(b)
          ? (id: b, repliesOnly: saved['repliesOnly'] == true)
          : (id: 'inherit', repliesOnly: false);
    } catch (_) {
      _files.clear();
    }
  }

  Future<void> select({
    String? ui,
    String? chat,
    bool? repliesOnly,
    int? version,
    bool Function()? active,
  }) => _change(
    ui: ui,
    chat: chat,
    repliesOnly: repliesOnly,
    version: version,
    active: active,
  );

  Future<void> download(
    String id, {
    String? target,
    int? version,
    bool Function()? active,
  }) => _change(add: id, target: target, version: version, active: active);

  Future<void> importFile(
    String name,
    Stream<List<int>> bytes, {
    String? target,
    String? expectedHash,
    int? version,
    bool Function()? active,
  }) => _change(
    filename: name,
    source: bytes,
    target: target,
    expectedHash: expectedHash,
    version: version,
    active: active,
  );

  Future<void> importWorkspace(
    String root,
    String path,
    String hash, {
    String? target,
    required int version,
    required bool Function() active,
  }) async {
    final parts = path.split('/');
    if (parts.first == 'linked' ||
        parts.any(
          (p) =>
              p.isEmpty ||
              p.startsWith('.') ||
              p.contains(RegExp(r'[:\\\x00-\x1f]')),
        ))
      throw const FormatException('工作区路径无效');
    var file = root;
    for (final part in parts) {
      file = '$file/$part';
      if (await FileSystemEntity.isLink(file))
        throw const FormatException('不支持链接文件');
    }
    if (await FileSystemEntity.type(file, followLinks: false) !=
        FileSystemEntityType.file)
      throw const FormatException('找不到字体文件');
    return importFile(
      parts.last,
      File(file).openRead(),
      target: target,
      expectedHash: hash,
      version: version,
      active: active,
    );
  }

  Future<void> remove(String id) => _change(remove: id);

  Future<void> _change({
    String? ui,
    String? chat,
    bool? repliesOnly,
    String? add,
    String? remove,
    String? filename,
    Stream<List<int>>? source,
    String? expectedHash,
    String? target,
    int? version,
    bool Function()? active,
  }) async {
    await ready;
    void check() {
      if (_disposed ||
          version != null && version != _version ||
          active?.call() == false)
        throw StateError('字体设置已变化');
    }

    check();
    if (_busy) throw StateError('正在设置字体');
    _busy = true;
    File? created;
    try {
      final files = {..._files};
      Uint8List? data;
      if (filename != null) {
        if (!RegExp(r'\.(ttf|otf)$', caseSensitive: false).hasMatch(filename))
          throw const FormatException('请选择 TTF 或 OTF 字体');
        data = await _read(source!);
        final hash = await compute(_checkFont, data);
        if (expectedHash != null && hash != expectedHash)
          throw StateError('字体文件已变化');
        add = hash == _happyHash
            ? 'happy'
            : fontDownloads.entries
                      .where((e) => e.value.digest == hash)
                      .firstOrNull
                      ?.key ??
                  hash;
      }
      if (add != null) {
        if (!_builtIn.containsKey(add) && !files.containsKey(add)) {
          if (files.length >= 16)
            throw const FormatException('最多添加 16 款字体，请先移除一款');
          if (data == null) {
            final item = fontDownloads[add];
            if (item == null) throw const FormatException('没有这款字体');
            data = await _downloadFont(add);
            if (await compute(_checkFont, data) != item.digest)
              throw const FormatException('下载的字体校验失败');
          }
          check();
          final file = await _file(add);
          await file.parent.create(recursive: true);
          created = file;
          await file.writeAsBytes(data, flush: true);
          final label =
              fontDownloads[add]?.name ??
              filename!
                  .substring(0, filename.length - 4)
                  .replaceAll(
                    RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'),
                    '',
                  )
                  .trim();
          files[add] = label.isEmpty
              ? '自定义字体'
              : label.characters.take(40).toString();
        }
        if (target == 'chat') {
          chat = add;
          repliesOnly = false;
        }
        if (target == 'ui') ui = add;
        if (target == 'reply') {
          chat = add;
          repliesOnly = true;
        }
        if (target == 'both') {
          ui = add;
          chat = 'inherit';
        }
      }
      if (remove != null) {
        if (files.remove(remove) == null) return;
        if (_ui.value == remove) ui = 'system';
        if (_chat.value.id == remove) chat = 'inherit';
      }
      ui ??= _ui.value;
      chat ??= _chat.value.id;
      final next = (
        id: chat,
        repliesOnly:
            chat != 'inherit' && (repliesOnly ?? _chat.value.repliesOnly),
      );
      if (_ui.value == ui && _chat.value == next && mapEquals(files, _files))
        return;
      for (final id in {ui, chat}) {
        if (id == 'inherit' && id != ui) continue;
        if (!files.containsKey(id) && !_builtIn.containsKey(id))
          throw const FormatException('没有这款字体');
        await _load(id, id == add ? data : null);
      }
      check();
      await _save(
        jsonEncode({
          'ui': ui,
          'chat': chat,
          'repliesOnly': next.repliesOnly,
          'files': files,
        }),
      );
      created = null;
      if (_disposed) return;
      _files
        ..clear()
        ..addAll(files);
      _version++;
      _ui.value = ui;
      _chat.value = next;
      notifyListeners();
      if (remove != null) await _delete(await _file(remove));
    } finally {
      if (created != null) await _delete(created);
      _busy = false;
    }
  }

  Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      return;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ui.dispose();
    _chat.dispose();
    super.dispose();
  }
}

// 出字、滚动只读当前字体。用户与角色分开订阅，导入和文件解析只发生在字体库操作中。
class MessageFonts extends InheritedModel<bool> {
  const MessageFonts(this.choice, {super.key, required super.child});
  final ChatFont choice;
  String? _family(bool user) =>
      user && choice.repliesOnly ? null : FontLibrary.family(choice.id);
  static String? of(BuildContext context, {required bool user}) =>
      InheritedModel.inheritFrom<MessageFonts>(
        context,
        aspect: user,
      )?._family(user) ??
      DefaultTextStyle.of(context).style.fontFamily;
  @override
  bool updateShouldNotify(MessageFonts oldWidget) => choice != oldWidget.choice;
  @override
  bool updateShouldNotifyDependent(
    MessageFonts oldWidget,
    Set<bool> dependencies,
  ) => dependencies.any((user) => _family(user) != oldWidget._family(user));
}
