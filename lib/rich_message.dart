import 'co_draw_data.dart';
import 'delivered_file.dart';
import 'video_formats.dart';

part 'prompt_form.dart';

const richCardTool = 'relink_rich_card';
final _richId = RegExp(r'^[\w-]{12}$');
final _templateId = RegExp(r'^(gift|redpacket|draw|[a-f0-9]{16})$');
final _virtualAmount = RegExp(r'^\d{1,6}\.\d{2}$');

enum RichCardAction {
  none('none'),
  reveal('reveal'),
  redPacket('red-packet', reopens: true),
  coDraw('co-draw', reopens: true);

  const RichCardAction(this.id, {this.reopens = false});
  final String id;
  final bool reopens;

  static RichCardAction? read(String id) =>
      values.where((action) => action.id == id).firstOrNull;
}

String? richCardSelection(String paragraph) {
  const prefix = '【富消息:';
  if (!paragraph.startsWith(prefix) ||
      !paragraph.endsWith('】') ||
      paragraph.length != prefix.length + 13) {
    return null;
  }
  final id = paragraph.substring(prefix.length, paragraph.length - 1);
  return _richId.hasMatch(id) ? id : null;
}

enum ChoiceKind {
  reply('快捷回复'),
  image('图片'),
  avatar('选择头像'),
  cover('选择角色封面'),
  video('视频'),
  speech('语音'),
  voice('选择声音');

  const ChoiceKind(this.label);
  bool get rolePicture => this == avatar || this == cover;
  final String label;
}

final _mediaId = RegExp(r'^[a-f0-9]{32}\.([a-z0-9]+)$');
final _unsafeChoice = RegExp(
  r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|【(?:富消息|表情包|语音):',
);

class MessageChoices {
  const MessageChoices._(this.kind, this.options, this.replies);
  final List<String>? replies;
  final ChoiceKind kind;
  final List<String> options;

  static RichMessage? read(
    String id,
    String title,
    String type,
    List items, {
    bool direct = false,
    Object? replies,
  }) {
    final kind = ChoiceKind.values.where((k) => k.name == type).firstOrNull;
    if (direct &&
        (items.length != 1 ||
            !const {
              ChoiceKind.image,
              ChoiceKind.video,
              ChoiceKind.speech,
            }.contains(kind)))
      return null;
    if (kind == null ||
        !_richId.hasMatch(id) ||
        title.trim().isEmpty ||
        title.length > (kind == ChoiceKind.reply ? 160 : 48) ||
        _unsafeChoice.hasMatch(title) ||
        items.length > 4 ||
        (kind == ChoiceKind.voice
            ? items.isNotEmpty
            : items.length < (kind == ChoiceKind.reply ? 2 : 1)))
      return null;
    List<String>? responses;
    if (replies != null) {
      if (kind == ChoiceKind.reply ||
          kind.rolePicture ||
          kind == ChoiceKind.voice ||
          replies is! List ||
          replies.length != items.length ||
          replies.length < 2)
        return null;
      final labels = <String>{};
      for (final label in replies) {
        if (label is! String ||
            label.length > 64 ||
            label.trim().isEmpty ||
            _unsafeChoice.hasMatch(label) ||
            !labels.add(label.trim()))
          return null;
      }
      responses = List.unmodifiable(labels);
    }
    final options = <String>{};
    for (final item in items) {
      if (item is! String ||
          item.length > 64 ||
          item.trim().isEmpty ||
          _unsafeChoice.hasMatch(item) ||
          !options.add(item.trim()))
        return null;
      if (kind == ChoiceKind.reply) continue;
      final ext = _mediaId.firstMatch(item)?.group(1);
      final valid = switch (kind) {
        ChoiceKind.image || ChoiceKind.avatar || ChoiceKind.cover => const {
          'png',
          'jpg',
          'gif',
          'webp',
          'bmp',
          'heic',
        }.contains(ext),
        ChoiceKind.video => videoMimeByExtension.containsKey(ext),
        ChoiceKind.speech => ext == 'mp3' || ext == 'wav',
        _ => false,
      };
      if (!valid) return null;
    }
    return RichMessage.card(
      id: id,
      templateId: direct ? 'media' : 'choices',
      name: kind.label,
      title: title,
      note: '',
      choices: MessageChoices._(kind, List.unmodifiable(options), responses),
    );
  }
}

class ModelKeyDraft {
  const ModelKeyDraft._(
    this.kind,
    this.provider,
    this.profileId,
    this.revision,
    this.baseURL,
    this.model,
    this.voice, {
    this.size,
    this.steps,
  });
  final String? size;
  final int? steps;
  final String kind, provider;
  final String? profileId, revision, baseURL, model, voice;

  bool get directMedia =>
      (kind == 'image' || kind == 'video') && !installed && profileId == null;
  bool get compatibleMedia => directMedia && provider == 'openai-compatible';

  bool get installed => provider.startsWith('plugin:');

  static bool validAddress(String address) {
    final uri = Uri.tryParse(address);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        address.length <= 1024 &&
        !RegExp(r'[^\x21-\x7e]|\\').hasMatch(address);
  }

  static bool validModel(String model) =>
      RegExp(r'^[\w./:-]{1,140}$').hasMatch(model) &&
      !model.split('/').any((s) => s.isEmpty || s == '.' || s == '..');

  static RichMessage? read(String id, Map value) {
    if (!_richId.hasMatch(id)) return null;
    if (value case {
      'title': final String title,
      'kind': final String kind,
      'provider': final String provider,
    }) {
      final installed =
          provider.startsWith('plugin:') &&
          provider.endsWith(':$kind') &&
          const {'image', 'video', 'voice'}.contains(kind) &&
          provider.length <= 512 &&
          !_unsafeChoice.hasMatch(provider);
      if (title.trim().isEmpty ||
          title.length > 64 ||
          _unsafeChoice.hasMatch(title) ||
          (!installed && !RegExp(r'^[\w.-]{1,64}$').hasMatch(provider)))
        return null;
      ModelKeyDraft draft;
      if (value['direct'] == true) {
        final size = value['size'], steps = value['steps'];
        final address = value['baseURL'], model = value['model'];
        if ((kind != 'image' && kind != 'video') ||
            installed ||
            (provider != 'openai-compatible' &&
                (address == null || model == null)) ||
            (size != null &&
                (kind != 'image' ||
                    size is! String ||
                    !RegExp(
                      r'^(auto|[1-9]\d{1,4}x[1-9]\d{1,4})$',
                    ).hasMatch(size))) ||
            (steps != null &&
                (kind != 'image' ||
                    provider != 'openai-compatible' ||
                    steps is! int ||
                    steps < 1 ||
                    steps > 200)) ||
            value['profileId'] != null ||
            value['revision'] != null ||
            (address != null &&
                (address is! String || !validAddress(address))) ||
            (model != null && (model is! String || !validModel(model)))) {
          return null;
        }
        draft = ModelKeyDraft._(
          kind,
          provider,
          null,
          null,
          address as String?,
          model as String?,
          null,
          size: size as String?,
          steps: steps as int?,
        );
      } else if (!installed && (kind == 'image' || kind == 'video')) {
        final ref = value['profileId'], rev = value['revision'];
        if (ref is! String ||
            !ref.startsWith('$kind.') ||
            ref.length > 80 ||
            rev is! String ||
            rev.isEmpty ||
            rev.length > 64)
          return null;
        draft = ModelKeyDraft._(kind, provider, ref, rev, null, null, null);
      } else {
        final base = value['baseURL'],
            model = value['model'],
            voice = value['voice'];
        if ((!installed && kind != 'voice' && kind != 'chat') ||
            base is! String ||
            !validAddress(base) ||
            (kind == 'voice' && base.length > 500) ||
            model is! String ||
            !validModel(model) ||
            (voice != null &&
                (kind != 'voice' ||
                    voice is! String ||
                    !RegExp(r'^[\w.:-]{1,140}$').hasMatch(voice))))
          return null;
        draft = ModelKeyDraft._(
          kind,
          provider,
          null,
          null,
          base,
          model,
          voice as String?,
        );
      }
      return RichMessage.card(
        id: id,
        templateId: 'model-key',
        name: '模型配置',
        title: title,
        note: '',
        modelKey: draft,
      );
    }
    return null;
  }

  Map<String, Object?> toJson(String id, String title) => {
    'type': 'model-key',
    'id': id,
    'title': title,
    'kind': kind,
    'provider': provider,
    if (directMedia) 'direct': true,
    'size': ?size,
    'steps': ?steps,
    'profileId': ?profileId,
    'revision': ?revision,
    'baseURL': ?baseURL,
    'model': ?model,
    'voice': ?voice,
  };
}

RichMessage? _fileMessage(DeliveredFile? file) => file == null
    ? null
    : RichMessage.card(
        id: file.id,
        templateId: 'file',
        name: '文件',
        title: file.name,
        note: '',
        file: file,
      );

class RichMessage {
  const RichMessage.space(String id, String title)
    : this.card(
        id: id,
        templateId: 'space',
        name: '空间',
        title: title,
        note: '',
      );
  bool get isMedia => templateId == 'media';
  bool get isSpace => templateId == 'space';
  bool get isTemplate => !isAnswerCard && !isSpace && file == null;

  const RichMessage.card({
    required this.id,
    required this.templateId,
    required this.name,
    required this.title,
    required this.note,
    bool reveal = false,
    RichCardAction? action,
    this.choices,
    this.form,
    this.modelKey,
    this.file,
    this.amount,
    this.drawing,
  }) : action =
           action ?? (reveal ? RichCardAction.reveal : RichCardAction.none);

  final String id, templateId, name, title, note;
  final RichCardAction action;
  bool get reveal => action != RichCardAction.none;
  final MessageChoices? choices;
  final PromptForm? form;
  final ModelKeyDraft? modelKey;
  final DeliveredFile? file;
  final String? amount;
  final CoDrawBoard? drawing;
  bool get isAnswerCard => form != null || choices != null || modelKey != null;

  String? get answerText {
    if (modelKey != null) return title;
    if (form case final form?) {
      return [
        title,
        ?form.intro,
        for (final field in form.fields)
          '${field.label}：${field.initial ?? field.hint ?? ''}',
        ?form.outro,
      ].join('\n');
    }
    final options = choices;
    if (options == null) return null;
    return options.kind == ChoiceKind.reply
        ? [title, ...options.options].join('\n')
        : title;
  }

  String get summary => isMedia && title == name ? '[$name]' : '[$name] $title';

  Map<String, Object?> toJson() => file != null
      ? {'type': 'file', ...file!.toJson()}
      : isSpace
      ? {'type': 'space', 'id': id, 'title': title}
      : modelKey != null
      ? modelKey!.toJson(id, title)
      : form != null
      ? form!.toJson(id)
      : choices != null
      ? {
          'type': isMedia ? 'media' : 'choices',
          'id': id,
          'title': title,
          'kind': choices!.kind.name,
          'options': choices!.options,
          'replies': ?choices!.replies,
        }
      : {
          'type': 'html-card',
          'id': id,
          'templateId': templateId,
          'name': name,
          'title': title,
          'note': note,
          'action': action.id,
          if (amount != null) 'amount': amount,
          if (drawing != null) 'drawing': drawing!.toJson(),
        };

  static RichMessage? read(Object? value) => switch (value) {
    {'type': 'file'} => _fileMessage(DeliveredFile.read(value)),
    {'type': 'model-key', 'id': final String id} => ModelKeyDraft.read(
      id,
      value,
    ),
    {'type': 'prompt-form', 'id': final String id} => PromptForm.read(
      id,
      value,
    ),
    {'type': 'space', 'id': final String id, 'title': final String title} =>
      RichMessage.space(id, title),
    {
      'type': 'choices' || 'media',
      'id': final String id,
      'title': final String title,
      'kind': final String kind,
      'options': final List items,
    } =>
      MessageChoices.read(
        id,
        title,
        kind,
        items,
        direct: value['type'] == 'media',
        replies: value['replies'],
      ),
    {
      'type': 'html-card',
      'id': final String id,
      'templateId': final String templateId,
      'name': final String name,
      'title': final String title,
      'note': final String note,
      'action': final String action,
    }
        when _richId.hasMatch(id) &&
            _templateId.hasMatch(templateId) &&
            name.isNotEmpty &&
            name.length <= 32 &&
            title.trim().isNotEmpty &&
            title.length <= 32 &&
            note.length <= 160 &&
            RichCardAction.read(action) != null =>
      RichMessage.card(
        id: id,
        templateId: templateId,
        name: name,
        title: title,
        note: note,
        action: RichCardAction.read(action),
        amount: switch (value) {
          {'amount': final String amount}
              when _virtualAmount.hasMatch(amount) =>
            amount,
          _ => null,
        },
        drawing: CoDrawBoard.read((value as Map)['drawing']),
      ),
    _ => null,
  };
}
