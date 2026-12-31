import 'app_language.dart';
import 'cloud_ui.dart';
import 'cloud_host.dart';
import 'dart:async';
import 'relink_dialog.dart';
import 'library_chrome.dart' show KeyboardAnchoredDialog, libraryRoute;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

import 'package:video_player/video_player.dart';
import 'companion_chrome.dart';
import 'reply_mode_segment.dart' show SettingsSegment;
import 'portrait_actions.dart';
import 'portrait_crop.dart';
import 'companion_document.dart';
import 'companion_orb.dart';
import 'workspace_files.dart';
import 'workspace_location.dart';
import 'avatar_crop.dart';
import 'work_folder_sheet.dart';
import 'plugins.dart' show PhonePreviewAccess, RolePhoneSettings;
import 'dsh_process_activity.dart';
import 'dsh_process_icons.dart';
import 'dsh_process_ui.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, TargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide MenuAnchor;
import 'package:flutter/services.dart';

import 'state_providers.dart';
import 'chat_attachment.dart';
import 'chat_background.dart';
import 'chat_screen_provider.dart';
import 'chat_state.dart';
import 'chat_failure_ui.dart';
import 'reply_failure.dart';
import 'sticker_widgets.dart';
import 'message_menu.dart';
import 'message_quote.dart';
import 'chat_history.dart';
import 'chat_model_picker.dart';
import 'model_providers.dart';
import 'design_widgets.dart';
import 'beauty_settings.dart';
import 'chat_mist.dart';
import 'message_frame.dart';
import 'chat_display.dart';
import 'role_catalog.dart';
import 'role_memory.dart';
import 'role_profile.dart';
import 'role_photo.dart';
import 'composer.dart';
import 'composer_card_actions.dart';
import 'composer_plus_tray.dart';
import 'chat_toolbox.dart';
import 'controls.dart';
import 'dsh_chat.dart';
import 'creator_review.dart';
import 'portrait_files.dart';
import 'dsh_remote.dart';
import 'dsh_timeline.dart';
import 'message_timeline.dart';
import 'reply_waiting.dart';
import 'sidebar_presentation.dart';
import 'streaming_reply_text.dart';
import 'chat_conversation_body.dart';
import 'voice_output_widgets.dart' show ConversationVoiceScope;
import 'voice_call.dart';
export 'portrait_files.dart' show discardPortraitClips;
part 'companion_stage.dart';
part 'companion_profile.dart';
part 'companion_panels.dart';
part 'companion_edit.dart';
part 'portrait_studio.dart';
part 'portrait_video_editor.dart';

class ApprovalNavigation {
  _ChatPaneState? _pane;
  CloudLink? initialCloud;

  bool open(String id, CloudLink? link) {
    final pane = _pane;
    if (pane == null || !pane.mounted) return false;
    final route = ModalRoute.of(pane.context);
    if (route == null || !route.isActive) return false;
    Navigator.of(pane.context).popUntil((candidate) => candidate == route);
    final drawer = pane._drawer.currentState;
    if (drawer != null && drawer.active) unawaited(drawer.settle(false));
    pane._visible._stage.currentState?.change(false);
    if (link == null) {
      pane._returnLocal();
      pane._selectConversation(id);
    } else {
      pane._chooseRole(link.role);
      pane._selectCloud(link, id);
    }
    return true;
  }
}

class ChatPage extends StatelessWidget {
  const ChatPage({
    super.key,
    required this.chat,
    required this.draft,
    required this.focus,
    this.approvals,
    this.onClosePreview,
    this.startCall = false,
  });
  final ChatState chat;
  final TextEditingController draft;
  final FocusNode focus;
  final ApprovalNavigation? approvals;
  final VoidCallback? onClosePreview;
  final bool startCall;

  @override
  Widget build(BuildContext context) => _ChatPane(
    chat: chat,
    approvals: approvals,
    draft: draft,
    focus: focus,
    onClosePreview: onClosePreview,
    startCall: startCall,
  );
}

class _ChatPane extends StatefulWidget {
  const _ChatPane({
    super.key,
    required this.chat,
    this.approvals,
    this.draft,
    this.focus,
    this.onClosePreview,
    this.startCall = false,
    this.link,
    this.openDrawer,
  });
  final ChatState chat;
  final TextEditingController? draft;
  final FocusNode? focus;
  final VoidCallback? onClosePreview, openDrawer;
  final bool startCall;
  final CloudLink? link;
  final ApprovalNavigation? approvals;

  @override
  State<_ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends State<_ChatPane> {
  late final _draft =
      widget.draft ??
      TextEditingController.fromValue(widget.chat.readComposer());
  late final _focus = widget.focus ?? FocusNode();
  final _drawer = GlobalKey<PushSidebarState>();
  final _history = GlobalKey<ChatHistoryState>();
  final _remotePane = GlobalKey<_ChatPaneState>();
  CloudLink? _selected;
  _ChatPaneState get _visible => _remotePane.currentState ?? this;

  void _checkConnection() {
    if (CloudHosts.of(widget.chat).value != _selected) _returnLocal();
  }

  void _returnLocal() {
    if (_selected == null) return;
    CloudHosts.of(widget.chat).removeListener(_checkConnection);
    setState(() => _selected = null);
  }

  void _selectCloud(CloudLink link, String id) {
    if (link.closed ||
        CloudHosts.of(widget.chat).forRole(widget.chat.activeRole) != link)
      return;
    if (_selected == link) {
      _remotePane.currentState?._selectConversation(id);
      return;
    }
    _focus.unfocus();
    _stashDraft();
    link.chat.open(id);
    CloudHosts.of(widget.chat).addListener(_checkConnection);
    setState(() => _selected = link);
  }

  ({String id, Future<void> ready})? _openingHistory;
  final _tailEnd = ValueNotifier<MessageTailEnd?>(null);
  final _inputEdit = ValueNotifier<_InputEdit?>(null);
  final _attachments = ValueNotifier<List<ChatAttachment>>(const []);
  final _quote = ValueNotifier<MessageQuote?>(null);
  final _plusOpen = ValueNotifier(false);
  final _stage = GlobalKey<_CompanionStageState>();
  final _call = GlobalKey<VoiceCallHostState>();

  void _openCall() {
    _plusOpen.value = false;
    _focus.unfocus();
    _call.currentState?.open();
  }

  late final _composerInput = Listenable.merge([
    _inputEdit,
    _attachments,
    _quote,
  ]);
  bool _pickingAttachment = false;
  bool _modelPickerOpen = false;
  bool _draftHasContent = false;
  bool _previewExpanded = false;
  String _observedDraftText = '';

  late final StreamSubscription<String> _actionErrors;
  late final StreamSubscription<String> _toolsDisabled;

  @override
  void initState() {
    super.initState();
    widget.link?.attach();
    widget.approvals?._pane = this;
    final initial = widget.approvals?.initialCloud;
    widget.approvals?.initialCloud = null;
    if (initial != null &&
        !initial.closed &&
        CloudHosts.of(widget.chat).value == initial) {
      _selected = initial;
      CloudHosts.of(widget.chat).addListener(_checkConnection);
    }
    _actionErrors = widget.chat.actionErrors.listen((message) {
      if (mounted &&
          _selected == null &&
          ModalRoute.isCurrentOf(context) == true) {
        showChatError(context, message);
      }
    });
    _toolsDisabled = widget.chat.toolsDisabled.listen((model) {
      if (mounted &&
          _selected == null &&
          ModalRoute.isCurrentOf(context) == true) {
        unawaited(showToolsDisabled(context, model));
      }
    });
    if (widget.onClosePreview == null) {
      _draftLifecycle = AppLifecycleListener(onHide: _stashDraft);
    }
    _observedDraftText = _draft.text;
    _draftHasContent = _observedDraftText.trim().isNotEmpty;
    _draft.addListener(_draftChanged);
    if (widget.startCall) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) _openCall();
      });
    }
    if (widget.onClosePreview != null) {
      widget.chat.prepareDshDraft(_observedDraftText);
    }
  }

  void _draftChanged() {
    final text = _draft.text;
    if (_observedDraftText == text) return;
    _observedDraftText = text;
    if (widget.onClosePreview != null) widget.chat.prepareDshDraft(text);
    final hasContent = text.trim().isNotEmpty;
    if (_draftHasContent && !hasContent) widget.chat.companionDraftCleared();
    _draftHasContent = hasContent;
  }

  Future<void> _openDrawer() async {
    if (widget.openDrawer case final open?) {
      open();
      return;
    }
    final drawer = _drawer.currentState;
    if (drawer != null && !drawer.active) await drawer.settle(true);
  }

  AppLifecycleListener? _draftLifecycle;

  void _stashDraft() {
    widget.chat.keepComposer(_inputEdit.value?.priorDraft ?? _draft.value);
  }

  void _restoreDraft({String? prompt}) {
    _draft.value = widget.chat.readComposer(prompt: prompt);
  }

  void _afterRemoval() {
    if (!mounted) return;
    _leaveInput();
    _restoreDraft();
  }

  void _closeDeletedRole() {
    _draftLifecycle?.dispose();
    _draftLifecycle = null;
    _draft.clear();
    unawaited(Navigator.maybePop(context));
  }

  void _switchMode(bool work) {
    final chat = widget.chat;
    if (chat.workMode == work) return;
    _focus.unfocus();
    _leaveInput();
    _stashDraft();
    chat.switchWorkMode(work);
    _restoreDraft();
    final ready = chat.prepareLocalChat();
    _openingHistory = ready == null ? null : (id: chat.openId, ready: ready);
  }

  Future<void> _startWork(WorkFolder folder, [int? template]) async {
    final chat = widget.chat;
    final item = template == null ? null : workTemplates[template];
    if (chat.existingRoleId(chat.activeRole) != folder.roleId || !chat.workMode)
      return;
    if (!folder.scoped) {
      final updated = await addWorkFolderSheet(
        context,
        chat,
        chat.activeRole,
        editing: folder,
      );
      if (!mounted ||
          updated == null ||
          chat.existingRoleId(chat.activeRole) != updated.roleId ||
          !chat.workMode)
        return;
      folder = updated;
    }
    _selectConversation(
      chat.startWork(chat.activeRole, folder, title: item?.$1),
      prompt: item?.$3,
    );
  }

  Future<void> _pickWork() async {
    final role = widget.chat.activeRole;
    if (widget.chat.cloudOrigin != null) {
      _startWork(widget.chat.defaultFolderFor(role));
      return;
    }
    final folder = await chooseWorkFolder(context, widget.chat, role);
    if (mounted &&
        folder != null &&
        widget.chat.activeRole == role &&
        widget.chat.workMode)
      _startWork(folder);
  }

  void _selectConversation(String id, {String? prompt}) {
    _focus.unfocus();
    if (id == widget.chat.openId) {
      if (_draft.text.isEmpty && prompt != null) _restoreDraft(prompt: prompt);
      return;
    }
    _leaveInput();
    _stashDraft();
    _openHistory(id);
    _restoreDraft(prompt: prompt);
  }

  void _openHistory(String id) {
    final chat = widget.chat;
    if (id.isNotEmpty && id == chat.openId) return;
    chat.open(id);
    if (chat.openId != id) return;
    final ready = chat.prepareLocalChat();
    _openingHistory = ready == null ? null : (id: id, ready: ready);
  }

  @override
  void dispose() {
    if (widget.approvals?._pane == this) widget.approvals?._pane = null;
    if (_selected != null)
      CloudHosts.of(widget.chat).removeListener(_checkConnection);
    unawaited(_actionErrors.cancel());
    unawaited(_toolsDisabled.cancel());
    if (_draftLifecycle != null) _stashDraft();
    _draftLifecycle?.dispose();
    _draft.removeListener(_draftChanged);
    if (_inputEdit.value case final edit?) _draft.value = edit.priorDraft;
    _inputEdit.dispose();
    _attachments.dispose();
    _quote.dispose();
    _plusOpen.dispose();
    _tailEnd.dispose();
    if (widget.draft == null) _draft.dispose();
    if (widget.focus == null) _focus.dispose();
    widget.link?.detach();
    super.dispose();
  }

  void _chooseRole(String role) {
    final chat = widget.chat;
    if (chat.activeRole == role) return;
    _leaveInput();
    _stashDraft();
    final first = chat.conversationForRole(role);
    if (first == null || chat.pendingMode(role)) {
      chat.newConversation(role, work: chat.pendingWork(role));
    } else {
      _openHistory(first.id);
    }
    _restoreDraft();
  }

  void _openPortrait(ChatRole role, String prompt) {
    if (!mounted) return;
    _stage.currentState?.change(false);
    _leaveInput();
    _stashDraft();
    _openHistory(widget.chat.startPortraitWork(role.name, prompt: prompt));
    _restoreDraft(prompt: prompt);
    _focus.requestFocus();
  }

  Future<void> _editRole(ChatRole role) async {
    if (_stage.currentState case final stage?) {
      stage.change(true);
      return;
    }
    await openRoleProfile(
      context,
      widget.chat,
      role: role,
      onPortrait: _openPortrait,
      onDeleted: _closeDeletedRole,
    );
  }

  Future<void> _openModelPicker(
    ChatModelAnchor anchor, {
    ChatPickerStart start = ChatPickerStart.main,
  }) async {
    if (_modelPickerOpen) return;
    final chat = widget.chat;
    final remote = chat.dshConnection;
    if (remote == null) {
      showChatError(context, '连接恢复后可选择模型');
      return;
    }
    final id = chat.openId;
    final role = chat.activeRole;
    bool stillCurrent() =>
        mounted &&
        chat.openId == id &&
        chat.activeRole == role &&
        identical(chat.dshConnection, remote);
    _modelPickerOpen = true;
    final providers = ProviderScope.containerOf(anchor.context, listen: false);
    try {
      await showChatModelPicker(
        anchor,
        remote,
        providers.read(chatModelCatalogProvider(remote).future),
        chat.modelSelection,
        (selection) async {
          if (!stillCurrent()) return;
          await chat.chooseChatModel(remote, selection);
          if (mounted && identical(chat.dshConnection, remote)) {
            refreshModelSettings(providers, remote);
          }
        },
        mist: true,
        start: start,
        reloadCatalog: () => readFreshChatModelCatalog(providers, remote),
        readParameters: chat.modelParametersFor,
        saveParameters: (route, parameters) {
          if (stillCurrent()) chat.saveChatModelParameters(route, parameters);
        },
        replyMode: chatReplyModePicker(chat, role, stillCurrent),
        readPermissions: () async {
          if (!stillCurrent()) {
            throw const DshRemoteError('permission/session', '对话已切换');
          }
          return chat.readChatPermissions(remote);
        },
        savePermission: (id) async {
          if (!stillCurrent()) {
            throw const DshRemoteError('permission/session', '对话已切换');
          }
          await chat.selectChatPermission(remote, id);
        },
        savesDefaultPermission: identical(remote, chat.localDshConnection),
      );
    } finally {
      chat.commitRoleTypingSpeeds();
      _modelPickerOpen = false;
    }
  }

  void _quoteMessage(MessageQuote quote) {
    _endEdit();
    _quote.value = quote;
    _focus.requestFocus();
  }

  bool _sendMessage(String text) {
    final chat = widget.chat;
    final companion = chat.acceptsCompanionInput(
      chat.replyModeForRole(chat.activeRole),
    );
    final active = chat.reply;
    if (chat.rewritingDsh ||
        active != null &&
            (active.conversation != chat.openId ||
                !(active.canSteer || companion && active.isCompanion) ||
                _inputEdit.value != null)) {
      return false;
    }
    final files = _attachments.value;
    if (_inputEdit.value case final edit?) {
      edit.submit(text, files, () {
        if (mounted && identical(_inputEdit.value, edit)) _endEdit();
      });
      return false;
    }
    final quote = _quote.value;
    final message = withMessageQuote(text, quote);
    if (files.isNotEmpty) {
      unawaited(_sendAttachments(message, files));
      return false;
    }
    bool submit() =>
        chat.send(message, hasDraft: () => mounted && _draftHasContent);
    final sent = _call.currentState?.sendFromChat(message, submit) ?? submit();
    if (!sent) return false;
    _quote.value = null;
    if (!companion && active == null) _focus.unfocus();
    return true;
  }

  Future<void> _confirmDelete(String id, [CloudLink? link]) async {
    final target = link?.chat ?? widget.chat;
    final confirmed = await confirmRelink(
      context,
      title: '删除这段对话？',
      detail: link == null ? '这段对话和其中的消息将从本机移除。' : '这段对话和其中的消息将从云主机移除。',
      action: '删除',
      destructive: true,
    );
    if (!mounted || confirmed != true || link?.closed == true) return;
    try {
      final active = target.openId == id;
      await target.delete(id);
      if (mounted && active && target.openId != id) {
        if (link == null) _afterRemoval();
        if (link != null && link == _selected)
          _remotePane.currentState?._afterRemoval();
      }
    } catch (error) {
      if (!mounted) return;
      showChatError(context, '未能完成对话删除，请重试');
    }
  }

  Future<void> _sendAttachments(String text, List<ChatAttachment> files) async {
    final draft = _draft.value;
    final quote = _quote.value;
    final id = widget.chat.openId;
    final role = widget.chat.activeRole;
    final wasFocused = _focus.hasFocus;
    var queued = false;
    final accepted = await widget.chat.sendAttachments(
      text,
      files,
      onQueued: () {
        queued = true;
        _focus.unfocus();
        _attachments.value = const [];
        _quote.value = null;
        _draft.clear();
      },
    );
    if (!mounted ||
        accepted ||
        !queued ||
        widget.chat.openId != id ||
        widget.chat.activeRole != role ||
        _draft.text.isNotEmpty ||
        _attachments.value.isNotEmpty)
      return;
    _attachments.value = files;
    _quote.value ??= quote;
    _draft.value = draft;
    if (wasFocused) _focus.requestFocus();
  }

  void _edit(Message message) =>
      _beginEdit(message.id, message.text, const [], (text, _, accepted) {
        if (widget.chat.edit(message, text)) accepted();
      });

  void _editDsh(DshChat session, DshChatRow input, int? part) => _beginEdit(
    part == null ? input.key : '${input.key}:$part',
    part == null ? input.text : input.inputPart(part) ?? '',
    input.attachments,
    (text, files, accepted) => unawaited(
      widget.chat.restartDsh(
        session,
        input,
        replacement: text,
        replacementPart: part,
        attachments: files,
        onAccepted: accepted,
      ),
    ),
  );

  void _beginEdit(
    String key,
    String text,
    List<ChatAttachment> files,
    _SubmitEdit submit,
  ) {
    if (widget.chat.reply != null || widget.chat.rewritingDsh) return;
    _quote.value = null;
    final current = _inputEdit.value;
    if (current?.key == key) {
      _focus.requestFocus();
      return;
    }
    final parsed = splitMessageQuote(text);
    _inputEdit.value = _InputEdit(
      key,
      current?.priorDraft ?? _draft.value,
      current?.priorFiles ?? _attachments.value,
      (next, files, accepted) =>
          submit(withMessageQuote(next, parsed.quote), files, accepted),
    );
    _attachments.value = files;
    _draft.value = TextEditingValue(
      text: parsed.body,
      selection: TextSelection.collapsed(offset: parsed.body.length),
    );
    _focus.requestFocus();
  }

  void _endEdit() {
    final edit = _inputEdit.value;
    if (edit == null) return;
    _inputEdit.value = null;
    _attachments.value = edit.priorFiles;
    _draft.value = edit.priorDraft;
    _focus.unfocus();
  }

  void _leaveInput() {
    _plusOpen.value = false;
    _endEdit();
    _attachments.value = const [];
    _quote.value = null;
  }

  ReplyMenu _replyMenu(
    String id, {
    DshChat? source,
    DshChatRow? input,
    Message? message,
    bool wholeReply = false,
  }) => ReplyMenu((action, expected, replacement) async {
    if (!mounted || widget.chat.openId != id) return;
    final branch = await widget.chat.reviseReply(
      action,
      conversation: id,
      source: source,
      input: input,
      message: message,
      wholeReply: wholeReply,
      expected: expected,
      replacement: replacement,
    );
    if (mounted && branch != null && widget.chat.openId == id)
      _selectConversation(branch);
  });

  ReplyMenu _openingMenu(String id, String role) => ReplyMenu((
    action,
    expected,
    replacement,
  ) async {
    bool stillHere() =>
        mounted && widget.chat.openId == id && widget.chat.activeRole == role;
    if (!stillHere()) return;
    final target = await widget.chat.reviseOpening(
      action,
      conversation: id,
      openingRole: role,
      expected: expected,
      replacement: replacement,
    );
    if (target != null && stillHere()) _selectConversation(target);
  });

  Future<void> _deleteVoice(String conversation, Message message) async {
    try {
      await widget.chat.deleteVoiceMessage(conversation, message.id);
    } on Exception {
      if (mounted) showChatError(context, '删除语音失败');
    }
  }

  Future<void> _exportSessionLog() async {
    final chat = widget.chat;
    final record = chat.current;
    final session = record?.dshSession;
    final remote = chat.dshConnection;
    if (record == null || session == null || session.isEmpty) {
      showChatError(context, uiLabel(context, '当前对话还没有可下载的日志'));
      return;
    }
    if (remote == null || record.dshOrigin != chat.dshOrigin) {
      showChatError(context, uiLabel(context, '连接恢复后可下载日志'));
      return;
    }

    bool current() =>
        mounted &&
        identical(chat, widget.chat) &&
        identical(remote, chat.dshConnection) &&
        chat.openId == record.id &&
        chat.current?.dshSession == session;
    try {
      designNotice(context, '正在准备会话日志和附件…');
      final saved = await remote.exportSessionLog(session, (file) async {
        if (!current() || ModalRoute.isCurrentOf(context) == false)
          return false;
        final name = file.uri.pathSegments.last;
        if (defaultTargetPlatform == TargetPlatform.android) {
          return await workspaceChannel.invokeMethod<bool>('exportResource', {
                'path': file.path,
                'name': name,
                'mime': 'application/zip',
              }) ==
              true;
        }
        final dest = await getSaveLocation(suggestedName: name);
        if (dest == null) return false;
        await file.copy(dest.path);
        return true;
      });
      if (mounted && saved && current()) designNotice(context, '会话日志已保存');
    } on Exception catch (error) {
      if (!mounted || chat.openId != record.id) return;
      final message = switch (error) {
        DshRemoteError(code: 'export/unavailable') => '找不到会话日志或服务不支持导出',
        FileSystemException() || PlatformException() => '保存失败，请重试',
        _ => '下载失败，请稍后重试',
      };
      showChatError(context, uiLabel(context, message));
    }
  }

  Future<void> _usePlus(
    String? source,
    bool restoreFocus, {
    ChatModelAnchor? commands,
  }) async {
    if (_pickingAttachment || widget.chat.rewritingDsh) return;
    _pickingAttachment = true;
    final edit = _inputEdit.value;
    final conversation = widget.chat.openId;
    final role = widget.chat.activeRole;
    bool sameInput() =>
        mounted &&
        identical(edit, _inputEdit.value) &&
        widget.chat.openId == conversation &&
        widget.chat.activeRole == role;
    _focus.unfocus();
    try {
      if (commands != null) {
        final chat = widget.chat;
        final action = await showMemoryCommands(context);
        if (!mounted || !sameInput() || action == null) return;
        if (action == '/export') {
          await _exportSessionLog();
        } else if (action == '/compact') {
          await organizeConversationMemory(
            context,
            chat,
            onOpen: (archive) {
              if (mounted)
                openMemoryFiles(
                  context,
                  chat,
                  chat.role(role),
                  archive: archive,
                );
            },
          );
        } else if (commands.context.mounted) {
          await _openModelPicker(
            commands,
            start: action == '/model'
                ? ChatPickerStart.models
                : ChatPickerStart.permissions,
          );
        }
        return;
      }
      if (source == null) {
        await showConversationToolbox(context, widget.chat);
        return;
      }
      if (!sameInput()) return;
      final file = await widget.chat.store.pickChatAttachment(source);
      if (file != null && sameInput())
        _attachments.value = [..._attachments.value, file];
    } on PlatformException {
      if (mounted && sameInput()) {
        showChatError(context, '无法打开附件，请检查文件和访问权限');
      }
    } finally {
      _pickingAttachment = false;
      if (restoreFocus && sameInput()) _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.onClosePreview != null || widget.link != null
      ? _chat(context)
      : PushSidebar(
          key: _drawer,
          width: 288,
          radius: 46,
          overlap: 0,
          canOpen: () =>
              _visible._stage.currentState?.profile != true &&
              _visible._call.currentState?.active != true,
          onOpen: () {
            _visible._focus.unfocus();
            _visible._plusOpen.value = false;
          },
          onBack: () => _history.currentState?.consumeBack() ?? false,
          panel: (_, leave) => ChatHistory(
            key: _history,
            chat: widget.chat,
            activeCloud: _selected,
            onCloud: (link, id) => leave(() => _selectCloud(link, id)),
            onCloudDelete: (link, id) => _confirmDelete(id, link),
            onOpen: (id) => leave(() {
              _returnLocal();
              _selectConversation(id);
            }),
            onMode: (work) => _visible._switchMode(work),
            onWork: (folder) => leave(() => _localWork(folder)),
            onTemplate: (folder, index) =>
                leave(() => _localWork(folder, index)),
            onNew: () => leave(() {
              _returnLocal();
              _selectConversation('');
            }),
            onRole: (role) {
              _returnLocal();
              _chooseRole(role);
            },
            onDelete: _confirmDelete,
            onActiveFolderRemoved: _afterRemoval,
          ),
          child: _selected == null
              ? _chat(context)
              : _ChatPane(
                  key: _remotePane,
                  chat: _selected!.chat,
                  link: _selected,
                  openDrawer: _openDrawer,
                ),
        );

  void _localWork(WorkFolder folder, [int? index]) {
    _returnLocal();
    _switchMode(true);
    _startWork(folder, index);
  }

  List<MenuAction> _headerActions(BuildContext context, ChatRole role) {
    final backgroundScope = widget.chat.chatBackgroundScope(role.name);
    final cover = widget.chat.roleCover(role.name);
    final coverAsset = role.card;
    return [
      if (widget.chat.workMode)
        MenuAction('newChat', '新建创造', _pickWork)
      else
        MenuAction('newChat', '新建对话', () => _selectConversation('')),
      MenuAction('history', '历史会话', _openDrawer),
      MenuAction('memory', '对话记忆', () {
        _focus.unfocus();
        openMemoryFiles(context, widget.chat, role);
      }),
      MenuAction('profile', '角色详情', () => _editRole(role)),
      MenuAction('wallpaper', '聊天背景', () {
        _focus.unfocus();
        unawaited(
          openChatBackground(
            context,
            library: widget.chat.backgrounds,
            scope: backgroundScope,
            cover: cover,
            coverAsset: coverAsset,
            portrait: backgroundPortrait(
              role,
              widget.chat.rolePhoto(role.name),
            ),
            pick: widget.chat.store.pickChatBackgrounds,
          ),
        );
      }),
      MenuAction('beauty', '装扮美化', () {
        _focus.unfocus();
        Navigator.of(context).push(
          pageRoute<void>(context, (_) => BeautySettings(chat: widget.chat)),
        );
      }),
    ];
  }

  Widget _chat(BuildContext context) => Consumer(
    builder: (context, ref, _) {
      final screen = ref.watch(chatScreenProvider(widget.chat));
      final conversationId = screen.conversationId;
      Widget withVoicePlayback(Widget child) => ConversationVoiceScope(
        output: widget.chat.voiceOutput,
        conversation: conversationId,
        child: widget.onClosePreview != null
            ? child
            : VoiceCallHost(key: _call, chat: widget.chat, child: child),
      );
      final role = screen.savedRole ?? widget.chat.role(screen.roleName);
      final backgroundScope = widget.chat.chatBackgroundScope(role.name);
      final cover = widget.chat.roleCover(role.name);
      final coverAsset = role.card;
      final opening = screen.opening;
      final localTimeline =
          screen.localHistory ??
          (opening == null || screen.usesDsh
              ? null
              : Conversation('role-opening:${role.name}', role.name, [
                  Message('role-opening', opening, user: false),
                ]));
      final rolePhoto = widget.chat.rolePhoto(role.name);
      final official = screen.session;
      final reply = screen.reply;
      final generating = screen.generating;
      final attachmentInput = screen.attachmentInput;
      final waitingForReply =
          generating || screen.submittingAttachment && attachmentInput != null;
      final portraitBusy =
          screen.composerGenerating ||
          waitingForReply ||
          screen.retryingTurn != null;
      final canRestart =
          widget.onClosePreview == null &&
          reply == null &&
          !portraitBusy &&
          !screen.rewriting;
      final steering = generating && reply?.canSteer == true;
      final companionInput = generating && reply?.isCompanion == true;
      final accepting = reply == null || steering || companionInput;
      final timelineId = conversationId ?? attachmentInput?.conversationId;
      final usesDsh = screen.usesDsh;
      final preview = widget.onClosePreview;
      final latestOnly = preview != null && !_previewExpanded;
      final portraitSize = _portraitSide(
        context,
        ref.watch(portraitSizeProvider(widget.chat)),
      );
      // Only the idle header sets the transcript origin. The caption's
      // second line overlays it without moving the first message.
      final idleReadingInset = preview == null
          ? MediaQuery.viewPaddingOf(context).top +
                (portraitSize == 0 ? 64 : portraitSize + 46)
          : 0.0;
      final entering =
          preview != null ||
          ModalRoute.of(context)?.animation?.status == AnimationStatus.forward;
      void reportTail(MessageTailEnd? end) {
        if (!mounted) return;
        final current = widget.chat.current;
        if (current?.id == conversationId &&
            identical(
              widget.chat.officialChat(current?.dshSession),
              official,
            )) {
          _tailEnd.value = end;
        }
      }

      Future<void> menu(BuildContext anchor) async {
        final box = anchor.findRenderObject()! as RenderBox;
        final overlay = Navigator.of(
          anchor,
        ).overlay!.context.findRenderObject();
        final rect =
            box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
        final selected = await showChatMenu(
          anchor,
          rect,
          _headerActions(context, role),
        );
        if (anchor.mounted && widget.chat.activeRole == role.name)
          selected?.run();
      }

      Widget timeline(BuildContext context) => Consumer(
        builder: (context, ref, _) {
          final readingInset = VoiceCallScope.activeOf(context)
              ? MediaQuery.viewPaddingOf(context).top +
                    callPortraitSide(context) +
                    72
              : idleReadingInset;
          final mode = ref.watch(
            roleReplyModeProvider((widget.chat, role.name)),
          );
          final display = ref.watch(
            chatModeDisplayProvider((widget.chat, mode)),
          );
          final toolbar = mode == ReplyMode.assistant && display.replyToolbar;
          final keepActions = canRestart || (preview == null && toolbar);
          final openingMenu = opening != null && keepActions
              ? _openingMenu(conversationId ?? '', role.name)
              : null;
          final transcript = ChatTranscriptTransition(
            identity: timelineId,
            // First send assigns a real ID to the visible draft. Starting
            // a transcript fade here blanks even the existing greeting.
            skipFade:
                entering ||
                attachmentInput != null ||
                screen.composerGenerating,
            child: usesDsh
                ? Consumer(
                    builder: (_, ref, _) {
                      final (messages, failures) = ref.watch(
                        conversationsProvider(widget.chat).select((_) {
                          final current = widget.chat.current;
                          return current != null && current.id == conversationId
                              ? (current.messages, current.failures)
                              : const (<Message>[], <String, ReplyFailure?>{});
                        }),
                      );
                      return DshTimeline(
                        choiceChat: preview == null ? widget.chat : null,
                        onCloudSignIn: widget.link == null
                            ? null
                            : (ctx, retry) => showCloudAccount(
                                ctx,
                                widget.chat,
                                canRetry: retry,
                              ),
                        hasDraft: () => mounted && _draftHasContent,
                        key: PageStorageKey(timelineId),
                        chat: official,
                        coldHistory: screen.coldHistory,
                        display: display,
                        layout: mode,
                        role: role,
                        voiceOutput: widget.chat.voiceOutput,
                        rolePhoto: rolePhoto,
                        initialInput: screen.initialInput,
                        opening: opening,
                        openingMenu: openingMenu,
                        attachmentInput: attachmentInput,
                        companionMessages: messages,
                        failures: failures,
                        onDismissFailure: conversationId == null
                            ? null
                            : (request) => widget.chat.dismissFailure(
                                conversationId,
                                request,
                              ),
                        onResend: canRestart && conversationId != null
                            ? (request) => widget.chat.retryPending(
                                conversationId,
                                request,
                              )
                            : null,
                        onQuote: preview == null ? _quoteMessage : null,
                        onDeleteVoice: preview == null && conversationId != null
                            ? (message) => unawaited(
                                _deleteVoice(conversationId, message),
                              )
                            : null,
                        retryingTurn: screen.retryingTurn,
                        showNewTurn: waitingForReply,
                        replyBusy: !canRestart,
                        readingInset: readingInset,
                        topGap: preview == null
                            ? MessageTimeline.defaultTopGap
                            : 22,
                        bottomUnderlay: preview == null
                            ? chatComposerUnderlay
                            : 0,
                        bottomGap: preview == null
                            ? chatMessageBottomGap
                            : MessageTimeline.defaultBottomGap,
                        latestOnly: latestOnly,
                        onTailEnd: reportTail,
                        replyMenu:
                            keepActions &&
                                official != null &&
                                conversationId != null
                            ? (input, message) => _replyMenu(
                                conversationId,
                                source: official,
                                input: input,
                                message: message,
                                wholeReply:
                                    toolbar &&
                                    message?.companionBubble != null &&
                                    !Message.isAssistantMediaGroup(
                                      message?.companionGroup,
                                    ),
                              )
                            : null,
                        onEdit: canRestart && official != null
                            ? (input, part) => _editDsh(official, input, part)
                            : null,
                        onRetry: keepActions && official != null
                            ? (input) => widget.chat.restartDsh(official, input)
                            : null,
                      );
                    },
                  )
                : localTimeline == null
                ? const SizedBox.expand(key: ValueKey('empty'))
                : _MessageList(
                    key: PageStorageKey(localTimeline.id),
                    conversation: localTimeline,
                    openingMenu: openingMenu,
                    chat: widget.chat,
                    companion: mode == ReplyMode.companion,
                    display: display,
                    role: role,
                    rolePhoto: rolePhoto,
                    reply: generating ? reply : null,
                    readingInset: readingInset,
                    latestOnly: latestOnly,
                    preview: preview != null,
                    onTailEnd: reportTail,
                    canAct: canRestart && localTimeline.dshOrigin == null,
                    onQuote: preview == null ? _quoteMessage : null,
                    onEdit: _edit,
                    onRetry: widget.chat.retry,
                    replyMenu: (message) =>
                        _replyMenu(localTimeline.id, message: message),
                  ),
          );
          final history = _openingHistory;
          if (history == null || history.id != timelineId) return transcript;
          return FutureBuilder<void>(
            future: history.ready,
            builder: (_, snapshot) =>
                snapshot.connectionState == ConnectionState.waiting
                ? const SizedBox.expand()
                : transcript,
          );
        },
      );
      Widget composer(BuildContext context, {double? availableHeight}) {
        return ListenableBuilder(
          listenable: _composerInput,
          builder: (context, _) => Consumer(
            builder: (context, ref, _) => Composer(
              draft: _draft,
              session: official,
              contextMeter:
                  (official?.nodes ?? screen.coldHistory)?.contextMeter,
              focus: _focus,
              chat: widget.chat,
              generatingHere: screen.composerGenerating,
              allowSendWhileGenerating:
                  steering && _inputEdit.value == null ||
                  companionInput && _attachments.value.isEmpty ||
                  reply == null && screen.composerGenerating,
              busy: !accepting || screen.rewriting,
              onSend: _sendMessage,
              editing: _inputEdit.value != null,
              quote: _quote.value == null
                  ? null
                  : MessageQuoteStrip(_quote.value!, () => _quote.value = null),
              onCancelEdit: screen.rewriting ? null : _endEdit,
              attachments: _attachments.value,
              plus:
                  widget.chat.store.canPickChatAttachments &&
                      (conversationId == null || usesDsh) &&
                      !screen.rewriting
                  ? ComposerPlusActions(
                      open: _plusOpen,
                      onCall: _openCall,
                      onPick: _usePlus,
                      onToolbox: (restoreFocus) => _usePlus(null, restoreFocus),
                      onCommands: (anchor, restoreFocus) =>
                          _usePlus(null, restoreFocus, commands: anchor),
                      loadCards: () =>
                          composerCardTemplates(widget.chat.dshConnection),
                      sendCard: (template, title, second, amount) {
                        final sent =
                            _inputEdit.value == null &&
                            sendComposerCard(
                              widget.chat,
                              template,
                              title,
                              second,
                              amount,
                              hasDraft: () => mounted && _draftHasContent,
                            );
                        if (!sent) showChatError(context, '卡片没有发送，请稍后重试');
                        return sent;
                      },
                    )
                  : screen.rewriting
                  ? null
                  : ComposerPlusActions(open: _plusOpen, onCall: _openCall),
              onRemoveAttachment: screen.rewriting
                  ? null
                  : (file) {
                      _attachments.value = [
                        for (final item in _attachments.value)
                          if (!identical(item, file)) item,
                      ];
                    },
              loadAttachmentImage: official == null
                  ? null
                  : (file) => official.remote.attachmentImage(
                      official.sessionId,
                      file,
                    ),
              onModel: _openModelPicker,
              modelCatalog: screen.connection == null
                  ? null
                  : ref.watch(
                      chatModelCatalogProvider(screen.connection!).future,
                    ),
              readModelSelection: () => screen.modelSelection,
              embedded: preview != null,
              textHeightExcludesKeyboard: availableHeight != null,
              availableTextHeight:
                  availableHeight ??
                  MediaQuery.sizeOf(context).height -
                      MediaQuery.viewPaddingOf(context).top -
                      132,
            ),
          ),
        );
      }

      if (preview != null) {
        return withVoicePlayback(
          LayoutBuilder(
            builder: (context, viewport) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            icon: Icon(
                              _previewExpanded
                                  ? Icons.expand_more_rounded
                                  : Icons.expand_less_rounded,
                              size: 16,
                            ),
                            label: Text(
                              uiLabel(
                                context,
                                _previewExpanded ? '只看最新一组' : '展开较早的对话',
                              ),
                            ),
                            onPressed: () => setState(
                              () => _previewExpanded = !_previewExpanded,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          ConversationVoiceScope.of(context)?.close();
                          preview();
                        },
                        tooltip: uiLabel(context, '关闭对话'),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: AnimatedSize(
                    duration: Duration(
                      milliseconds: context.reducedMotion ? 0 : 320,
                    ),
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: _previewExpanded ? 360 : 152,
                      ),
                      child: timeline(context),
                    ),
                  ),
                ),
                CreatorReview(
                  session: official,
                  chat: widget.chat,
                  availableHeight: viewport.maxHeight - 64,
                  composer: composer(
                    context,
                    // The preview already shrinks with the keyboard. Leave room
                    // for its header and the expanded composer's controls.
                    availableHeight: viewport.maxHeight - 132,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final surface = chatSurface(context);
      final scaffold = Scaffold(
        backgroundColor: surface,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          top: false,
          bottom: false,
          child: ChatConversationBody(
            color: surface,
            background: ChatBackground(
              library: widget.chat.backgrounds,
              scope: backgroundScope,
              cover: cover,
              coverAsset: coverAsset,
              portrait: backgroundPortrait(role, rolePhoto),
            ),
            composerFocus: _focus,
            readingInset: 0,
            tailEnd: _tailEnd,
            header: const SizedBox.shrink(),
            timeline: timeline(context),
            composer: CreatorReview(
              session: official,
              chat: widget.chat,
              composer: screen.needsWorkFolder
                  ? SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                      child: FilledButton.icon(
                        onPressed: _pickWork,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          backgroundColor: const Color(0xff0064e0),
                          foregroundColor: Colors.white,
                        ),
                        icon: companionIcon('folderPlus', 20, Colors.white),
                        label: Text(uiLabel(context, '工作目录已更换，重新选择')),
                      ),
                    )
                  : composer(context),
            ),
            notices: [
              if (reply != null && !generating)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    uiLabel(context, '另一段对话正在回复'),
                    style: TextStyle(
                      color: context.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      return withVoicePlayback(
        ScaffoldKeyboardInsets(
          child: Consumer(
            child: scaffold,
            builder: (context, ref, child) {
              // Profile-only edits do not publish a new chat screen. Keep the
              // transcript and composer out of this role subscription.
              final activeRole = ref.watch(
                savedRolesProvider(widget.chat).select(
                  (roles) =>
                      roles.where((r) => r.name == role.name).firstOrNull,
                ),
              );
              return _CompanionStage(
                key: _stage,
                preview: preview != null,
                onPortrait: (prompt) =>
                    _openPortrait(activeRole ?? role, prompt),
                chat: widget.chat,
                role: activeRole ?? role,
                child: child!,
                nodes: official?.nodes ?? screen.coldHistory,
                connection: official?.status,
                conversationId: conversationId,
                generating: portraitBusy,
                history: _openDrawer,
                menu: menu,
                onDelete: _closeDeletedRole,
                dismissInput: () {
                  _focus.unfocus();
                  _plusOpen.value = false;
                },
              );
            },
          ),
        ),
      );
    },
  );
}

class _MessageList extends StatefulWidget {
  const _MessageList({
    super.key,
    required this.companion,
    required this.conversation,
    required this.openingMenu,
    required this.chat,
    required this.display,
    required this.role,
    required this.rolePhoto,
    required this.reply,
    required this.readingInset,
    required this.latestOnly,
    required this.preview,
    required this.onTailEnd,
    required this.canAct,
    required this.replyMenu,
    this.onQuote,
    required this.onEdit,
    required this.onRetry,
  });
  final ValueChanged<MessageQuote>? onQuote;
  final Conversation conversation;
  final ReplyMenu? openingMenu;
  final ChatState chat;
  final bool companion;
  final ChatDisplay display;
  final ChatRole role;
  final ValueListenable<RolePhoto?> rolePhoto;
  final ActiveReply? reply;
  final double readingInset;
  final bool latestOnly, preview;
  final ValueChanged<MessageTailEnd?> onTailEnd;
  final bool canAct;
  final ValueChanged<Message> onEdit;
  final ValueChanged<Message> onRetry;
  final ReplyMenu Function(Message) replyMenu;

  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  int _lastUserIndex = -1;
  int _latestGroupStart = 0;

  @override
  void initState() {
    super.initState();
    _findLastUser();
  }

  // Streaming chunks and scroll offsets do not change the message list.
  void _findLastUser() {
    final messages = widget.conversation.messages;
    _lastUserIndex = messages.lastIndexWhere((item) => item.user);
    if (widget.preview) {
      _latestGroupStart = math.max(0, _lastUserIndex);
      while (_latestGroupStart > 0 && messages[_latestGroupStart - 1].user) {
        _latestGroupStart--;
      }
    }
  }

  @override
  void didUpdateWidget(_MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      widget.conversation.messages,
      oldWidget.conversation.messages,
    )) {
      _findLastUser();
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.conversation.messages;
    final lastUser = _lastUserIndex < 0 ? null : messages[_lastUserIndex];
    final display = widget.display;

    final turnStart = _lastUserIndex == 1 && messages.first.id == 'role-opening'
        ? 0
        : math.max(0, _lastUserIndex);
    return MessageTimeline(
      count: messages.length,
      splitHistory: widget.companion && !widget.preview && turnStart > 0,
      followSubmittedTail: widget.companion,
      turnStart: widget.preview
          ? (widget.latestOnly ? _latestGroupStart : 0)
          : turnStart,
      turnKey: lastUser?.id,
      showNewTurn: widget.reply != null,
      readingInset: widget.readingInset,
      topGap: widget.preview ? 22 : MessageTimeline.defaultTopGap,
      bottomUnderlay: widget.preview ? 0 : chatComposerUnderlay,
      bottomGap: widget.preview
          ? MessageTimeline.defaultBottomGap
          : chatMessageBottomGap,
      latestOnly: widget.latestOnly,
      onTailEnd: widget.onTailEnd,
      itemBuilder: (context, index) {
        final message = messages[index];
        if (index == 0 && message.id == 'role-opening') {
          return roleOpeningFrame(
            context,
            text: message.text,
            role: widget.role,
            rolePhoto: widget.rolePhoto,
            display: display,
            companion: widget.companion,
            menu: widget.openingMenu,
            busy: !widget.canAct,
            onQuote: widget.onQuote,
            chat: widget.preview ? null : widget.chat,
          );
        }
        final style = messageTextStyle(
          context,
          display,
          user: message.user,
          companion: widget.companion,
        );
        final active = widget.reply?.message == message.id
            ? widget.reply
            : null;
        void copy() =>
            unawaited(Clipboard.setData(ClipboardData(text: message.text)));
        final user = message.user;
        final parsed = user ? splitMessageQuote(message.text) : null;
        final body = parsed?.body ?? message.text;
        final replyKey = !user && index > 0 && messages[index - 1].user
            ? 'reply:${messages[index - 1].id}'
            : message.id;
        final toolbar = !widget.companion && display.replyToolbar;
        final keepActions =
            widget.canAct ||
            (toolbar &&
                !widget.preview &&
                widget.conversation.dshOrigin == null);
        final menu = !user && keepActions && active == null && index > 0
            ? widget.replyMenu(message)
            : null;
        final retry = menu != null && lastUser != null
            ? () async {
                if (index < _lastUserIndex &&
                    !await confirmHistoryRetry(context))
                  return;
                if (mounted) widget.onRetry(message);
              }
            : null;
        final actions = toolbar && !user && active == null
            ? MessageReplyActions(
                busy: !widget.canAct,
                copy: copy,
                retry: retry,
                reply: menu,
                time: message.sentAt,
                text: body,
              )
            : null;
        final edit = user && widget.canAct
            ? () => widget.onEdit(message)
            : null;
        Widget frame(Widget content) => MessageFrame(
          companion: widget.companion,
          firstInTimeline: index == 0,
          display: display,
          role: widget.role,
          rolePhoto: widget.rolePhoto,
          user: user,
          body: content,
          quote: parsed?.quote,
          actions: actions,
          time: message.sentAt,
          timeAnchor:
              display.timeMode == MessageTimeMode.smart &&
                  message.sentAt != null &&
                  startsMessageTimeGroup(
                    message.sentAt!,
                    index == 0 ? null : messages[index - 1].sentAt,
                  )
              ? MessageTimeAnchor(message.sentAt!, companion: widget.companion)
              : null,
          menu: active == null && !widget.preview
              ? MessageMenu(
                  () => body,
                  quote: MessageQuote.handler(
                    widget.onQuote,
                    user ? '自己' : widget.role.name,
                  ),
                  edit: edit,
                  reply: toolbar ? null : menu,
                  retry: toolbar ? null : retry,
                )
              : null,
          onTap: edit,
        );
        final Widget content;
        if (active == null) {
          final label = Text(body, textAlign: TextAlign.start, style: style);
          content = frame(SelectableMessage(onTap: edit, child: label));
        } else {
          content = ValueListenableBuilder(
            valueListenable: active.text,
            builder: (context, text, child) => text.isEmpty
                ? ReplyWaiting(height: messageAvatarSize(display))
                : child!,
            child: ReplyArrival(
              animate: true,
              child: frame(
                ValueListenableBuilder(
                  valueListenable: active.text,
                  builder: (context, text, _) => StreamingReplyText(
                    background: display.bubbles
                        ? replyRevealColor(context)
                        : null,
                    child: Text(text, style: style),
                  ),
                ),
              ),
            ),
          );
        }
        final row = Padding(
          key: ValueKey(replyKey),
          padding: EdgeInsets.only(
            bottom:
                widget.companion ||
                    (!widget.preview && index == messages.length - 1)
                ? 0
                : 16,
          ),
          child: KeyedSubtree(key: ValueKey(message.id), child: content),
        );
        return widget.companion
            ? KeyedSubtree(key: ValueKey(replyKey), child: companionWidth(row))
            : row;
      },
    );
  }
}

typedef _SubmitEdit =
    void Function(
      String text,
      List<ChatAttachment> files,
      VoidCallback accepted,
    );

class _InputEdit {
  const _InputEdit(this.key, this.priorDraft, this.priorFiles, this.submit);

  final String key;
  final TextEditingValue priorDraft;
  final List<ChatAttachment> priorFiles;
  final _SubmitEdit submit;
}
