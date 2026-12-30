import 'app_language.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'avatar_crop.dart';
import 'chat_state.dart';
import 'controls.dart';
import 'chat_failure_ui.dart';
import 'dsh_remote.dart';
import 'image_preview.dart';
import 'rich_message.dart';
import 'role_photo.dart';
import 'role_profile.dart' show VoiceResults;
import 'voice_account.dart';
import 'voice_output.dart';
import 'workspace_location.dart';

class ReplyOutline extends CustomPainter {
  ReplyOutline(this.color);
  final Color color;
  Size? _size;
  final _path = Path();

  @override
  void paint(Canvas canvas, Size size) {
    if (_size != size) {
      _size = size;
      final edge = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            (Offset.zero & size).deflate(.5),
            const Radius.circular(9),
          ),
        );
      final metric = edge.computeMetrics().first;
      final step = metric.length / (metric.length / 7).round();
      _path.reset();
      for (var start = 0.0; start < metric.length; start += step) {
        _path.addPath(
          metric.extractPath(start, start + step * .56),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      _path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(ReplyOutline oldDelegate) => oldDelegate.color != color;
}

class ReplyChoices extends StatelessWidget {
  const ReplyChoices({
    super.key,
    required this.title,
    required this.options,
    required this.onSelect,
    this.selected,
  });

  final String title;
  final List<String> options;
  final ValueChanged<String>? onSelect;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final ink = DefaultTextStyle.of(context).style.color ?? context.foreground;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(title, style: TextStyle(color: ink, fontSize: 15)),
          for (final text in options)
            CustomPaint(
              foregroundPainter: ReplyOutline(ink.withValues(alpha: .32)),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  foregroundColor: ink,
                  disabledForegroundColor: ink.withValues(
                    alpha: selected == text ? 1 : .6,
                  ),
                  side: BorderSide.none,
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w400,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                onPressed: onSelect == null ? null : () => onSelect!(text),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(text, style: const TextStyle(fontSize: 15)),
                    ),
                    if (selected == text) const Icon(Icons.check, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ChoiceCard extends StatefulWidget {
  const ChoiceCard({
    super.key,
    required this.message,
    this.hasDraft,
    required this.chat,
    required this.remote,
    required this.role,
  });
  final RichMessage message;
  final bool Function()? hasDraft;
  final ChatState? chat;
  final DshRemote? remote;
  final String role;

  @override
  State<ChoiceCard> createState() => _ChoiceCardState();
}

class _ChoiceCardState extends State<ChoiceCard> {
  static final _receipts = SharedPreferencesAsync();
  late final _room = widget.chat?.current?.id;
  late final _key = 'choices.$_room.${widget.message.id}';
  MessageChoices get _choices => widget.message.choices!;
  bool get _current =>
      mounted &&
      widget.chat != null &&
      widget.chat!.activeRole == widget.role &&
      widget.chat!.current?.id == _room;
  bool _ready = false, _busy = false;
  String? _done;
  int? _selected;
  VoiceOutputTurn? _preview;
  int? _playing;
  VoiceOutput? _output;

  @override
  void initState() {
    super.initState();
    // Rebuilding a streaming turn must not reload receipts, play media or call a service.
    if ((_choices.replies != null ||
            {
              ChoiceKind.reply,
              ChoiceKind.avatar,
              ChoiceKind.cover,
              ChoiceKind.voice,
            }.contains(_choices.kind)) &&
        widget.chat != null) {
      _restore();
    } else {
      _ready = true;
    }
  }

  Future<void> _restore() async {
    String? value;
    try {
      value = await _receipts.getString(_key);
    } catch (_) {
      if (mounted) setState(() => _done = '暂时无法读取选择');
      return;
    }
    if (!mounted) return;
    setState(() {
      _ready = true;
      _done = value;
      if (_choices.kind.rolePicture && value != null)
        _selected = _choices.options.indexOf(value);
    });
  }

  Future<void> _commit(Future<String?> Function() apply) async {
    if (!_current || _busy || !_ready || _done != null) return;
    setState(() => _busy = true);
    try {
      final receipt = await apply();
      if (receipt == null) return;
      _done = receipt;
      await _receipts.setString(_key, receipt);
    } catch (_) {
      if (mounted)
        showChatError(context, _done == null ? '操作失败，请重试' : '操作已完成，选择记录未能保存');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  late final _pictures = _LocalPictures();
  bool get _localPictures {
    final chat = widget.chat;
    if (chat == null) return false;
    final remote = widget.remote;
    return (remote != null && identical(remote, chat.localDshConnection)) ||
        chat.canReadLocalHistory(chat.current?.dshOrigin);
  }

  Future<String?> _rolePicture() async {
    final cover = _choices.kind == ChoiceKind.cover;
    final chat = widget.chat!;
    final owner = chat.existingRoleId(widget.role);
    final original = cover
        ? chat.roleCover(widget.role).value
        : chat.rolePhoto(widget.role).value;
    final id = _choices.options[_selected!];
    final file = _localPictures ? await _pictures.find(id) : null;
    if (!_current) return null;
    final bytes = file != null
        ? await file.readAsBytes()
        : await widget.remote!.generatedBytes(id, audio: false);
    if (!mounted || !_current) return null;
    final photo = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute<Uint8List>(
        builder: (_) => AvatarCropPage(
          bytes,
          coverAspectRatio: cover ? chat.role(widget.role).portraitRatio : null,
        ),
      ),
    );
    if (photo == null || !_current) return null;
    final role = chat.savedRole(widget.role);
    final current = cover
        ? chat.roleCover(widget.role).value
        : chat.rolePhoto(widget.role).value;
    if (role == null ||
        owner != chat.existingRoleId(widget.role) ||
        !identical(original, current)) {
      if (mounted) showChatError(context, '角色图片已变更，请重新选择');
      return null;
    }
    final error = await chat.saveRole(
      role,
      previousName: role.name,
      photo: cover ? null : RolePhoto(photo),
      cover: cover ? RolePhoto(photo) : null,
      preserveDescription: true,
    );
    if (error == null) return id;
    if (mounted) showChatError(context, error);
    return null;
  }

  VoiceOutputProfile? _profile;
  VoiceCatalogPage? _page;

  Future<void> _loadVoices() async {
    if (!_current || _busy) return;
    final chat = widget.chat!;
    final profile = chat.voiceOutput.settings.value.forRole(
      chat.role(widget.role).voiceOutput,
    );
    if (profile == null) {
      showChatError(context, '请先在模型设置中配置配音服务');
      return;
    }
    setState(() => _busy = true);
    try {
      final page = await chat.voiceOutput.catalog(widget.remote!, profile);
      if (!_current) return;
      _profile = profile;
      _page = page;
    } catch (_) {
      if (mounted) showChatError(context, '暂时无法加载声音');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _voice({bool all = false}) async {
    final chat = widget.chat!;
    final profile = _profile!;
    final page = _page!;
    if (_preview case final ticket?) {
      ticket.cancel();
      unawaited(chat.voiceOutput.stopPlayback(ticket));
    }
    final selected = all
        ? await showModalBottomSheet<AccountVoice>(
            context: context,
            useSafeArea: true,
            isScrollControlled: true,
            builder: (_) => FractionallySizedBox(
              heightFactor: .86,
              child: _VoicePicker(
                chat.voiceOutput,
                widget.remote!,
                profile,
                page,
                _selected,
              ),
            ),
          )
        : page.voices[_selected!];
    if (!mounted || selected == null || !_current) return null;
    final role = chat.savedRole(widget.role);
    if (role == null ||
        chat.voiceOutput.settings.value.forRole(role.voiceOutput) != profile) {
      _page = null;
      _selected = null;
      showChatError(context, '配音设置已更改，请重新选择');
      return null;
    }
    final updated = role.copyWith(
      accountVoice: RoleVoiceSelection(
        profile.id,
        selected.id,
        selected.name,
        settings: selected.settings,
      ),
    );
    final error = await chat.saveRole(
      updated,
      previousName: role.name,
      preserveDescription: true,
    );
    if (error == null) return selected.name;
    if (mounted) showChatError(context, error);
    return null;
  }

  Future<void> _play(int index) async {
    if (!_current || (widget.remote == null && !_localPictures)) return;
    final output = _output = widget.chat!.voiceOutput;
    final stop = _playing == index;
    final old = _preview;
    old?.cancel();
    final ticket = _preview = VoiceOutputTurn();
    setState(() => _playing = stop ? null : index);
    try {
      if (old != null) await output.stopPlayback(old);
      if (stop || ticket.cancelled) return;
      if (_page case final page?) {
        final sample = page.voices[index].preview;
        if (sample != null)
          await output.previewSample(sample, ticket, owner: ticket);
        return;
      }
      final id = _choices.options[index];
      final Uint8List data;
      if (_localPictures) {
        final file = await _pictures.find(id);
        if (ticket.cancelled || !_current) return;
        if (await file.length() > 16 << 20) throw const FormatException();
        data = await file.readAsBytes();
      } else {
        data = await widget.remote!.generatedBytes(id, audio: true);
      }
      if (_current && !ticket.cancelled)
        await output.previewAudio(data, ticket, owner: ticket);
    } catch (_) {
      if (mounted && !ticket.cancelled) showChatError(context, '语音暂时无法播放');
    } finally {
      if (mounted && _preview == ticket)
        setState(() {
          _playing = null;
          _preview = null;
        });
    }
  }

  @override
  void dispose() {
    if (_preview case final ticket?) {
      ticket.cancel();
      unawaited(_output?.stopPlayback(ticket));
    }
    super.dispose();
  }

  PreviewMedia _remoteMedia(
    DshRemote remote,
    String id, {
    bool video = false,
    WidgetBuilder? picture,
  }) {
    final source = remote.generatedMedia(id);
    return PreviewMedia.network(
      id,
      source.url,
      headers: source.headers,
      video: video,
      picture: picture,
    );
  }

  Widget _video(int index) {
    final local = _localPictures ? _pictures : null;
    final items = _choices.options;
    final id = items[index];
    return Semantics(
      button: true,
      label: '${widget.message.title} ${index + 1}',
      child: GestureDetector(
        onTap: () => openMediaPreview(context, [
          for (final key in items)
            if (local != null)
              PreviewMedia.resolved(key, () => local.find(key), video: true)
            else
              _remoteMedia(widget.remote!, key, video: true),
        ], index: index),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: items.length == 1 ? 16 / 9 : 1,
            child: ColoredBox(
              color: const Color(0xff222428),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (local != null) local.poster(id),
                  const Center(
                    child: CircleAvatar(
                      radius: 22,
                      backgroundColor: Colors.black54,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _image(int index) {
    final selected = _selected == index;
    final id = _choices.options[index];
    final local = _localPictures ? _pictures : null;
    final remote = local == null ? widget.remote : null;
    final single =
        _choices.kind == ChoiceKind.image && _choices.options.length == 1;
    Widget picture(String id, bool full) => _ChoicePicture(
      key: ValueKey((id, local ?? remote, single, full)),
      id: id,
      local: local,
      remote: remote,
      full: full,
      contain: full || single,
    );
    return Semantics(
      selected: selected,
      label: uiLabel(context, '图片 {0}', [index + 1]),
      button: true,
      child: Builder(
        builder: (tile) => GestureDetector(
          onTap: () {
            if (_choices.kind.rolePicture &&
                _done == null &&
                !_busy &&
                _ready &&
                !selected) {
              setState(() => _selected = index);
            } else {
              openMediaPreview(
                context,
                [
                  for (final key in _choices.options)
                    if (local != null)
                      PreviewMedia.resolved(
                        key,
                        () => local.find(key),
                        picture: (_) => picture(key, true),
                      )
                    else
                      _remoteMedia(
                        remote!,
                        key,
                        picture: (_) => picture(key, true),
                      ),
                ],
                index: index,
                thumbnail: tile,
              );
            }
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: widget.message.isMedia
                ? ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 440),
                    child: picture(id, false),
                  )
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity: _selected != null && !selected ? .55 : 1,
                        child: picture(id, false),
                      ),
                      if (selected)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              width: 2,
                              color: const Color(0xff0068df),
                            ),
                          ),
                        ),
                      if (selected)
                        const Positioned(
                          right: 9,
                          top: 9,
                          child: _ChoiceCheck(),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = _choices.kind;
    final items = _choices.options;
    final canAct = _ready && !_busy && _done == null && widget.chat != null;
    void sendChoice(String text) => _commit(() async {
      if (widget.chat!.send(text, hasDraft: widget.hasDraft)) return text;
      showChatError(context, '暂时无法发送，请稍后重试');
      return null;
    });
    if (kind == ChoiceKind.reply) {
      return ReplyChoices(
        title: widget.message.title,
        options: items,
        selected: _done,
        onSelect: canAct ? sendChoice : null,
      );
    }
    final ink = DefaultTextStyle.of(context).style.color ?? context.foreground;
    final style = TextStyle(color: ink, fontSize: 15);
    Widget option(int index, Widget preview) {
      final replies = _choices.replies;
      if (replies == null) return preview;
      final text = replies[index];
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          preview,
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            onPressed: canAct ? () => sendChoice(text) : null,
            child: Text(
              _done == text ? '✓ $text' : text,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (!widget.message.isMedia) Text(widget.message.title, style: style),
          if (widget.remote == null &&
              (kind == ChoiceKind.voice || !_localPictures))
            Text(uiLabel(context, '连接后可查看'), style: style)
          else if (kind == ChoiceKind.voice &&
              _page != null &&
              _done == null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, voice) in _page!.voices.take(3).indexed)
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: ink,
                      ),
                      onPressed: canAct
                          ? () {
                              setState(() => _selected = index);
                              if (voice.preview != null) {
                                _play(index);
                              } else if (_preview case final ticket?) {
                                ticket.cancel();
                                unawaited(_output?.stopPlayback(ticket));
                              }
                            }
                          : null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: _selected == index
                                ? const Color(0xff0068df)
                                : ink.withValues(alpha: .08),
                            child: Icon(
                              _playing == index
                                  ? Icons.stop_rounded
                                  : voice.preview == null
                                  ? Icons.record_voice_over_outlined
                                  : Icons.play_arrow_rounded,
                              color: _selected == index ? Colors.white : ink,
                            ),
                          ),
                          Text(
                            voice.name,
                            style: style.copyWith(fontSize: 13),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      foregroundColor: ink,
                    ),
                    onPressed: canAct
                        ? () => _commit(() => _voice(all: true))
                        : null,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: ink.withValues(alpha: .08),
                          child: Icon(Icons.arrow_outward_rounded, color: ink),
                        ),
                        Text(
                          uiLabel(context, '查看全部'),
                          style: style.copyWith(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            FilledButton(
              onPressed: canAct && _selected != null
                  ? () => _commit(_voice)
                  : null,
              child: Text(uiLabel(context, '使用这个声音')),
            ),
          ] else if (kind == ChoiceKind.voice)
            FilledButton(
              onPressed: canAct ? _loadVoices : null,
              child: Text(
                uiLabel(
                  context,
                  _done == null
                      ? (_busy ? '正在加载声音' : '试听并选择声音')
                      : '已选 · $_done',
                ),
              ),
            )
          else if (kind == ChoiceKind.image && widget.message.isMedia)
            // Let the thumbnail shrink at the height limit so its clip, tap target
            // and preview origin follow the visible pixels, even for tall photos.
            Align(alignment: Alignment.centerLeft, child: _image(0))
          else if (kind == ChoiceKind.image || kind.rolePicture) ...[
            for (int i = 0; i < items.length; i += 2)
              Row(
                spacing: 8,
                children: [
                  for (int j = i; j < i + (items.length == 1 ? 1 : 2); j++)
                    Expanded(
                      child: j < items.length
                          ? option(
                              j,
                              AspectRatio(aspectRatio: 1, child: _image(j)),
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            if (kind.rolePicture)
              FilledButton(
                onPressed: canAct && _selected != null
                    ? () => _commit(_rolePicture)
                    : null,
                child: Text(
                  uiLabel(
                    context,
                    kind == ChoiceKind.cover
                        ? (_done == null ? '裁剪并设为角色封面' : '已设为角色封面')
                        : (_done == null ? '裁剪并设为角色头像' : '已设为角色头像'),
                  ),
                ),
              ),
          ] else if (kind == ChoiceKind.video)
            for (var i = 0; i < items.length; i += 2)
              Row(
                spacing: 8,
                children: [
                  for (var j = i; j < i + (items.length == 1 ? 1 : 2); j++)
                    Expanded(
                      child: j < items.length
                          ? option(j, _video(j))
                          : const SizedBox.shrink(),
                    ),
                ],
              )
          else
            Row(
              children: [
                for (final (index, _) in items.indexed)
                  Expanded(
                    child: option(
                      index,
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          foregroundColor: ink,
                        ),
                        onPressed: () => _play(index),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 5,
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: ink.withValues(alpha: .08),
                              child: Icon(
                                _playing == index
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded,
                                color: ink,
                                size: 28,
                              ),
                            ),
                            Text(
                              widget.message.isMedia
                                  ? widget.message.title
                                  : '声音${index + 1}',
                              style: style.copyWith(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

// Only validated media IDs from MessageChoices enter here. Keep directory
// lookups off the streaming rebuild path and share them with zoom and crop.
class _LocalPictures {
  Future<Directory>? _root;
  final _files = <String, Future<File>>{};
  Future<File> find(String id) => _files.putIfAbsent(id, () async {
    final root = await (_root ??= getApplicationSupportDirectory());
    final archive = File('${root.path}/resources-chat/$id');
    if (await archive.exists()) return archive;
    return File('${root.path}/resources/media-${id.substring(0, 32)}/$id');
  });

  // A video file is immutable per resource ID. Extract one frame per mounted tile,
  // never start a player or repeat the native call on stream or playback updates.
  final _posters = <String, Widget>{};
  Widget poster(String id) => _posters.putIfAbsent(
    id,
    () => FutureBuilder(
      future: find(id).then(
        (file) => workspaceChannel.invokeMapMethod<String, dynamic>(
          'resourceThumbnail',
          file.path,
        ),
      ),
      builder: (_, snapshot) {
        final bytes = snapshot.data?['bytes'];
        return bytes is Uint8List
            ? Image.memory(bytes, fit: BoxFit.cover)
            : const SizedBox.shrink();
      },
    ),
  );

  void retry(String id) {
    _files.remove(id);
    _root = null;
  }
}

class _ChoicePicture extends StatefulWidget {
  const _ChoicePicture({
    super.key,
    required this.id,
    required this.local,
    required this.remote,
    required this.full,
    required this.contain,
  });
  final String id;
  final _LocalPictures? local;
  final DshRemote? remote;
  final bool full, contain;
  @override
  State<_ChoicePicture> createState() => _ChoicePictureState();
}

class _ChoicePictureState extends State<_ChoicePicture> {
  Widget? _localImage;
  int _attempt = 0;
  Widget _retry(BuildContext context, Object error, StackTrace? stack) =>
      Center(
        child: TextButton(
          onPressed: () => setState(() {
            widget.local?.retry(widget.id);
            _localImage = null;
            _attempt++;
          }),
          child: Text(
            uiLabel(context, '图片加载失败，点此重试'),
            textAlign: TextAlign.center,
          ),
        ),
      );

  Widget _image(File? file) {
    final fit = widget.contain ? BoxFit.contain : BoxFit.cover;
    final ImageProvider original;
    if (file != null) {
      original = FileImage(file);
    } else {
      final source = widget.remote!.generatedMedia(widget.id);
      original = NetworkImage(source.url, headers: source.headers);
    }
    return Image(
      image: widget.full
          ? original
          : widget.contain
          ? ResizeImage(
              original,
              width: 512,
              height: 1024,
              policy: ResizeImagePolicy.fit,
              allowUpscaling: true,
            )
          : ResizeImage(original, width: 512),
      key: ValueKey(_attempt),
      fit: fit,
      errorBuilder: _retry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final local = widget.local;
    if (local == null) return _image(null);
    // Streaming and host reconnection do not change this keyed local image.
    return _localImage ??= FutureBuilder<File>(
      future: local.find(widget.id),
      builder: (_, snapshot) {
        if (snapshot.hasError)
          return _retry(context, snapshot.error!, snapshot.stackTrace);
        if (!snapshot.hasData) return const AspectRatio(aspectRatio: 1);
        return _image(snapshot.requireData);
      },
    );
  }
}

class _ChoiceCheck extends StatelessWidget {
  const _ChoiceCheck();
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Color(0xff0068df),
      border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)),
    ),
    child: Padding(
      padding: EdgeInsets.all(3),
      child: Icon(Icons.check, color: Colors.white, size: 16),
    ),
  );
}

class _VoicePicker extends StatefulWidget {
  const _VoicePicker(
    this.output,
    this.remote,
    this.profile,
    this.page,
    this.index,
  );
  final VoiceCatalogPage page;
  final int? index;
  final VoiceOutput output;
  final DshRemote remote;
  final VoiceOutputProfile profile;
  @override
  State<_VoicePicker> createState() => _VoicePickerState();
}

class _VoicePickerState extends State<_VoicePicker> {
  List<AccountVoice> _voices = const [];
  String? _cursor;
  bool _loading = false, _error = false;
  AccountVoice? _choice;
  VoiceOutputTurn? _ticket;
  String? _playing;
  @override
  void initState() {
    super.initState();
    _voices = widget.page.voices;
    _cursor = widget.page.cursor;
    if (widget.index case final index?) _choice = _voices[index];
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final page = await widget.output.catalog(
        widget.remote,
        widget.profile,
        cursor: _cursor,
      );
      if (mounted)
        setState(() {
          _voices = {
            for (final v in [..._voices, ...page.voices]) v.id: v,
          }.values.toList(growable: false);
          _cursor = page.cursor;
        });
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _play(AccountVoice voice) async {
    final sample = voice.preview;
    if (sample == null) {
      showChatError(context, '这个声音没有试听样本');
      return;
    }
    final stop = _playing == voice.id;
    final old = _ticket;
    old?.cancel();
    final ticket = _ticket = VoiceOutputTurn();
    setState(() => _playing = stop ? null : voice.id);
    try {
      if (old != null) await widget.output.stopPlayback(old);
      if (!stop && !ticket.cancelled)
        await widget.output.previewSample(sample, ticket, owner: ticket);
    } catch (_) {
      if (mounted && !ticket.cancelled) showChatError(context, '试听失败');
    } finally {
      if (mounted && _ticket == ticket)
        setState(() {
          _playing = null;
          _ticket = null;
        });
    }
  }

  @override
  void dispose() {
    if (_ticket case final ticket?) {
      ticket.cancel();
      unawaited(widget.output.stopPlayback(ticket));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        spacing: 10,
        children: [
          Text(
            uiLabel(context, '选择声音'),
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          Expanded(
            child: CustomScrollView(
              slivers: [
                VoiceResults(
                  rows: _voices,
                  selected: _choice?.id,
                  playing: _playing,
                  loading: _loading,
                  hasMore: _cursor != null,
                  onSelect: (v) => setState(() => _choice = v),
                  play: _play,
                ),
                SliverToBoxAdapter(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error || _cursor != null
                      ? TextButton(
                          onPressed: _load,
                          child: Text(
                            uiLabel(context, _error ? '重新加载' : '加载更多'),
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: _choice == null
                  ? null
                  : () => Navigator.pop(context, _choice),
              child: Text(uiLabel(context, '使用这个声音')),
            ),
          ),
        ],
      ),
    ),
  );
}
