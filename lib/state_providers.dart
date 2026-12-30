import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show NotifierProviderFamily, ProviderListenable;
import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'user_profile.dart';

final portraitSizeProvider = stateFromValue(
  "portraitSize",
  (ChatState chat) => chat.portraitSize,
);
final appearanceProvider = stateFromValue(
  'appearance',
  (ChatState chat) => chat.appearanceChanges,
);
final _avatarVisibilityProvider = stateFromValue(
  'showChatAvatars',
  (ChatState chat) => chat.showChatAvatars,
);
final _modeDisplayProvider = stateFromValue(
  'modeDisplay',
  ((ChatState, ReplyMode) owner) => owner.$1.displayFor(owner.$2),
);
final chatModeDisplayProvider = Provider.autoDispose.family((
  ref,
  (ChatState, ReplyMode) owner,
) {
  final display = ref.watch(_modeDisplayProvider(owner));
  final visible = ref.watch(_avatarVisibilityProvider(owner.$1));
  return display.showAvatars == visible
      ? display
      : display.copyWith(showAvatars: visible);
}, name: 'chatModeDisplay');
final chatDisplayProvider = Provider.autoDispose.family(
  (ref, ChatState chat) =>
      ref.watch(chatModeDisplayProvider((chat, ReplyMode.assistant))),
  name: 'chatDisplay',
);
final defaultReplyModeProvider = stateFromValue(
  'defaultReplyMode',
  (ChatState chat) => chat.defaultReplyMode,
);
final roleReplyModesProvider = stateFromValue(
  'roleReplyModes',
  (ChatState chat) => chat.roleReplyModes,
);
final roleReplyModeProvider = Provider.autoDispose
    .family<ReplyMode, (ChatState, String)>((ref, key) {
      final (chat, role) = key;
      return ref.watch(
            roleReplyModesProvider(chat).select((modes) => modes[role]),
          ) ??
          ReplyMode.assistant;
    }, name: 'roleReplyMode');
final _profileSource = stateFromValue(
  'userProfile',
  (ChatState chat) => chat.profile,
);
// Only name and photo affect the app shell and existing message avatars.
final userProfileProvider = Provider.autoDispose.family((ref, ChatState chat) {
  final (name, photo) = ref.watch(
    _profileSource(chat).select((profile) => (profile.fullName, profile.photo)),
  );
  return UserProfile(fullName: name, photo: photo);
}, name: 'visibleUserProfile');
final conversationsProvider = stateFromValue(
  'conversations',
  (ChatState chat) => chat.conversationChanges,
);
final savedRolesProvider = stateFromValue(
  'savedRoles',
  (ChatState chat) => chat.customRoles,
);
final galleryRolesProvider = stateFromValue(
  'galleryRoles',
  (ChatState chat) => chat.galleryRoles,
);
final roleGroupsProvider = stateFromValue(
  'roleGroups',
  (ChatState chat) => chat.roleGroups,
);
final contactListViewProvider = stateFromValue(
  'contactListView',
  (ChatState chat) => chat.contactListView,
);
final preferredConversationsProvider = stateFromValue(
  'preferredConversations',
  (ChatState chat) => chat.preferredConversations,
);
final hostStatusProvider = stateFromValue(
  'hostStatus',
  (ChatState chat) => chat.dshStatus,
);

final _inboxStarters = NotifierProvider.autoDispose.family(
  _InboxStarters.new,
);

class _InboxStarters extends Notifier<List<String>> {
  _InboxStarters(this.chat);
  final ChatState chat;

  @override
  List<String> build() => [
    for (final role in ref.watch(savedRolesProvider(chat)))
      if (role.isBuiltInAssistant || role.opening.trim().isNotEmpty) role.name,
  ];

  @override
  bool updateShouldNotify(List<String> previous, List<String> next) =>
      !listEquals(previous, next);
}

final _inboxMarks = stateFromValue('inboxMarks', (ChatState chat) => chat.inboxMarks);

final messageEntriesProvider = Provider.autoDispose.family((
  ref,
  ChatState chat,
) {
  ref.watch(conversationsProvider(chat));
  ref.watch(preferredConversationsProvider(chat));
  ref.watch(_inboxMarks(chat));
  return chat.inboxEntries(ref.watch(_inboxStarters(chat)));
}, name: 'messageEntries');

final roleDirectoryProvider = Provider.autoDispose.family((
  ref,
  ChatState chat,
) {
  ref.watch(savedRolesProvider(chat));
  ref.watch(conversationsProvider(chat));
  ref.watch(roleGroupsProvider(chat));
  return chat.roles;
}, name: 'roleDirectory');

final roleConversationProvider = Provider.autoDispose.family((
  ref,
  (ChatState, String) key,
) {
  final (chat, name) = key;
  ref.watch(conversationsProvider(chat));
  ref.watch(preferredConversationsProvider(chat));
  return chat.conversationForRole(name);
}, name: 'roleConversation');

NotifierProviderFamily<ValueStateNotifier<T>, T, Owner> stateFromValue<
  T,
  Owner
>(String name, ValueListenable<T> Function(Owner) source) =>
    NotifierProvider.autoDispose.family<ValueStateNotifier<T>, T, Owner>(
      (owner) => ValueStateNotifier(source(owner)),
      name: name,
    );

class ValueStateNotifier<T> extends Notifier<T> {
  ValueStateNotifier(this._source);

  final ValueListenable<T> _source;

  @override
  T build() {
    _source.addListener(_changed);
    ref.onDispose(() => _source.removeListener(_changed));
    return _source.value;
  }

  void _changed() => state = _source.value;
}

class ProviderView<T> extends ConsumerWidget {
  const ProviderView({
    super.key,
    required this.provider,
    required this.builder,
  });

  final ProviderListenable<T> provider;
  final Widget Function(BuildContext context, T value) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      builder(context, ref.watch(provider));
}
