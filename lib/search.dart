import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'controls.dart';
import 'design_widgets.dart';

class SearchHit {
  const SearchHit(this.id, this.title, [this.snippet]);
  final String id;
  final String title;
  final String? snippet;
}

List<SearchHit> searchHistory((List<Conversation>, String) input) {
  final (chats, keyword) = input;
  final lower = keyword.toLowerCase();
  final hits = <SearchHit>[];
  for (final chat in chats) {
    final title = chat.title;
    if ('${chat.role} $title'.toLowerCase().contains(lower)) {
      hits.add(SearchHit(chat.id, title));
      continue;
    }
    for (final message in chat.messages.reversed) {
      final text = message.text;
      final match = text.toLowerCase().indexOf(lower);
      if (match < 0) continue;
      final start = math.max(0, match - 24);
      final end = math.min(text.length, match + keyword.length + 48);
      hits.add(
        SearchHit(
          chat.id,
          title,
          '${start > 0 ? '…' : ''}${text.substring(start, end).trim()}',
        ),
      );
      break;
    }
  }
  return hits;
}

class HistorySearchResults extends StatefulWidget {
  const HistorySearchResults({
    super.key,
    required this.chat,
    required this.query,
    required this.onSelected,
    this.bottom = 0,
  });
  final ChatState chat;
  final ValueListenable<String> query;
  final ValueChanged<String> onSelected;
  final double bottom;
  @override
  State<HistorySearchResults> createState() => _HistorySearchResultsState();
}

class _HistorySearchResultsState extends State<HistorySearchResults> {
  late final _conversations = widget.chat.conversations;
  @override
  void initState() {
    super.initState();
    widget.query.addListener(_changed);
    _changed();
  }

  void _changed() => _search(widget.query.value);
  late final _byId = {for (final chat in _conversations) chat.id: chat};
  String _query = '';
  List<SearchHit>? _hits;
  Timer? _debounce;
  Future<List<Conversation>>? _historyRead;

  Future<List<Conversation>> _loadHistory() async {
    final history = <Conversation>[];
    for (final conversation in _conversations) {
      if (!mounted) break;
      try {
        history.add(await widget.chat.readHistory(conversation));
      } catch (_) {
        history.add(conversation.withMessages([]));
      }
    }
    return history;
  }

  void _search(String query) {
    final keyword = query.trim().toLowerCase();
    if (keyword == _query) return;
    _debounce?.cancel();
    setState(() {
      _query = keyword;
      _hits = null;
    });
    if (keyword.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 75), () async {
      final history = await (_historyRead ??= _loadHistory());
      if (!mounted || _query != keyword) return;
      final hits = await compute(searchHistory, (history, keyword));
      if (mounted && _query == keyword) setState(() => _hits = hits);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.query.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = _query.isEmpty ? _conversations.length : _hits?.length ?? 0;
    return count == 0
        ? Padding(
            padding: const EdgeInsets.only(top: 48),
            child: Text(
              uiLabel(context, _hits == null && _query.isNotEmpty ? '' : '没有匹配结果'),
              style: TextStyle(fontSize: 14, color: context.secondaryText),
            ),
          )
        : ListView.builder(
            padding: EdgeInsets.only(top: 4, bottom: widget.bottom + 14),
            itemCount: count,
            itemBuilder: (context, index) {
              final hit = _hits?[index];
              final chat = hit == null ? _conversations[index] : _byId[hit.id]!;
              final role = widget.chat.role(chat.role);
              return InkWell(
                onTap: () => widget.onSelected(chat.id),
                child: MessageEntryContent(
                  name: role.name,
                  image: role.image,
                  photo: widget.chat.rolePhoto(role.name),
                  hasDivider: index > 0,
                  title: hit?.title ?? chat.title,
                  updatedAt: chat.updatedAt,
                  preview: Text(
                    hit?.snippet ?? chat.role,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MessageEntryContent.previewStyle(context),
                  ),
                ),
              );
            },
          );
  }
}
