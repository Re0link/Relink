import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_state.dart';
import 'dsh_chat.dart';
import 'dsh_remote.dart';
import 'role_catalog.dart';

typedef ChatScreenState = ({
  String? conversationId,
  String roleName,
  ChatRole? savedRole,
  String? opening,
  Conversation? localHistory,
  DshChat? session,
  DshChatNodes? coldHistory,
  DshRemote? connection,
  DshModelSelection? modelSelection,
  ActiveReply? reply,
  DshPendingInput? initialInput,
  DshAttachmentInput? attachmentInput,
  bool work,
  bool needsWorkFolder,
  bool usesDsh,
  bool generating,
  bool composerGenerating,
  bool submittingAttachment,
  bool rewriting,
  String? retryingTurn,
});

final chatScreenProvider = NotifierProvider.autoDispose
    .family<ChatScreenNotifier, ChatScreenState, ChatState>(
      ChatScreenNotifier.new,
    );

class ChatScreenNotifier extends Notifier<ChatScreenState> {
  ChatScreenNotifier(this._chat);

  final ChatState _chat;

  @override
  ChatScreenState build() {
    // Streaming fragments and editor geometry have their own listeners.
    _chat.addListener(_publish);
    final profile = _chat.profile;
    profile.addListener(_publish);
    ref.onDispose(() {
      _chat.removeListener(_publish);
      profile.removeListener(_publish);
    });
    return _readScreen();
  }

  void _publish() {
    final next = _readScreen();
    if (next != state) state = next;
  }

  ChatScreenState _readScreen() {
    final conversation = _chat.current;
    final id = conversation?.id;
    final roleName = conversation?.role ?? _chat.activeRole;
    final savedRole = _chat.savedRole(roleName);
    final reply = _chat.reply;
    final generating = reply != null && reply.conversation == id;
    final initialInput = generating ? reply.initialDshInput : null;
    final session = _chat.officialChat(conversation?.dshSession);
    final attachmentInput = _chat.attachmentInputFor(conversation);
    final usesDsh =
        conversation?.dshOrigin != null ||
        session != null ||
        initialInput != null ||
        attachmentInput != null;
    final first = conversation?.messages.firstOrNull;
    final work = _chat.workMode;
    final opening = !work && conversation == null && savedRole != null
        ? _chat.roleOpening(savedRole)?.text
        : first?.id == 'role-opening'
        ? first?.text
        : null;

    return (
      conversationId: id,
      roleName: roleName,
      savedRole: savedRole,
      opening: opening,
      localHistory: usesDsh ? null : conversation,
      session: session,
      coldHistory: _chat.coldHistory(conversation?.dshSession),
      connection: _chat.dshConnection,
      modelSelection: _chat.openId.isEmpty
          ? _chat.modelSelection
          : conversation?.modelSelection,
      reply: reply,
      initialInput: initialInput,
      attachmentInput: attachmentInput,
      work: work,
      needsWorkFolder: _chat.needsWorkFolder(conversation),
      usesDsh: usesDsh,
      generating: generating,
      composerGenerating:
          generating || _chat.companionReplyQueuedFor(conversation),
      submittingAttachment: _chat.submittingAttachment,
      rewriting: _chat.rewritingDsh,
      retryingTurn: _chat.retryingDshTurn(session),
    );
  }
}
