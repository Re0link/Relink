import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_mist.dart';
import 'controls.dart';
import 'rich_floor_viewport.dart';

enum _TailIntent { automatic, holdFirstInput, follow }

enum _TailPlacement { restore, align }

typedef TimelineReading = ({int index, double top, double scrollTop});

typedef MessageTailEnd = double? Function();

/// The latest turn grows below the reading line. History remains lazy above it.
class MessageTimeline extends StatefulWidget {
  static double prepareReplyFold(BuildContext context, double height) {
    final position = Scrollable.maybeOf(context)?.position;
    if (position is! _TurnScrollPosition || !position.hasContentDimensions) {
      return 0;
    }
    return position.prepareReplyFold(height);
  }

  static const horizontalInset = messageHorizontalInset;
  static const defaultTopGap = 12.0;
  static const defaultBottomGap = 10.0;

  const MessageTimeline({
    super.key,
    required this.count,
    required this.turnStart,
    required this.turnKey,
    required this.showNewTurn,
    required this.itemBuilder,
    this.readingInset = 0,
    this.topGap = defaultTopGap,
    this.bottomUnderlay = 0,
    this.bottomGap = defaultBottomGap,
    this.onTailEnd,
    this.initialReadingOffset,
    this.onReadingPosition,
    this.indexOf,
    this.onOlder,
    this.olderRequest,
    this.followSubmittedTail = false,
    this.holdFirstInput = false,
    this.followFirstReply = false,
    this.latestOnly = false,
    this.splitHistory = false,
  });

  final int count;
  final int turnStart;
  final Object? turnKey;
  final bool showNewTurn;
  final IndexedWidgetBuilder itemBuilder;
  final double readingInset;
  final double topGap;
  final double bottomUnderlay;
  final double bottomGap;
  final ValueChanged<MessageTailEnd?>? onTailEnd;
  final double? initialReadingOffset;
  final ValueChanged<TimelineReading?>? onReadingPosition;
  final ChildIndexGetter? indexOf;
  final VoidCallback? onOlder;
  final ValueListenable<Future<void>?>? olderRequest;
  final bool followSubmittedTail;
  final bool holdFirstInput;
  final bool followFirstReply;
  final bool latestOnly;
  final bool splitHistory;

  @override
  State<MessageTimeline> createState() => _MessageTimelineState();
}

class _MessageTimelineState extends State<MessageTimeline> {
  late final _scroll = _TurnScrollController(
    widget.followSubmittedTail,
    () => _contentEnd,
    () => widget.splitHistory,
    onAttach: (position) {
      final viewport = RichFloorViewport.of(position);
      viewport.onWaiting = (waiting) => _waitingForCard.value = waiting;
      if (_waitingForCard.value) viewport.schedule(recheckEmpty: true);
    },
    onDetach: (position) {
      RichFloorViewport.of(position).onWaiting = null;
    },
    initialScrollOffset: widget.initialReadingOffset ?? 0,
    keepScrollOffset: widget.onReadingPosition == null,
  );
  late final MessageTailEnd _readTailEnd = () =>
      _scroll.hasClients ? _contentEnd - _scroll.position.tailFloor : null;
  final _history = GlobalKey();
  final _turn = GlobalKey();
  final _jump = ValueNotifier(false);
  final _waitingForCard = ValueNotifier(false);
  Timer? _jumpIdle;
  Timer? _readingSample;
  bool _awayFromTail = false;
  bool _requestedAtEdge = false;
  double _readingLine = 0;
  Size _largestViewport = Size.zero;

  double get _contentEnd {
    final sliver = _turn.currentContext?.findRenderObject() as RenderSliver?;
    return _readingLine + (sliver?.geometry?.scrollExtent ?? 0);
  }

  double _tailOffset(ScrollPosition position) => widget.followSubmittedTail
      ? position.maxScrollExtent
      : (_contentEnd - position.viewportDimension).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateJump);
    if (widget.count != 0 && widget.initialReadingOffset == null) {
      _placeTurn(widget.showNewTurn);
    }
  }

  @override
  void didUpdateWidget(MessageTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_scroll.hasClients) RichFloorViewport.metricsChanged(_scroll.position);
    if (widget.count == 0) return;
    if (widget.initialReadingOffset case final offset?
        when oldWidget.initialReadingOffset != offset) {
      _scroll.position.restoreReading(offset);
    } else if (oldWidget.count == 0) {
      _placeTurn(widget.showNewTurn);
    } else if (widget.showNewTurn && oldWidget.turnKey != widget.turnKey) {
      widget.onReadingPosition?.call(null);
      _placeTurn(true);
    }
    if (!oldWidget.followFirstReply &&
        widget.followFirstReply &&
        _scroll.hasClients &&
        _scroll.position.tailIntent == _TailIntent.holdFirstInput) {
      // Until real assistant text arrives, a new session holds the sender's
      // position. The first visible reply can follow unless the reader moved.
      _scroll.position.tailIntent = _TailIntent.follow;
    }
  }

  void _placeTurn(bool submitted) {
    _readingSample?.cancel();
    _readingSample = null;
    _scroll.placeTurn(
      submitted,
      holdInput: submitted && widget.holdFirstInput && !widget.followFirstReply,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (submitted) _scroll.position.goIdle();
      _updateJump();
    });
  }

  void _updateJump() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    // Read existing sliver geometry in constant time. A short turn can leave
    // empty space after its content; the button follows the actual last row.
    final tail = widget.followSubmittedTail
        ? position.maxScrollExtent
        : _contentEnd - position.viewportDimension;
    final distance = tail - position.pixels;
    final pinned =
        widget.count != 0 &&
        position.tailIntent != _TailIntent.holdFirstInput &&
        (tail.clamp(position.tailFloor, position.maxScrollExtent) -
                    position.pixels)
                .abs() <=
            .5;
    position.pinTail = pinned;
    widget.onTailEnd?.call(pinned ? _readTailEnd : null);
    _awayFromTail = distance > 72;
    if (!_awayFromTail) _hideJump();
  }

  void _hideJump() {
    _jumpIdle?.cancel();
    _jumpIdle = null;
    _jump.value = false;
  }

  bool _guardWallpaper(OverscrollIndicatorNotification notice) {
    // Android stretch isolates the list from its backdrop. Read only at
    // the edge so wallpaper changes do not rebuild the timeline delegates.
    if (notice.depth == 0 &&
        context.getInheritedWidgetOfExactType<WallpaperMist>()?.active ==
            true) {
      notice.disallowIndicator();
    }
    return false;
  }

  double get _historyGap =>
      widget.splitHistory ? 0 : math.max(0.0, 22 - widget.topGap);

  void _saveReading({bool settled = false}) {
    final save = widget.onReadingPosition;
    _readingSample?.cancel();
    _readingSample = null;
    if (save == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.extentAfter <= 25) {
      save(null);
      if (settled && position.tailIntent != _TailIntent.holdFirstInput) {
        position.tailIntent = _TailIntent.follow;
      }
      return;
    }
    // Sample only laid-out rows on sustained scroll and at rest. See
    // "a DSH tail follows reply growth" for the zero samples on stream growth.
    position.tailIntent = _TailIntent.automatic;
    TimelineReading? reading;
    for (final key in [_history, _turn]) {
      final padding =
          key.currentContext?.findRenderObject() as RenderSliverPadding?;
      final list = padding?.child as RenderSliverMultiBoxAdaptor?;
      if (list == null) continue;
      final reverse = key == _history;
      for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
        final data = row.parentData! as SliverMultiBoxAdaptorParentData;
        final offset = data.layoutOffset;
        if (offset == null || !row.hasSize || row.size.height == 0) continue;
        final top =
            (reverse
                ? -_historyGap - offset - row.size.height
                : (widget.splitHistory ? 0 : widget.topGap) + offset) -
            position.pixels;
        if (top + row.size.height <= 0 ||
            (reading != null && top >= reading.top))
          continue;
        reading = (
          index: widget.turnStart + (reverse ? -data.index! - 1 : data.index!),
          top: top,
          scrollTop: position.extentBefore,
        );
        if (!reverse) break;
      }
    }
    if (reading != null) save(reading);
  }

  bool _trackScroll(ScrollNotification notice) {
    if (notice.depth != 0) return false;
    if (notice is ScrollUpdateNotification &&
        widget.onReadingPosition != null) {
      _readingSample ??= Timer(const Duration(milliseconds: 500), _saveReading);
    }
    if (notice is UserScrollNotification &&
        notice.direction != ScrollDirection.idle) {
      _scroll.position.tailIntent = _TailIntent.automatic;
    }
    // Prefetch inside the existing row cache, once per approach. Only an
    // actual movement toward older messages can start a request.
    if (widget.onOlder != null) {
      if (notice is ScrollStartNotification ||
          notice.metrics.extentBefore >
              RenderAbstractViewport.defaultCacheExtent) {
        _requestedAtEdge = false;
      } else if (!_requestedAtEdge &&
          (notice is ScrollUpdateNotification &&
                  (notice.scrollDelta ?? 0) < 0 ||
              notice is OverscrollNotification && notice.overscroll < 0)) {
        _requestedAtEdge = true;
        widget.onOlder!();
      }
    }
    if (notice is ScrollStartNotification) {
      _jumpIdle?.cancel();
      _jumpIdle = null;
    } else if (notice is ScrollEndNotification) {
      _saveReading(settled: true);
      if (_jump.value) {
        _jumpIdle?.cancel();
        _jumpIdle = Timer(const Duration(seconds: 3), _hideJump);
      }
    } else if (_awayFromTail &&
        (notice is ScrollUpdateNotification ||
            notice is OverscrollNotification)) {
      _jumpIdle?.cancel();
      _jumpIdle = null;
      _jump.value = true;
    }
    return false;
  }

  void _jumpToLatest() {
    final position = _scroll.position;
    final target = _tailOffset(position);
    if (widget.followSubmittedTail) {
      // DSH's return-to-bottom commits follow intent, then uses the scrollport
      // floor. Future layout corrections use that same floor in either direction.
      position.tailIntent = _TailIntent.follow;
      _scroll.jumpTo(target);
      _updateJump();
    } else if (context.reducedMotion) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _jumpIdle?.cancel();
    _readingSample?.cancel();
    _scroll.dispose();
    _jump.dispose();
    _waitingForCard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = math.min(widget.turnStart, widget.count);
    final indexOf = widget.indexOf;
    // The viewport height only changes its anchor and visible range. Keep the
    // delegates outside LayoutBuilder so IME settlement cannot rebuild rows
    // that remain visible. The tail IME test counts those itemBuilder calls.
    final history = start == 0 || widget.latestOnly
        ? null
        : SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) =>
                  widget.itemBuilder(context, start - index - 1),
              childCount: start,
              semanticIndexCallback: (_, index) => start - index - 1,
              findChildIndexCallback: indexOf == null
                  ? null
                  : (key) {
                      final index = indexOf(key);
                      return index != null && index < start
                          ? start - index - 1
                          : null;
                    },
            ),
          );
    final latest = SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => widget.itemBuilder(context, start + index),
        childCount: widget.count - start,
        semanticIndexOffset: widget.latestOnly ? 0 : start,
        findChildIndexCallback: indexOf == null
            ? null
            : (key) {
                final index = indexOf(key);
                return index != null && index >= start ? index - start : null;
              },
      ),
    );
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notice) {
            if (notice.depth == 0) {
              _updateJump();
              if (_scroll.hasClients)
                RichFloorViewport.metricsChanged(_scroll.position);
            }
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _trackScroll,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final height = constraints.maxHeight;
                _readingLine = math.min(widget.readingInset, height);
                // IME settlement shrinks the viewport, then expands it again.
                // Retain the covered rows so dismissal doesn't recreate their
                // avatars and bubbles. See "reopening long companion history".
                if (constraints.maxWidth != _largestViewport.width ||
                    height > _largestViewport.height) {
                  _largestViewport = constraints.biggest;
                }
                final covered = (_largestViewport.height - height).clamp(
                  0.0,
                  480.0,
                );
                final page = widget.onOlder == null
                    ? null
                    : widget.olderRequest;
                final viewport = CustomScrollView(
                  scrollCacheExtent: ScrollCacheExtent.pixels(
                    RenderAbstractViewport.defaultCacheExtent + covered,
                  ),
                  controller: _scroll,
                  // Compact layouts can fit every loaded row while DSH still
                  // has earlier pages. Allow the pull that triggers onOlder.
                  physics: widget.onOlder == null
                      ? null
                      : const AlwaysScrollableScrollPhysics(),
                  center: _turn,
                  anchor: height > 0 ? _readingLine / height : 0,
                  semanticChildCount: widget.latestOnly
                      ? widget.count - start
                      : widget.count,
                  slivers: [
                    if (page != null)
                      SliverList.builder(
                        itemCount: 1,
                        addSemanticIndexes: false,
                        itemBuilder: (_, _) => Padding(
                          padding: EdgeInsets.only(top: _readingLine),
                          child: SizedBox(
                            height: 22,
                            child: ValueListenableBuilder(
                              valueListenable: page,
                              builder: (context, request, _) => request == null
                                  ? const SizedBox.shrink()
                                  : ValueListenableBuilder(
                                      valueListenable: _waitingForCard,
                                      builder: (_, card, _) => card
                                          ? const SizedBox.shrink()
                                          : const Center(
                                              child: HistoryProgress(),
                                            ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    if (history != null)
                      SliverPadding(
                        key: _history,
                        padding: EdgeInsets.fromLTRB(
                          MessageTimeline.horizontalInset,
                          (page == null ? _readingLine : 0) + widget.topGap,
                          MessageTimeline.horizontalInset,
                          // Put the extra inter-turn gap on the history side.
                          // Prepending rows must not shift the reading origin.
                          _historyGap,
                        ),
                        sliver: history,
                      ),
                    SliverPadding(
                      key: _turn,
                      padding: EdgeInsets.fromLTRB(
                        MessageTimeline.horizontalInset,
                        widget.splitHistory ? 0 : widget.topGap,
                        MessageTimeline.horizontalInset,
                        widget.bottomGap + widget.bottomUnderlay,
                      ),
                      sliver: latest,
                    ),
                  ],
                );
                return NotificationListener<OverscrollIndicatorNotification>(
                  onNotification: _guardWallpaper,
                  child: viewport,
                );
              },
            ),
          ),
        ),
        Positioned(
          top: widget.readingInset + 7,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder(
              valueListenable: _waitingForCard,
              builder: (_, waiting, _) => waiting
                  ? const Center(child: HistoryProgress())
                  : const SizedBox.shrink(),
            ),
          ),
        ),
        Positioned(
          bottom: 18 + widget.bottomUnderlay,
          left: 0,
          right: 0,
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: _jump,
              builder: (context, shown, child) => Semantics(
                label: uiOptional(context, shown ? '跳到最新消息' : null),
                button: shown ? true : null,
                excludeSemantics: !shown,
                child: IgnorePointer(
                  ignoring: !shown,
                  child: ExcludeFocus(
                    excluding: !shown,
                    child: AnimatedOpacity(
                      opacity: shown ? 1 : 0,
                      duration: Duration(
                        milliseconds: context.reducedMotion ? 0 : 140,
                      ),
                      curve: Curves.easeOut,
                      child: child,
                    ),
                  ),
                ),
              ),
              child: _JumpToLatestButton(onTap: _jumpToLatest),
            ),
          ),
        ),
      ],
    );
  }
}

class _JumpToLatestButton extends StatelessWidget {
  const _JumpToLatestButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const diameter = 40.0;
    final dark = context.dark;
    return CustomPaint(
      painter: _JumpButtonShadow(diameter / 2, dark),
      child: SizedBox.square(
        dimension: 48,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            child: Center(
              child: SizedBox.square(
                dimension: diameter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dark ? const Color(0xff242424) : Colors.white,
                  ),
                  child: const Center(child: RpIcon('jump_down', size: 23)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HistoryProgress extends StatelessWidget {
  const HistoryProgress({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: 15,
      child: CircularProgressIndicator(
        semanticsLabel: '正在加载历史消息',
        strokeWidth: 1.8,
        strokeCap: StrokeCap.round,
        color: context.secondaryText,
        value: context.reducedMotion ? .7 : null,
      ),
    ),
  );
}

class _JumpButtonShadow extends CustomPainter {
  const _JumpButtonShadow(this.radius, this.dark);

  final double radius;
  final bool dark;

  static final _lightPaint = _shadow(const Color(0x38000000));
  static final _darkPaint = _shadow(const Color(0x80000000));

  static Paint _shadow(Color color) => Paint()
    ..color = color
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final shape = Path()
      ..addArc(
        Rect.fromCircle(center: center.translate(0, 3), radius: radius - 1),
        .12,
        math.pi - .24,
      )
      ..close();
    canvas.drawPath(shape, dark ? _darkPaint : _lightPaint);
  }

  @override
  bool shouldRepaint(_JumpButtonShadow oldDelegate) =>
      radius != oldDelegate.radius || dark != oldDelegate.dark;
}

class _TurnScrollController extends ScrollController {
  _TurnScrollController(
    this.followSubmittedTail,
    this.contentEnd,
    this.splitHistory, {
    required super.onAttach,
    required super.onDetach,
    required super.initialScrollOffset,
    required super.keepScrollOffset,
  });

  final bool followSubmittedTail;
  final double Function() contentEnd;
  final bool Function() splitHistory;
  bool? _initialTurn;
  bool _holdInitialInput = false;

  void placeTurn(bool submitted, {required bool holdInput}) {
    if (hasClients) {
      position.placeTurn(submitted, holdInput: holdInput);
    } else {
      _initialTurn = submitted;
      _holdInitialInput = holdInput;
    }
  }

  @override
  _TurnScrollPosition get position => super.position as _TurnScrollPosition;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final submitted = _initialTurn;
    final holdInput = _holdInitialInput;
    _initialTurn = null;
    _holdInitialInput = false;
    return _TurnScrollPosition(
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      keepScrollOffset: keepScrollOffset,
      initialPixels: initialScrollOffset,
      followSubmittedTail: followSubmittedTail,
      contentEnd: contentEnd,
      splitHistory: splitHistory,
    )..placeTurn(submitted, holdInput: holdInput);
  }
}

class _TurnScrollPosition extends ScrollPositionWithSingleContext {
  _TurnScrollPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required super.keepScrollOffset,
    required super.initialPixels,
    required this.followSubmittedTail,
    required this.contentEnd,
    required this.splitHistory,
  });

  final bool followSubmittedTail;
  final double Function() contentEnd;
  final bool Function() splitHistory;
  double get tailFloor =>
      followSubmittedTail ? math.min(0.0, maxScrollExtent) : minScrollExtent;
  double? _startOffset;
  _TailPlacement? _placement;
  double? _foldOffset;

  double prepareReplyFold(double height) {
    if (isScrollingNotifier.value || outOfRange) return 0;
    final movable = math.min(height, pixels - minScrollExtent);
    if (movable > 0) _foldOffset = pixels - movable;
    return movable;
  }

  bool pinTail = false;
  _TailIntent tailIntent = _TailIntent.automatic;

  void restoreReading(double offset) {
    _placement = null;
    _foldOffset = null;
    tailIntent = _TailIntent.automatic;
    _startOffset = offset;
  }

  void placeTurn(bool? submitted, {required bool holdInput}) {
    _foldOffset = null;
    tailIntent = holdInput ? _TailIntent.holdFirstInput : _TailIntent.automatic;
    _startOffset = submitted == true && !followSubmittedTail ? 0 : null;
    _placement = switch (submitted) {
      false => _TailPlacement.restore,
      true when followSubmittedTail && !holdInput => _TailPlacement.align,
      _ => null,
    };
  }

  @override
  double applyBoundaryConditions(double value) {
    if (value < pixels &&
        !outOfRange &&
        (activity is BallisticScrollActivity ||
            activity is DragScrollActivity)) {
      final blocked = RichFloorViewport.historyOverscroll(this, value);
      if (blocked < 0)
        return math.min(blocked, super.applyBoundaryConditions(value));
    }
    return super.applyBoundaryConditions(value);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // The first restored rows grow upward. If the forward part is
    // shorter than the viewport, the tail can be above the split at zero.
    if (maxScrollExtent == 0 && minScrollExtent < 0 && splitHistory()) {
      maxScrollExtent = (contentEnd() - viewportDimension).clamp(
        minScrollExtent,
        0.0,
      );
    }
    // A late first snapshot grows from an empty viewport. Its saved reading
    // offset takes precedence over automatic tail growth for this layout.
    if (_startOffset != null) {
      _startOffset = null;
      return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }
    // Consume the measured prefix once, before paint. Stream deltas and IME
    // relayouts must not measure or compensate the same reply again.
    if (_foldOffset case final target?) {
      _foldOffset = null;
      if (_placement != _TailPlacement.align && !isScrollingNotifier.value) {
        final next = target.clamp(minScrollExtent, maxScrollExtent);
        if ((next - pixels).abs() > .5) {
          correctPixels(next);
          return false;
        }
      }
    }
    if (_placement case final placement?) {
      if (placement == _TailPlacement.restore &&
          keepScrollOffset &&
          (pixels != 0 ||
              PageStorage.maybeOf(
                    context.storageContext,
                  )?.readState(context.storageContext) !=
                  null)) {
        _placement = null;
      } else {
        // A lazy list estimates its extent until the last rows are laid out.
        // Keep resolving the initial tail in layout so paint never sees an
        // intermediate estimate. Later scroll, IME and stream frames skip this.
        if ((pixels - maxScrollExtent).abs() > .5) {
          _placement = _TailPlacement.align;
          correctPixels(maxScrollExtent);
          return false;
        }
        final accepted = super.applyContentDimensions(
          minScrollExtent,
          maxScrollExtent,
        );
        if (accepted) _placement = null;
        return accepted;
      }
    }
    // Official DSH follows the tail on own input, then tracks growth only
    // while the reader stays there. Reuse the viewport's measured extent.
    final followGrowth =
        followSubmittedTail &&
        // The first short turn fits at offset zero. That is a reading
        // position, so growing its reply must not start following by itself.
        tailIntent == _TailIntent.automatic &&
        hasContentDimensions &&
        !isScrollingNotifier.value &&
        pixels >= this.maxScrollExtent - .5 &&
        maxScrollExtent > this.maxScrollExtent + .5;
    if (tailIntent == _TailIntent.follow || followGrowth) {
      if ((pixels - maxScrollExtent).abs() > .5) {
        correctPixels(maxScrollExtent);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }

  @override
  bool applyViewportDimension(double viewportDimension) {
    if (_startOffset case final offset?) {
      pinTail = false;
      correctPixels(offset);
    } else if (pinTail &&
        hasViewportDimension &&
        hasContentDimensions &&
        this.viewportDimension != viewportDimension) {
      correctPixels(
        math.max(
          splitHistory() ? minScrollExtent : tailFloor,
          contentEnd() - viewportDimension,
        ),
      );
    }
    return super.applyViewportDimension(viewportDimension);
  }
}
