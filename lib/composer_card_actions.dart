import 'dart:convert';
import 'dart:math';

import 'chat_state.dart';
import 'co_draw_data.dart';
import 'dsh_remote.dart';
import 'rich_message.dart';
import 'rich_message_html.dart';

Future<List<RichTemplate>> composerCardTemplates(DshRemote? remote) async {
  if (remote == null) return const [];
  final settings = await remote.richMessageSettings();
  final entries = settings['templates'];
  if (settings['enabled'] != true || entries is! List) return const [];
  return [
    for (final entry in entries)
      if (RichTemplate.read(entry) case final card? when card.active) card,
  ];
}

bool sendComposerCard(
  ChatState chat,
  RichTemplate template,
  String title,
  String second,
  String? amount, {
  bool Function()? hasDraft,
}) {
  final random = Random.secure();
  final id = base64UrlEncode(List.generate(9, (_) => random.nextInt(256)));
  final action = template.action;
  final card = RichMessage.card(
    id: id,
    templateId: template.id,
    name: template.name,
    title: title,
    note: second,
    action: action,
    amount: amount,
    drawing: action == RichCardAction.coDraw
        ? CoDrawBoard(second, const [])
        : null,
  );
  final prompt = [
    card.summary,
    if (card.note.isNotEmpty) card.note,
    if (amount != null) '虚拟金额 ¥$amount',
  ].join(' · ');
  return chat.sendInteractiveCard(card, prompt, hasDraft: hasDraft);
}
