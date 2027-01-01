import 'dart:async';
import 'reply_failure.dart';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io' show Directory, FileSystemException, File, Platform, SocketException, HttpException;
import 'dart:ui' as ui;
import 'package:path_provider/path_provider.dart';
import 'avatar_crop.dart' show renderRolePicture;
import 'portrait_files.dart';
import 'portrait_crop.dart';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_language.dart';
import 'chat_attachment.dart';
import 'chat_background_store.dart';
import 'companion_reply.dart';
import 'portrait_actions.dart';
import 'workspace_location.dart';
import 'dsh_remote.dart';
import 'dsh_chat.dart';
import 'dsh_companion.dart';
import 'chat_beauty.dart';
import 'beauty_files.dart';
import 'font_library.dart';
import 'chat_display.dart';
import 'local_dsh_history.dart';
import 'lobby_tab.dart';
import 'space_library.dart';
import 'space_host.g.dart';
import 'role_catalog.dart';
import 'role_photo.dart';
import 'rich_message.dart';
import 'sticker_message.dart';
import 'user_profile.dart';
import 'voice_output.dart';
import 'video_formats.dart';
import 'dart:typed_data' show BytesBuilder;

part 'creator_actions.dart';
part 'local_dsh.dart';
part 'portrait_tools.dart';
part 'reply_actions.dart';
part 'space_chat.dart';
part 'space_api.dart';
part 'space_media.dart';

const _platform = MethodChannel('app.rp.preview/platform');

enum Appearance {
  system('跟随系统', 'System'),
  light('浅色', 'Light'),
  dark('深色', 'Dark');

  const Appearance(this.label, this.storageKey);
  final String label;
  final String storageKey;
}

enum ReplyMode {
  companion('拟人'),
  assistant('助手');

  const ReplyMode(this.label);
  final String label;

  static ReplyMode? read(Object? value) =>
      values.where((mode) => mode.name == value).firstOrNull;
}

class Message {
  const Message(
    this.id,
    this.text, {
    required this.user,
    this.sentAt,
    this.companionGroup,
    this.processTurn,
    this.batch,
    this.companionBubble,
    this.inputPart,
    this.dshReply,
    this.stoppedReplyDeleted = false,
    this.voice,
    this.stickerId,
    this.richMessage,
    this.pending = false,
  });

  factory Message.fromJson(Map<String, Object?> json) => Message(
    json['id'] as String,
    json['text'] as String? ?? '',
    user: json['user'] as bool,
    sentAt: DateTime.tryParse(json['sentAt'] as String? ?? ''),
    companionGroup: json['companionGroup'] as String?,
    processTurn: json['processTurn'] as int?,
    batch: json['batch'] as String?,
    companionBubble: switch (json) {
      {'step': final String step, 'bubble': final int index} => (
        step: step,
        index: index,
      ),
      _ => null,
    },
    inputPart: json['inputPart'] as int?,
    dshReply: json['dshReply'] as String?,
    stoppedReplyDeleted: json['stoppedReplyDeleted'] == true,
    voice: VoiceMessage.read(json['voice']),
    stickerId: readStickerId(json['sticker']),
    richMessage: RichMessage.read(json['rich']),
    pending: json['pending'] == true,
  );

  final String id;
  final String text;
  final bool user;

  final DateTime? sentAt;
  final String? companionGroup;
  final int? processTurn;
  final String? batch;
  final ({String step, int index})? companionBubble;
  final int? inputPart;
  final String? dshReply;
  final bool stoppedReplyDeleted;
  final VoiceMessage? voice;
  final String? stickerId;
  final RichMessage? richMessage;
  static const _assistantMediaPrefix = 'card-reply:';
  static bool isAssistantMediaGroup(String? group) =>
      group?.startsWith(_assistantMediaPrefix) ?? false;
  String? get presentationGroup =>
      companionGroup ?? (user && richMessage != null ? id : null);
  final bool pending;

  Map<String, Object?> toJson() => {
    'id': id,
    if (companionBubble case (:final step, :final index)) ...{
      'step': step,
      'bubble': index,
    } else if (inputPart == null && dshReply == null)
      'text': text,
    if (inputPart != null) 'inputPart': inputPart,
    if (dshReply != null) 'dshReply': dshReply,
    if (stoppedReplyDeleted) 'stoppedReplyDeleted': true,
    if (voice != null) 'voice': voice!.toJson(),
    if (stickerId != null) 'sticker': stickerId,
    if (richMessage != null) 'rich': richMessage!.toJson(),
    'user': user,
    if (sentAt != null) 'sentAt': sentAt!.toIso8601String(),
    if (companionGroup != null) 'companionGroup': companionGroup,
    if (processTurn != null) 'processTurn': processTurn,
    if (batch != null) 'batch': batch,
    if (pending) 'pending': true,
  };

  bool get plainReply =>
      stickerId == null && richMessage == null && voice == null;

  // 回合完成后追加的文件、媒体和空间没有正文分段位置。
  bool get isPublication =>
      !user &&
      companionBubble == null &&
      batch != null &&
      companionGroup != null &&
      (richMessage?.file != null ||
          richMessage?.isSpace == true ||
          richMessage?.isMedia == true);

  static String batchText(List<Message> parts, DshChatNodes? nodes) => [
    for (final part in parts)
      if (part.replyText(nodes) case final text?)
        part.plainReply ? voiceLine(text)?.text ?? text : text,
  ].join('\n\n');

  String? replyText(DshChatNodes? nodes) {
    if (richMessage case final rich?) return rich.summary;
    if (stickerId != null) return stickerPreview;
    if (voice case final voice?) return voice.hidden ? null : voice.transcript;
    final bubble = companionBubble;
    if (bubble != null) return nodes?.companionReply(bubble.step, bubble.index);
    if (dshReply case final step?) return nodes?.settledReply(step);
    if (inputPart case final part?) {
      return nodes?.userInput(batch ?? id)?.inputPart(part);
    }
    return text.isEmpty ? null : text;
  }

  Message withDelivery(
    String? id, {
    required bool pending,
    int? confirmedPart,
  }) => Message(
    this.id,
    confirmedPart == null ? text : '',
    user: user,
    sentAt: sentAt,
    companionGroup: companionGroup,
    batch: id,
    pending: pending,
    inputPart: confirmedPart ?? inputPart,
    richMessage: richMessage,
  );
}

Future<Object> _resolveChatMedia(
  DshRemote remote,
  String session,
  String requestId,
  ({String id, String? proof}) selection,
) async {
  final id = selection.id;
  try {
    if (selection.proof case final proof?) {
      if (proof.isEmpty) {
        final number = int.tryParse(id);
        if (number == null) return false;
        return await remote.resolveListedSticker(session, requestId, number) ?? false;
      }
      if (await remote.resolveSticker(session, requestId, id, proof)) return id;
    } else {
      final rich = RichMessage.read(
        await remote.resolveRichMessage(session, requestId, id),
      );
      if (rich != null && rich.id == id) return rich;
    }
  } on Exception {
    return false;
  }
  return false;
}

// Only resolve markers on the settled step. Stream deltas and layout changes
// must not issue requests or replay a saved card's action.
Future<List<Message>?> assistantCardReply(
  DshRemote remote,
  String session,
  String requestId,
  DshChatRow row,
  String messageId, {
  List<RichMessage> publications = const [],
}) async {
  final turn = row.processTurn;
  if (turn == null || row.live) return null;
  final group = '${Message._assistantMediaPrefix}$requestId';
  final seen = <String>{};
  final result = <Message>[];
  final generated = {for (final item in publications) if (item.isMedia) item.id: item};
  final parts = row.companionReplies;
  for (final (index, text) in parts.indexed) {
    final sticker = stickerSelection(text);
    final id = sticker?.id ?? richCardSelection(text);
    RichMessage? card;
    String? stickerId;
    if (id != null) {
      if (seen.length >= 8 || !seen.add(id)) continue;
      final media = generated[id] ?? await _resolveChatMedia(remote, session, requestId, (
        id: id,
        proof: sticker?.proof,
      ));
      if (media is RichMessage) {
        card = media;
      } else if (media is String) {
        stickerId = media;
      } else {
        continue;
      }
    }
    result.add(
      Message(
        '$messageId:$index',
        '',
        user: false,
        sentAt: row.messageTime,
        companionGroup: group,
        batch: requestId,
        companionBubble: (step: row.key, index: index),
        stickerId: stickerId,
        richMessage: card,
      ),
    );
  }
  if (publications.isEmpty && (seen.isEmpty || result.isEmpty)) return null;
  final remaining = _unshownPublications(publications, result);
  final beforeChoice = generated.isEmpty ? -1 : result.indexWhere((m) => m.richMessage?.isAnswerCard == true && m.richMessage?.isMedia == false);
  if (beforeChoice >= 0 && generated.isNotEmpty) {
    result.insertAll(beforeChoice, _publicationMessages(remaining.where((item) => item.isMedia), group, requestId));
    remaining.removeWhere((item) => item.isMedia);
  }
  return [
    Message(
      '$group:process',
      '',
      user: false,
      processTurn: turn,
      companionGroup: group,
      batch: requestId,
    ),
    ...result,
    ..._publicationMessages(remaining, group, requestId),
  ];
}

List<RichMessage> generatedChatMedia(Object? data, String? requestId) {
  if (data case {'requestId': final String owner, 'items': final List items} when owner == requestId) {
    return [for (final item in items)
      if (item case {'type': 'media' || 'file'})
        if (RichMessage.read(item) case final message?) message];
  }
  return const [];
}

// Only inspect this turn at settlement. A selected gallery or avatar already shows its source files.
List<RichMessage> _unshownPublications(List<RichMessage> entries, Iterable<Message> delivered) {
  if (entries.isEmpty) return [];
  final shown = <String>{};
  for (final message in delivered) {
    final choices = message.richMessage?.choices;
    if (choices != null && choices.kind != ChoiceKind.reply) shown.addAll(choices.options);
  }
  return [for (final entry in entries) if (!entry.isMedia || shown.add(entry.choices!.options.single)) entry];
}

Iterable<Message> _publicationMessages(
  Iterable<RichMessage> entries,
  String group,
  String batch,
) sync* {
  for (final entry in entries) {
    yield Message(
      '$group:${entry.templateId}:${entry.id}',
      '',
      user: false,
      companionGroup: group,
      batch: batch,
      richMessage: entry,
    );
  }
}

class Conversation {
  const Conversation(
    this.id,
    this.role,
    this.messages, {
    this.dshOrigin,
    this.dshSession,
    this.dshWorkspace,
    this.workId,
    this.label,
    this.updatedAt,
    this.pinned = false,
    this.modelSelection,
    this.modelParameters = const {},
    this.pendingPermission,
    this.inboxPreview,
    this.dshTitle,
    this.failures = const {},
  });

  factory Conversation.fromJson(Map<String, Object?> json) => Conversation(
    json['id'] as String,
    json['role'] as String,
    (json['messages'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(Message.fromJson)
        .toList(growable: false),
    failures: {
      if (json['failures'] case final Map<String, Object?> entries)
        for (final entry in entries.entries)
          entry.key: ReplyFailure.values.asNameMap()[entry.value],
    },
    dshOrigin: json['dshOrigin'] as String?,
    dshSession: json['dshSession'] as String?,
    workId: json['workId'] as String?,
    dshWorkspace: json['dshWorkspace'] as String?,
    label: json['label'] as String?,
    updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
    pinned: json['pinned'] == true,
    modelSelection: DshModelSelectionJson.read(json['modelSelection']),
    modelParameters:
        (json['modelParameters'] as Map<String, Object?>? ?? const {})
            .cast<String, Map<String, Object?>>(),
    pendingPermission: json['pendingPermission'] as String?,
    inboxPreview: switch (json['inboxPreview']) {
      {'message': final String messageId, 'text': final String text} => (
        messageId: messageId,
        text: text,
      ),
      _ => null,
    },
  );

  final String id;
  final String role;
  final List<Message> messages;
  final String? dshOrigin;
  final String? dshSession, dshWorkspace, workId;
  final String? label;
  final DateTime? updatedAt;
  final bool pinned;
  final DshModelSelection? modelSelection;
  final DshChatModelParameters modelParameters;
  final String? pendingPermission;
  final ({String messageId, String text})? inboxPreview;
  final String? dshTitle;
  // Keyed by the original request, including a whole companion batch.
  // A null entry hides a server error across history reloads.
  final Map<String, ReplyFailure?> failures;

  String get title =>
      label ??
      dshTitle ??
      messages
          .where((message) => message.user && message.text.isNotEmpty)
          .firstOrNull
          ?.text ??
      (workId == null ? role : '新建创造');
  Message? get assistantPreview => messages.reversed
      .where(
        (message) =>
            !message.user &&
            message.voice?.hidden != true &&
            (message.text.isNotEmpty ||
                message.richMessage != null ||
                message.companionBubble != null ||
                message.dshReply != null),
      )
      .firstOrNull;
  String transcript() => [
    for (final message in messages)
      if (message.text.isNotEmpty)
        '${message.user ? '我' : role}：${message.text}',
  ].join('\n\n');

  Conversation withMessages(
    List<Message> next, {
    ({String messageId, String text})? inboxPreview,
  }) => Conversation(
    id,
    role,
    List.unmodifiable(next),
    dshOrigin: dshOrigin,
    dshSession: dshSession,
    workId: workId,
    dshWorkspace: dshWorkspace,
    label: label,
    updatedAt: updatedAt,
    pinned: pinned,
    modelSelection: modelSelection,
    modelParameters: modelParameters,
    pendingPermission: pendingPermission,
    inboxPreview: inboxPreview ?? this.inboxPreview,
    dshTitle: dshTitle,
    failures: failures,
  );

  Conversation withSession(String session, {String? workspace}) => Conversation(
    id,
    role,
    messages,
    dshOrigin: dshOrigin,
    dshSession: session,
    workId: workId,
    dshWorkspace: workspace ?? dshWorkspace,
    label: label,
    updatedAt: updatedAt,
    pinned: pinned,
    modelSelection: modelSelection,
    modelParameters: modelParameters,
    pendingPermission: pendingPermission,
    inboxPreview: switch (inboxPreview) {
      final preview?
          when dshSession == session ||
              messages.any((message) => message.id == preview.messageId) =>
        preview,
      _ => null,
    },
    dshTitle: dshTitle,
    failures: failures,
  );

  Conversation withRecord({
    String? role,
    String? label,
    bool? pinned,
    DshModelSelection? modelSelection,
    bool clearModelSelection = false,
    DshChatModelParameters? modelParameters,
    String? pendingPermission,
    bool clearPendingPermission = false,
    DateTime? updatedAt,
    ({String messageId, String text})? inboxPreview,
    String? dshTitle,
    Map<String, ReplyFailure?>? failures,
  }) => Conversation(
    id,
    role ?? this.role,
    messages,
    dshOrigin: dshOrigin,
    dshSession: dshSession,
    workId: workId,
    dshWorkspace: dshWorkspace,
    label: label ?? this.label,
    updatedAt: updatedAt ?? this.updatedAt,
    pinned: pinned ?? this.pinned,
    modelSelection: clearModelSelection
        ? null
        : modelSelection ?? this.modelSelection,
    modelParameters: modelParameters ?? this.modelParameters,
    pendingPermission: clearPendingPermission
        ? null
        : pendingPermission ?? this.pendingPermission,
    inboxPreview: inboxPreview ?? this.inboxPreview,
    dshTitle: dshTitle ?? this.dshTitle,
    failures: failures ?? this.failures,
  );
}

class ActiveReply {
  ActiveReply(this.conversation, this.message);
  final String conversation;
  final String message;
  final text = ValueNotifier('');
  String? inputId;
  _DshRun? _dsh;
  List<Message>? companionInputs;

  DshPendingInput? get initialDshInput => _dsh?.initialInput;
  bool get isCompanion => companionInputs != null;
  bool get canSteer =>
      !isCompanion && _dsh != null && !_dsh!.stopping && !_dsh!.finishing;
}

class _DshRun {
  _DshRun(this.remote, this.initialInput);
  final DshRemote remote;
  final DshPendingInput? initialInput;
  DshChat? chat;
  WorkspaceLocation? workspace;
  List<WorkspaceLocation> extra = const [];
  Future<void>? submission;
  Completer<void>? waitingForStart;
  Future<bool>? steering;
  final steered = <Message>[];
  bool finishing = false;
  bool stopping = false;
  bool delivering = false;
  bool companionSettled = false;
  String? replyStep;
  String? replyPreview;
  List<Message>? cardReply;
  CompanionPacing? pacing;
  VoiceOutputTurn? voice;
}

class PreviewStore {
  const PreviewStore();

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<Map<String, Object?>> load() async =>
      BeautyFiles.restore(await _loadSettings());

  Future<Map<String, Object?>> _loadSettings() async {
    if (_isAndroid)
      return await _platform.invokeMapMethod<String, Object?>('load') ??
          const {};
    return SharedPreferencesAsync().getAll(
      allowList: {
        'chats',
        'open',
        'theme',
        'language',
        'portraitSize',
        'showChatAvatars',
        'beautyPacks',
        'beautySelection',
        'fontLibrary',
        'chatDisplay',
        'chatDisplayCompanion',
        'roleIds',
        'roleDrafts',
        'roleOrigins',
        'roleReplyModes',
        'roleTypingSpeeds',
        'defaultReplyMode',
        'draftRole',
        'customRoles',
        'relinkRemoved',
        'rolePhotos',
        'roleCovers',
        'roleGroups',
        'contactView',
        'resourceView',
        'dockOrder',
        'modelPins',
        'modelCover',
        'workFolders',
        'workNav',
        'workDrafts',
        'composerDrafts',
        'preferredChatByRole',
        'inboxMarks',
        'userProfile',
        'voiceOutput',
      },
    );
  }

  Future<void> save(Map<String, Object?> changed) async {
    if (changed['beautyPacks'] case final String source) {
      final files = await BeautyFiles.open();
      return files.write(
        source,
        (token) => _saveSettings({...changed, 'beautyPacks': token}),
      );
    }
    return _saveSettings(changed);
  }

  Future<void> _saveSettings(Map<String, Object?> changed) async {
    if (_isAndroid) return _platform.invokeMethod<void>('save', changed);
    final storage = SharedPreferencesAsync();
    for (final entry in changed.entries) {
      await storage.setString(entry.key, entry.value as String);
    }
  }

  bool get canDictate => _isAndroid;

  bool get canPickChatAttachments => _isAndroid;

  Future<List<Uint8List>> pickChatBackgrounds() async =>
      await _platform.invokeListMethod<Uint8List>('pickChatBackgrounds') ??
      const [];

  Future<ChatAttachment?> pickChatAttachment(String source) async {
    final file = await _platform.invokeMapMethod<String, Object?>(
      'pickChatAttachment',
      source,
    );
    if (file == null) return null;
    return ChatAttachment.picked(
      file['name'] as String,
      file['bytes'] as Uint8List,
      mediaType: file['mediaType'] as String?,
      width: file['width'] as int?,
      height: file['height'] as int?,
    );
  }

  Future<String?> dictate() => _platform.invokeMethod<String>('dictate');

  Future<void> share(String contents) async {
    if (_isAndroid) return _platform.invokeMethod<void>('share', contents);
    await SharePlus.instance.share(ShareParams(text: contents));
  }

  Future<String> version() async {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version} (${info.buildNumber})';
  }
}

List<Conversation> decodeConversations(String json) =>
    (jsonDecode(json) as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(Conversation.fromJson)
        .toList(growable: false);

String encodeConversations(List<Conversation> conversations) =>
    jsonEncode(conversations.map(_conversationJson).toList());

Map<String, Object?> _conversationJson(Conversation conversation) => {
      'id': conversation.id,
      'role': conversation.role,
      if (conversation.failures.isNotEmpty)
        'failures': conversation.failures.map(
          (id, value) => MapEntry(id, value?.name),
        ),
      if (conversation.label != null) 'label': conversation.label,
      if (conversation.updatedAt case final date?)
        'updatedAt': date.toIso8601String(),
      if (conversation.pinned) 'pinned': true,
      if (conversation.dshOrigin != null) 'dshOrigin': conversation.dshOrigin,
      if (conversation.dshSession != null)
        'dshSession': conversation.dshSession,
      'workId': ?conversation.workId,
      if (conversation.dshWorkspace case final workspace?)
        'dshWorkspace': workspace,
      if (conversation.modelSelection case final selection?)
        'modelSelection': selection.toJson(),
      if (conversation.modelParameters.isNotEmpty)
        'modelParameters': conversation.modelParameters,
      if (conversation.pendingPermission case final permission?)
        'pendingPermission': permission,
      if (conversation.inboxPreview case (
        :final messageId,
        :final text,
      ) when conversation.dshOrigin == null)
        'inboxPreview': {'message': messageId, 'text': text},
      'messages': conversation.messages
          .where(
            (message) =>
                message.text.isNotEmpty &&
                    (conversation.dshOrigin == null ||
                        message.id == 'role-opening' ||
                        message.user &&
                            (message.pending ||
                                message.batch != null ||
                                message.companionGroup != null)) ||
                message.processTurn != null ||
                message.richMessage != null ||
                message.companionBubble != null ||
                message.inputPart != null ||
                message.dshReply != null,
          )
          .toList(),
    };

typedef _WorkDraft = ({Conversation record, String? seed});

Map<String, _WorkDraft> _readWorkDrafts(String? source) {
  if (source == null) return {};
  final drafts = <String, _WorkDraft>{};
  for (final item in (jsonDecode(source) as List).cast<Map<String, Object?>>()) {
    final record = Conversation.fromJson(item);
    drafts[record.id] = (record: record, seed: item['seed'] as String?);
  }
  return drafts;
}

String _encodeWorkDrafts(Iterable<_WorkDraft> drafts) => jsonEncode([
  for (final draft in drafts)
    {..._conversationJson(draft.record), 'seed': ?draft.seed},
]);

Map<String, String> _decodeStringMap(String? json) {
  if (json == null) return const {};
  try {
    final entries = jsonDecode(json);
    if (entries is! Map<String, dynamic>) return const {};
    return {
      for (final entry in entries.entries)
        if (entry.value is String) entry.key: entry.value as String,
    };
  } on FormatException {
    return const {};
  }
}

enum InboxMark { pinned, hidden, hiddenPinned }

class ChatState extends ChangeNotifier {
  ChatState(
    this.store, {
    this.cloudOrigin,
    this.cloudParent,
    Map<String, Object?> saved = const {},
    List<Conversation> chats = const [],
    this.localDshEnabled = false,
    SpaceLibrary? spaces,
    ChatBackgroundLibrary? backgrounds,
  }) : spaces = spaces ?? SpaceLibrary(),
       backgrounds = cloudParent?.backgrounds ?? backgrounds ?? ChatBackgroundLibrary(),
       voiceOutput = VoiceOutput(
         saved['voiceOutput'] as String?,
         (value) => store.save({'voiceOutput': value}),
       ),
       _conversations = ValueNotifier(List.unmodifiable(chats)),
       _profile = ValueNotifier(
         UserProfile.restore(saved['userProfile'] as String?),
       ),
       _openId = saved['open'] as String? ?? '',
       _savedModelCover = saved['modelCover'] as String?,
       _modelPins = ValueNotifier(
         _restoreModelPins(saved['modelPins'] as String?),
       ),
       _workNav = {..._decodeStringMap(saved['workNav'] as String?)},
       _workDrafts = _readWorkDrafts(saved['workDrafts'] as String?),
       _composerDrafts = {
         ..._decodeStringMap(saved['composerDrafts'] as String?),
       },
       workFolders = ValueNotifier(
         WorkFolder.decode(saved['workFolders'] as String?),
       ),
       _draftRole = saved['draftRole'] as String? ?? previewRole.name,
       _display = ValueNotifier(
         ChatDisplay.restore(saved['chatDisplay'] as String?),
       ),
       _companionDisplay = ValueNotifier(
         ChatDisplay.restore(
           saved['chatDisplayCompanion'] as String?,
           defaults: ChatDisplay.companionDefault,
         ),
       ),
       _defaultReplyMode = ValueNotifier(
         ReplyMode.read(saved['defaultReplyMode']) ?? ReplyMode.assistant,
       ),
       _roleIds = {..._decodeStringMap(saved['roleIds'] as String?)},
       _roleOrigins = {..._decodeStringMap(saved['roleOrigins'] as String?)},
       _roleReplyModes = ValueNotifier(
         _restoreReplyModes(saved['roleReplyModes']),
       ),
       _roleTypingSpeeds = _restoreTypingSpeeds(saved['roleTypingSpeeds']),
       _customRoles = ValueNotifier(
         ChatRole.restore(
           saved['customRoles'] as String?,
           retiredCategory: _formerFavoritesGroup,
         ),
       ),
       _rolePhotos = RolePhoto.restore(saved['rolePhotos'] as String?),
       _roleCovers = RolePhoto.restore(saved['roleCovers'] as String?),
       _roleGroups = ValueNotifier(_restoreRoleGroups(saved['roleGroups'])),
       _resourceView = saved['resourceView'] as String? ?? 'grid2',
       _contactListView = ValueNotifier(saved['contactView'] != 'grid'),
       _preferredChats = ValueNotifier(
         _decodeStringMap(saved['preferredChatByRole'] as String?),
       ),
       _inboxMarks = ValueNotifier({
         for (final e in _decodeStringMap(saved['inboxMarks'] as String?).entries)
           if (InboxMark.values.asNameMap()[e.value] case final mark?)
             e.key: mark,
       }),
       _roleDrafts = {..._decodeStringMap(saved['roleDrafts'] as String?)},
       _showChatAvatars = ValueNotifier(saved['showChatAvatars'] == 'true'),
       portraitSize = ValueNotifier(switch (saved['portraitSize']) {
         '0' => 0.0,
         '44' => 44.0,
         '56' => 56.0,
         '80' => 80.0,
         _ => 68.0,
       }),
       _language = ValueNotifier(AppLanguage.parse(saved['language'])),
       _appearance = ValueNotifier(
         Appearance.values.firstWhere(
           (choice) => choice.storageKey == saved['theme'],
           orElse: () => Appearance.system,
         ),
       ) {
    _syncNavigation((saved['dockOrder'] as String?)?.split(','));
    this.spaces.addListener(_syncNavigation);
    fonts = FontLibrary(
      saved['fontLibrary'] as String?,
      (source) => _persist({'fontLibrary': source}, reportFailure: false),
    );
    beauty = ChatBeauty(
      saved['beautyPacks'] as String?,
      saved['beautySelection'] as String?,
      (value) => _persist(value, reportFailure: false),
    );
    if (cloudParent == null) _useRoleBackgrounds(chats);
  }

  static Future<ChatState> load(PreviewStore store) async {
    final saved = await store.load();
    return restore(store, saved);
  }

  static Future<ChatState> restore(
    PreviewStore store,
    Map<String, Object?> saved, {
    bool localDshEnabled = false,
    SpaceLibrary? spaces,
  }) async {
    final source = saved['chats'] as String?;
    final chats = source == null || source == '[]'
        ? const <Conversation>[]
        : await compute(decodeConversations, source);
    final chat = ChatState(
      store,
      saved: saved,
      chats: chats,
      localDshEnabled: localDshEnabled,
      spaces: spaces,
    );
    if (saved['relinkRemoved'] != 'true') {
      final roles = chat._customRoles.value;
      var assistant =
          roles.where((role) => role.isBuiltInAssistant).firstOrNull;
      if (assistant == null && chat.savedRole(relinkAssistant.name) == null) {
        assistant = relinkAssistant;
        chat._customRoles.value = List.unmodifiable([assistant, ...roles]);
      }
      if (assistant != null && saved['draftRole'] == null) {
        chat._draftRole = assistant.name;
      }
    }
    await chat.fonts.ready;
    return chat;
  }

  final PreviewStore store;
  final String? cloudOrigin;
  // 云端只借用手机的显示资源，不重复解码、迁移或释放原角色的图片。
  final ChatState? cloudParent;
  void Function()? closeCloud;
  final ChatBackgroundLibrary backgrounds;
  final VoiceOutput voiceOutput;

  String chatBackgroundScope(String role) => 'message:role:$role';

  void _useRoleBackgrounds(List<Conversation> chats) {
    final byRole = <String, List<Conversation>>{
      _draftRole: [],
      for (final role in _customRoles.value) role.name: [],
    };
    for (final chat in chats) {
      (byRole[chat.role] ??= []).add(chat);
    }
    final selections = <String, List<String>>{};
    for (final MapEntry(key: role, value: records) in byRole.entries) {
      records.sort(
        (first, second) => (second.updatedAt?.millisecondsSinceEpoch ?? 0)
            .compareTo(first.updatedAt?.millisecondsSinceEpoch ?? 0),
      );
      final preferred = _preferredChats.value[role];
      selections[chatBackgroundScope(role)] = {
        'message:draft:$role',
        if (records.any((record) => record.id == _openId))
          'message:chat:$_openId',
        if (preferred != null &&
            records.any((record) => record.id == preferred))
          'message:chat:$preferred',
        for (final record in records) 'message:chat:${record.id}',
      }.toList();
    }
    backgrounds.usePreviousSelections(selections);
  }

  static Uint8List? _restoreModelCover(String? encoded) {
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return base64Decode(encoded);
    } on FormatException {
      return null;
    }
  }

  String? _savedModelCover;
  ValueNotifier<Uint8List?>? _coverNotifier;
  ValueNotifier<Uint8List?> get _modelCover {
    if (_coverNotifier case final current?) return current;
    final bytes = _restoreModelCover(_savedModelCover);
    _savedModelCover = null;
    return _coverNotifier = ValueNotifier(bytes);
  }

  ValueListenable<Uint8List?> get modelCover => _modelCover;

  Future<void> saveModelCover(Uint8List? bytes) async {
    if (identical(_modelCover.value, bytes)) return;
    await _persist({
      'modelCover': bytes == null ? '' : base64Encode(bytes),
    }, reportFailure: false);
    if (_disposed) return;
    final previous = _modelCover.value;
    _modelCover.value = bytes;
    UserProfile.evictPhoto(previous);
  }

  final ValueNotifier<UserProfile> _profile;
  ValueListenable<UserProfile> get profile => cloudParent?.profile ?? _profile;

  Future<void> saveProfile(UserProfile value) async {
    await _persist({'userProfile': value.encode()});
    if (_disposed) return;
    final previousPhoto = _profile.value.photo;
    _profile.value = value;
    if (!identical(previousPhoto, value.photo)) {
      UserProfile.evictPhoto(previousPhoto);
    }
  }

  final bool localDshEnabled;
  static const _localDshId = 'relink:dsh-local';
  static const _platform = MethodChannel('app.rp.preview/platform');
  final _dshStatus = ValueNotifier(DshHostStatus.idle);
  final _service = ValueNotifier(LocalService.idle);
  ValueListenable<LocalService> get localService => _service;
  Timer? _slowStart;
  bool _exitWhileConnecting = false;
  Stopwatch? _lastAutomaticRestart;
  final _random = Random.secure();
  final ValueNotifier<List<Conversation>> _conversations;
  final ValueNotifier<ChatDisplay> _display;
  final ValueNotifier<ChatDisplay> _companionDisplay;
  final ValueNotifier<ReplyMode> _defaultReplyMode;
  final ValueNotifier<Map<String, ReplyMode>> _roleReplyModes;
  final Map<String, ValueNotifier<CompanionTypingSpeed>> _roleTypingSpeeds;
  bool _typingSpeedsDirty = false;
  final ValueNotifier<List<ChatRole>> _customRoles;
  late final _galleryRoles = ValueNotifier(_customRoles.value);
  final Map<String, ValueNotifier<RolePhoto?>> _rolePhotos, _roleCovers;
  ({Future<void> Function() commit, Completer<void> done})? _roleWrite;
  final ValueNotifier<List<String>> _roleGroups;
  final ValueNotifier<bool> _contactListView;
  final ValueNotifier<Map<String, String>> _preferredChats;
  final ValueNotifier<Map<String, InboxMark>> _inboxMarks;
  ValueListenable<Map<String, InboxMark>> get inboxMarks => _inboxMarks;
  List<Conversation>? _indexedHistory;
  Map<String, Conversation> _conversationById = const {};
  Map<String, Conversation> _latestByRole = const {};
  String _openId;
  String _draftRole;
  DshModelSelection? _draftModelSelection;
  DshChatModelParameters _draftModelParameters = const {};
  String? _draftPermission;
  bool _changingPermission = false;
  bool _changingModel = false;
  final portraitSignals = PortraitSignals();
  final _restoringPhotos = <ChatRole>{};
  final ValueNotifier<bool> _showChatAvatars;
  ValueListenable<bool> get showChatAvatars => _showChatAvatars;

  void setShowChatAvatars(bool value) {
    if (_showChatAvatars.value == value) return;
    _showChatAvatars.value = value;
    _persist({'showChatAvatars': value.toString()});
  }

  final ValueNotifier<double> portraitSize;
  void setPortraitSize(double size) {
    if (size == portraitSize.value) return;
    portraitSize.value = size;
    _persist({'portraitSize': size.toInt().toString()});
  }

  final ValueNotifier<List<WorkFolder>> workFolders;
  final Map<String, String> _workNav;
  final Map<String, _WorkDraft> _workDrafts;
  final Map<String, String> _composerDrafts;
  final _selections = <String, TextSelection>{};

  String get _composerKey => _openId.isEmpty ? 'new:$_draftRole' : _openId;

  // Only snapshot at navigation and backgrounding. The editor owns live
  // changes, so typing never serializes drafts or refreshes history.
  void keepComposer(TextEditingValue value) {
    if (_disposed) return;
    final key = _composerKey;
    if (value.text.isEmpty) {
      _clearComposer(key);
      return;
    }
    _selections[key] = value.selection;
    if (_composerDrafts[key] == value.text) return;
    _composerDrafts[key] = value.text;
    unawaited(_persist({'composerDrafts': jsonEncode(_composerDrafts)}));
  }

  TextEditingValue readComposer({String? prompt}) {
    final key = _composerKey;
    final text = _composerDrafts[key] ?? prompt ?? '';
    if (text.isEmpty) return TextEditingValue.empty;
    return TextEditingValue(
      text: text,
      selection: _selections[key] ?? TextSelection.collapsed(offset: text.length),
    );
  }

  void _clearComposer(String key) {
    _selections.remove(key);
    if (_composerDrafts.remove(key) != null) {
      unawaited(_persist({'composerDrafts': jsonEncode(_composerDrafts)}));
    }
  }

  void _acceptDraft(Conversation record, {required bool newChat}) {
    _clearComposer(newChat ? 'new:${record.role}' : record.id);
    if (_workDrafts.remove(record.id) != null) _saveWorkDrafts();
  }

  String _expansionKey(WorkFolder folder) =>
      '${folder.roleId}:expanded:${folder.id}';

  bool workFolderExpanded(WorkFolder folder) =>
      switch (_workNav[_expansionKey(folder)]) {
        'closed' => false,
        'open' => true,
        _ => current?.workId == folder.id,
      };

  // The drawer owns its repaint. Persist only deliberate toggles, never search
  // matches or animation frames, and don't invalidate the conversation.
  void setWorkFolderExpanded(WorkFolder folder, bool open) {
    final key = _expansionKey(folder);
    final value = open ? 'open' : 'closed';
    if (_workNav[key] == value) return;
    _workNav[key] = value;
    unawaited(_persist({'workNav': jsonEncode(_workNav)}));
  }

  bool pendingMode(String role) {
    final owner = existingRoleId(role);
    final mode = _workNav['$owner:mode'];
    return owner != null && mode != null && _workNav['$owner:$mode'] == '';
  }

  bool pendingWork(String role) {
    final owner = existingRoleId(role);
    return owner != null &&
        _workNav['$owner:mode'] == 'work' &&
        _workNav['$owner:work'] == '';
  }

  bool get workMode => _openId.isNotEmpty
      ? current?.workId != null
      : _workNav['${_roleIds[_draftRole]}:mode'] == 'work';

  final _defaults = <String, WorkFolder>{};

  WorkFolder _defaultFolder(String owner) =>
      _defaults[owner] ??= WorkFolder.forRole(owner);

  WorkFolder defaultFolderFor(String role) => _defaultFolder(roleIdFor(role));

  Iterable<WorkFolder> foldersFor(String role) sync* {
    final owner = existingRoleId(role);
    if (owner == null) return;
    yield _defaultFolder(owner);
    yield* workFolders.value.where((f) => f.roleId == owner);
  }

  WorkFolder? _folderFor(String role, String id) {
    final owner = existingRoleId(role);
    if (owner != null && id.startsWith('default-')) {
      final folder = _defaultFolder(owner);
      return folder.id == id ? folder : null;
    }
    return _folder(id);
  }

  // The screen is also read for reply changes. Only rebuild this index
  // when a workspace was added, edited or removed.
  List<WorkFolder>? _indexedFolders;
  Map<String, WorkFolder> _foldersById = const {};
  WorkFolder? _folder(String id) {
    final folders = workFolders.value;
    if (!identical(folders, _indexedFolders)) {
      _indexedFolders = folders;
      _foldersById = {for (final f in folders) f.id: f};
    }
    return _foldersById[id];
  }

  // An existing DSH session retains its cwd. Never silently keep writing to
  // a directory that was detached in workspace settings.
  bool needsWorkFolder(Conversation? record) {
    final id = record?.workId;
    if (id == null) return record == null && workMode;
    final folder = _folderFor(record!.role, id);
    return folder == null ||
        !folder.scoped ||
        folder.roleId != existingRoleId(record.role) ||
        (!folder.isDefault && folder.root != record.dshWorkspace);
  }

  Future<List<WorkspaceLocation>> _prepareExtra(
    Conversation record,
    Map<String, String> context,
  ) async {
    final folder = _folderFor(record.role, record.workId!);
    if (folder == null || needsWorkFolder(record)) {
      throw const DshRemoteError('workspace_changed', '工作目录已更换，请新建创造');
    }
    context['workId'] = folder.id;
    context['workName'] = folder.name;
    if (folder.extra.isNotEmpty) {
      final paths = <String>[];
      for (final dir in folder.extra) {
        paths.add((await _workspacePath(dir))!);
      }
      context['workDirectories'] = jsonEncode(paths);
    }
    return folder.extra;
  }

  void _validateFolder(WorkFolder folder) {
    if (!folder.scoped) throw StateError('请重新选择当前角色的应用内目录');
    for (final dir in folder.directories.where((d) => d.uri != null)) {
      for (final other in workFolders.value) {
        if (other.roleId != folder.roleId &&
            other.directories.any(dir.overlapsTree)) {
          throw StateError('此文件夹与其他角色的工作区重叠，请选择其他文件夹');
        }
      }
    }
  }

  Future<void> _storeFolders(List<WorkFolder> next) async {
    await _persist({'workFolders': jsonEncode(next)}, reportFailure: false);
    if (!_disposed) workFolders.value = List.unmodifiable(next);
  }

  Future<WorkFolder> addWorkFolder(
    String role,
    WorkspaceLocation location, {
    String? title,
    List<WorkspaceLocation> extra = const [],
  }) async {
    final owner = roleIdFor(role);
    final folder = WorkFolder(
      _id(),
      owner,
      location,
      title: title,
      extra: List.unmodifiable(extra),
    );
    _validateFolder(folder);
    await _storeFolders([...workFolders.value, folder]);
    return folder;
  }

  Future<void> updateWorkFolder(WorkFolder folder) async {
    final old = workFolders.value.firstWhere((item) => item.id == folder.id);
    if (old.roleId != folder.roleId) throw StateError('工作区与角色不匹配');
    _validateFolder(folder);
    await _storeFolders([
      for (final f in workFolders.value) f.id == folder.id ? folder : f,
    ]);
    if (current?.workId == folder.id) notifyListeners();
  }

  Future<void> removeWorkFolder(WorkFolder folder) async {
    if (folder.isDefault) throw StateError('不能移除默认工作区');
    final records = conversations.where((c) => c.workId == folder.id).toList();
    final removed = {
      for (final c in records) c.id,
      for (final draft in _workDrafts.values)
        if (draft.record.workId == folder.id) draft.record.id,
    };
    if (_rewritingDsh ||
        _submittingAttachment ||
        removed.any(_deleting.contains) ||
        removed.contains(_reply?.conversation)) {
      throw StateError('请等当前任务结束再移除工作区');
    }
    final remote = dshConnection;
    if (records.any(
      (c) =>
          c.dshSession != null &&
          (_connecting || remote == null || c.dshOrigin != dshOrigin),
    )) {
      throw StateError('请连接工作区所用的 DSH 服务后再移除');
    }
    _deleting.addAll(removed);
    try {
      final purged = <String>{};
      for (final record in records) {
        if (record.dshSession case final String session
            when !purged.contains(session)) {
          purged.addAll(await _purgeConversation(remote!, session));
          if (_disposed) return;
        }
      }
      await _storeFolders([
        for (final f in workFolders.value)
          if (f.id != folder.id) f,
      ]);
      if (_disposed) return;
      final hadExpansion = _workNav.remove(_expansionKey(folder)) != null;
      if (removed.isEmpty) {
        if (hadExpansion) await _persist({'workNav': jsonEncode(_workNav)});
        return;
      }
      final role = activeRole;
      final previous = _workDrafts.length;
      _workDrafts.removeWhere((key, _) => removed.contains(key));
      if (previous != _workDrafts.length) _saveWorkDrafts();
      _selections.removeWhere((key, _) => removed.contains(key));
      final previousTexts = _composerDrafts.length;
      _composerDrafts.removeWhere((key, _) => removed.contains(key));
      if (records.isNotEmpty) {
        _conversations.value = List.unmodifiable(
          conversations.where((item) => !removed.contains(item.id)),
        );
        _preferredChats.value = Map.of(_preferredChats.value)
          ..removeWhere((_, id) => removed.contains(id));
      }
      _workNav.removeWhere((_, id) => removed.contains(id));
      if (removed.contains(_openId)) newConversation(role, work: true);
      _persist({
        if (records.isNotEmpty) 'preferredChatByRole': jsonEncode(_preferredChats.value),
        if (previousTexts != _composerDrafts.length)
          'composerDrafts': jsonEncode(_composerDrafts),
        'workNav': jsonEncode(_workNav),
      });
      if (records.isNotEmpty) _saveChats();
      notifyListeners();
    } finally {
      _deleting.removeAll(removed);
    }
  }

  void _rememberMode(String role, bool work, String id) {
    final owner = existingRoleId(role);
    if (owner == null || (!work && !_workNav.containsKey('$owner:mode')))
      return;
    final mode = work ? 'work' : 'chat';
    if (_workNav['$owner:mode'] == mode && _workNav['$owner:$mode'] == id)
      return;
    _workNav['$owner:mode'] = mode;
    _workNav['$owner:$mode'] = id;
    unawaited(_persist({'workNav': jsonEncode(_workNav)}));
  }

  void switchWorkMode(bool work) {
    if (work == workMode) return;
    final role = activeRole;
    final owner = roleIdFor(role);
    final leaving = work ? 'chat' : 'work';
    _workNav['$owner:$leaving'] = openId;
    final remembered = _workNav['$owner:${work ? 'work' : 'chat'}'];
    _indexRoleHistory();
    final previous = _workDrafts[remembered]?.record ?? _conversationById[remembered];
    final target =
        previous != null &&
            previous.role == role &&
            (previous.workId != null) == work
        ? previous
        : remembered == ''
        ? null
        : conversations
              .where((c) => c.role == role && (c.workId != null) == work)
              .firstOrNull;
    if (target != null) {
      open(target.id);
    } else {
      newConversation(role, work: work);
    }
  }

  String startSpaceWork(String title) =>
      _startDefaultWork(latestSpaceRole, title);

  String get latestSpaceRole {
    // Resolve only on tap. Inbox order also includes pins and work sessions.
    Conversation? latest;
    for (final entry in conversations) {
      if (entry.workId != null ||
          _deleting.contains(entry.id) ||
          _deletingRole == entry.role ||
          (entry.messages.isEmpty && entry.dshSession == null)) {
        continue;
      }
      if (latest == null ||
          (entry.updatedAt?.millisecondsSinceEpoch ?? -1) >
              (latest.updatedAt?.millisecondsSinceEpoch ?? -1)) {
        latest = entry;
      }
    }
    return latest?.role ?? activeRole;
  }

  String startPortraitWork(String role, {String? prompt}) =>
      _startDefaultWork(role, '动态形象', seed: prompt);

  String _startDefaultWork(String role, String title, {String? seed}) {
    final folder = defaultFolderFor(role);
    if (activeRole == role && !workMode) {
      _workNav['${folder.roleId}:chat'] = openId;
    }
    return startWork(role, folder, title: title, seed: seed);
  }

  String startWork(String role, WorkFolder folder, {String? title, String? seed}) {
    if (existingRoleId(role) != folder.roleId ||
        !folder.scoped ||
        !identical(_folderFor(role, folder.id), folder)) {
      throw StateError('工作区与角色不匹配');
    }
    final root = folder.isDefault ? _residenceFor(role) : folder.root;
    for (final draft in _workDrafts.values) {
      final task = draft.record;
      if (task.role == role &&
          task.workId == folder.id &&
          task.dshWorkspace == root &&
          task.label == title &&
          draft.seed == seed) {
        return task.id;
      }
    }
    final remote = _remote;
    if (folder.isDefault && root == null && remote != null) {
      remote.roleWorkspace(folder.roleId).ignore();
    }
    final task = Conversation(
      _id(),
      role,
      const [],
      label: title,
      workId: folder.id,
      dshWorkspace: root,
      dshOrigin: dshOrigin ?? (localDshEnabled ? _localDshId : null),
    );
    _workDrafts[task.id] = (record: task, seed: seed);
    _saveWorkDrafts();
    return task.id;
  }

  void _saveWorkDrafts() {
    unawaited(_persist({'workDrafts': _encodeWorkDrafts(_workDrafts.values)}));
  }

  void _saveSettingsFor(Conversation record) {
    final draft = _workDrafts[record.id];
    if (draft != null) {
      _workDrafts[record.id] = (record: record, seed: draft.seed);
      _saveWorkDrafts();
      return;
    }
    _replace(record);
    _saveChats();
  }

  final SpaceLibrary spaces;
  static Set<String> _restoreModelPins(String? saved) {
    if (saved != null) {
      try {
        final ids = jsonDecode(saved);
        if (ids is List) return Set.unmodifiable(ids.whereType<String>());
      } on FormatException {
        return const {};
      }
    }
    return const {};
  }

  final ValueNotifier<Set<String>> _modelPins;
  ValueListenable<Set<String>> get modelPins => _modelPins;

  Future<void> setModelPinned(String id, bool pinned) async {
    final next = {..._modelPins.value};
    if (!(pinned ? next.add(id) : next.remove(id))) return;
    await _persist({
      'modelPins': jsonEncode(next.toList()),
    }, reportFailure: false);
    if (!_disposed) _modelPins.value = Set.unmodifiable(next);
  }

  final _sidebarOrder = ValueNotifier<List<LobbyTab>>(LobbyTab.defaults);
  final _dockOrder = ValueNotifier<List<LobbyTab>>(LobbyTab.values);
  ValueListenable<List<LobbyTab>> get sidebarOrder => _sidebarOrder;
  ValueListenable<List<LobbyTab>> get dockOrder => _dockOrder;

  void _syncNavigation([List<String>? saved]) {
    final previous = {for (final tab in _sidebarOrder.value) tab.name: tab};
    final available = {for (final tab in LobbyTab.defaults) tab.name: tab};
    for (final tab in spaces.tabs) {
      final old = previous[tab.name];
      available[tab.name] =
          old != null && old.label == tab.label && old.icon == tab.icon
          ? old
          : tab;
    }
    final keys = saved == null ? previous.keys : saved.toSet();
    final order = <LobbyTab>[
      if (LobbyTab.defaults.every((tab) => keys.contains(tab.name)))
        for (final id in keys)
          if (available.remove(id) case final item?) item,
      ...available.values,
    ];
    _publishNavigation(
      order,
      save: saved == null && previous.length > order.length,
    );
  }

  void _publishNavigation(List<LobbyTab> order, {required bool save}) {
    if (listEquals(order, _sidebarOrder.value)) return;
    final pinned = order.take(LobbyTab.values.length).toList(growable: false);
    if (!listEquals(pinned, _dockOrder.value))
      _dockOrder.value = List.unmodifiable(pinned);
    _sidebarOrder.value = List.unmodifiable(order);
    if (save)
      unawaited(
        _persist({'dockOrder': order.map((tab) => tab.name).join(',')}),
      );
  }

  void moveDockTab(int from, int to) {
    if (from == to) return;
    // Only a completed drop publishes the order. Drag frames stay in the list.
    final next = _sidebarOrder.value.toList();
    next.insert(to, next.removeAt(from));
    _publishNavigation(next, save: true);
  }

  final ValueNotifier<AppLanguage> _language;
  ValueListenable<AppLanguage> get languageChanges=>_language;
  final ValueNotifier<Appearance> _appearance;
  late final ChatBeauty beauty;
  late final FontLibrary fonts;
  ActiveReply? _activeReply;
  ActiveReply? get _reply => _activeReply;
  set _reply(ActiveReply? value) {
    final prior = _activeReply;
    _activeReply = value;
    if (prior != null) _spaceSignals[prior.conversation]?.changed();
    if (value != null) _spaceSignals[value.conversation]?.changed();
  }
  final _spaceSignals = <String, _SpaceSignal>{};
  final _companionQueues = <String, CompanionQueue>{};
  Timer? _timer;
  Future<void> _write = Future.value();
  List<Conversation>? _pendingChats;
  bool _pendingRoles = false;
  bool _pendingRoleGroups = false;
  final _pendingChatSaves = <Completer<void>>[];
  bool _writingChats = false;
  DshRemote? _remote;
  bool _managedConnection = false;
  final Map<String, String> _roleIds;
  final Map<String, String> _roleOrigins, _roleDrafts;
  (String, List<ChatRole>)? _checkedDraftDirectory;
  bool _draftUsesDefaultDirectory = true;
  ({
    DshRemote host,
    String? directory,
    String roleId,
    String? workId,
    String id,
    Future<String?> session,
  })?
  _preparedDshDraft;
  int? _preparedDshPermissionRevision;
  final _dshChats = <String, DshChat>{};
  final _localHistory = LocalDshHistory();
  ({String session, DshChatNodes nodes})? _readOnlyHistory;
  final _inputConfirmations = <(DshChat, String)>{};
  final _inboxPreviewReads =
      <(String, String?, String?, String, bool), Future<String?>>{};
  final _resolvedInboxPreviews =
      <
        String,
        ({String? session, String? origin, String message, String text})
      >{};
  final _deleting = <String>{};
  String? _deletingRole;
  bool _disposed = false;
  bool _connecting = false;
  bool _dshInBackground = false;
  int _dshPreparing = 0;
  final _hostGeneration = ValueNotifier(0);
  bool _resumingDsh = false;
  bool _rewritingDsh = false;
  ({DshChat chat, String turn})? _retryingDsh;
  DshAttachmentInput? _attachmentInput;
  String? _attachmentSession;
  bool _submittingAttachment = false;
  String? _notice;
  final _actionErrors = StreamController<String>.broadcast();
  final _toolsDisabled = StreamController<String>.broadcast();
  Stream<String> get toolsDisabled => _toolsDisabled.stream;

  void _notifyToolsDisabled(ActiveReply reply, Object? tail, String? request) {
    if (_disposed || reply != _reply || reply.conversation != _openId ||
        reply._dsh?.stopping == true || request == null) return;
    if (tail case {'disabledTools': {'requestId': final String id, 'model': final String model}}
        when id == request) {
      _toolsDisabled.add(model);
    }
  }
  Stream<String> get actionErrors => _actionErrors.stream;

  void _actionError(String message) {
    _notice = message;
    if (!_disposed) _actionErrors.add(message);
  }

  void dismissFailure(String conversation, String request) {
    if (conversation == _openId) _setFailure(conversation, request, null);
  }

  void _setFailure(String conversation, String request, ReplyFailure? value) {
    if (_disposed) return;
    final chat = conversations
        .where((item) => item.id == conversation)
        .firstOrNull;
    if (chat == null ||
        (chat.failures.containsKey(request) &&
            (chat.failures[request] == value ||
                chat.failures[request] == null)))
      return;
    _replace(chat.withRecord(failures: {...chat.failures, request: value}));
    _saveChats();
  }

  void _replyError(
    ActiveReply active,
    String? request,
    String message, [
    Object? error,
  ]) {
    if (_reply != active || active._dsh?.stopping == true) return;
    if (active.conversation == _openId) _notice = message;
    final nodes = active._dsh?.chat?.nodes;
    if (request != null &&
        nodes?.turnFailure(nodes.userInput(request)?.processTurn) != null) {
      return;
    }
    if (request == null) {
      if (active.conversation == _openId) _actionError('这次回复未能完成');
      return;
    }
    final detail = error is DshRemoteError
        ? '${error.code} ${error.message}'
        : error?.toString() ?? message;
    _setFailure(active.conversation, request, ReplyFailure.parse(detail));
  }

  List<Conversation> get conversations => _conversations.value;
  ValueListenable<List<Conversation>> get conversationChanges => _conversations;
  ValueListenable<Map<String, String>> get preferredConversations =>
      _preferredChats;
  ValueListenable<List<ChatRole>> get customRoles => _customRoles;
  ValueListenable<List<ChatRole>> get galleryRoles => _galleryRoles;
  ValueListenable<List<String>> get roleGroups => _roleGroups;
  ValueListenable<bool> get contactListView => _contactListView;
  ValueListenable<ChatDisplay> get display => _display;
  String get activeRole => current?.role ?? _draftRole;
  DshModelSelection? get modelSelection =>
      _openId.isEmpty ? _draftModelSelection : current?.modelSelection;
  String get openId => _openId;
  Appearance get appearance => _appearance.value;
  ValueListenable<Appearance> get appearanceChanges => _appearance;
  ActiveReply? get reply => _reply;
  bool get rewritingDsh => _rewritingDsh;
  void _setRevisingReply(bool busy) {
    _rewritingDsh = busy;
    notifyListeners();
  }

  String? retryingDshTurn(DshChat? chat) {
    final retry = _retryingDsh;
    return retry != null && identical(retry.chat, chat) ? retry.turn : null;
  }

  bool get submittingAttachment => _submittingAttachment;
  DshAttachmentInput? attachmentInputFor(Conversation? displayed) {
    final sent = _attachmentInput;
    if (sent == null) return null;
    return _openId == sent.conversationId &&
                (_submittingAttachment ||
                    displayed?.dshSession == _attachmentSession) ||
            _submittingAttachment &&
                _openId.isEmpty &&
                _draftRole == sent.draftRole
        ? sent
        : null;
  }

  DshRemote? get dshConnection =>
      _managedConnection && _dshStatus.value != DshHostStatus.connected
      ? null : _remote;
  DshRemote? get localDshConnection => _managedConnection ? dshConnection : null;
  String? get dshOrigin => _managedConnection ? _localDshId : cloudOrigin ?? _remote?.origin;
  ValueListenable<DshHostStatus> get dshStatus => _dshStatus;
  String? get notice => _notice;
  Conversation? get current {
    if (_openId.isEmpty) return null;
    if (_workDrafts[_openId] case final draft?) return draft.record;
    return identical(_indexedHistory, conversations)
        ? _conversationById[_openId]
        : conversations.where((chat) => chat.id == _openId).firstOrNull;
  }

  Future<DshChatPermissions> readChatPermissions(DshRemote remote) async {
    final record = current;
    _checkPermissionConnection(remote, record);
    final draft = record?.pendingPermission ?? _draftPermission;
    final sessionId = record?.dshSession;
    final (catalog, selected) = await (
      remote.permissionCatalog(),
      sessionId == null || draft != null
          ? Future<String?>.value(draft)
          : remote.sessionPermission(sessionId),
    ).wait;
    return (current: selected ?? catalog.defaultId, options: catalog.options);
  }

  Future<void> selectChatPermission(DshRemote remote, String id) async {
    final record = current;
    _checkPermissionConnection(remote, record);
    if (_reply != null ||
        _rewritingDsh ||
        _changingPermission ||
        (record != null && _deleting.contains(record.id))) {
      throw const DshRemoteError('permission/busy', '当前操作结束后可修改权限');
    }
    final sessionId = record?.dshSession;
    _changingPermission = true;
    try {
      if (sessionId == null) {
        if (identical(remote, localDshConnection)) {
          final previousRole = _draftRole;
          await remote.saveDefaultPermission(id);
          if (!identical(record, current) || previousRole != _draftRole) return;
        }
        if (record == null) {
          _draftPermission = id;
        } else {
          _saveSettingsFor(record.withRecord(pendingPermission: id));
        }
      } else {
        await remote.selectSessionPermission(sessionId, id);
        _clearPendingPermission(record!.id, sessionId);
        if (identical(remote, localDshConnection)) {
          await remote.saveDefaultPermission(id);
        }
      }
    } finally {
      _changingPermission = false;
    }
  }

  void _clearPendingPermission(String id, String sessionId) {
    if (_disposed) return;
    final record = conversations.where((item) => item.id == id).firstOrNull;
    if (record == null ||
        record.dshSession != sessionId ||
        record.pendingPermission == null)
      return;
    _replace(record.withRecord(clearPendingPermission: true));
    _saveChats();
  }

  void _checkPermissionConnection(DshRemote remote, Conversation? record) {
    if (_disposed ||
        !identical(_remote, remote) ||
        (record != null &&
            (record.dshOrigin == null || record.dshOrigin != dshOrigin))) {
      throw const DshRemoteError('permission/connection', '此对话的 DSH 权限暂不可用');
    }
  }

  void _indexRoleHistory() {
    final history = conversations;
    // A new record or metadata update can change who appears in Messages.
    // Streaming text, search input and navigation reuse this directory.
    if (identical(_indexedHistory, history)) return;
    _indexedHistory = history;
    final byId = <String, Conversation>{};
    final byRole = <String, (int, Conversation, int)>{};
    int compare((int, Conversation, int) a, (int, Conversation, int) b) {
      final byPin = (b.$2.pinned ? 1 : 0) - (a.$2.pinned ? 1 : 0);
      if (byPin != 0) return byPin;
      final byTime = b.$3.compareTo(a.$3);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    }

    for (final (index, entry) in history.indexed) {
      byId[entry.id] = entry;
      final time = entry.updatedAt?.millisecondsSinceEpoch ?? -1;
      final candidate = (index, entry, time);
      final previous = byRole[entry.role];
      if (previous == null || compare(candidate, previous) < 0) {
        byRole[entry.role] = candidate;
      }
    }
    final ordered = byRole.values.toList()..sort(compare);
    _conversationById = byId;
    _latestByRole = {
      for (final candidate in ordered) candidate.$2.role: candidate.$2,
    };
  }

  Conversation? conversationForRole(String role) {
    _indexRoleHistory();
    return _entryForRole(role);
  }

  Conversation? _entryForRole(String role) {
    final preferred = _conversationById[_preferredChats.value[role]];
    return preferred?.role == role ? preferred : _latestByRole[role];
  }

  bool inboxPinned(String name) =>
      _inboxMarks.value[_roleIds[name]] == InboxMark.pinned;

  String _encodeInbox(Map<String, InboxMark> marks) =>
      jsonEncode(marks.map((id, mark) => MapEntry(id, mark.name)));

  void _markInbox(String name, InboxMark? mark) {
    if (_disposed || name == _deletingRole) return;
    final owner = _roleIds[name];
    if (_inboxMarks.value[owner] == mark) return;
    final id = owner ?? (_roleIds[name] = _id());
    final next = {..._inboxMarks.value};
    if (mark == null) {
      next.remove(id);
    } else {
      next[id] = mark;
    }
    _inboxMarks.value = Map.unmodifiable(next);
    unawaited(_persist({
      if (owner == null) 'roleIds': jsonEncode(_roleIds),
      'inboxMarks': _encodeInbox(next),
    }));
  }

  void toggleInboxPin(String name) =>
      _markInbox(name, inboxPinned(name) ? null : InboxMark.pinned);

  void hideInboxEntry(String name) => _markInbox(
    name,
    inboxPinned(name) ? InboxMark.hiddenPinned : InboxMark.hidden,
  );

  void restoreInboxEntry(String name) {
    final mark = _inboxMarks.value[_roleIds[name]];
    if (mark == InboxMark.hidden) _markInbox(name, null);
    if (mark == InboxMark.hiddenPinned) _markInbox(name, InboxMark.pinned);
  }

  // The inbox and its first-frame preloader share the same order. Only
  // explicit actions change visibility, never a replay or a stream fragment.
  Iterable<String> _inboxNames(Iterable<String> starters) sync* {
    _indexRoleHistory();
    final marks = _inboxMarks.value;
    final names = _latestByRole.keys.followedBy(
      starters.where((name) => !_latestByRole.containsKey(name)),
    );
    if (marks.isEmpty) {
      yield* names;
      return;
    }
    final pins = <String, String>{};
    final others = <String>[];
    for (final name in names) {
      final id = _roleIds[name];
      final mark = marks[id];
      if (mark == null) others.add(name);
      if (mark == InboxMark.pinned) pins[id!] = name;
    }
    for (final key in marks.keys.toList().reversed) {
      if (pins[key] case final name?) yield name;
    }
    yield* others;
  }

  List<Conversation> get roleEntries => inboxEntries(const []);

  List<Conversation> inboxEntries(Iterable<String> starters) => [
    for (final name in _inboxNames(starters))
      _entryForRole(name) ?? Conversation('', name, const []),
  ];

  String? _rememberChat(Conversation conversation) {
    restoreInboxEntry(conversation.role);
    _rememberMode(
      conversation.role,
      conversation.workId != null,
      conversation.id,
    );
    final current = _preferredChats.value;
    if (current[conversation.role] == conversation.id) return null;
    final next = {...current, conversation.role: conversation.id};
    _preferredChats.value = next;
    return jsonEncode(next);
  }

  String? existingRoleId(String name) => _roleIds[name];
  String roleIdFor(String name, {bool bindStore = false}) {
    final existing = _roleIds[name];
    final id = existing ?? (_roleIds[name] = _id());
    final origin = dshOrigin;
    final owner = _roleOrigins[id];
    if (origin != null && owner != null && origin != owner) {
      throw const DshRemoteError('connection', '请连接该角色的工作区');
    }
    final bind = bindStore && origin != null && owner == null;
    if (bind) _roleOrigins[id] = origin;
    if (existing == null || bind) {
      unawaited(
        _persist({
          if (existing == null) 'roleIds': jsonEncode(_roleIds),
          if (bind) 'roleOrigins': jsonEncode(_roleOrigins),
        }),
      );
    }
    return id;
  }

  Map<String, String> _roleContext(String name, {required bool work}) {
    final current = role(name);
    final user = profile.value;
    final emotions = work || portraitSize.value == 0
        ? null
        : portraitEmotionNames(current);
    return {
      'emotions': ?emotions,
      'id': roleIdFor(name, bindStore: true),
      'name': current.name,
      'description': _expandRoleVariables(current.description, current),
      'userName': user.displayName,
      if (user.gender.isNotEmpty) 'userGender': user.gender,
      if (user.persona.isNotEmpty) 'userPersona': user.persona,
    };
  }

  ChatRole? savedRole(String name) =>
      _customRoles.value.where((role) => role.name == name).firstOrNull;

  ChatRole role(String name) =>
      savedRole(name) ?? ChatRole(name, '', category: '');

  Message? roleOpening(ChatRole role) => role.opening.trim().isEmpty
      ? null
      : Message(
          'role-opening',
          _expandRoleVariables(role.opening, role),
          user: false,
        );

  String _expandRoleVariables(String text, ChatRole role) =>
      text.replaceAllMapped(
        RegExp(r'\{\{(char|user)\}\}'),
        (token) => token[1] == 'char' ? role.name : profile.value.displayName,
      );

  String? _residenceFor(String name) {
    final residence = role(name).residence;
    return residence.isEmpty ? null : residence;
  }

  Future<String> _workDirectory(
    DshRemote remote,
    String owner,
    WorkspaceLocation? workspace,
  ) async {
    if (workspace == null) return remote.roleWorkspace(owner);
    return (await _workspacePath(workspace))!;
  }

  Future<String?> _workspacePath(WorkspaceLocation? workspace) async {
    if (workspace?.uri != null && !_managedConnection) {
      throw const DshRemoteError('workspace_local', '手机目录需要本机 DSH');
    }
    return workspace?.uri == null
        ? workspace?.path
        : (await workspace!.workingDirectory()).path;
  }

  String? _workspaceError(Object error) => switch (error) {
    DshRemoteError() => error.message,
    PlatformException() => error.message ?? '无法打开工作区',
    _ => null,
  };

  List<ChatRole> get roles {
    final names = {for (final role in _customRoles.value) role.name};
    return [
      ..._customRoles.value,
      for (final chat in conversations)
        if (names.add(chat.role)) role(chat.role),
    ];
  }

  ValueListenable<ChatDisplay> displayFor(ReplyMode mode) =>
      mode == ReplyMode.companion ? _companionDisplay : _display;

  void setDisplay(
    ChatDisplay next, {
    ReplyMode mode = ReplyMode.assistant,
    bool persist = true,
  }) {
    final display = mode == ReplyMode.companion ? _companionDisplay : _display;
    if (display.value == next) return;
    display.value = next;
    if (persist) commitDisplay(mode);
  }

  Future<void> commitDisplay([ReplyMode mode = ReplyMode.assistant]) =>
      _persist({
        mode == ReplyMode.companion ? 'chatDisplayCompanion' : 'chatDisplay':
            displayFor(mode).value.encode(),
      });

  ValueListenable<ReplyMode> get defaultReplyMode => _defaultReplyMode;
  ValueListenable<Map<String, ReplyMode>> get roleReplyModes => _roleReplyModes;

  void setDefaultReplyMode(ReplyMode mode) {
    if (_disposed || _defaultReplyMode.value == mode) return;
    _defaultReplyMode.value = mode;
    unawaited(_persist({'defaultReplyMode': mode.name}));
  }

  void setRoleReplyMode(String role, ReplyMode mode) {
    if (_disposed || _roleWrite != null || _deletingRole == role) return;
    final modes = _roleReplyModes.value;
    if ((modes[role] ?? ReplyMode.assistant) == mode) return;
    final next = Map<String, ReplyMode>.unmodifiable({...modes, role: mode});
    _roleReplyModes.value = next;
    unawaited(_persist({'roleReplyModes': _encodeReplyModes(next)}));
  }

  static Map<String, ReplyMode> _restoreReplyModes(Object? stored) {
    if (stored is! String) return const {};
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! Map<String, dynamic>) return const {};
      return Map.unmodifiable({
        for (final entry in decoded.entries)
          if (ReplyMode.read(entry.value) case final mode?) entry.key: mode,
      });
    } on FormatException {
      return const {};
    }
  }

  static String _encodeReplyModes(Map<String, ReplyMode> modes) =>
      jsonEncode(modes.map((role, mode) => MapEntry(role, mode.name)));

  ValueListenable<CompanionTypingSpeed> roleTypingSpeed(String role) =>
      _roleTypingSpeeds.putIfAbsent(
        role,
        () => ValueNotifier(CompanionTypingSpeed.natural),
      );

  void previewRoleTypingSpeed(String role, CompanionTypingSpeed speed) {
    if (_disposed || _roleWrite != null || _deletingRole == role) return;
    roleTypingSpeed(role);
    final current = _roleTypingSpeeds[role]!;
    if (current.value == speed) return;
    _typingSpeedsDirty = true;
    current.value = speed;
  }

  void commitRoleTypingSpeeds() {
    if (!_typingSpeedsDirty || _disposed) return;
    _typingSpeedsDirty = false;
    unawaited(_persist({'roleTypingSpeeds': jsonEncode(_typingSpeedValues())}));
  }

  Map<String, int> _typingSpeedValues() => {
    for (final entry in _roleTypingSpeeds.entries)
      if (entry.value.value != CompanionTypingSpeed.natural)
        entry.key: entry.value.value.index,
  };

  static Map<String, ValueNotifier<CompanionTypingSpeed>> _restoreTypingSpeeds(
    Object? stored,
  ) {
    if (stored is! String) return {};
    try {
      if (jsonDecode(stored) case final Map<String, dynamic> decoded) {
        return {
          for (final entry in decoded.entries)
            if (CompanionTypingSpeed.read(entry.value) case final speed?)
              entry.key: ValueNotifier(speed),
        };
      }
    } on FormatException {
      return {};
    }
    return {};
  }

  static const _formerFavoritesGroup = '收藏';
  static const _retiredRoleGroups = {'常聊', '长聊', _formerFavoritesGroup};

  static List<String> _restoreRoleGroups(Object? source) {
    const defaults = ['自建'];
    if (source is! String) return defaults;
    try {
      return List.unmodifiable(
        (jsonDecode(source) as List).cast<String>().where(
          (group) => !_retiredRoleGroups.contains(group),
        ),
      );
    } on FormatException {
      return defaults;
    } on TypeError {
      return defaults;
    }
  }

  String _resourceView;
  bool get resourceList => _resourceView.startsWith('list');
  int get resourceColumns => _resourceView.endsWith('3') ? 3 : 2;

  void setResourceView(bool list, int columns) {
    final next = '${list ? 'list' : 'grid'}$columns';
    if (next == _resourceView) return;
    _resourceView = next;
    unawaited(_persist({'resourceView': next}));
  }

  void setContactListView(bool listView) {
    if (_contactListView.value == listView) return;
    _contactListView.value = listView;
    unawaited(_persist({'contactView': listView ? 'list' : 'grid'}));
  }

  String? saveRoleGroup(String name, {String? previous}) {
    final next = name.trim();
    if (next.isEmpty) return '请输入分组名称';
    if (next == previous) return null;
    final groups = _roleGroups.value;
    if (_retiredRoleGroups.contains(next)) return '请输入其他分组名称';
    if (next == '全部' || groups.contains(next)) return '已有同名分组';
    if (previous == null) {
      _setRoleGroups([...groups, next]);
    } else if (groups.contains(previous)) {
      _replaceRoleGroup(previous, next);
    }
    return null;
  }

  void deleteRoleGroup(String name) {
    if (_roleGroups.value.contains(name)) _replaceRoleGroup(name, '');
  }

  void moveRoleGroup(String name, String target) {
    final next = _roleGroups.value.toList();
    final from = next.indexOf(name), to = next.indexOf(target);
    if (from < 0 || to < 0 || from == to) return;
    next.insert(to, next.removeAt(from));
    _setRoleGroups(next);
  }

  void _replaceRoleGroup(String name, String replacement) {
    final catalog = {for (final role in _customRoles.value) role.name: role};
    for (final role in roles) {
      if (role.category == name) {
        catalog[role.name] = role.copyWith(category: replacement);
      }
    }
    _pendingRoles = true;
    final catalogEntries = List<ChatRole>.unmodifiable(catalog.values);
    _customRoles.value = catalogEntries;
    _galleryRoles.value = catalogEntries;
    _setRoleGroups([
      for (final group in _roleGroups.value)
        if (group != name) group else if (replacement.isNotEmpty) replacement,
    ]);
  }

  void _setRoleGroups(List<String> groups) {
    _pendingRoleGroups = true;
    _roleGroups.value = List.unmodifiable(groups);
    _scheduleRecordWrite();
  }

  ValueListenable<RolePhoto?> rolePhoto(String name) =>
      cloudParent?.rolePhoto(name) ??
      _rolePhotos.putIfAbsent(name, () => ValueNotifier(null));

  ValueListenable<RolePhoto?> roleCover(String name) =>
      cloudParent?.roleCover(name) ??
      _roleCovers.putIfAbsent(name, () => ValueNotifier(null));

  // Resolve once on creation, never while typing or rebuilding the draft.
  String newRoleName(String requested) {
    final trimmed = requested.trim();
    final base = trimmed.isEmpty ? '未命名角色' : trimmed;
    _indexRoleHistory();
    final names = {for (final role in _customRoles.value) role.name};
    var candidate = base;
    var n = 2;
    while (names.contains(candidate) || _latestByRole.containsKey(candidate)) {
      candidate = '$base ${n++}';
    }
    return candidate;
  }

  Future<String?> saveRole(
    ChatRole draft, {
    String? previousName,
    RolePhoto? photo,
    RolePhoto? cover,
    Future<Uint8List?>? portraitPreview,
    bool removeCover = false,
    bool preserveDescription = false,
  }) async {
    final name = draft.name.trim();
    if (name.isEmpty) return '请输入角色名称';
    final parent = cloudParent;
    if (parent != null &&
        name == previousName &&
        (photo != null ||
            cover != null ||
            removeCover ||
            portraitPreview != null)) {
      if (parent.existingRoleId(name) != existingRoleId(name)) return '角色已变更';
      final local = parent.role(name);
      final detailsChanged = !role(name).hasSameDetails(draft);
      final error = await parent.saveRole(
        detailsChanged
            ? local.copyWith(
                motion: draft.motion,
                clips: draft.clips,
                clipCrops: draft.clipCrops,
                portraitBindings: draft.portraitBindings,
              )
            : local,
        previousName: name,
        photo: photo,
        cover: cover,
        removeCover: removeCover,
        portraitPreview: portraitPreview,
        preserveDescription: true,
      );
      if (error != null || _disposed) return error;
      if (detailsChanged) {
        _customRoles.value = List.unmodifiable([
          for (final current in _customRoles.value)
            current.name == name ? draft.copyWith(residence: '') : current,
        ]);
        notifyListeners();
      }
      return null;
    }
    if (name != previousName &&
        (_customRoles.value.any((role) => role.name == name) ||
            conversationForRole(name) != null)) {
      return '已有同名角色';
    }
    if (previousName != null && name != previousName && _deleting.isNotEmpty) {
      return '等对话删除完成后再修改角色名称';
    }
    if (_roleWrite != null || _deletingRole != null) return '正在处理角色，请稍后再试';
    final updated = draft.copyWith(
      name: name,
      category: draft.category == _formerFavoritesGroup ? '' : draft.category,
      description: preserveDescription
          ? draft.description
          : draft.description.trim(),
    );
    final nextPhoto = photo ?? _rolePhotos[previousName]?.value;
    final nextCover = removeCover
        ? null
        : cover ?? _roleCovers[previousName]?.value;
    await _scheduleRoleWrite(
      () => _commitRole(
        updated,
        previousName,
        nextPhoto,
        nextCover,
        portraitPreview,
      ),
    );
    return null;
  }

  Future<void> _scheduleRoleWrite(Future<void> Function() commit) {
    final done = Completer<void>();
    _roleWrite = (commit: commit, done: done);
    _scheduleRecordWrite();
    return done.future;
  }

  Future<void> deleteRole(String name) async {
    final records = conversations.where((chat) => chat.role == name).toList();
    if (_roleWrite != null ||
        _deletingRole != null ||
        _connecting ||
        _resumingDsh ||
        _rewritingDsh ||
        records.any(
          (record) =>
              _deleting.contains(record.id) ||
              _reply?.conversation == record.id,
        )) {
      throw const DshRemoteError('busy', '等当前操作完成后再删除角色');
    }
    final remote = dshConnection;
    if (records.any(
      (record) =>
          record.dshSession != null &&
          (remote == null || record.dshOrigin != dshOrigin),
    )) {
      throw const DshRemoteError('connection', '角色的对话服务当前不可用，请连接后重试');
    }
    final roleId = _roleIds[name];
    final origin = _roleOrigins[roleId];
    if (origin != null && (remote == null || origin != dshOrigin)) {
      throw const DshRemoteError('connection', '请连接该角色的工作区后再删除');
    }
    final ids = records.map((record) => record.id).toSet();
    _deletingRole = name;
    _deleting.addAll(ids);
    try {
      final purged = <String>{};
      for (final record in records) {
        if (record.dshSession case final String session
            when !purged.contains(session)) {
          purged.addAll(await _purgeConversation(remote!, session));
          if (_disposed) return;
        }
      }
      if (roleId != null && remote != null) {
        final prepared = _preparedDshDraft;
        final draft = prepared?.roleId == roleId
            ? await prepared!.session
            : _roleDrafts[roleId];
        if (draft != null && !purged.contains(draft)) {
          await _purgeConversation(remote, draft);
        }
        if (identical(remote, localDshConnection)) {
          await remote.phoneControl(roleId: roleId, enabled: false);
        }
        await remote.deleteRoleStickers(roleId);
        await remote.deleteRoleMemory(roleId);
      }
      await _scheduleRoleWrite(() => _commitRoleRemoval(name, ids));
    } finally {
      _deletingRole = null;
      _deleting.removeAll(ids);
    }
  }

  String _encodeRolePictures(
    Map<String, ValueNotifier<RolePhoto?>> pictures, {
    String? previousName,
    String? name,
    RolePhoto? replacement,
  }) => jsonEncode({
    for (final entry in pictures.entries)
      if (entry.key != previousName &&
          entry.key != name &&
          entry.value.value != null)
        entry.key: entry.value.value!.stored,
    if (replacement != null && name != null) name: replacement.stored,
  });

  Future<void> _discardUnusedClips(Iterable<String> paths) async {
    final removed = paths.toSet();
    if (removed.isEmpty) return;
    for (final role in _customRoles.value) {
      removed.removeAll(role.clips.values);
      if (removed.isEmpty) return;
    }
    await discardPortraitClips(removed);
  }

  Future<void> _commitRoleRemoval(String name, Set<String> ids) async {
    final removed = savedRole(name);
    final catalog = List<ChatRole>.unmodifiable(
      _customRoles.value.where((role) => role.name != name),
    );
    final records = conversations;
    List<Conversation> removeRecords(List<Conversation> current) =>
        List.unmodifiable(current.where((record) => !ids.contains(record.id)));
    final remaining = ids.isEmpty ? records : removeRecords(records);
    final encoded = ids.isEmpty
        ? null
        : await compute(encodeConversations, remaining);
    final drafts = {
      for (final draft in _workDrafts.values)
        if (draft.record.role == name) draft.record.id,
    };
    final keys = {...ids, ...drafts, 'new:$name'};
    final resetOpen = ids.contains(_openId) || drafts.contains(_openId);
    final resetDraft = resetOpen || _draftRole == name;
    final draftRole =
        remaining.firstOrNull?.role ??
        catalog.firstOrNull?.name ??
        (name == previewRole.name ? '' : previewRole.name);
    final preferred = Map.of(_preferredChats.value)..remove(name);
    final replyModes = _roleReplyModes.value.containsKey(name)
        ? Map<String, ReplyMode>.unmodifiable(
            Map.of(_roleReplyModes.value)..remove(name),
          )
        : null;
    final avatar = _rolePhotos[name]?.value;
    final cover = _roleCovers[name]?.value;
    final typingSpeed = _roleTypingSpeeds[name]?.value;
    final owner = _roleIds[name];
    final folders = workFolders.value.where((f) => f.roleId != owner).toList();
    final hasMark = _inboxMarks.value.containsKey(owner);
    final nav = Map.of(_workNav)
      ..removeWhere((key, _) => key.startsWith('$owner:'));
    await _persist({
      'customRoles': jsonEncode(catalog),
      if (drafts.isNotEmpty)
        'workDrafts': _encodeWorkDrafts(
          _workDrafts.values.where((draft) => draft.record.role != name),
        ),
      if (keys.any(_composerDrafts.containsKey))
        'composerDrafts': jsonEncode(Map.of(_composerDrafts)
          ..removeWhere((key, _) => keys.contains(key))),
      if (removed?.isBuiltInAssistant == true) 'relinkRemoved': 'true',
      if (hasMark)
        'inboxMarks': _encodeInbox(Map.of(_inboxMarks.value)..remove(owner)),
      'roleIds': jsonEncode(Map.of(_roleIds)..remove(name)),
      if (nav.length != _workNav.length) 'workNav': jsonEncode(nav),
      if (folders.length != workFolders.value.length)
        'workFolders': jsonEncode(folders),
      if (_roleOrigins.containsKey(_roleIds[name]))
        'roleOrigins': jsonEncode(Map.of(_roleOrigins)..remove(_roleIds[name])),
      if (_roleDrafts.containsKey(_roleIds[name]))
        'roleDrafts': jsonEncode(Map.of(_roleDrafts)..remove(_roleIds[name])),
      'preferredChatByRole': jsonEncode(preferred),
      if (replyModes != null) 'roleReplyModes': _encodeReplyModes(replyModes),
      if (typingSpeed != null && typingSpeed != CompanionTypingSpeed.natural)
        'roleTypingSpeeds': jsonEncode(_typingSpeedValues()..remove(name)),
      if (encoded != null) 'chats': encoded,
      if (resetOpen) 'open': '',
      if (resetDraft) 'draftRole': draftRole,
      if (avatar != null)
        'rolePhotos': _encodeRolePictures(_rolePhotos, name: name),
      if (cover != null)
        'roleCovers': _encodeRolePictures(_roleCovers, name: name),
    }, reportFailure: false);
    if (_disposed) return;

    final removedRoleId = _roleIds.remove(name);
    if (removedRoleId != null && cloudParent == null && Platform.isAndroid) {
      SharedPreferencesAsync().remove('ssh.last.$removedRoleId').ignore();
    }
    _workDrafts.removeWhere((key, _) => drafts.contains(key));
    _selections.removeWhere((key, _) => keys.contains(key));
    _composerDrafts.removeWhere((key, _) => keys.contains(key));
    if (hasMark) {
      _inboxMarks.value = Map.unmodifiable(Map.of(_inboxMarks.value)..remove(owner));
    }
    _defaults.remove(removedRoleId);
    _workNav.removeWhere((key, _) => key.startsWith('$removedRoleId:'));
    if (folders.length != workFolders.value.length)
      workFolders.value = List.unmodifiable(folders);
    _roleOrigins.remove(removedRoleId);
    _roleDrafts.remove(removedRoleId);
    if (_preparedDshDraft?.roleId == removedRoleId) _preparedDshDraft = null;
    if (resetOpen) {
      _openId = '';
      _draftRole = draftRole;
      _notice = null;
    } else if (_draftRole == name) {
      _draftRole = draftRole;
    }
    if (_preferredChats.value.containsKey(name)) {
      _preferredChats.value = Map.of(_preferredChats.value)..remove(name);
    }
    if (replyModes != null) _roleReplyModes.value = replyModes;
    _roleTypingSpeeds[name]?.value = CompanionTypingSpeed.natural;
    if (ids.isNotEmpty) {
      final current = conversations;
      final updated = !identical(current, records);
      final next = updated ? removeRecords(current) : remaining;
      _conversations.value = next;
      for (final id in ids) { _spaceSignals[id]?.changed(); }
      if (updated || _pendingChats != null) _pendingChats = next;
    }
    if (avatar != null) {
      _rolePhotos[name]!.value = null;
      avatar.evict();
    }
    if (cover != null) {
      _roleCovers[name]!.value = null;
      cover.evict();
    }
    if (cloudParent == null) backgrounds.move(chatBackgroundScope(name), null);
    if (_customRoles.value.any((role) => role.name == name)) {
      final remainingRoles = List<ChatRole>.unmodifiable(
        _customRoles.value.where((role) => role.name != name),
      );
      _customRoles.value = remainingRoles;
      _galleryRoles.value = remainingRoles;
    }
    notifyListeners();
    if (removed != null) await _discardUnusedClips(removed.clips.values);
  }

  Future<void> _commitRole(
    ChatRole updated,
    String? previousName,
    RolePhoto? photo,
    RolePhoto? cover,
    Future<Uint8List?>? portraitPreview,
  ) async {
    final name = updated.name;
    final renamed = previousName != null && name != previousName;
    final original = previousName == null ? null : role(previousName);
    if (original?.description != updated.description) {
      updated = updated.copyWith(personaEdited: DateTime.now().toUtc());
    }
    final before = _rolePhotos[previousName]?.value;
    if (photo == null || photo.automatic) {
      final poster = updated.canUseVideoPhoto ? portraitPoster(updated) : null;
      if (poster == null) {
        photo = null;
      } else if (original == null || portraitPoster(original) != poster) {
        photo = await portraitPhoto(poster, preview: portraitPreview);
      }
    }
    final previousCover = _roleCovers[previousName]?.value;
    final catalogChanged =
        original == null || !original.hasSameDetails(updated);
    final photosChanged =
        !identical(before, photo) || (renamed && photo != null);
    final coversChanged =
        !identical(previousCover, cover) || (renamed && cover != null);
    if (!catalogChanged && !photosChanged && !coversChanged) return;
    final newGroup =
        updated.category.isNotEmpty &&
        !_retiredRoleGroups.contains(updated.category) &&
        !_roleGroups.value.contains(updated.category);

    List<ChatRole> nextCatalog() {
      final catalog = _customRoles.value.toList();
      final index = catalog.indexWhere((role) => role.name == previousName);
      if (index == -1) {
        catalog.add(updated);
      } else {
        catalog[index] = updated;
      }
      return List.unmodifiable(catalog);
    }

    List<Conversation> renameRecords(List<Conversation> records) =>
        List.unmodifiable([
          for (final record in records)
            record.role == previousName
                ? record.withRecord(role: name)
                : record,
        ]);

    Map<String, String> renamePreferred() {
      final preferred = _preferredChats.value;
      final id = preferred[previousName];
      return id == null
          ? preferred
          : (Map.of(preferred)
              ..remove(previousName)
              ..[name] = id);
    }

    void publishImage(
      Map<String, ValueNotifier<RolePhoto?>> pictures,
      RolePhoto? replacement,
    ) {
      final original = pictures[previousName]?.value;
      if (renamed) pictures[previousName]?.value = null;
      pictures.putIfAbsent(name, () => ValueNotifier(null)).value = replacement;
      if (!identical(original, replacement)) original?.evict();
    }

    final records = conversations;
    final renameChats =
        renamed && records.any((record) => record.role == previousName);
    final renamedRecords = renameChats ? renameRecords(records) : null;
    final draftRenames = {
      if (renamed)
        for (final draft in _workDrafts.values)
          if (draft.record.role == previousName)
            draft.record.id: (record: draft.record.withRecord(role: name), seed: draft.seed),
    };
    final catalog = _customRoles.value;
    final updatedCatalog = catalogChanged ? nextCatalog() : null;
    final replyMode = previousName == null
        ? _defaultReplyMode.value
        : renamed
        ? _roleReplyModes.value[previousName]
        : null;
    final replyModes = replyMode == null
        ? null
        : Map<String, ReplyMode>.unmodifiable(
            Map.of(_roleReplyModes.value)
              ..remove(previousName)
              ..[name] = replyMode,
          );
    final typingSpeed = renamed ? _roleTypingSpeeds[previousName]?.value : null;
    final roleId = _roleIds[previousName ?? name] ?? _id();
    final stored = <String, Object?>{
      if (renamed || !_roleIds.containsKey(name))
        'roleIds': jsonEncode(
          {..._roleIds}
            ..remove(previousName)
            ..[name] = roleId,
        ),
      if (updatedCatalog != null) 'customRoles': jsonEncode(updatedCatalog),
      if (replyModes != null) 'roleReplyModes': _encodeReplyModes(replyModes),
      if (typingSpeed != null && typingSpeed != CompanionTypingSpeed.natural)
        'roleTypingSpeeds': jsonEncode(
          _typingSpeedValues()
            ..remove(previousName)
            ..[name] = typingSpeed.index,
        ),
      if (renamed) ...{
        if (draftRenames.isNotEmpty)
          'workDrafts': _encodeWorkDrafts({..._workDrafts, ...draftRenames}.values),
        if (_composerDrafts['new:$previousName'] case final text?)
          'composerDrafts': jsonEncode(
            Map.of(_composerDrafts)..remove('new:$previousName')..['new:$name'] = text,
          ),
        'open': _openId,
        'draftRole': _draftRole == previousName ? name : _draftRole,
        'preferredChatByRole': jsonEncode(renamePreferred()),
        if (renamedRecords != null)
          'chats': await compute(encodeConversations, renamedRecords),
      },
      if (newGroup)
        'roleGroups': jsonEncode([..._roleGroups.value, updated.category]),
      if (photosChanged)
        'rolePhotos': _encodeRolePictures(
          _rolePhotos,
          previousName: previousName,
          name: name,
          replacement: photo,
        ),
      if (coversChanged)
        'roleCovers': _encodeRolePictures(
          _roleCovers,
          previousName: previousName,
          name: name,
          replacement: cover,
        ),
    };
    await _persist(stored, reportFailure: false);
    if (_disposed) return;

    if (renamed) _roleIds.remove(previousName);
    _roleIds[name] = roleId;
    if (photosChanged) publishImage(_rolePhotos, photo);
    if (coversChanged) publishImage(_roleCovers, cover);
    if (replyModes != null) _roleReplyModes.value = replyModes;
    if (typingSpeed != null && typingSpeed != CompanionTypingSpeed.natural) {
      _roleTypingSpeeds[previousName]?.value = CompanionTypingSpeed.natural;
      _roleTypingSpeeds
              .putIfAbsent(name, () => ValueNotifier(typingSpeed))
              .value =
          typingSpeed;
    }
    if (updatedCatalog != null) {
      final next = identical(catalog, _customRoles.value)
          ? updatedCatalog
          : nextCatalog();
      _customRoles.value = next;
      if (original == null ||
          !original.hasSameContactDetails(updated) ||
          original.portraitRatio != updated.portraitRatio ||
          !catalog.any((role) => role.name == previousName)) {
        _galleryRoles.value = next;
      }
    }
    if (renamed) {
      if (cloudParent == null) backgrounds.move(
        chatBackgroundScope(previousName),
        chatBackgroundScope(name),
      );
      if (_draftRole == previousName) _draftRole = name;
      _workDrafts.addAll(draftRenames);
      if (_composerDrafts.remove('new:$previousName') case final text?) {
        _composerDrafts['new:$name'] = text;
      }
      if (_selections.remove('new:$previousName') case final selection?) {
        _selections['new:$name'] = selection;
      }
      _preferredChats.value = renamePreferred();
      if (renamedRecords != null || !identical(conversations, records)) {
        final current = conversations;
        final hasUpdates = !identical(current, records);
        final next = hasUpdates ? renameRecords(current) : renamedRecords!;
        _conversations.value = next;
        if (hasUpdates || _pendingChats != null) _pendingChats = next;
      }
    }
    if (newGroup && !_roleGroups.value.contains(updated.category)) {
      _roleGroups.value = List.unmodifiable([
        ..._roleGroups.value,
        updated.category,
      ]);
    }
    if (catalogChanged &&
        (renamed ||
            original == null ||
            !original.hasSameGalleryDetails(updated) ||
            (name == activeRole && original.opening != updated.opening))) {
      notifyListeners();
    }
    if (original != null && !identical(original.clips, updated.clips)) {
      await _discardUnusedClips(
        original.clips.values.where(
          (path) => !updated.clips.containsValue(path),
        ),
      );
    }
  }

  DshChat? officialChat(String? session) => _dshChats[session];

  bool canReadLocalHistory(String? origin) =>
      localDshEnabled && origin == _localDshId;

  DshChatNodes? coldHistory(String? session) =>
      _readOnlyHistory?.session == session ? _readOnlyHistory?.nodes : null;

  Future<void>? prepareLocalChat() {
    final record = current;
    final session = record?.dshSession;
    final official = officialChat(session);
    bool opened(DshJson state) =>
        (state['facts'] as DshJson?)?['openState'] == 'open';
    if (session == null ||
        !canReadLocalHistory(record?.dshOrigin) ||
        coldHistory(session) != null ||
        (official != null &&
            (official.nodes.order.value.isNotEmpty ||
                opened(official.nodes.state.value)))) {
      return null;
    }
    final read =
        _localHistory.existing(session) ??
        (dshConnection == null ? _localHistory.read(session) : null);
    final ready = (dshConnection == null ? null : official)
        ?.waitFor(opened)
        .then<void>((_) {}, onError: (Object _) {});
    if (read == null) return ready;
    final disk = read.then((snapshot) async {
      if (snapshot == null) {
        await ready;
        return;
      }
      if (_disposed ||
          current?.id != record?.id ||
          current?.dshSession != session ||
          coldHistory(session) != null) {
        return;
      }
      final live = officialChat(session);
      if (live != null) {
        live.nodes.seedHistory(snapshot);
      } else {
        _readOnlyHistory = (
          session: session,
          nodes: DshChatNodes()..seedHistory(snapshot),
        );
        notifyListeners();
      }
      if (traceDsh) {
        debugPrintSynchronously('Relink/DSH initial chat page read from disk');
      }
    });
    return ready == null ? disk : Future.any([disk, ready]);
  }

  void _clearColdHistory() {
    _readOnlyHistory?.nodes.dispose();
    _readOnlyHistory = null;
  }

  Future<String> readTranscript(Conversation chat) async =>
      (await readHistory(chat)).transcript();

  Future<Conversation> readHistory(Conversation chat) {
    if (chat.dshOrigin == null) return SynchronousFuture(chat);
    if (chat.dshSession == null)
      return SynchronousFuture(chat.withMessages([]));
    return _readDshHistory(chat.dshSession, chat.dshOrigin, (_) => false, (
      nodes,
    ) {
      final groups = <String, List<Message>>{};
      final byRequest = <String, String>{};
      final byTurn = <int, String>{};
      final inputPositions = <String, int>{};
      final referencedBubbles = <String, Set<int>>{};
      for (final message in chat.messages) {
        final group = message.presentationGroup;
        if (group == null) continue;
        if (message.user) {
          final request = message.batch ?? message.id;
          final input = nodes.userInput(request);
          if (input == null) continue;
          byRequest[request] = group;
          if (input.processTurn case final turn?
              when message.companionGroup != null)
            byTurn[turn] = group;
          final position = inputPositions.update(
            request,
            (index) => index + 1,
            ifAbsent: () => 0,
          );
          final text = input.inputPart(message.inputPart ?? position);
          if (text != null) {
            (groups[group] ??= []).add(
              Message(
                message.id,
                text,
                user: true,
                sentAt: message.sentAt,
                batch: message.batch,
                richMessage: message.richMessage,
              ),
            );
          }
        } else if (message.processTurn case final turn?) {
          byTurn[turn] = group;
        } else {
          if (message.companionBubble case (:final step, :final index)) {
            (referencedBubbles[step] ??= {}).add(index);
          }
          final text = message.replyText(nodes);
          if (text == null) continue;
          (groups[group] ??= []).add(
            Message(
              message.id,
              text,
              user: false,
              sentAt: message.sentAt,
              voice: message.voice,
              stickerId: message.stickerId,
              richMessage: message.richMessage,
            ),
          );
        }
      }

      final messages = <Message>[];
      final rendered = <String>{};
      for (final key in nodes.order.value) {
        final row = nodes.row(key).value;
        if (row == null || !row.visible) continue;
        final group =
            byRequest[row.inputRequestId] ??
            (row.kind == 'user' ? null : byTurn[row.processTurn]);
        if (group != null) {
          if (rendered.add(group)) messages.addAll(groups[group] ?? const []);
          if (row.kind == 'assistant-step' && !row.live) {
            final shown = referencedBubbles[row.key] ?? const <int>{};
            for (final (index, text) in row.companionReplies.indexed) {
              if (richCardSelection(text) != null) continue;
              if (!shown.contains(index)) {
                messages.add(
                  Message(
                    '${row.key}:$index',
                    text,
                    user: false,
                    sentAt: row.messageTime,
                  ),
                );
              }
            }
          }
          continue;
        }
        final user = row.kind == 'user' || row.kind == 'steering';
        if (!user && row.kind != 'assistant-step') continue;
        final text = row.text.isNotEmpty || !user
            ? row.text
            : row.attachments.map((file) => file.name).join('、');
        if (text.isNotEmpty) {
          messages.add(
            Message(row.key, text, user: user, sentAt: row.messageTime),
          );
        }
      }
      return chat.withMessages(messages);
    });
  }

  String? cachedInboxPreview(Conversation chat, Message message) {
    if (message.richMessage case final rich?) return rich.summary;
    if (message.stickerId != null) return stickerPreview;
    final live = chat.inboxPreview;
    if (live?.messageId == message.id) return live?.text;
    final resolved = _resolvedInboxPreviews[chat.id];
    return resolved != null &&
            resolved.message == message.id &&
            resolved.session == chat.dshSession &&
            resolved.origin == chat.dshOrigin
        ? resolved.text
        : null;
  }

  Future<void>? prepareInbox(int rowCount) {
    final visible = _inboxNames(
      _customRoles.value.where((r) => r.isBuiltInAssistant || r.opening.trim().isNotEmpty)
          .map((r) => r.name),
    ).take(rowCount).toSet();
    final history = localDshEnabled ? _prepareHistory(visible) : null;
    final ready = <Future<void>>[];
    final missing = <ChatRole, Future<RolePhoto?>>{};
    for (final role in _customRoles.value) {
      if (!visible.contains(role.name) ||
          !role.canUseVideoPhoto ||
          role.clips.isEmpty)
        continue;
      final photo = _rolePhotos[role.name]?.value;
      if (photo == null) {
        final poster = portraitPoster(role);
        if (poster != null && _restoringPhotos.add(role))
          missing[role] = portraitPhoto(poster);
      } else if (photo.automatic) {
        if (photo.image case final image?) ready.add(warmPortrait(image));
      }
    }
    if (missing.isNotEmpty) ready.add(_restoreMissingPhotos(missing));
    if (ready.isEmpty) return history;
    // Slow video extraction on first upgrade must not hold up other rows.
    final photos = Future.wait(ready)
        .then<void>((_) {})
        .timeout(const Duration(milliseconds: 150), onTimeout: () {});
    if (history == null) return photos;
    return Future.wait([history, photos]).then<void>((_) {});
  }

  void ensurePortraitPhoto(ChatRole role) {
    if (cloudParent case final parent?) {
      parent.ensurePortraitPhoto(parent.role(role.name));
      return;
    }
    if (!role.canUseVideoPhoto ||
        _rolePhotos[role.name]?.value != null ||
        _restoringPhotos.contains(role))
      return;
    final poster = portraitPoster(role);
    if (poster == null) return;
    _restoringPhotos.add(role);
    unawaited(
      _restoreMissingPhotos({
        role: portraitPhoto(poster),
      }, warm: false).catchError((Object _) {}),
    );
  }

  // Existing video-only roles share one write. Recheck ownership after
  // decoding so a late frame cannot resurrect a deleted or replaced photo.
  Future<void> _restoreMissingPhotos(
    Map<ChatRole, Future<RolePhoto?>> missing, {
    bool warm = true,
  }) async {
    final photos = await Future.wait(
      missing.entries.map((entry) async {
        final photo = await entry.value;
        if (warm) {
          if (photo?.image case final image?) await warmPortrait(image);
        }
        return (entry.key, photo);
      }),
    );
    _restoringPhotos.removeAll(missing.keys);
    if (_disposed || _roleWrite != null || _deletingRole != null) return;
    var changed = false;
    for (final (role, photo) in photos) {
      if (photo == null || !identical(savedRole(role.name), role)) continue;
      final target = _rolePhotos.putIfAbsent(
        role.name,
        () => ValueNotifier(null),
      );
      if (target.value != null) continue;
      target.value = photo;
      changed = true;
    }
    if (changed) {
      await _persist({
        'rolePhotos': _encodeRolePictures(_rolePhotos),
      }, reportFailure: false);
    }
  }

  Future<void>? _prepareHistory(Iterable<String> visible) {
    final reads = [
      for (final record in visible.map(_entryForRole).whereType<Conversation>())
        if (record.assistantPreview case final message?
            when canReadLocalHistory(record.dshOrigin) &&
                record.dshSession != null &&
                (message.companionBubble != null || message.dshReply != null) &&
                cachedInboxPreview(record, message) == null)
          resolveInboxPreview(
            record.id,
            record.dshSession,
            record.dshOrigin,
            message,
          ),
    ];
    if (reads.isEmpty) return null;
    final timer = traceDsh ? (Stopwatch()..start()) : null;
    return Future.wait(reads).then((results) {
      if (timer != null) {
        debugPrintSynchronously(
          'Relink/DSH initial inbox ready in ${timer.elapsedMilliseconds} ms '
          '(${results.whereType<String>().length}/${reads.length} previews)',
        );
      }
    });
  }

  Future<String?> resolveInboxPreview(
    String id,
    String? session,
    String? origin,
    Message message,
  ) {
    _indexRoleHistory();
    if (_conversationById[id] case final current?) {
      if (cachedInboxPreview(current, message) case final preview?) {
        return SynchronousFuture(preview);
      }
    }
    final useDisk =
        canReadLocalHistory(origin) &&
        dshStatus.value != DshHostStatus.connected;
    final key = (id, session, origin, message.id, useDisk);
    return _inboxPreviewReads.putIfAbsent(key, () async {
      try {
        String? text;
        if (useDisk && session != null) {
          final snapshot = await _localHistory.read(session);
          if (snapshot != null && !_disposed) {
            final nodes = DshChatNodes()..seedHistory(snapshot);
            try {
              text = message.replyText(nodes);
            } finally {
              nodes.dispose();
            }
          }
        } else {
          text = await readCompanionPreview(session, origin, message);
        }
        if (text == null || _disposed || _deleting.contains(id)) return null;
        _indexRoleHistory();
        final current = _conversationById[id];
        if (current == null ||
            current.dshSession != session ||
            current.dshOrigin != origin ||
            current.assistantPreview?.id != message.id) {
          return null;
        }
        final existing = cachedInboxPreview(current, message);
        if (existing != null) return existing;
        final preview = companionInboxPreview(text);
        _resolvedInboxPreviews[id] = (
          message: message.id,
          session: session,
          origin: origin,
          text: preview,
        );
        return preview;
      } finally {
        _inboxPreviewReads.remove(key);
      }
    });
  }

  Future<String?> readCompanionPreview(
    String? session,
    String? origin,
    Message message,
  ) async {
    if (message.voice case final voice?) return voice.transcript;
    try {
      final replies = await _readCompanionReplies([message], session, origin);
      return replies[message.id];
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _readCompanionReplies(
    List<Message> references,
    String? session,
    String? origin,
  ) {
    final replies = <String, String>{};
    return _readDshHistory(
      session,
      origin,
      (nodes) {
        references.removeWhere((message) {
          final text = message.replyText(nodes);
          if (text == null) return false;
          replies[message.id] = text;
          return true;
        });
        return references.isEmpty;
      },
      (_) {
        if (references.isNotEmpty) {
          throw const DshRemoteError('history', '暂时无法读取完整对话');
        }
        return replies;
      },
    );
  }

  Future<T> _readDshHistory<T>(
    String? session,
    String? origin,
    bool Function(DshChatNodes) enough,
    T Function(DshChatNodes) read,
  ) async {
    final remote = _remote;
    const unavailable = DshRemoteError('history', '暂时无法读取完整对话');
    if (remote == null || session == null || origin != dshOrigin) {
      throw unavailable;
    }
    final watching = officialChat(session);
    final official = watching ?? (DshChat(remote, session)..start());
    final nodes = official.nodes;
    const timeout = Duration(seconds: 15);
    try {
      await official
          .waitFor(
            (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
          )
          .timeout(timeout);
      while (!enough(nodes) &&
          (nodes.state.value['facts'] as DshJson?)?['hasMore'] == true) {
        await official.older();
      }
      return read(nodes);
    } finally {
      if (watching == null) official.dispose();
    }
  }

  DshChat _watchDsh(
    DshRemote remote,
    String session, {
    bool prepareDraft = false,
  }) => _dshChats.putIfAbsent(session, () {
    final history = _managedConnection ? coldHistory(session) : null;
    if (history != null) _readOnlyHistory = null;
    return DshChat(
        remote,
        session,
        history: history,
        hostGeneration: _managedConnection ? _hostGeneration : null,
      )
      ..readCreator = _managedConnection ? readCreator : null
      ..start(prepareDraft: prepareDraft);
  });

  Future<void> _confirmDshInput(
    String conversationId,
    DshChat official,
    List<Message> inputs,
  ) async {
    final request = inputs.first.id;
    final key = (official, request);
    if (!_inputConfirmations.add(key)) return;
    try {
      final row = await official.waitForInput(request);
      final companion = inputs.first.companionGroup != null;
      final parts = {
        for (final (index, message) in inputs.indexed)
          message.id: companion ? index : 0,
      };
      if (companion &&
          inputs.indexed.any(
            (entry) =>
                entry.$2.inputPart == null &&
                row.inputPart(entry.$1) != entry.$2.text,
          )) {
        return;
      }
      if (!await official.remote.confirmChatInput(official.sessionId)) return;
      if (_disposed || !identical(_remote, official.remote)) return;
      final record = conversations
          .where((chat) => chat.id == conversationId)
          .firstOrNull;
      if (record == null || record.dshSession != official.sessionId) return;
      if (!record.messages.any(
        (message) => parts.containsKey(message.id) && message.inputPart == null,
      ))
        return;
      _replace(
        record
            .withRecord(
              dshTitle:
                  record.dshTitle ??
                  switch (row.inputPart(0)) {
                    final String text when text.isNotEmpty =>
                      companionInboxPreview(text),
                    _ => null,
                  },
            )
            .withMessages([
              for (final message in record.messages)
                if (parts[message.id] case final part?
                    when message.inputPart == null)
                  message.withDelivery(
                    message.batch,
                    pending: companion && message.pending,
                    confirmedPart: part,
                  )
                else
                  message,
            ]),
      );
      _saveChats();
    } catch (_) {
      // The outbox still owns the text until the DSH durability barrier succeeds.
    } finally {
      _inputConfirmations.remove(key);
    }
  }

  void _watchCurrent() {
    final remote = _remote;
    if (remote == null) return;
    final record = current;
    if (record == null || record.dshOrigin != dshOrigin) return;
    if (record.dshSession case final session?) {
      final official = _watchDsh(remote, session);
      final batches = <String, List<Message>>{};
      for (final input in record.messages) {
        if (!input.user ||
            input.inputPart != null ||
            !input.pending && input.batch == null)
          continue;
        (batches[input.batch ?? input.id] ??= []).add(input);
      }
      for (final batch in batches.values) {
        unawaited(_confirmDshInput(record.id, official, batch));
      }
    }
    if (_reply?.conversation != record.id &&
        !_companionQueues.containsKey(record.id)) {
      final pending = record.messages
          .where(
            (message) =>
                message.pending &&
                message.companionGroup != null &&
                !record.failures.containsKey(message.batch),
          )
          .toList();
      if (pending.isNotEmpty) {
        final queue = _companionQueues.putIfAbsent(
          record.id,
          () => CompanionQueue(_drainCompanion),
        );
        queue.restore(pending.map((message) => message.id));
        scheduleMicrotask(_drainCompanion);
      }
    }
  }

  void _disposeDshChats() {
    for (final chat in _dshChats.values) {
      chat.dispose();
    }
    _dshChats.clear();
  }

  void open(String id) {
    if (id.isEmpty) {
      newConversation(activeRole);
      return;
    }
    if (id == _openId) {
      if (!_workDrafts.containsKey(id)) restoreInboxEntry(activeRole);
      return;
    }
    final draft = _workDrafts[id];
    if (draft == null) _indexRoleHistory();
    final conversation = draft?.record ?? _conversationById[id];
    if (conversation == null || _deleting.contains(id)) return;
    _clearColdHistory();
    _draftModelSelection = null;
    _draftModelParameters = const {};
    _draftPermission = null;
    _openId = id;
    if (draft != null) _rememberMode(conversation.role, true, id);
    final preferred = draft == null ? _rememberChat(conversation) : null;
    _notice = null;
    _persist({
      'open': id,
      if (preferred != null) 'preferredChatByRole': preferred,
    });
    _watchCurrent();
    notifyListeners();
  }

  void newConversation(String role, {bool work = false}) {
    if (_deletingRole == role) return;
    if (work) {
      open(startWork(role, defaultFolderFor(role)));
      return;
    }
    if (_openId.isEmpty &&
        _draftRole == role &&
        _notice == null &&
        work == workMode)
      return;
    _rememberMode(role, work, '');
    _clearColdHistory();
    _draftModelSelection = null;
    _draftModelParameters = const {};
    _draftPermission = null;
    _openId = '';
    _draftRole = role;
    _notice = null;
    _persist({'open': '', 'draftRole': role});
    notifyListeners();
  }

  void rename(String id, String name) {
    final chat = conversations.where((chat) => chat.id == id).firstOrNull;
    final title = name.trim();
    if (chat == null || title.isEmpty || title == chat.title) return;
    _replace(chat.withRecord(label: title));
    _saveChats();
    notifyListeners();
  }

  void selectChatModel(DshModelSelection? selection) {
    if (_reply != null || _rewritingDsh || selection == modelSelection) return;
    final record = current;
    if (record == null) {
      _draftModelSelection = selection;
    } else {
      _saveSettingsFor(
        record.withRecord(
          modelSelection: selection,
          clearModelSelection: selection == null,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> chooseChatModel(
    DshRemote remote,
    DshModelSelection selection,
  ) async {
    final record = current;
    final role = activeRole;
    bool stillCurrent() =>
        !_disposed &&
        identical(remote, dshConnection) &&
        _openId == (record?.id ?? '') &&
        activeRole == role;

    if (!stillCurrent() || (record != null && record.dshOrigin != dshOrigin)) {
      throw const DshRemoteError('model/connection', '此对话的 DSH 服务当前不可用');
    }
    if (_reply != null ||
        _rewritingDsh ||
        _changingPermission ||
        _changingModel ||
        _deleting.contains(record?.id) ||
        _deletingRole == role) {
      throw const DshRemoteError('model/busy', '当前操作结束后可切换模型');
    }
    if (needsWorkFolder(record))
      throw const DshRemoteError('workspace_changed', '请先选择工作区');
    _changingModel = true;
    try {
      var session = record?.dshSession;
      if (session == null) {
        final workspace = WorkspaceLocation.decode(
          record?.dshWorkspace ?? _residenceFor(role),
        );
        final owner = roleIdFor(role, bindStore: true);
        final cwd = record?.workId != null
            ? await _workDirectory(remote, owner, workspace)
            : await _workspacePath(workspace);
        if (!stillCurrent()) return;
        final reservation = _reserveDshDraft(
          remote,
          cwd,
          owner,
          workId: record?.workId,
        );
        session = await reservation;
        if (!stillCurrent()) return;
        if (session == null) {
          if (identical(_preparedDshDraft?.session, reservation)) {
            _preparedDshDraft = null;
          }
          throw const DshRemoteError('model/session', '未能打开 DSH 对话');
        }
      }
      await remote.selectSessionModel(session, selection);
      if (stillCurrent()) selectChatModel(selection);
      await remote.confirmDefaultModel(selection);
    } finally {
      _changingModel = false;
    }
  }

  Map<String, Object?> modelParametersFor(ModelRoute route) {
    final entries = _openId.isEmpty
        ? _draftModelParameters
        : current?.modelParameters;
    return entries?[jsonEncode([route.$1, route.$2])] ?? const {};
  }

  void saveChatModelParameters(ModelRoute route, Map<String, Object?> values) {
    if (_reply != null || _rewritingDsh) return;
    final record = current;
    final entries = {...record?.modelParameters ?? _draftModelParameters};
    final key = jsonEncode([route.$1, route.$2]);
    if (mapEquals(entries[key] ?? const {}, values)) return;
    if (values.isEmpty) {
      entries.remove(key);
    } else {
      entries[key] = Map.unmodifiable(values);
    }
    if (record == null) {
      _draftModelParameters = entries;
    } else {
      _saveSettingsFor(record.withRecord(modelParameters: entries));
    }
  }

  void togglePin(String id) {
    final chat = conversations.where((chat) => chat.id == id).firstOrNull;
    if (chat == null) return;
    _replace(chat.withRecord(pinned: !chat.pinned));
    _saveChats();
    notifyListeners();
  }

  Future<void> startLocalDsh() async {
    if (localDshEnabled && !_disposed && dshConnection == null) {
      await recoverLocalDsh(_service.value == LocalService.idle
          ? LocalAction.start : LocalAction.retry);
    }
  }

  Future<void> _signalPreparation(String? role) async {
    try {
      await _platform.invokeMethod<void>(
        'dshPreparing',
        role == null ? null : {'name': role, 'id': existingRoleId(role)},
      );
    } on MissingPluginException {
      return;
    } on PlatformException catch (error) {
      debugPrint('Relink/DSH foreground: ${error.code}');
    }
  }

  // Cover only the gap from user intent through prompt acceptance. Agent
  // lifecycle events own generation, even if Flutter stops receiving frames.
  VoidCallback _beginDshPreparation(String role) {
    if (!_managedConnection || _disposed) return () {};
    if (_dshPreparing++ == 0) {
      unawaited(_signalPreparation(role));
      if (_dshInBackground) _remote?.resumePolling();
    }
    var done = false;
    return () {
      if (done || _disposed) return;
      done = true;
      if (--_dshPreparing != 0) return;
      unawaited(_signalPreparation(null));
      if (_dshInBackground) _remote?.pausePolling();
    };
  }

  void pauseDshPolling() {
    if (_disposed) return;
    _dshInBackground = true;
    if (_dshPreparing == 0) _remote?.pausePolling();
  }

  Future<void> resumeDshPolling() async {
    if (_disposed || !_dshInBackground) return;
    _dshInBackground = false;
    if (traceDsh) debugPrintSynchronously('Relink/DSH_RESUME foreground');
    if (_service.value.busy) return;
    if (_service.value.failed && _remoteIsLocal) {
      if (_service.value == LocalService.storage) await startLocalDsh();
      return;
    }
    final remote = _remote;
    if (remote == null) {
      await startLocalDsh();
      return;
    }
    if (!_managedConnection) {
      remote.resumePolling();
      return;
    }
    await _checkLocalHost(remote);
  }

  Future<void> localDshExited() async {
    if (_disposed || _dshInBackground) return;
    if (_service.value.busy) {
      _exitWhileConnecting = true;
      return;
    }
    final remote = localDshConnection;
    if (remote != null) await _checkLocalHost(remote);
  }

  Future<void> _checkLocalHost(DshRemote remote) async {
    if (_resumingDsh || _service.value.busy || _connecting) return;
    _resumingDsh = true;
    bool dead = false;
    try {
      dead = await _platform.invokeMethod<bool>('localDshAlive') == false;
    } on PlatformException catch (error) {
      debugPrint('Relink/DSH health: ${error.code}');
    } on MissingPluginException {
      return;
    } finally {
      _resumingDsh = false;
      if (!dead && !_dshInBackground && !_disposed && identical(remote, _remote)) {
        remote.resumePolling();
      }
    }
    if (dead && !_disposed && identical(remote, _remote)) {
      // A host that repeatedly dies just after sending its invitation must
      // not trigger an unattended restart loop (dsh_resume_test).
      if ((_lastAutomaticRestart?.elapsed.inSeconds ?? 30) < 30) {
        remote.pausePolling();
        _hostGeneration.value++;
        _preparedDshDraft = null;
        _dshStatus.value = DshHostStatus.failed;
        _service.value = LocalService.disconnected;
        return;
      }
      _lastAutomaticRestart = Stopwatch()..start();
      await recoverLocalDsh(LocalAction.reconnect);
    }
  }

  Future<void> connectDsh(String link) =>
      _connectDsh(() async => Uri.parse(link.trim()));

  Future<void> _connectDsh(
    Future<Uri> Function() invite, {
    _LocalAttempt? attempt,
  }) async {
    final managed = attempt != null;
    if (_connecting ||
        _resumingDsh ||
        _reply != null ||
        _rewritingDsh ||
        _deleting.isNotEmpty ||
        _deletingRole != null) {
      throw const DshRemoteError('busy', '等当前操作结束后再连接');
    }
    _connecting = true;
    _dshStatus.value = DshHostStatus.starting;
    DshRemote? candidate;
    try {
      candidate = await DshRemote.connect(await invite());
      attempt?.stage = 'sessions';
      final sessions = await candidate.listSessions();
      if (_disposed || _reply != null) {
        throw const DshRemoteError('busy', '等当前操作结束后再连接');
      }
      _remote?.close();
      _disposeDshChats();
      _preparedDshDraft = null;
      _draftPermission = null;
      _remote = candidate;
      unawaited(candidate.loadReaders());
      if (_dshInBackground) candidate.pausePolling();
      _managedConnection = managed;
      if (!managed) _service.value = LocalService.idle;
      candidate = null;
      _notice = null;
      final titles = {
        for (final session in sessions)
          if (session case {
            'sessionId': final String id,
            'projections': {'values': {'title': final String title}},
          } when title.isNotEmpty)
            id: title,
      };
      if (titles.isNotEmpty) {
        _conversations.value = List.unmodifiable([
          for (final conversation in conversations)
            if (titles[conversation.dshSession] case final title?
                when conversation.dshOrigin == dshOrigin &&
                    title != conversation.dshTitle)
              conversation.withRecord(dshTitle: title)
            else
              conversation,
        ]);
      }
      _watchCurrent();
      _dshStatus.value = DshHostStatus.connected;
      notifyListeners();
    } catch (_) {
      if (!_disposed)
        _dshStatus.value = _remote == null
            ? DshHostStatus.failed
            : DshHostStatus.connected;
      rethrow;
    } finally {
      candidate?.close();
      _connecting = false;
    }
  }

  void disconnectDsh() {
    if (_reply != null ||
        _rewritingDsh ||
        _connecting ||
        _resumingDsh ||
        _deleting.isNotEmpty ||
        _deletingRole != null)
      return;
    _remote?.close();
    _disposeDshChats();
    _preparedDshDraft = null;
    _draftPermission = null;
    _remote = null;
    _managedConnection = false;
    _localHistory.clearCompleted();
    _service.value = LocalService.idle;
    _dshStatus.value = DshHostStatus.idle;
    notifyListeners();
  }

  void prepareDshDraft(String text) {
    final remote = dshConnection;
    // Draft listeners also run on selection/composition changes. Reserve one
    // session per role, without rescanning subsequent text (dsh_resume_test).
    if (remote == null ||
        !_managedConnection ||
        _disposed ||
        _reply != null ||
        _openId.isNotEmpty ||
        workMode ||
        _deletingRole == _draftRole ||
        _preparedDshDraft != null &&
            _preparedDshDraft!.workId == null &&
            _preparedDshDraft!.roleId == _roleIds[_draftRole]) {
      return;
    }
    final directoryInputs = (_draftRole, _customRoles.value);
    if (_checkedDraftDirectory != directoryInputs) {
      _checkedDraftDirectory = directoryInputs;
      _draftUsesDefaultDirectory = _residenceFor(_draftRole) == null;
    }
    if (!_draftUsesDefaultDirectory || text.trim().isEmpty) return;
    final owner = _roleOrigins[_roleIds[_draftRole]];
    if (owner != null && owner != dshOrigin) return;
    unawaited(
      _reserveDshDraft(remote, null, roleIdFor(_draftRole, bindStore: true)),
    );
  }

  String? _relinkPreset(DshRemote host, String? workId) =>
      cloudOrigin != null || identical(host, localDshConnection)
      ? (workId == null ? 'relink-chat' : 'relink-create')
      : null;

  Future<String?> _reserveDshDraft(
    DshRemote remote,
    String? directory,
    String roleId, {
    String? workId,
  }) {
    final prepared = _preparedDshDraft;
    if (prepared != null &&
        identical(prepared.host, remote) &&
        prepared.roleId == roleId &&
        prepared.workId == workId &&
        prepared.directory == directory) {
      return prepared.session;
    }
    final local = _managedConnection && directory == null;
    final id = local ? _roleDrafts[roleId] ?? _id() : _id();
    if (local && !_roleDrafts.containsKey(roleId)) {
      _preparedDshPermissionRevision = remote.permissionDefaultsRevision;
      _roleDrafts[roleId] = id;
      _persist({'roleDrafts': jsonEncode(_roleDrafts)});
    } else {
      _preparedDshPermissionRevision = null;
    }
    final session = _prepareDshSession(remote, id, directory, roleId, workId);
    _preparedDshDraft = (
      host: remote,
      workId: workId,
      directory: directory,
      roleId: roleId,
      id: id,
      session: session,
    );
    return session;
  }

  Future<String?> _prepareDshSession(
    DshRemote remote,
    String draftId,
    String? directory,
    String roleId,
    String? workId,
  ) async {
    final clock = traceDsh ? (Stopwatch()..start()) : null;
    try {
      final session = await remote.createSession(
        agentPreset: _relinkPreset(remote, workId),
        cwd: directory,
        reuseBlank: draftId,
        roleId: roleId,
      );
      if (clock != null) {
        debugPrint(
          'Relink/DSH_OPEN prepare_create_us=${clock.elapsedMicroseconds}',
        );
      }
      if (identical(dshConnection, remote) &&
          !_disposed &&
          _preparedDshDraft?.id == draftId) {
        if (_roleDrafts[roleId] == draftId && session != draftId) {
          _roleDrafts[roleId] = session;
          _persist({'roleDrafts': jsonEncode(_roleDrafts)});
        }
        // The first draft and the sent conversation share this subscription.
        // Repeated editing never starts another watch or republishes the UI.
        _watchDsh(remote, session, prepareDraft: true);
      }
      return session;
    } catch (error) {
      // Creation on send can retry the same blank reservation if interrupted.
      if (clock != null) {
        debugPrint('Relink/DSH_OPEN prepare_failed=${error.runtimeType}');
      }
      return null;
    }
  }

  Future<void> setLanguage(AppLanguage next) async {
    final previous=_language.value;
    if(next==previous)return;
    _language.value=next;
    try{
      await _persist({'language':next.name});
    }catch(_){
      if(!_disposed && _language.value==next)_language.value=previous;
      rethrow;
    }
  }

  Future<void> setAppearance(Appearance appearance) async {
    final original = _appearance.value;
    if (appearance == original) return;
    _appearance.value = appearance;
    final saved = _persist({'theme': appearance.storageKey});
    notifyListeners();
    try {
      await saved;
    } catch (_) {
      if (!_disposed && _appearance.value == appearance) {
        _appearance.value = original;
        notifyListeners();
      }
      rethrow;
    }
  }

  bool send(String text, {bool Function()? hasDraft}) =>
      _send(text, hasDraft: hasDraft);

  bool sendInteractiveCard(
    RichMessage card,
    String prompt, {
    bool Function()? hasDraft,
  }) => _send(prompt, card: card, hasDraft: hasDraft);

  bool _send(String text, {bool Function()? hasDraft, RichMessage? card}) {
    final prompt = text.trim();
    final opened = current;
    if (needsWorkFolder(opened)) return false;
    final companion = acceptsCompanionInput(replyModeForRole(activeRole));
    final active = _reply;
    if (active != null && active.canSteer) {
      if (prompt.isEmpty || !_canSteer(opened, active)) return false;
      final input = Message(
        _id(),
        prompt,
        user: true,
        sentAt: DateTime.now().toUtc(),
        richMessage: card,
        pending: true,
      );
      _appendSteer(opened!, input);
      _steer(active, input);
      return true;
    }
    if (prompt.isEmpty ||
        (card != null &&
            (dshConnection == null ||
                opened != null && opened.dshOrigin == null)) ||
        (_reply != null &&
            (!companion ||
                _reply!.conversation != opened?.id ||
                _reply!.companionInputs == null)) ||
        _rewritingDsh ||
        _changingPermission ||
        _changingModel)
      return false;
    if (opened != null && _deleting.contains(opened.id)) return false;
    if (opened == null && _draftRole == _deletingRole) return false;
    if (cloudOrigin != null && dshConnection == null) {
      _actionError('云主机未连接，请重新连接后再发送');
      return false;
    }
    if (dshConnection == null &&
        localDshEnabled &&
        (opened == null || opened.dshOrigin == _localDshId)) {
      _actionError(
        _dshStatus.value == DshHostStatus.failed
            ? '请到「设置 → 本机服务」处理，草稿会保留'
            : '服务正在启动，草稿会保留',
      );
      notifyListeners();
      return false;
    }
    final chat =
        opened ??
        Conversation(
          _id(),
          _draftRole,
          [if (roleOpening(role(_draftRole)) case final greeting?) greeting],
          dshOrigin: dshOrigin,
          modelSelection: _draftModelSelection,
          modelParameters: _draftModelParameters,
          pendingPermission: _draftPermission,
        );
    if (chat.dshOrigin != null && chat.dshOrigin != dshOrigin) {
      _actionError('这段对话的服务暂不可用，草稿会保留');
      notifyListeners();
      return false;
    }
    if (traceDsh && chat.dshOrigin != null) {
      developer.Timeline.instantSync('Relink/DSH send tap');
    }
    _notice = null;
    _draftModelSelection = null;
    _draftModelParameters = const {};
    _draftPermission = null;
    _acceptDraft(chat, newChat: opened == null);
    _openId = chat.id;
    final preferred = _rememberChat(chat);
    _persist({
      'open': _openId,
      if (preferred != null) 'preferredChatByRole': preferred,
    });
    _submitChat(chat, prompt, companion, _id(), card: card, hasDraft: hasDraft);
    return true;
  }

  void _submitChat(Conversation chat, String prompt, bool companion, String inputId,
      {RichMessage? card, bool Function()? hasDraft}) {
    final sentAt = DateTime.now().toUtc();
    if (companion) {
      final previousGroup = chat.messages.lastOrNull?.companionGroup;
      final group =
          previousGroup == null || Message.isAssistantMediaGroup(previousGroup)
          ? _id()
          : previousGroup;
      final message = Message(
        inputId,
        prompt,
        user: true,
        sentAt: sentAt,
        companionGroup: group,
        richMessage: card,
        pending: true,
      );
      _appendCompanion(chat, message);
      final queue = _companionQueues.putIfAbsent(
        chat.id,
        () => CompanionQueue(_drainCompanion),
      );
      queue.add(
        message.id,
        () => _openId == chat.id && hasDraft?.call() == true,
        beginWait: () => _beginDshPreparation(chat.role),
      );
      notifyListeners();
      return;
    }
    _generate(
      chat
          .withMessages([
            ...chat.messages,
            Message(
              inputId,
              prompt,
              user: true,
              sentAt: sentAt,
              richMessage: card,
              pending: chat.dshOrigin != null,
            ),
          ])
          .withRecord(updatedAt: sentAt),
    );
  }

  ReplyMode replyModeForRole(String role) =>
      _roleReplyModes.value[role] ?? ReplyMode.assistant;

  bool acceptsCompanionInput(ReplyMode mode) {
    final record = current;
    return dshConnection != null &&
        (record == null || record.dshOrigin != null) &&
        (mode == ReplyMode.companion ||
            _companionQueues.containsKey(record?.id) ||
            _reply?.isCompanion == true && _reply?.conversation == record?.id);
  }

  bool companionReplyQueuedFor(Conversation? chat) =>
      chat != null &&
      chat.dshOrigin != null &&
      chat.dshOrigin == dshOrigin &&
      _companionQueues[chat.id]?.awaitingReply == true;

  void companionDraftCleared() => _companionQueues[_openId]?.draftCleared();

  void _appendCompanion(Conversation chat, Message message) =>
      _appendCompanionMessages(chat, [message]);

  Future<void> deleteVoiceMessage(String conversation, String messageId) async {
    final record = conversations
        .where((chat) => chat.id == conversation)
        .firstOrNull;
    final original = record?.messages
        .where((message) => message.id == messageId)
        .firstOrNull;
    final voice = original?.voice;
    if (record == null || original == null || voice == null || voice.hidden)
      return;
    final hidden = Message(
      original.id,
      '',
      user: original.user,
      sentAt: original.sentAt,
      companionGroup: original.companionGroup,
      batch: original.batch,
      companionBubble: original.companionBubble,
      voice: const VoiceMessage('', hidden: true),
    );
    _replace(
      record.withMessages([
        for (final message in record.messages)
          identical(message, original) ? hidden : message,
      ]),
    );
    final saved = Completer<void>();
    _pendingChatSaves.add(saved);
    _saveChats();
    try {
      await saved.future;
      if (voice.clip case final clip?) await voiceOutput.removeClip(clip);
    } catch (_) {
      final current = conversations
          .where((chat) => chat.id == conversation)
          .firstOrNull;
      if (current != null && !_disposed) {
        _replace(
          current.withMessages([
            for (final message in current.messages)
              identical(message, hidden) ? original : message,
          ]),
        );
      }
      rethrow;
    }
  }

  void _appendCompanionMessages(
    Conversation chat,
    List<Message> messages, {
    String? preview,
  }) {
    final latest = messages.last;
    _replace(
      chat
          .withMessages(
            [...chat.messages, ...messages],
            inboxPreview: preview == null
                ? null
                : (messageId: latest.id, text: preview),
          )
          .withRecord(updatedAt: latest.sentAt),
    );
    _saveChats();
  }

  void _drainCompanion() {
    if (_disposed || _reply != null || _rewritingDsh) return;
    final remote = dshConnection;
    if (remote == null) return;
    final ready = _companionQueues.entries
        .where((entry) => entry.value.ready && !_deleting.contains(entry.key))
        .firstOrNull;
    if (ready == null) return;
    final chat = conversations
        .where((record) => record.id == ready.key)
        .firstOrNull;
    if (chat == null) {
      _companionQueues.remove(ready.key)?.dispose();
      scheduleMicrotask(_drainCompanion);
      return;
    }
    if (chat.dshOrigin != dshOrigin) return;
    final ids = ready.value.pending.toSet();
    _companionQueues.remove(ready.key)?.dispose();
    final pending = chat.messages
        .where((message) => ids.contains(message.id))
        .toList();
    if (pending.isEmpty) return;
    final restoredBatch = pending.first.batch;
    final inputs = pending
        .where((message) => message.batch == restoredBatch)
        .toList();
    if (inputs.length != pending.length) {
      _companionQueues[chat.id] = CompanionQueue(_drainCompanion)
        ..restore(
          pending
              .where((message) => message.batch != restoredBatch)
              .map((message) => message.id),
        );
    }
    final sending = inputs.map((message) => message.id).toSet();
    final batch = inputs.first.id;
    _replace(
      chat.withMessages([
        for (final message in chat.messages)
          if (sending.contains(message.id))
            message.withDelivery(batch, pending: true)
          else
            message,
      ]),
    );
    _saveChats();
    final reply = ActiveReply(chat.id, _id())..inputId = batch..companionInputs = inputs;
    final run = _DshRun(remote, null);
    reply._dsh = run;
    _reply = reply;
    notifyListeners();
    unawaited(_runDsh(chat, reply, run));
  }

  bool _canSteer(Conversation? chat, ActiveReply active) =>
      !_disposed &&
      !_connecting &&
      !_rewritingDsh &&
      !_changingPermission &&
      !_changingModel &&
      active.canSteer &&
      chat != null &&
      chat.id == active.conversation &&
      !_deleting.contains(chat.id) &&
      chat.dshOrigin == dshOrigin &&
      identical(dshConnection, active._dsh!.remote);

  void _appendSteer(Conversation record, Message input) {
    _replace(
      record
          .withMessages([...record.messages, input])
          .withRecord(updatedAt: input.sentAt),
    );
    _saveChats();
  }

  Future<bool> _steer(
    ActiveReply active,
    Message input, {
    List<ChatAttachment> files = const [],
  }) {
    final run = active._dsh!;
    final previous = run.steering;
    Future<bool> submit() async {
      try {
        // Serialize only user submissions. A live text delta never triggers
        // a resend, model selection, or a second turn observer.
        bool live() => !_disposed && _reply == active && !run.stopping;
        if (previous != null) await previous;
        if (!live()) throw StateError('回复已停止');
        await (run.submission ??
            (run.waitingForStart ??= Completer<void>()).future);
        if (!live()) throw StateError('回复已停止');
        final official = run.chat!;
        final session = official.sessionId;
        if (files.isNotEmpty) {
          _attachmentSession = session;
          official.nodes.outgoingAttachment = _attachmentInput?.input;
        }
        final receipts = <String>[];
        for (final file in files) {
          receipts.add(await run.remote.uploadAttachment(session, file));
          if (!live()) throw StateError('回复已停止');
        }
        Future<void> send() {
          final prompt = run.remote.sendChat(
            session,
            input.text,
            requestId: input.id,
            receipts: receipts,
            steer: true,
          );
          // Stop must not overtake an in-flight prompt and wake the agent
          // after cancellation. Uploading a file does not block stop.
          run.submission = prompt.catchError((Object _) {});
          return prompt;
        }

        try {
          await send();
        } catch (error) {
          if (!live() || !isDshTransportError(error)) rethrow;
          await send();
        }
        run.steered.add(input);
        if (_disposed) return true;
        if (files.isNotEmpty) {
          final record = conversations
              .where((record) => record.id == active.conversation)
              .firstOrNull;
          if (record != null) _appendSteer(record, input);
        }
        return true;
      } catch (error) {
        if (files.isNotEmpty) rethrow;
        _setFailure(
          active.conversation,
          input.id,
          ReplyFailure.parse('$error'),
        );
        return false;
      }
    }

    final result = submit();
    run.steering = files.isEmpty
        ? result
        : result.catchError((Object _) => false);
    return result;
  }

  Future<bool> sendAttachments(
    String text,
    List<ChatAttachment> files, {
    VoidCallback? onQueued,
  }) => _sendAttachments(text, files, onQueued: onQueued);

  Future<bool> _sendAttachments(
    String text,
    List<ChatAttachment> files, {
    VoidCallback? onQueued,
    Conversation? target,
    String? spaceInput,
    bool Function()? valid,
  }) async {
    final remote = dshConnection;
    final opened = target ?? current;
    final ongoing = _reply;
    if (_disposed ||
        ongoing != null && !_canSteer(opened, ongoing) ||
        _rewritingDsh ||
        _changingPermission ||
        _changingModel ||
        _connecting ||
        needsWorkFolder(opened) ||
        files.isEmpty ||
        (opened != null &&
            (_deleting.contains(opened.id) || opened.dshOrigin != dshOrigin))) {
      return false;
    }
    if (remote == null || (opened != null && opened.dshOrigin == null)) {
      _actionError('请在连接恢复后重新发送附件');
      notifyListeners();
      return false;
    }
    final role = opened?.role ?? _draftRole;
    if (opened == null && role == _deletingRole) return false;
    final record =
        opened ??
        Conversation(
          _id(),
          role,
          [if (roleOpening(this.role(role)) case final greeting?) greeting],
          dshOrigin: dshOrigin,
          modelSelection: _draftModelSelection,
          modelParameters: _draftModelParameters,
          pendingPermission: _draftPermission,
        );
    bool stillHere() =>
        !_disposed &&
        identical(_remote, remote) &&
        (target != null
            ? valid!() && identical(target, _spaceRecord(target.id))
            : opened == null
            ? _openId.isEmpty && _draftRole == role
            : _openId == opened.id);

    final requestId = spaceInput ?? _id();
    final prompt = text.trim();
    final sentAt = DateTime.now().toUtc();
    final optimistic = (
      input: (id: requestId, text: prompt, time: sentAt),
      conversationId: record.id,
      draftRole: opened == null ? role : null,
      files: files,
    );
    final previousInput = _attachmentInput;
    final previousSession = _attachmentSession;
    _attachmentInput = optimistic;
    _submittingAttachment = true;
    _rewritingDsh = true;
    _notice = null;
    onQueued?.call();
    notifyListeners();
    var accepted = false;
    final elapsed = Stopwatch()..start();
    var stage = 'attachmentPrepare';
    final submitted = _beginDshPreparation(role);
    try {
      if (ongoing != null) {
        stage = 'attachmentUpload';
        accepted = await _steer(
          ongoing,
          Message(requestId, prompt, user: true, sentAt: sentAt, pending: true),
          files: files,
        );
        return accepted;
      }
      final roleId = roleIdFor(role, bindStore: true);
      final identity = _roleContext(role, work: record.workId != null);
      final extra = record.workId == null
          ? const <WorkspaceLocation>[]
          : await _prepareExtra(record, identity);
      final localDraft = opened == null && _managedConnection;
      final binding = record.dshSession == null
          ? record.dshWorkspace ?? _residenceFor(role)
          : record.dshWorkspace;
      final workspace = WorkspaceLocation.decode(binding);
      final directory = record.workId != null
          ? await _workDirectory(remote, roleId, workspace)
          : workspace?.uri == null
          ? workspace?.path
          : await _workspacePath(workspace);
      if (record.workId != null) identity['workRoot'] = directory!;
      final prepared = _preparedDshDraft;
      final reserved =
          target == null &&
          record.dshSession == null &&
          prepared != null &&
          identical(prepared.host, remote) &&
          prepared.workId == record.workId &&
          prepared.roleId == roleId &&
          prepared.directory == directory;
      final reuseDefaultDraft = localDraft && directory == null;
      final session =
          record.dshSession ??
          (reserved ? await prepared.session : null) ??
          await remote.createSession(
            agentPreset: _relinkPreset(remote, record.workId),
            cwd: directory,
            roleId: roleId,
            reuseBlank: reuseDefaultDraft ? _roleDrafts[roleId] : null,
          );
      if (!stillHere()) return false;
      if (reuseDefaultDraft && _roleDrafts[roleId] != session) {
        _roleDrafts[roleId] = session;
        _persist({'roleDrafts': jsonEncode(_roleDrafts)});
      }
      final official = _watchDsh(remote, session);
      official.nodes.outgoingAttachment = optimistic.input;
      _attachmentSession = session;
      final snapshot = await official.waitFor(
        (state) => (state['facts'] as DshJson?)?['openState'] == 'open',
      );
      if (record.pendingPermission case final permission?) {
        await remote.selectSessionPermission(session, permission);
      }
      stage = 'attachmentUpload';
      final receipts = <String>[];
      for (final file in files) {
        if (!stillHere()) return false;
        receipts.add(await remote.uploadAttachment(session, file));
      }
      if (!stillHere()) return false;
      stage = 'attachmentSubmit';
      Future<void> submit() => official.send(
        prompt,
        work: record.workId != null,
        roleContext: identity,
        receipts: receipts,
        requestId: requestId,
        modelSelection: record.modelSelection,
        modelParameters: record.modelParameters,
      );
      final generation = _hostGeneration.value;
      try {
        await submit();
      } catch (error) {
        if (!isDshTransportError(error) ||
            _disposed ||
            generation != _hostGeneration.value)
          rethrow;
        await submit();
      }
      if (_disposed || !identical(_remote, remote)) return false;
      final previous = (snapshot['latestTurn'] as DshJson?)?['id'] as int? ?? 0;
      final latest =
          conversations.where((item) => item.id == record.id).firstOrNull ??
          record;
      final saved = latest
          .withSession(session, workspace: binding)
          .withRecord(updatedAt: sentAt, clearPendingPermission: true)
          .withMessages([
            ...latest.messages,
            Message(
              requestId,
              prompt.isNotEmpty
                  ? prompt
                  : files.map((file) => file.name).join('、'),
              user: true,
              sentAt: sentAt,
              pending: true,
            ),
          ]);
      if (target == null) _acceptDraft(saved, newChat: opened == null);
      if (target == null && stillHere()) {
        _openId = record.id;
        _draftModelSelection = null;
        _draftModelParameters = const {};
        _draftPermission = null;
      }
      if (reserved || reuseDefaultDraft) _preparedDshDraft = null;
      if (reuseDefaultDraft) _roleDrafts.remove(roleId);
      if (target == null) {
        final preferred = _rememberChat(saved);
        _persist({
          'open': _openId,
          if (reuseDefaultDraft) 'roleDrafts': jsonEncode(_roleDrafts),
          if (preferred != null) 'preferredChatByRole': preferred,
        });
      }
      _replace(saved);
      _saveChats();
      unawaited(_confirmDshInput(saved.id, official, [saved.messages.last]));
      final active = ActiveReply(record.id, _id())
        ..inputId = requestId
        .._dsh = (_DshRun(remote, null)
          ..chat = official
          ..extra = extra
          ..workspace = _managedConnection ? workspace : null
          ..submission = Future.value());
      _reply = active;
      accepted = true;
      unawaited(_followAttachmentReply(official, active, previous, requestId));
      return true;
    } catch (error) {
      final (reason, hint) = switch (error) {
        DshRemoteError(code: 'attachment/format') => (
          'format',
          '图片格式无法识别，请换一张图片',
        ),
        DshRemoteError(code: 'attachment/size') => ('size', '图片太大，请缩小后再发送'),
        DshRemoteError(code: 'session/attachment-invalid') => (
          'invalid',
          '附件无法读取，请重新选择',
        ),
        TimeoutException() => ('timeout', '发送附件超时，请重试'),
        _ when isDshTransportError(error) => ('connection', '连接中断，请重试'),
        _ => (
          'other',
          stage == 'attachmentUpload' ? '附件上传失败，请重试' : '附件未发送，请重试',
        ),
      };
      if (_managedConnection) {
        _platform.invokeMethod<void>('dshClientResult', {
          'stage': stage,
          'code': reason,
          'ms': elapsed.elapsedMilliseconds,
        }).ignore();
      }
      if (target != null) throw SpaceError(hint);
      if (stillHere()) _actionError('$hint，草稿会保留');
      return false;
    } finally {
      submitted();
      if (!accepted || target != null) {
        _attachmentInput = previousInput;
        _attachmentSession = previousSession;
      }
      _submittingAttachment = false;
      _rewritingDsh = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _followAttachmentReply(
    DshChat official,
    ActiveReply active,
    int previous,
    String requestId,
  ) async {
    try {
      await _completeDshReply(official, active, previous, requestId);
    } catch (error) {
      _replyError(
        active,
        requestId,
        _workspaceError(error) ?? 'DSH 连接中断，请检查服务状态',
        error,
      );
    } finally {
      if (_reply == active) _finish(active);
    }
  }

  // Preserve the pending request ID. Once DSH has accepted a turn, only
  // restartDsh may regenerate it.
  void retryPending(String conversation, String request) {
    final chat = current;
    final remote = dshConnection;
    if (chat == null ||
        chat.id != conversation ||
        chat.failures[request] == null ||
        remote == null ||
        chat.dshOrigin != dshOrigin ||
        _reply != null ||
        _rewritingDsh ||
        _changingPermission ||
        _changingModel ||
        _connecting ||
        _deleting.contains(conversation) ||
        officialChat(chat.dshSession)?.nodes.userInput(request) != null)
      return;
    final last = chat.messages.reversed.where((m) => m.user).firstOrNull;
    if (last == null || !last.pending || (last.batch ?? last.id) != request)
      return;
    final revised = chat.withRecord(
      failures: {...chat.failures}..remove(request),
    );
    if (last.companionGroup == null) {
      if (chat.messages.last == last) _generate(revised);
      return;
    }
    final ids = chat.messages
        .where((m) => m.pending && m.batch == request)
        .map((m) => m.id);
    _replace(revised);
    _companionQueues.remove(conversation)?.dispose();
    _companionQueues[conversation] = CompanionQueue(_drainCompanion)
      ..restore(ids);
    _drainCompanion();
  }

  void retry(Message message) {
    final chat = current;
    if (_reply != null ||
        _rewritingDsh ||
        chat == null ||
        _deleting.contains(chat.id) ||
        chat.dshOrigin != null ||
        message.user ||
        chat.messages.length < 2)
      return;
    final target = chat.messages.indexWhere(
      (item) => !item.user && item.id == message.id,
    );
    if (target <= 0) return;
    final lastInput = chat.messages.lastIndexWhere(
      (item) => item.user,
      target - 1,
    );
    if (lastInput < 0) return;
    _generate(
      chat.withMessages(chat.messages.sublist(0, lastInput + 1)),
      alternate: true,
    );
  }

  bool edit(Message message, String replacement) {
    final chat = current;
    final text = replacement.trim();
    if (_reply != null ||
        _rewritingDsh ||
        chat == null ||
        _deleting.contains(chat.id) ||
        chat.dshOrigin != null ||
        text.isEmpty)
      return false;
    final index = chat.messages.indexWhere(
      (item) => item.user && item.id == message.id,
    );
    if (index >= 0) {
      _generate(
        chat.withMessages([
          ...chat.messages.take(index),
          Message(message.id, text, user: true, sentAt: message.sentAt),
        ]),
      );
      return true;
    }
    return false;
  }

  Future<void> restartDsh(
    DshChat source,
    DshChatRow input, {
    String? replacement,
    int? replacementPart,
    List<ChatAttachment>? attachments,
    VoidCallback? onAccepted,
  }) => _restartDsh(
    source,
    input,
    replacement: replacement,
    replacementPart: replacementPart,
    attachments: attachments,
    onAccepted: onAccepted,
  );

  Future<void> _restartDsh(
    DshChat source,
    DshChatRow input, {
    String? replacement,
    int? replacementPart,
    List<ChatAttachment>? attachments,
    VoidCallback? onAccepted,
    Conversation? target,
  }) async {
    final chat = target ?? current;
    if (target != null && !identical(target, _spaceRecord(target.id))) return;
    final remote = dshConnection;
    final seq = input.data['seq'];
    final text = (replacement ?? input.text).trim();
    if (_reply != null ||
        _rewritingDsh ||
        _changingPermission ||
        _connecting ||
        (text.isEmpty && (attachments ?? input.attachments).isEmpty) ||
        chat == null ||
        _deleting.contains(chat.id) ||
        remote == null ||
        source.remote != remote ||
        source.sessionId != chat.dshSession ||
        !source.messageActions.value ||
        input.kind != 'user' ||
        seq is! int)
      return;

    final batch = input.inputRequestId;
    final originalInputs = [
      if (batch != null)
        for (final message in chat.messages)
          if (message.user &&
              message.companionGroup != null &&
              message.batch == batch)
            message,
    ];
    final companion = originalInputs.isNotEmpty;
    if (_companionQueues.containsKey(chat.id)) return;
    if (replacementPart != null &&
        (replacement == null ||
            replacementPart < 0 ||
            replacementPart >= originalInputs.length))
      return;
    if (replacement != null &&
        originalInputs.length > 1 &&
        (replacementPart == null || text.isEmpty)) {
      _actionError('请为这条消息保留文字');
      notifyListeners();
      return;
    }
    final profile = companion ? _companionVoice(role(chat.role)) : null;
    _rewritingDsh = true;
    if (replacement == null) {
      _retryingDsh = (chat: source, turn: source.timelineInputKey(input));
    }
    _notice = null;
    notifyListeners();
    ActiveReply? active;
    DshChat? candidate;
    String? acceptedRequest;
    final submitted = _beginDshPreparation(chat.role);
    try {
      final identity = _roleContext(chat.role, work: chat.workId != null);
      final extra = chat.workId == null
          ? const <WorkspaceLocation>[]
          : await _prepareExtra(chat, identity);
      final workspace = WorkspaceLocation.decode(chat.dshWorkspace);
      final directory = chat.workId != null
          ? await _workDirectory(remote, identity['id']!, workspace)
          : await _workspacePath(workspace);
      if (chat.workId != null) identity['workRoot'] = directory!;
      final edits = attachments == null
          ? null
          : <Object>[
              for (final file in attachments)
                if (file.reference != null)
                  {'keep': input.attachments.indexOf(file)}
                else
                  {
                    'receiptId': await remote.uploadAttachment(
                      source.sessionId,
                      file,
                    ),
                  },
            ];
      if (_disposed || !identical(remote, _remote) ||
          (target == null ? current?.id != chat.id : !identical(target, _spaceRecord(chat.id))))
        return;
      final changed = await source.restartInput(
        input,
        isCurrent: () => !_disposed && identical(remote, _remote),
        work: chat.workId != null,
        roleContext: identity,
        companion: companion
            ? {
                'stickers': true,
                'richMessages': true,
                'voiceOutput': ?profile?.request,
                if (originalInputs.length > 1)
                  'replacementPart': ?replacementPart,
              }
            : null,
        replacement: replacement?.trim(),
        attachments: edits,
        modelSelection: chat.modelSelection,
        modelParameters: chat.modelParameters,
      );
      submitted();
      if (changed == null) return;
      final official = candidate = changed.chat;
      final accepted = changed.input;
      final record = conversations
          .where((item) => item.id == chat.id)
          .firstOrNull;
      if (record == null || record.dshSession != source.sessionId) return;

      var index = batch == null
          ? -1
          : record.messages.indexWhere((item) => item.user && item.id == batch);
      if (companion && index < 0) return;
      final previous = changed.previousInputs;
      if (index < 0 && previous != null) {
        var remaining = previous;
        index = record.messages.indexWhere(
          (item) =>
              item.user &&
              (item.companionGroup == null || item.id == item.batch) &&
              remaining-- == 0,
        );
      }
      if (index < 0 && previous == null) {
        index = record.messages.lastIndexWhere((item) => item.user);
      }
      final request = accepted.inputRequestId ?? accepted.key;
      final inputs = [
        if (companion)
          for (final (part, original) in originalInputs.indexed)
            Message(
              part == 0 ? request : original.id,
              '',
              user: true,
              batch: request,
              companionGroup: original.companionGroup,
              inputPart: part,
              pending: true,
              sentAt: original.sentAt,
              richMessage: replacement == null || replacementPart != part
                  ? original.richMessage
                  : null,
              voice: replacement == null || replacementPart != part
                  ? original.voice
                  : null,
              stickerId: replacement == null || replacementPart != part
                  ? original.stickerId
                  : null,
            )
        else
          Message(
            request,
            '',
            user: true,
            sentAt: accepted.messageTime,
            inputPart: 0,
            richMessage: replacement == null && index >= 0
                ? record.messages[index].richMessage
                : null,
          ),
      ];
      acceptedRequest = request;
      final prefix = record.messages.take(max(index, 0));
      final retainedFailures = <String, ReplyFailure?>{
        if (record.failures.isNotEmpty)
          for (final prior in prefix)
            if (prior.user &&
                record.failures.containsKey(prior.batch ?? prior.id))
              (prior.batch ?? prior.id):
                  record.failures[prior.batch ?? prior.id],
      };
      final revised = record
          .withMessages([...prefix, ...inputs])
          .withSession(official.sessionId)
          .withRecord(
            updatedAt: DateTime.now().toUtc(),
            failures: retainedFailures,
          );
      final run = _DshRun(remote, null)
        ..workspace = _managedConnection ? workspace : null
        ..extra = extra
        ..chat = official
        ..submission = Future.value();
      _dshChats[official.sessionId] = official;
      candidate = null;
      active = ActiveReply(record.id, _id())..inputId = request.._dsh = run;
      if (companion) active.companionInputs = inputs;
      _reply = active;
      _replace(revised);
      _saveChats();
      _retryingDsh = null;
      _rewritingDsh = false;
      notifyListeners();
      onAccepted?.call();

      if (identical(_dshChats[source.sessionId], source)) {
        _dshChats.remove(source.sessionId);
        SchedulerBinding.instance.addPostFrameCallback((_) => source.dispose());
      }
      if (companion) {
        await _runCompanionSteps(
          revised,
          active,
          run,
          official,
          changed.previousTurn,
          inputs,
          identity,
          restarted: true,
          restartVoice: profile,
        );
        return;
      }
      await _completeDshReply(official, active, changed.previousTurn, request);
    } catch (error) {
      if (active != null) {
        _replyError(active, acceptedRequest, '未能完成这次回复', error);
      } else if (!_disposed &&
          _openId == chat.id &&
          identical(remote, _remote)) {
        _actionError('未能重新发送消息，请稍后重试');
        if (error is DshRemoteError) _notice = error.message;
      }
    } finally {
      submitted();
      candidate?.dispose();
      if (!_disposed) {
        if (active == null) {
          _retryingDsh = null;
          _rewritingDsh = false;
        }
        if (active != null && _reply == active) {
          if (active.isCompanion) {
            _finishCompanion(active);
          } else {
            _finish(active);
          }
        } else {
          notifyListeners();
        }
      }
    }
  }

  void stop() => _stopConversation(_openId, current);

  void _stopConversation(String id, Conversation? record) {
    final reply = _reply?.conversation == id ? _reply : null;
    if (_companionQueues.containsKey(id) || reply?.isCompanion == true) {
      if (record != null) _stopCompanionInputs(record, reply);
    }
    if (reply == null) return;
    final run = reply._dsh;
    if (run != null) {
      unawaited(_stopDsh(reply, run));
      return;
    }
    _timer?.cancel();
    _finish(reply);
  }

  void _stopCompanionInputs(Conversation chat, ActiveReply? reply) {
    final queue = _companionQueues.remove(chat.id);
    queue?.dispose();
    final queuedIds = queue?.pending.toSet();
    final firstInput = reply?.companionInputs?.first;
    final activeBatch = firstInput?.id;
    final mayHaveSubmitted =
        reply?._dsh?.submission != null || firstInput?.batch != null;
    List<Message>? updated;
    for (final (index, message) in chat.messages.indexed) {
      if (!message.pending) continue;
      final active = activeBatch != null && message.batch == activeBatch;
      if (!active && queuedIds?.contains(message.id) != true) continue;
      (updated ??= chat.messages.toList())[index] = message.withDelivery(
        active && !mayHaveSubmitted && message.inputPart == null
            ? null
            : message.batch,
        pending: false,
      );
    }
    if (updated == null) return;
    _replace(chat.withMessages(updated));
    final saved = Completer<void>();
    _pendingChatSaves.add(saved);
    _saveChats();
    unawaited(
      saved.future.catchError((Object _) {
        if (_disposed || _openId != chat.id) return;
        _actionError('未能保存消息');
        notifyListeners();
      }),
    );
    notifyListeners();
  }

  Future<void> delete(String id) async {
    _indexRoleHistory();
    final record = _conversationById[id];
    if (record == null || !_deleting.add(id)) return;
    try {
      if (_rewritingDsh ||
          _connecting ||
          (_reply?.conversation == id &&
              _reply?._dsh != null &&
              record.dshSession == null)) {
        throw const DshRemoteError('busy', '等当前操作完成后再删除对话');
      }
      final session = record.dshSession;
      if (session != null) {
        final remote = dshConnection;
        if (remote == null || record.dshOrigin != dshOrigin) {
          throw const DshRemoteError('connection', '这段对话的 DSH 服务当前不可用');
        }
        await _purgeConversation(remote, session);
        if (_disposed) return;
      }
      await _removeConversation(record);
    } catch (_) {
      if (record.dshSession case final session?
          when !_disposed && _openId == id) {
        final old = _dshChats[session];
        if (old?.status.value != null) {
          _dshChats.remove(session);
          SchedulerBinding.instance.addPostFrameCallback((_) => old!.dispose());
          _watchCurrent();
          notifyListeners();
        }
      }
      rethrow;
    } finally {
      _deleting.remove(id);
    }
  }

  Future<List<String>> _purgeConversation(
    DshRemote remote,
    String session,
  ) async {
    final removed = await remote.deleteConversation(session);
    if (!removed.contains(session)) {
      throw const DshRemoteError('protocol', '未能确认对话已删除，请重试');
    }
    if (!_disposed) {
      for (final id in removed) {
        final retired = _dshChats.remove(id);
        if (retired != null) {
          SchedulerBinding.instance.addPostFrameCallback(
            (_) => retired.dispose(),
          );
        }
      }
    }
    return removed;
  }

  Future<void> _removeConversation(Conversation record) async {
    final id = record.id;
    _spaceSignals[id]?.changed();
    if (_reply?.conversation == id) {
      _timer?.cancel();
      _releaseReply();
    }
    final previous = _preferredChats.value;
    final wasOpen = _openId == id;
    final previousChats = conversations;
    final removedIndex = previousChats.indexWhere((chat) => chat.id == id);
    final removed = previousChats[removedIndex];
    if (previous.containsValue(id)) {
      final next = Map<String, String>.of(previous)
        ..removeWhere((_, preferred) => preferred == id);
      _preferredChats.value = next;
    }
    _conversations.value = List.unmodifiable(
      conversations.where((chat) => chat.id != id),
    );
    if (wasOpen) {
      _openId = '';
      _draftRole = record.role;
      _rememberMode(record.role, record.workId != null, '');
      _notice = null;
    }
    final saved = Completer<void>();
    _pendingChatSaves.add(saved);
    _saveChats();
    notifyListeners();
    try {
      await saved.future;
      _clearComposer(id);
      _resolvedInboxPreviews.remove(id);
      if (!_disposed &&
          wasOpen &&
          _openId.isEmpty &&
          _draftRole == record.role &&
          workMode) {
        newConversation(record.role, work: true);
      }
    } catch (_) {
      if (!_disposed) {
        final current = conversations.toList()
          ..insert(min(removedIndex, conversations.length), removed);
        _conversations.value = List.unmodifiable(current);
        if (_preferredChats.value[removed.role] == null &&
            previous[removed.role] == id) {
          _preferredChats.value = {..._preferredChats.value, removed.role: id};
        }
        if (wasOpen && _openId.isEmpty && _draftRole == record.role) {
          _openId = id;
        }
        notifyListeners();
      }
      rethrow;
    }
  }

  void _generate(Conversation chat, {bool alternate = false}) {
    final reply = ActiveReply(chat.id, _id())..inputId = chat.messages.last.id;
    _reply = reply;
    _replace(
      chat.withMessages([
        ...chat.messages,
        Message(reply.message, '', user: false),
      ]),
    );
    _saveChats();
    if (chat.dshOrigin != null) {
      final input = chat.messages.last;
      final run = _DshRun(
        _remote!,
        chat.dshSession == null
            ? (id: input.id, text: input.text, time: input.sentAt)
            : null,
      );
      reply._dsh = run;
      notifyListeners();
      unawaited(_runDsh(chat, reply, run));
      return;
    }
    notifyListeners();

    final sample = _replies[chat.role];
    final content = sample == null
        ? '这是一条本地预览消息，内容会逐步显示。你可以随时停止，也可以在显示结束后重新生成。'
        : chat.messages.where((item) => item.user).length.isOdd != alternate
        ? sample.$1
        : sample.$2;
    var offset = 0;
    void tick() {
      offset = min(content.length, offset + 3);
      reply.text.value = content.substring(0, offset);
      if (offset == content.length) {
        _finish(reply);
      } else {
        _timer = Timer(const Duration(milliseconds: 28), tick);
      }
    }

    _timer = Timer(const Duration(milliseconds: 350), tick);
  }

  Future<void> _runDsh(
    Conversation chat,
    ActiveReply reply,
    _DshRun run,
  ) async {
    // Time just the first open of a new conversation. Stream fragments and
    // normal follow requests never start a stopwatch or write this log.
    final openClock = traceDsh && chat.dshSession == null
        ? (Stopwatch()..start())
        : null;
    final submitted = _beginDshPreparation(chat.role);
    try {
      final roleId = roleIdFor(chat.role, bindStore: true);
      final identity = _roleContext(chat.role, work: chat.workId != null);
      if (chat.workId != null) run.extra = await _prepareExtra(chat, identity);
      final localDraft = chat.id == _openId && chat.dshSession == null && _managedConnection;
      final binding = chat.dshSession == null
          ? chat.dshWorkspace ?? _residenceFor(chat.role)
          : chat.dshWorkspace;
      final workspace = WorkspaceLocation.decode(binding);
      final directory = chat.workId != null
          ? await _workDirectory(run.remote, roleId, workspace)
          : workspace?.uri == null
          ? workspace?.path
          : await _workspacePath(workspace);
      run.workspace = _managedConnection ? workspace : null;
      if (chat.workId != null) identity['workRoot'] = directory!;
      final prepared = _preparedDshDraft;
      final reserved =
          chat.id == _openId &&
          chat.dshSession == null &&
          prepared != null &&
          identical(prepared.host, run.remote) &&
          prepared.workId == chat.workId &&
          prepared.roleId == roleId &&
          prepared.directory == directory;
      final reuseDefaultDraft = localDraft && directory == null;
      final refreshDraftPermission =
          reuseDefaultDraft &&
          _roleDrafts.containsKey(roleId) &&
          (!reserved ||
              _preparedDshPermissionRevision !=
                  run.remote.permissionDefaultsRevision);
      final draftSession = reserved ? await prepared.session : null;
      if (_reply != reply) return;
      final session =
          chat.dshSession ??
          draftSession ??
          await run.remote.createSession(
            agentPreset: _relinkPreset(run.remote, chat.workId),
            cwd: directory,
            roleId: roleId,
            reuseBlank: reuseDefaultDraft ? _roleDrafts[roleId] : null,
          );
      final createdAt = openClock?.elapsedMicroseconds;
      if (_reply != reply) return;
      final permission =
          chat.pendingPermission ??
          (refreshDraftPermission
              ? (await run.remote.permissionCatalog()).defaultId
              : null);
      if (_reply != reply) return;
      if (reserved || reuseDefaultDraft) _preparedDshDraft = null;
      if (reuseDefaultDraft && _roleDrafts.remove(roleId) != null) {
        _persist({'roleDrafts': jsonEncode(_roleDrafts)});
      }
      final official = _watchDsh(run.remote, session);
      if (traceDsh) developer.Timeline.instantSync('Relink/DSH follow started');
      run.chat = official;
      _spaceSignals[chat.id]?.changed();
      if (chat.dshSession == null) {
        final displayed = conversations.firstWhere(
          (item) => item.id == chat.id,
        );
        final bound = displayed.withSession(session, workspace: binding);
        _replace(
          displayed.pendingPermission == null && permission != null
              ? bound.withRecord(pendingPermission: permission)
              : bound,
        );
        _saveChats();
        notifyListeners();
      }
      final snapshot = await official.waitFor(
        (state) => switch (state['facts']) {
          {'openState': 'open'} => true,
          _ => false,
        },
      );
      if (traceDsh) developer.Timeline.instantSync('Relink/DSH follow ready');
      if (openClock != null && createdAt != null) {
        final readyAt = openClock.elapsedMicroseconds;
        debugPrint(
          'Relink/DSH_OPEN create_wait_us=$createdAt prepared=${draftSession != null} '
          'first_subscription_us=${readyAt - createdAt}',
        );
      }
      final previous = (snapshot['latestTurn'] as DshJson?)?['id'] as int? ?? 0;
      if (_reply != reply) return;
      if (permission != null) {
        await run.remote.selectSessionPermission(session, permission);
        _clearPendingPermission(chat.id, session);
        if (_reply != reply) return;
      }
      if (traceDsh) developer.Timeline.instantSync('Relink/DSH submit start');
      if (reply.companionInputs case final inputs?) {
        await _runCompanionSteps(
          chat,
          reply,
          run,
          official,
          previous,
          inputs,
          identity,
          submitted: submitted,
        );
        return;
      }
      final input = chat.messages.last;
      final submission = official.send(
        input.text,
        work: chat.workId != null,
        roleContext: identity,
        requestId: input.id,
        modelSelection: chat.modelSelection,
        modelParameters: chat.modelParameters,
      );
      run.submission = submission;
      unawaited(_confirmDshInput(chat.id, official, [input]));
      await submission;
      run.waitingForStart?.complete();
      run.waitingForStart = null;
      submitted();
      if (traceDsh)
        developer.Timeline.instantSync('Relink/DSH submit accepted');
      await _completeDshReply(official, reply, previous, input.id);
    } catch (error) {
      _replyError(
        reply,
        reply.companionInputs?.first.id ?? chat.messages.last.id,
        _workspaceError(error) ?? 'DSH 连接中断，请检查服务状态',
        error,
      );
    } finally {
      submitted();
      if (_reply == reply) {
        if (reply.companionInputs == null) {
          _finish(reply);
        } else {
          _finishCompanion(reply);
        }
      }
    }
  }

  VoiceOutputProfile? _companionVoice(ChatRole role) =>
      VoiceOutput.supportsPlayback
      ? voiceOutput.settings.value.synthesis(
          role.voiceOutput,
          role.accountVoice,
        )
      : null;

  Future<void> _runCompanionSteps(
    Conversation chat,
    ActiveReply reply,
    _DshRun run,
    DshChat official,
    int previous,
    List<Message> inputs,
    Map<String, String> identity, {
    VoidCallback? submitted,
    bool restarted = false,
    VoiceOutputProfile? restartVoice,
  }) async {
    final batch = inputs.first.id;
    final group = inputs.first.companionGroup!;
    final marker = 'companion-process:$batch';
    // Only a persisted or retried batch can already have a turn in the transcript.
    final recovering = inputs.first.batch != null;
    final restored = recovering && !restarted
        ? {
            for (final message in chat.messages)
              if (!message.user && message.batch == batch) message.id: message,
          }
        : const <String, Message>{};
    final accepted = recovering
        ? restored[marker]?.processTurn ??
              official.nodes.userInput(batch)?.processTurn
        : null;
    final role = this.role(chat.role);
    final speed = roleTypingSpeed(role.name).value;
    final instant = speed == CompanionTypingSpeed.instant;
    final pacing = run.pacing = instant ? null : CompanionPacing(speed);
    final voiceProfile = restarted
        ? restartVoice
        : recovering
        ? null
        : _companionVoice(role);
    final voiceTurn = run.voice = VoiceOutputTurn();
    final deliveredCards = {
      for (final message in restored.values)
        if (message.richMessage case final rich?) rich.id,
    };
    final deliveredMedia = <Message>[...restored.values];
    final verifiedMedia = <({String id, String? proof}), Object>{};

    Conversation? activeConversation() => _reply == reply && !_disposed
        ? conversations.where((record) => record.id == chat.id).firstOrNull
        : null;
    void notice(String message) {
      _replyError(reply, batch, message);
    }

    FutureOr<Object?> prepareBubble(DshCompanionParagraph bubble) {
      final sticker = stickerSelection(bubble.text);
      final card = sticker == null ? richCardSelection(bubble.text) : null;
      final selection =
          sticker ?? (card == null ? null : (id: card, proof: null));
      if (selection != null) {
        final cached = verifiedMedia[selection];
        if (cached != null) return cached;
        if (card != null && deliveredCards.contains(card)) return false;
        return _resolveChatMedia(
          run.remote,
          official.sessionId,
          batch,
          selection,
        ).then((item) => verifiedMedia[selection] = item);
      }
      if (voiceLine(bubble.text) case final line?) {
        return voiceOutput.prepareCompanion(
          run.remote,
          voiceProfile,
          line,
          voiceTurn,
        );
      }
      return null;
    }

    void publishBubbles(
      DshChatRow row,
      List<PreparedCompanionParagraph> bubbles,
      bool stage,
    ) {
      final active = activeConversation();
      if (active == null || run.stopping) return;
      final messages = <Message>[];
      String? preview;
      for (final (:paragraph, :media) in bubbles) {
        if (media == false) continue;
        final sticker = media is String ? media : null;
        final rich = media is RichMessage ? media : null;
        if (rich != null && !deliveredCards.add(rich.id)) continue;
        final voice = media is VoiceMessage ? media : null;
        messages.add(
          Message(
            '$batch:${instant || stage ? row.key : 'final'}:${paragraph.index}',
            '',
            user: false,
            sentAt: DateTime.now().toUtc(),
            companionGroup: group,
            batch: batch,
            companionBubble: (step: row.key, index: paragraph.index),
            voice: voice,
            stickerId: sticker,
            richMessage: rich,
          ),
        );
        preview =
            rich?.summary ??
            (sticker == null
                ? companionInboxPreview(voice?.transcript ?? paragraph.text)
                : stickerPreview);
      }
      if (messages.isNotEmpty) {
        deliveredMedia.addAll(messages.where((m) => m.richMessage?.choices != null));
        _appendCompanionMessages(active, messages, preview: preview);
      }
    }

    try {
      await deliverDshCompanion(
        chat: official,
        previousTurn: previous,
        acceptedTurn: accepted,
        restored: restored.values.map((row) => row.companionBubble).nonNulls,
        pacing: pacing,
        synthesizesVoice: voiceProfile != null,
        isActive: () => _reply == reply && !_disposed && !run.stopping,
        onNotice: notice,
        onTurn: (turn) {
          final active = activeConversation();
          if (active == null || restored.containsKey(marker)) return;
          _appendCompanion(
            active,
            Message(
              marker,
              '',
              user: false,
              companionGroup: group,
              processTurn: turn,
              batch: batch,
            ),
          );
        },
        onBubbles: (row, bubbles, stage) => publishCompanionParagraphs(
          bubbles,
          isActive: () => _reply == reply && !_disposed && !run.stopping,
          prepare: prepareBubble,
          publish: (ready) => publishBubbles(row, ready, stage),
        ),
        submit: () async {
          if (accepted != null || restarted) {
            submitted?.call();
            run.submission = Future<void>.value();
            if (inputs.any((input) => input.inputPart == null)) {
              unawaited(_confirmDshInput(chat.id, official, inputs));
            }
            return;
          }
          final texts = [for (final input in inputs) input.text];
          Future<void> submit() => run.remote.sendCompanionChat(
            official.sessionId,
            texts,
            requestId: batch,
            modelSelection: chat.modelSelection,
            modelParameters: chat.modelParameters,
            roleContext: identity,
            work: chat.workId != null,
            voiceOutput: voiceProfile?.request,
            stickers: true,
            richMessages: true,
          );
          final generation = _hostGeneration.value;
          run.submission = () async {
            try {
              await submit();
            } catch (error) {
              if (_reply != reply ||
                  run.stopping ||
                  generation != _hostGeneration.value ||
                  !isDshTransportError(error)) {
                rethrow;
              }
              await submit();
            }
          }();
          unawaited(_confirmDshInput(chat.id, official, inputs));
          await run.submission;
          submitted?.call();
        },
        onClosed: () async {
          run.companionSettled = true;
          run.delivering = true;
          for (final dir in [?run.workspace, ...run.extra]) {
            if (dir.uri == null) continue;
            try {
              await dir.publish();
            } on PlatformException {
              if (_openId == chat.id) _actionError('工作区同步失败');
            }
          }
        },
      );
      final tail = official.nodes.state.value['latestTurn'];
      _notifyToolsDisabled(reply, tail, batch);
      if (tail is Map && (tail['publication'] != null || tail['generated'] != null)) {
        final entries = _unshownPublications([
          ...generatedChatMedia(tail['generated'], batch),
          ...await _publishedSpaces(tail['publication'], batch),
        ], deliveredMedia);
        final active = activeConversation();
        if (active != null && !run.stopping) {
          final additions = _publicationMessages(
            entries,
            group,
            batch,
          ).where((message) => !restored.containsKey(message.id)).toList();
          if (additions.isNotEmpty) {
            _appendCompanionMessages(
              active,
              additions,
              preview: additions.last.richMessage!.summary,
            );
          }
        }
      }
    } finally {
      run.pacing = null;
    }
  }

  void _finishCompanion(ActiveReply reply) {
    final chat = conversations
        .where((record) => record.id == reply.conversation)
        .firstOrNull;
    final run = reply._dsh!;
    if (chat != null && run.companionSettled && !run.stopping) {
      final batch = reply.companionInputs!.first.id;
      _replace(
        chat.withMessages([
          for (final message in chat.messages)
            if (message.pending && message.batch == batch)
              message.withDelivery(batch, pending: false)
            else
              message,
        ]),
      );
      _saveChats();
    } else if (chat != null && !run.stopping) {
      final pending = chat.messages.where(
        (message) =>
            message.pending &&
            message.companionGroup != null &&
            !chat.failures.containsKey(message.batch),
      );
      _companionQueues.remove(chat.id)?.dispose();
      if (pending.isNotEmpty) {
        _companionQueues[chat.id] = CompanionQueue(_drainCompanion)
          ..restore(pending.map((m) => m.id));
      }
    }
    _releaseReply();
    notifyListeners();
    if (_companionQueues.isEmpty) return;
    final binding = WidgetsBinding.instance;
    if (binding.renderViews.isEmpty || !binding.framesEnabled) {
      scheduleMicrotask(_drainCompanion);
    } else {
      binding.addPostFrameCallback((_) => _drainCompanion());
      binding.ensureVisualUpdate();
    }
  }

  Future<List<RichMessage>> _publishedSpaces(
    Object? data,
    String? requestId,
  ) async {
    if (data case {
      'requestId': final String owner,
      'ids': final List ids,
    } when owner == requestId) {
      try {
        await spaces.receivePublished();
        return [
          for (final id in ids.whereType<String>())
            if (spaces.metadata(id) != null)
              RichMessage.space(id, spaces.title(id)),
        ];
      } on FileSystemException {
        _actionError('空间保存失败');
      }
    }
    return const [];
  }

  Future<void> _completeDshReply(
    DshChat official,
    ActiveReply reply,
    int previous,
    String? requestId,
  ) async {
    final run = reply._dsh!;
    var completed = await official.waitForTurn(previous);
    while (_reply == reply && !run.stopping && run.steering != null) {
      final sent = run.steering;
      await sent;
      if (_reply != reply || run.stopping) break;
      if (sent != run.steering) continue;
      final request = run.steered.lastOrNull?.id;
      final tail = completed['latestTurn'] as DshJson;
      if (request == null ||
          (tail['reason'] as DshJson?)?['kind'] != 'completed') {
        break;
      }
      // A submission can cross the final stream event. DSH then wakes the
      // same session for a new turn instead of adding a step to this one.
      final row = official.nodes.userInput(request);
      final turn = tail['id'] as int;
      final latest = official.nodes.state.value['latestTurn'] as DshJson?;
      if (row != null && latest?['id'] == turn) break;
      completed = await official.waitForTurn(turn);
    }
    if (_reply != reply) return;
    run.finishing = true;
    if (run.steered.isNotEmpty) {
      // Only claimed messages share this flush. Stop can leave a later
      // submission in the DSH inbox until the user resumes the session.
      final claimed = [
        for (final message in run.steered)
          if (official.nodes.userInput(message.id) != null) message,
      ];
      if (claimed.isNotEmpty) {
        unawaited(_confirmDshInput(reply.conversation, official, claimed));
      }
    }
    final tail = completed['latestTurn'] as DshJson;
    _notifyToolsDisabled(reply, tail, requestId);
    for (final dir in [?run.workspace, ...run.extra]) {
      if (dir.uri == null) continue;
      try {
        await dir.publish();
      } on PlatformException {
        if (_reply == reply && _openId == reply.conversation) {
          _actionError('工作区同步失败');
        }
      }
    }
    if (_reply != reply) return;
    final publications = <RichMessage>[
      if (!run.stopping) ...generatedChatMedia(tail['generated'], requestId),
      if (tail['publication'] != null) ...await _publishedSpaces(tail['publication'], requestId),
    ];
    if (_reply != reply) return;
    for (final key in official.nodes.order.value.reversed) {
      final row = official.nodes.row(key).value;
      // A stop before the first word has no answer step. End the reverse
      // lookup at this request instead of visiting every earlier turn.
      if (row?.kind == 'user' &&
          requestId != null &&
          row!.inputRequestId == requestId) {
        break;
      }
      if (row != null &&
          row.kind == 'assistant-step' &&
          row.turn == tail['id'] &&
          !row.live &&
          row.hasMessageText) {
        reply._dsh?.replyStep = row.key;
        var preview = row.text;
        if (requestId != null &&
            (publications.isNotEmpty ||
                row.text.contains('【富消息:') ||
                row.text.contains('【表情包'))) {
          final cards = await assistantCardReply(
            official.remote,
            official.sessionId,
            requestId,
            row,
            reply.message,
            publications: publications,
          );
          if (_reply != reply) return;
          if (cards != null) {
            reply._dsh?.cardReply = cards;
            preview = cards.last.replyText(official.nodes) ?? preview;
          }
        }
        reply._dsh?.replyPreview = companionInboxPreview(preview);
        break;
      }
    }
    if (publications.isNotEmpty && run.cardReply == null && requestId != null) {
      final group = '${Message._assistantMediaPrefix}$requestId';
      run.cardReply = [
        Message(
          '$group:process',
          '',
          user: false,
          processTurn: tail['id'] as int,
          companionGroup: group,
          batch: requestId,
        ),
        ..._publicationMessages(publications, group, requestId),
      ];
      run.replyPreview = publications.last.summary;
    }
    if (!run.stopping) {
      if (tail['reason'] case {'kind': final String reason}
          when !const {
            'completed',
            'cancelled',
            'aborted',
            'interrupted',
          }.contains(reason)) {
        _replyError(reply, requestId, 'DSH 结束了这次回复（$reason）');
      } else if (tail['reason'] case {
        'kind': 'completed',
      } when run.replyStep == null && run.cardReply == null) {
        _replyError(reply, requestId, 'AI 这次没有给出可显示的回复');
      }
    }
  }

  Future<void> _stopDsh(ActiveReply reply, _DshRun run) async {
    if (run.stopping) return;
    run.stopping = true;
    run.voice?.cancel();
    run.pacing?.cancel();
    if (run.delivering) return;
    final submission = run.submission;
    if (submission == null) {
      if (reply.isCompanion) {
        _finishCompanion(reply);
      } else {
        _finish(reply);
      }
      return;
    }
    try {
      await submission;
      if (_reply == reply) await run.chat!.stop();
    } catch (_) {
      if (_reply == reply) {
        run.stopping = false;
        if (_openId == reply.conversation) {
          _actionError('停止请求失败，可以再试一次');
          notifyListeners();
        }
      }
    }
  }

  void _finish(ActiveReply reply) {
    final chat = conversations
        .where((item) => item.id == reply.conversation)
        .firstOrNull;
    if (chat != null) {
      final text = reply.text.value;
      final run = reply._dsh;
      final preview = run?.replyPreview;
      _replace(
        chat.withMessages(
          [
            ...chat.messages.where((item) => item.id != reply.message),
            if (run?.cardReply case final cards?)
              ...cards
            else if (run?.replyStep case final step?)
              Message(
                reply.message,
                '',
                user: false,
                sentAt: DateTime.now().toUtc(),
                dshReply: step,
              )
            else if (chat.dshOrigin == null && text.isNotEmpty)
              Message(
                reply.message,
                text,
                user: false,
                sentAt: DateTime.now().toUtc(),
              ),
          ],
          inboxPreview: preview == null
              ? null
              : (
                  messageId: run?.cardReply?.last.id ?? reply.message,
                  text: preview,
                ),
        ),
      );
    }
    _releaseReply();
    _saveChats();
    notifyListeners();
    if (_companionQueues.isNotEmpty) _drainCompanion();
  }

  void _releaseReply() {
    // Outgoing message widgets can still paint the final frame of this notifier.
    final retired = _reply;
    _reply = null;
    retired?._dsh?.waitingForStart?.complete();
    retired?._dsh?.pacing?.cancel();
    retired?.text.dispose();
  }

  void _replace(Conversation chat) {
    _spaceSignals[chat.id]?.changed();
    _conversations.value = List.unmodifiable(
      conversations.any((item) => item.id == chat.id)
          ? conversations.map((item) => item.id == chat.id ? chat : item)
          : [chat, ...conversations],
    );
  }

  Future<void> _persist(
    Map<String, Object?> changed, {
    bool reportFailure = true,
  }) {
    final write = _write.then((_) => store.save(changed));
    _write = write.catchError((Object error, StackTrace stack) {
      if (reportFailure) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }
    });
    return write;
  }

  void _saveChats() {
    _pendingChats = conversations;
    _scheduleRecordWrite();
  }

  void _scheduleRecordWrite() {
    if (_writingChats) return;
    _writingChats = true;
    unawaited(_writeChats());
  }

  Future<void> _writeChats() async {
    try {
      while (_pendingChats != null ||
          _pendingRoles ||
          _pendingRoleGroups ||
          _roleWrite != null) {
        if (_roleWrite case final edit?) {
          try {
            await edit.commit();
            edit.done.complete();
          } catch (error, stack) {
            edit.done.completeError(error, stack);
          } finally {
            _roleWrite = null;
          }
          continue;
        }
        final snapshot = _pendingChats;
        _pendingChats = null;
        final roles = _pendingRoles ? _customRoles.value : null;
        _pendingRoles = false;
        final roleGroups = _pendingRoleGroups ? _roleGroups.value : null;
        _pendingRoleGroups = false;
        final saves = _pendingChatSaves.toList();
        _pendingChatSaves.clear();
        try {
          final json = snapshot == null
              ? null
              : await compute(encodeConversations, snapshot);
          await _persist({
            if (json != null) 'chats': json,
            if (roles != null) 'customRoles': jsonEncode(roles),
            if (roleGroups != null) 'roleGroups': jsonEncode(roleGroups),
            if (saves.isNotEmpty || roles != null) ...{
              'open': _openId,
              'draftRole': _draftRole,
              'preferredChatByRole': jsonEncode(_preferredChats.value),
            },
          });
          for (final save in saves) {
            save.complete();
          }
        } catch (error, stack) {
          for (final save in saves) {
            save.completeError(error, stack);
          }
        }
      }
    } finally {
      _writingChats = false;
    }
  }

  String _id() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @override
  void dispose() {
    commitRoleTypingSpeeds();
    _disposed = true;
    for (final signal in _spaceSignals.values) { signal.changed(); }
    closeCloud?.call();
    if (_dshPreparing != 0) unawaited(_signalPreparation(null));
    unawaited(_actionErrors.close());
    unawaited(_toolsDisabled.close());
    for (final queue in _companionQueues.values) {
      queue.dispose();
    }
    _companionQueues.clear();
    if (cloudParent == null) backgrounds.dispose();
    fonts.dispose();
    beauty.dispose();
    _reply?._dsh?.voice?.cancel();
    voiceOutput.dispose();
    portraitSignals.dispose();
    _showChatAvatars.dispose();
    portraitSize.dispose();
    spaces.removeListener(_syncNavigation);
    workFolders.dispose();
    _sidebarOrder.dispose();
    _modelPins.dispose();
    _coverNotifier?.dispose();
    _dockOrder.dispose();
    _language.dispose();
    _appearance.dispose();
    _profile.dispose();
    _display.dispose();
    _companionDisplay.dispose();
    _defaultReplyMode.dispose();
    _roleReplyModes.dispose();
    for (final speed in _roleTypingSpeeds.values) {
      speed.dispose();
    }
    _conversations.dispose();
    _customRoles.dispose();
    _galleryRoles.dispose();
    for (final photo in [..._rolePhotos.values, ..._roleCovers.values]) {
      photo.value?.evict();
      photo.dispose();
    }
    _rolePhotos.clear();
    _roleCovers.clear();
    _roleGroups.dispose();
    _contactListView.dispose();
    _preferredChats.dispose();
    _inboxMarks.dispose();
    _slowStart?.cancel();
    _service.dispose();
    _dshStatus.dispose();
    _hostGeneration.dispose();
    _remote?.close();
    _disposeDshChats();
    _clearColdHistory();
    _timer?.cancel();
    _releaseReply();
    super.dispose();
  }
}

enum DshHostStatus { idle, starting, connected, failed }

const _replies = {
  '岑舟': (
    '岑舟往壁炉里添了一小块木柴。\n\n「这个时间很少有人找上来。你看，那边的灯就是镇上的方向。」',
    '「我在这儿住了七年。」他望向窗外，「有时候也想搭一趟凌晨的客船。你呢？」',
  ),
  '许愿': (
    '她把杯子朝你推了推。\n\n「这个算试做。如果合你口味，明天我还停这里。」',
    '「先趁热喝。」许愿转身打开保温箱，「等会儿天亮了，人一多，就听不清你说话了。」',
  ),
};
