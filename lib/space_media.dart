part of 'chat_state.dart';

const _spaceChunk = 96 * 1024;
const _spaceFileLimit = 20 * 1024 * 1024;
const _spaceImageLimit = 10 * 1024 * 1024;
final _mediaTypePattern = RegExp(r'^(image|video|audio)/[a-z0-9.+-]+$');
String _mime(String name, [String? type]) {
  if (type != null &&
      _mediaTypePattern.hasMatch(type) &&
      type != 'image/svg+xml')
    return type;
  final ext = name.split('.').last.toLowerCase();
  return videoMimeByExtension[ext] ??
      const {
        'jpeg': 'image/jpeg',
        'jpg': 'image/jpeg',
        'png': 'image/png',
        'webp': 'image/webp',
        'gif': 'image/gif',
        'bmp': 'image/bmp',
        'heic': 'image/heic',
        'wav': 'audio/wav',
        'mp3': 'audio/mpeg',
        'aac': 'audio/aac',
        'm4a': 'audio/mp4',
        'ogg': 'audio/ogg',
        'opus': 'audio/ogg',
        'flac': 'audio/flac',
        'amr': 'audio/amr',
        'pdf': 'application/pdf',
        'txt': 'text/plain',
        'md': 'text/markdown',
        'zip': 'application/zip',
        'csv': 'text/csv',
      }[ext] ??
      'application/octet-stream';
}

class _MediaPart {
  _MediaPart(this.name, this.mime, this.open, {this.size, this.cancel});
  final Future<void> Function()? cancel;
  final String name, mime;
  final int? size;
  final Stream<List<int>> Function() open;
  SpaceMap info(int index) => {
    'index': index,
    'mime': mime,
    'name': name,
    'size': ?size,
    'kind': switch (mime.split('/').first) {
      'image' => 'image',
      'audio' => 'audio',
      'video' => 'video',
      _ => 'file',
    },
  };
}

class _Transfer {
  _Transfer(Stream<List<int>> data, this.cancel)
    : iterator = StreamIterator(data);
  final Future<void> Function()? cancel;
  final StreamIterator<List<int>> iterator;
  bool busy = false;
  Timer? expiry;
  void close() {
    expiry?.cancel();
    unawaited(iterator.cancel());
    unawaited(cancel?.call());
  }
}

class _Upload {
  _Upload(this.name, this.mime);
  final String name, mime;
  final buffer = BytesBuilder(copy: false);
}

mixin _SpaceMedia on SpaceHost {
  ChatState get chat;
  void _check();
  Conversation _record(SpaceMap args);
  Message _message(Conversation c, SpaceMap args);
  final _picked = <String, ChatAttachment>{};
  final _uploads = <String, _Upload>{};
  final _reads = <String, _Transfer>{};

  void _disposeMedia() {
    for (final r in _reads.values) {
      r.close();
    }
    _reads.clear();
    _uploads.clear();
    _picked.clear();
  }

  void _reserve(int bytes, {bool add = true}) {
    final used =
        _picked.values.fold<int>(0, (n, f) => n + f.bytes!.length) +
        _uploads.values.fold<int>(0, (n, u) => n + u.buffer.length);
    if ((add && _picked.length + _uploads.length >= 12) ||
        used + bytes > 64 * 1024 * 1024) {
      throw const SpaceError('请先发送或释放已有附件');
    }
  }

  SpaceMap _keep(ChatAttachment file) {
    final bytes = file.bytes!;
    if (bytes.isEmpty ||
        bytes.length > (file.image ? _spaceImageLimit : _spaceFileLimit))
      throw const SpaceError('附件为空或过大');
    _reserve(bytes.length);
    final handle = chat._id();
    _picked[handle] = file;
    return {
      'handle': handle,
      'name': file.name,
      'mime': _mime(file.name, file.mediaType),
      'size': bytes.length,
    };
  }

  @override
  Future<SpaceMap> mediaPick(SpaceMap args) async {
    _reserve(0);
    final file = await chat.store.pickChatAttachment(args['source'] as String);
    _check();
    return file == null ? {} : _keep(file);
  }

  @override
  SpaceMap mediaUpload(SpaceMap args) {
    final id = args['handle'] as String?;
    final handle = id ?? chat._id();
    final name = args['name'] as String?;
    if (id == null &&
        (name == null ||
            name.startsWith('.') ||
            RegExp(r'[\x00-\x1f/\\\u202a-\u202e\u2066-\u2069]').hasMatch(name)))
      throw const SpaceError('文件名无效');
    final upload = id == null
        ? _Upload(name!, _mime(name, args['mime'] as String?))
        : _uploads[id];
    if (upload == null) throw const SpaceError('上传已取消');
    final bytes = base64Decode(args['data'] as String);
    if (bytes.isEmpty ||
        upload.buffer.length + bytes.length >
            (upload.mime.startsWith('image/')
                ? _spaceImageLimit
                : _spaceFileLimit)) {
      _uploads.remove(handle);
      throw const SpaceError('图片上限 10 MB，其他附件上限 20 MB');
    }
    _reserve(bytes.length, add: id == null);
    upload.buffer.add(bytes);
    if (args['last'] == false) {
      _uploads[handle] = upload;
      return {'handle': handle};
    }
    _uploads.remove(handle);
    return _keep(
      ChatAttachment.picked(
        upload.name,
        upload.buffer.takeBytes(),
        mediaType: upload.mime,
      ),
    );
  }

  List<ChatAttachment> _files(SpaceMap args) {
    final handles = (args['attachments'] as List?) ?? const [];
    if (handles.length > 12 || handles.toSet().length != handles.length)
      throw const SpaceError('附件过多或重复');
    return [
      for (final handle in handles)
        _picked[handle] ?? (throw const SpaceError('请重新选择附件')),
    ];
  }

  void _consumeFiles(SpaceMap args) {
    for (final id in (args['attachments'] as List?) ?? const []) {
      _picked.remove(id);
    }
  }

  // History builds descriptors for one page only. Never resolve files or start
  // a network request on history refresh or a live text update.
  List<_MediaPart> _parts(Conversation c, Message m, DshChatNodes? nodes) {
    DshRemote remote() =>
        chat.dshConnection ?? (throw const SpaceError('聊天服务未连接'));
    if (m.user && (m.inputPart == null || m.inputPart == 0)) {
      final input = nodes?.userInput(m.batch ?? m.id);
      if (input != null && input.attachments.isNotEmpty) {
        return [
          for (final (index, f) in input.attachments.indexed)
            _MediaPart(
              f.name,
              _mime(f.name, f.mediaType),
              () => remote().messageBytes(
                c.dshSession!,
                input.data['seq'] as int,
                input.inputRequestId!,
                index,
              ),
              size: f.reference?['bytes'] as int?,
            ),
        ];
      }
    }
    // Local voice clips and stickers get their exact container on open.
    if (m.voice?.clip != null)
      return [_MediaPart('语音', 'audio/*', Stream.empty)];
    if (m.stickerId != null)
      return [_MediaPart('表情包', 'image/*', Stream.empty)];
    if (m.richMessage?.file case final file?) {
      return [
        for (final item in [file, ...file.items])
          _MediaPart(
            item.name,
            _mime(item.name),
            () => remote().deliveredBytes(item.id, size: item.size),
            size: item.size,
          ),
      ];
    }
    final choices = m.richMessage?.choices;
    if (choices != null &&
        const {
          ChoiceKind.image,
          ChoiceKind.avatar,
          ChoiceKind.cover,
          ChoiceKind.video,
          ChoiceKind.speech,
        }.contains(choices.kind)) {
      return [
        for (final (i, id) in choices.options.indexed)
          _MediaPart(
            choices.kind.label +
                '-' +
                (i + 1).toString() +
                '.' +
                id.split('.').last,
            _mime(id),
            () => remote().generatedOriginal(id),
          ),
      ];
    }
    return const [];
  }

  Future<_MediaPart> _resolvePart(SpaceMap args) async {
    final c = _record(args);
    final m = _message(c, args);
    final index = args['index'] as int;
    _MediaPart locate(DshChatNodes? nodes) =>
        _parts(c, m, nodes).elementAtOrNull(index) ??
        (throw const SpaceError('原件不存在'));
    final part = m.user && c.dshSession != null
        ? await chat._readDshHistory(
            c.dshSession,
            c.dshOrigin,
            (n) => m.inputPart == null || n.userInput(m.batch ?? m.id) != null,
            locate,
          )
        : locate(null);
    _check();
    if (_record(args).dshSession != c.dshSession)
      throw const SpaceError('对话已变化');
    if (m.stickerId case final id?) {
      final source = chat.dshConnection?.stickerChunks(id);
      if (source == null) throw const SpaceError('聊天服务未连接');
      final iterator = StreamIterator(source);
      if (!await iterator.moveNext()) throw const SpaceError('表情包已失效');
      final mime = iterator.current.mime;
      return _MediaPart('表情包.' + mime.split('/').last, mime, () async* {
        do {
          yield iterator.current.bytes;
        } while (await iterator.moveNext());
      }, cancel: iterator.cancel);
    }
    if (m.voice?.clip case final id?) {
      final file = await chat.voiceOutput.clip(id);
      if (file == null) throw const SpaceError('语音原件不可用');
      final name = file.path.endsWith('.wav') ? '语音.wav' : '语音.mp3';
      return _MediaPart(name, _mime(name), () => file.openRead());
    }
    return part;
  }

  Stream<List<int>> _bytes(_MediaPart part) async* {
    var length = 0;
    _check();
    await for (final chunk in part.open()) {
      _check();
      length += chunk.length;
      if (length > 129 * 1024 * 1024) throw const SpaceError('附件过大');
      if (chunk.isNotEmpty) yield chunk;
    }
    if (part.size != null ? length != part.size : length == 0)
      throw const SpaceError('原件不完整');
  }

  Stream<List<int>> _chunks(_MediaPart part) async* {
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in _bytes(part)) {
      for (var start = 0; start < chunk.length;) {
        final end = min(chunk.length, start + _spaceChunk - buffer.length);
        buffer.add(
          start == 0 && end == chunk.length ? chunk : chunk.sublist(start, end),
        );
        start = end;
        if (buffer.length == _spaceChunk) yield buffer.takeBytes();
      }
    }
    if (buffer.isNotEmpty) yield buffer.takeBytes();
  }

  SpaceMap _startRead(_MediaPart part) {
    try {
      _check();
      if (_reads.length >= 6) throw const SpaceError('请等待其他附件读取完成');
    } catch (_) {
      unawaited(part.cancel?.call());
      rethrow;
    }
    final id = chat._id();
    final transfer = _Transfer(_chunks(part), part.cancel);
    _reads[id] = transfer;
    _expire(id, transfer);
    return {'handle': id, 'mime': part.mime};
  }

  void _expire(String id, _Transfer transfer) {
    transfer.expiry?.cancel();
    transfer.expiry = Timer(
      const Duration(seconds: 60),
      () => _reads.remove(id)?.close(),
    );
  }

  @override
  Future<SpaceMap> mediaRead(SpaceMap args) async =>
      _startRead(await _resolvePart(args));
  @override
  SpaceMap mediaPreview(SpaceMap args) {
    final f = _picked[args['handle']];
    if (f == null) throw const SpaceError('请重新选择附件');
    return _startRead(
      _MediaPart(
        f.name,
        _mime(f.name, f.mediaType),
        () => Stream.value(f.bytes!),
        size: f.bytes!.length,
      ),
    );
  }

  @override
  Future<SpaceMap> mediaNext(SpaceMap args) async {
    final id = args['handle'] as String;
    final transfer = _reads[id];
    if (transfer == null || transfer.busy) throw const SpaceError('读取已结束或正在进行');
    transfer.busy = true;
    transfer.expiry?.cancel();
    try {
      if (await transfer.iterator.moveNext()) {
        _check();
        _expire(id, transfer);
        return {'done': false, 'data': base64Encode(transfer.iterator.current)};
      }
      mediaRelease(args);
      return {'done': true};
    } catch (_) {
      mediaRelease(args);
      rethrow;
    } finally {
      transfer.busy = false;
    }
  }

  @override
  bool mediaRelease(SpaceMap args) {
    final handle = args['handle'];
    _picked.remove(handle);
    _uploads.remove(handle);
    _reads.remove(handle)?.close();
    return true;
  }

  @override
  Future<bool> mediaSave(SpaceMap args) async {
    final part = await _resolvePart(args);
    Directory? temp;
    try {
      temp = await (await getTemporaryDirectory()).createTemp('space-');
      final file = File(temp.path + Platform.pathSeparator + 'original');
      await _bytes(part).pipe(file.openWrite());
      _check();
      return await workspaceChannel.invokeMethod<bool>('exportResource', {
            'path': file.path,
            'name': part.name,
            'mime': part.mime,
          }) ??
          false;
    } finally {
      await part.cancel?.call();
      await temp?.delete(recursive: true);
    }
  }
}
