import 'dart:async';

import 'package:characters/characters.dart';

List<String> companionBubbles(String text) =>
    (CompanionParagraphs()
          ..add(text)
          ..finish())
        .bubbles;

class CompanionParagraphs {
  final bubbles = <String>[];
  final _pending = StringBuffer();
  bool _afterLineBreak = false, _blankLine = true, _endsWithCr = false;

  void add(String fragment) {
    // A blank line can span fragments. Keep the unfinished paragraph and the
    // line-break state so each live delta visits only its new code units.
    var start = 0;
    for (var index = 0; index < fragment.length; index++) {
      final char = fragment.codeUnitAt(index);
      if (char == 10) {
        if (_afterLineBreak && _blankLine) {
          _pending.write(fragment.substring(start, index + 1));
          finish();
          start = index + 1;
          _afterLineBreak = false;
        } else {
          _afterLineBreak = true;
        }
        _blankLine = true;
      } else if (_endsWithCr || (char != 9 && char != 32 && char != 13)) {
        _blankLine = false;
      }
      _endsWithCr = char == 13;
    }
    if (start < fragment.length) {
      _pending.write(start == 0 ? fragment : fragment.substring(start));
    }
  }

  void finish() {
    final bubble = _pending.toString().trim();
    _pending.clear();
    if (bubble.isNotEmpty) bubbles.add(bubble);
  }
}

enum CompanionTypingSpeed {
  instant('即时', 0),
  fastest('极快', 220),
  fast('偏快', 420),
  natural('自然', 680),
  relaxed('从容', 980),
  slow('慢', 1380);

  const CompanionTypingSpeed(this.label, this._weight);

  final String label;
  final int _weight;

  static CompanionTypingSpeed? read(Object? value) =>
      value is int && value >= 0 && value < values.length
      ? values[value]
      : null;
}

Duration companionBubbleDelay(
  String next, [
  CompanionTypingSpeed speed = CompanionTypingSpeed.natural,
]) => speed == CompanionTypingSpeed.instant
    ? Duration.zero
    : Duration(
        milliseconds:
            ((200 + 150 * next.characters.length) *
                    speed._weight /
                    CompanionTypingSpeed.natural._weight)
                .round(),
      );

String companionInboxPreview(String text) {
  // A reaction on its own line leaves a newline before the actual reply.
  // Fold whitespace only in this single-line preview. Stop at the first
  // overflow instead of replacing whitespace in the entire transcript.
  const limit = 48;
  final line = StringBuffer();
  var length = 0;
  var gap = false;
  for (final character in text.characters) {
    if (character.trim().isEmpty) {
      gap = length > 0;
      continue;
    }
    if (length + (gap ? 1 : 0) >= limit) {
      line.write('…');
      break;
    }
    if (gap) {
      line.write(' ');
      length++;
      gap = false;
    }
    line.write(character);
    length++;
  }
  return line.toString();
}

class CompanionPacing {
  CompanionPacing([this.speed = CompanionTypingSpeed.natural]);

  final CompanionTypingSpeed speed;
  Timer? _timer;
  Completer<void>? _waiting;

  Future<void> wait(String bubble) {
    final waiting = _waiting = Completer<void>();
    _timer = Timer(companionBubbleDelay(bubble, speed), cancel);
    return waiting.future;
  }

  void cancel() {
    final waiting = _waiting;
    _waiting = null;
    _timer?.cancel();
    _timer = null;
    waiting?.complete();
  }
}

class CompanionQueue {
  CompanionQueue(this.onReady);

  final void Function() onReady;
  final pending = <String>[];
  Timer? _quiet, _limit;
  void Function()? _endWait;
  bool ready = false;
  bool Function()? _hasDraft;

  bool get awaitingReply => ready || _limit != null;

  void restore(Iterable<String> ids) {
    pending.addAll(ids);
    ready = true;
  }

  void add(
    String id,
    bool Function()? hasDraft, {
    void Function() Function()? beginWait,
  }) {
    _endWait ??= beginWait?.call();
    pending.add(id);
    _hasDraft = hasDraft;
    ready = false;
    _quiet?.cancel();
    _quiet = Timer(const Duration(milliseconds: 1200), _checkDraft);
    _limit ??= Timer(const Duration(seconds: 4), _settle);
  }

  void draftCleared() {
    if (_quiet == null && _limit != null) _settle();
  }

  void _checkDraft() {
    _quiet = null;
    if (_hasDraft?.call() != true) _settle();
  }

  void _settle() {
    _quiet?.cancel();
    _limit?.cancel();
    _quiet = _limit = null;
    _hasDraft = null;
    ready = true;
    final finish = _endWait;
    _endWait = null;
    try {
      onReady();
    } finally {
      finish?.call();
    }
  }

  void dispose() {
    _quiet?.cancel();
    _limit?.cancel();
    _endWait?.call();
    _endWait = null;
    _hasDraft = null;
  }
}
