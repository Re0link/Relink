import 'app_language.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'co_draw_data.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'dsh_remote.dart' show DshRemoteError;
import 'library_chrome.dart';
import 'library_icons.dart';

part 'co_draw_demo.dart';

typedef CoDrawRelay =
    Future<CoDrawBoard> Function(
      CoDrawBoard board,
      Future<void> cancelled,
      Future<Uint8List?> Function() preview,
    );

const coDrawCardWidth = 262.0;
const _palette = [
  (Color(0xff2b2b33), Color(0xfff0efea), '墨色'),
  (Color(0xffe86b5b), Color(0xfff38273), '珊瑚红'),
  (Color(0xfff2ae4b), Color(0xfff6be65), '蜜糖黄'),
  (Color(0xff6fa3f2), Color(0xff84b4ff), '天空蓝'),
  (Color(0xff6fb98f), Color(0xff81cca1), '抹茶绿'),
  (Color(0xff9d84e8), Color(0xffb59ff5), '丁香紫'),
];
const _widths = [2.6, 4.8, 8.4];

class CoDrawStore {
  static final _prefs = SharedPreferencesAsync();
  static String _key(String id) => 'co-draw.board.$id';

  static Future<CoDrawBoard?> read(String id) async {
    final saved = await _prefs.getString(_key(id));
    if (saved == null) return null;
    try {
      return CoDrawBoard.read(jsonDecode(saved), local: true);
    } on FormatException {
      return null;
    }
  }

  static Future<void> save(String id, CoDrawBoard board) =>
      _prefs.setString(_key(id), jsonEncode(board.toJson(local: true)));
}

Future<CoDrawBoard?> showCoDrawRoom(
  BuildContext context, {
  required CoDrawBoard board,
  required String partnerName,
  required Widget Function(double) partner,
  required Widget Function(double) mine,
  required CoDrawRelay? relay,
  Future<void> Function(CoDrawBoard)? save,
}) => Navigator.of(context).push(
  libraryRoute<CoDrawBoard>(
    context,
    (_) => _CoDrawRoom(board, partnerName, partner, mine, relay, save),
    fromBottom: true,
  ),
);

class CoDrawCard extends StatelessWidget {
  const CoDrawCard({
    super.key,
    required this.board,
    required this.partner,
    required this.mine,
    this.onTap,
    this.plaza = false,
  });

  final CoDrawBoard board;
  final Widget partner, mine;
  final VoidCallback? onTap;
  final bool plaza;

  @override
  Widget build(BuildContext context) {
    final c = _DrawColors(context);
    return LibraryPress(
      onTap: onTap,
      scale: .975,
      child: Container(
        width: plaza ? 256 : coDrawCardWidth,
        decoration: c.panel(18),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 11, 13, 9),
                child: Row(
                  spacing: 6,
                  children: [
                    LibraryIcon(
                      LibraryGlyph.palette,
                      size: 16,
                      color: c.accent,
                    ),
                    Text(uiLabel(context, '一起画画'), style: c.text(12, FontWeight.w600, c.accent)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: SizedBox(
                  height: plaza ? 126 : 152,
                  child: _Paper(
                    colors: c,
                    radius: 13,
                    grid: 12,
                    border: true,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _StillInk(board.strokes, c.dark),
                      ),
                    ),
                  ),
                ),
              ),
              if (board.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 9, 13, 10),
                  child: Text(
                    board.note,
                    maxLines: plaza ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: c.text(13, FontWeight.w500).copyWith(height: 1.42),
                  ),
                ),
              Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.line, width: .5)),
                ),
                padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
                child: Row(
                  spacing: 7,
                  children: [
                    _Duo(
                      partner,
                      board.shared ? mine : null,
                      size: 20,
                      overlap: 6,
                      rim: c.card,
                    ),
                    Expanded(
                      child: Text(
                        uiLabel(context, board.shared ? '2 人共绘中' : '和 TA 共用画板'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: c.text(11, FontWeight.w400, c.muted),
                      ),
                    ),
                    _pill(
                      board.shared ? '继续画' : '加入',
                      c.text(
                        11.5,
                        FontWeight.w600,
                        board.shared ? c.accent : Colors.white,
                      ),
                      board.shared ? c.accentSoft : c.accent,
                      height: 25,
                      horizontal: 11,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoDrawRoom extends StatefulWidget {
  const _CoDrawRoom(
    this.board,
    this.partnerName,
    this.partner,
    this.mine,
    this.relay,
    this.save,
  );
  final CoDrawBoard board;
  final String partnerName;
  final Widget Function(double) partner, mine;
  final CoDrawRelay? relay;
  final Future<void> Function(CoDrawBoard)? save;

  @override
  State<_CoDrawRoom> createState() => _CoDrawRoomState();
}

class _CoDrawRoomState extends State<_CoDrawRoom>
    with SingleTickerProviderStateMixin {
  static const _tools = [
    (LibraryGlyph.brush, '画笔', CoDrawTool.pen),
    (LibraryGlyph.highlighter, '荧光笔', CoDrawTool.highlight),
    (LibraryGlyph.eraser, '橡皮擦', CoDrawTool.eraser),
  ];
  late final _ink = _Ink(widget.board.strokes);
  late final _note = ValueNotifier(widget.board.note);
  late var _previousNotes = widget.board.previousNotes;
  final _cursor = ValueNotifier<Offset?>(null);
  final _closed = Completer<void>();
  final _paperKey = GlobalKey();
  late final _relayMotion = AnimationController(vsync: this);
  CoDrawTool _tool = CoDrawTool.pen;
  int _color = 1;
  int _width = 1;
  int? _pointer;
  bool _relaying = false;
  bool _saving = false;
  CoDrawBoard? _receivedRelay;

  bool get _locked => _relaying || _saving;

  Offset _unit(Offset local, Size size) => Offset(
    (local.dx / size.width).clamp(0.0, 1.0),
    (local.dy / size.height).clamp(0.0, 1.0),
  );

  void _begin(PointerDownEvent event, Size size) {
    if (_locked || _pointer != null || _ink.strokes.length >= 480) return;
    _pointer = event.pointer;
    _ink.start(
      CoDrawStroke(_tool, _palette[_color].$1, _widths[_width], [
        _unit(event.localPosition, size),
      ], mine: true),
    );
  }

  void _move(PointerMoveEvent event, Size size) {
    if (_pointer != event.pointer || _ink.active == null) return;
    final points = _ink.active!.points;
    final point = _unit(event.localPosition, size);
    if (points.length < 2048 && (point - points.last).distanceSquared > .000016)
      _ink.append(point);
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _ink.commit();
  }

  void _undo() {
    final index = _ink.strokes.lastIndexWhere((stroke) => stroke.mine);
    if (index >= 0) _ink.replace([..._ink.strokes]..removeAt(index));
  }

  void _clearMine() {
    final kept = _ink.strokes.where((stroke) => !stroke.mine).toList();
    if (kept.length == _ink.strokes.length) return;
    _ink.replace(kept);
    designNotice(context, '已清空我画的笔迹，保留 TA 的画');
  }

  Future<void> _drawWithPartner() async {
    final relay = widget.relay;
    if (_locked || _pointer != null || relay == null) return;
    setState(() => _relaying = true);
    try {
      final board = CoDrawBoard(_note.value, _ink.strokes);
      final reply = await relay(board, _closed.future, () => _preview(board));
      if (!mounted || _saving || _closed.isCompleted) return;
      final newStrokes = reply.strokes.take(480 - _ink.strokes.length).toList();
      final nextNote = reply.note.trim();
      final previous = nextNote.isNotEmpty && _note.value.isNotEmpty
          ? [..._previousNotes, _note.value]
          : _previousNotes;
      final completed = CoDrawBoard(
        nextNote.isEmpty ? _note.value : nextNote,
        newStrokes.isEmpty ? _ink.strokes : [..._ink.strokes, ...newStrokes],
        previousNotes: previous,
        shared: true,
      );
      // Back can save the full reply even while its strokes are still animating.
      _receivedRelay = completed;
      if (context.reducedMotion) {
        if (newStrokes.isNotEmpty) _ink.replace(completed.strokes);
      } else {
        for (final stroke in newStrokes) {
          await _animate(stroke);
          if (!mounted) return;
        }
      }
      _previousNotes = completed.previousNotes;
      _note.value = completed.note;
    } on TickerCanceled {
      return;
    } on DshRemoteError catch (error) {
      if (mounted && !_saving && !_closed.isCompleted) {
        final reason = switch (error.code) {
          'coDraw/aborted' || 'cancelled' => null,
          final code when code.startsWith('coDraw/') => error.message,
          'timeout' => '模型续画超时，请重试',
          'connection' => '和模型的连接断开了，请重试',
          _ => '续画服务暂时连不上，请重试',
        };
        if (reason != null) designNotice(context, reason);
      }
    } on Exception {
      if (mounted && !_saving && !_closed.isCompleted) {
        designNotice(context, 'TA 没能续画，再试一次吧');
      }
    } finally {
      _receivedRelay = null;
      if (mounted && !_closed.isCompleted) {
        _cursor.value = null;
        setState(() => _relaying = false);
      }
    }
  }

  Future<Uint8List?> _preview(CoDrawBoard board) async {
    if (!mounted || board.strokes.isEmpty) return null;
    final size = _paperKey.currentContext?.size;
    if (size == null || size.isEmpty) return null;
    final scale = 512 / size.longestSide;
    final width = math.max(1, (size.width * scale).round());
    final height = math.max(1, (size.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xfffffdf8), BlendMode.src);
    canvas.scale(width / size.width, height / size.height);
    _drawList(canvas, size, board.strokes, false, 340);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        return png?.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  Future<void> _animate(CoDrawStroke stroke) async {
    final points = <Offset>[stroke.points.first];
    for (var i = 1; i < stroke.points.length; i++) {
      final from = stroke.points[i - 1];
      final to = stroke.points[i];
      final steps = math.max(1, ((to - from).distance * 42).ceil());
      for (var step = 1; step <= steps; step++) {
        points.add(Offset.lerp(from, to, step / steps)!);
      }
    }
    _ink.start(
      CoDrawStroke(stroke.tool, stroke.color, stroke.width, [points.first]),
    );
    var index = 0;
    void frame() {
      final next = (_relayMotion.value * (points.length - 1)).floor();
      if (next > index) {
        _ink.appendAll(points.getRange(index + 1, next + 1));
        index = next;
      }
      _cursor.value = points[index];
    }

    _relayMotion.duration = Duration(
      milliseconds: (120 + points.length * 12).clamp(160, 650),
    );
    _relayMotion.addListener(frame);
    try {
      await _relayMotion.forward(from: 0).orCancel;
      _ink.commit(stroke);
    } finally {
      if (mounted) _relayMotion.removeListener(frame);
    }
  }

  Future<void> _leave() async {
    if (_saving ||
        _closed.isCompleted ||
        ModalRoute.isCurrentOf(context) != true)
      return;
    if (_pointer != null) {
      _pointer = null;
      _ink.commit();
    }
    final board =
        _receivedRelay ??
        CoDrawBoard(
          _note.value,
          _ink.strokes,
          previousNotes: _previousNotes,
          shared: true,
        );
    if (identical(board.strokes, widget.board.strokes) &&
        identical(board.previousNotes, widget.board.previousNotes) &&
        board.note == widget.board.note) {
      _closed.complete();
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.save?.call(board);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        _closed.complete();
        Navigator.pop(context, board);
      }
    } on Exception {
      if (mounted) {
        setState(() => _saving = false);
        designNotice(context, '画作没保存成功，请再试一次');
      }
    }
  }

  Future<void> _showNotes(_DrawColors c) async {
    if (_saving || ModalRoute.isCurrentOf(context) != true) return;
    final latest = _note.value;
    final previous = _previousNotes;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: c.card,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          children: [
            Text(uiLabel(context, '画板留言'), style: c.text(17, FontWeight.w700)),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 18),
                itemCount: previous.length + 1,
                separatorBuilder: (_, _) => Divider(color: c.line),
                itemBuilder: (_, index) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    index == 0 ? latest : previous[previous.length - index],
                    style: c.text(14, FontWeight.w400, c.soft),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (!_closed.isCompleted) _closed.complete();
    _relayMotion.dispose();
    _ink.dispose();
    _note.dispose();
    _cursor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<CoDrawBoard>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_leave());
    },
    child: _studio(context),
  );

  Widget _studio(BuildContext context) {
    final c = _DrawColors(context);
    final cursorTag = _CursorTag(widget.partnerName, widget.partner(16), c);
    return Scaffold(
      backgroundColor: c.studio,
      body: SafeArea(
        minimum: const EdgeInsets.only(top: 46, bottom: 28),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(
            children: [
              SizedBox(
                height: 46,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: 7,
                  children: [
                    _toolButton(
                      c,
                      LibraryGlyph.back,
                      '返回',
                      _saving ? null : _leave,
                      header: true,
                    ),
                    Flexible(
                      child: _pill(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 5,
                          children: [
                            Semantics(
                              label: uiLabel(context, _relaying
                                  ? '${widget.partnerName}的头像'
                                  : '你的头像'),
                              child: ExcludeSemantics(
                                child: _avatar(
                                  _relaying
                                      ? widget.partner(26)
                                      : widget.mine(26),
                                  c.card,
                                  26,
                                ),
                              ),
                            ),
                            if (_relaying)
                              SizedBox.square(
                                dimension: 6,
                                child: _PartnerPenDot(c.accent),
                              ),
                            Flexible(
                              child: Text(
                                uiLabel(context, _relaying
                                    ? '${widget.partnerName}正在添几笔…'
                                    : '轮到你落笔'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: c.text(12, FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        null,
                        c.bar,
                        height: 34,
                        horizontal: 6,
                        shadow: true,
                      ),
                    ),
                    _toolButton(
                      c,
                      LibraryGlyph.undo,
                      '撤销',
                      _locked ? null : _undo,
                      header: true,
                    ),
                  ],
                ),
              ),
              Container(
                alignment: Alignment.center,
                margin: const EdgeInsets.only(top: 6, bottom: 8),
                height: 36,
                child: ValueListenableBuilder(
                  valueListenable: _note,
                  builder: (_, note, _) {
                    if (note.isEmpty) return const SizedBox.shrink();
                    return Semantics(
                      button: true,
                      label: uiLabel(context, '回看画板留言'),
                      child: LibraryPress(
                        onTap: _saving ? null : () => _showNotes(c),
                        child: _pill(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 3,
                            children: [
                              Flexible(
                                child: Text(
                                  '“$note”',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: c.text(12.5, FontWeight.w500, c.soft),
                                ),
                              ),
                              LibraryIcon(
                                LibraryGlyph.chev,
                                size: 13,
                                color: c.muted,
                              ),
                            ],
                          ),
                          null,
                          c.bar,
                          height: 28,
                          horizontal: 13,
                          shadow: true,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Expanded(
                child: _Paper(
                  colors: c,
                  radius: 26,
                  grid: 16,
                  child: LayoutBuilder(
                    builder: (_, limits) {
                      final size = limits.biggest;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (event) => _begin(event, size),
                            onPointerMove: (event) => _move(event, size),
                            onPointerUp: _end,
                            onPointerCancel: _end,
                            child: Semantics(
                              label: uiLabel(context, '画纸'),
                              child: _LiveCanvas(_ink, c.dark, key: _paperKey),
                            ),
                          ),
                          IgnorePointer(
                            child: ValueListenableBuilder(
                              valueListenable: _cursor,
                              child: cursorTag,
                              builder: (_, point, child) => point == null
                                  ? const SizedBox.shrink()
                                  : Align(
                                      alignment: Alignment.topLeft,
                                      child: Transform.translate(
                                        offset: Offset(
                                          (point.dx * size.width - 5)
                                              .clamp(
                                                0,
                                                math.max(0, size.width - 62),
                                              )
                                              .toDouble(),
                                          (point.dy * size.height - 5)
                                              .clamp(
                                                0,
                                                math.max(0, size.height - 20),
                                              )
                                              .toDouble(),
                                        ),
                                        child: child,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _dock(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dock(_DrawColors c) => DecoratedBox(
    decoration: c.studioPanel(24),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 13),
      child: Column(
        spacing: 11,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, color) in _palette.indexed)
                      Flexible(
                        child: Semantics(
                          label: uiLabel(context, color.$3),
                          button: true,
                          selected:
                              index == _color && _tool != CoDrawTool.eraser,
                          child: LibraryPress(
                            onTap: _locked
                                ? null
                                : () => setState(() {
                                    _color = index;
                                    if (_tool == CoDrawTool.eraser)
                                      _tool = CoDrawTool.pen;
                                  }),
                            child: SizedBox(
                              width: 33,
                              height: 34,
                              child: Center(
                                child: AnimatedScale(
                                  scale:
                                      index == _color &&
                                          _tool != CoDrawTool.eraser
                                      ? 1.16
                                      : 1,
                                  duration: context.reducedMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: c.dark ? color.$2 : color.$1,
                                      border: Border.all(color: c.line),
                                      boxShadow:
                                          index != _color ||
                                              _tool == CoDrawTool.eraser
                                          ? null
                                          : [
                                              BoxShadow(
                                                color: c.dark
                                                    ? color.$2
                                                    : color.$1,
                                                spreadRadius: 3,
                                              ),
                                              BoxShadow(
                                                color: c.card,
                                                spreadRadius: 1.5,
                                              ),
                                            ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _pill(
                Row(
                  spacing: 5,
                  children: [
                    for (final (index, dot) in const [5.0, 8.0, 11.5].indexed)
                      Semantics(
                        label: uiLabel(context, const ['细笔', '中笔', '粗笔'][index]),
                        button: true,
                        selected: index == _width,
                        child: LibraryPress(
                          onTap: _locked
                              ? null
                              : () => setState(() => _width = index),
                          child: Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: index == _width
                                  ? c.card
                                  : Colors.transparent,
                            ),
                            child: Container(
                              width: dot,
                              height: dot,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                null,
                c.surface,
                height: 28,
                horizontal: 6,
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                spacing: 4,
                children: [
                  for (final tool in _tools)
                    _toolButton(
                      c,
                      tool.$1,
                      tool.$2,
                      _locked ? null : () => setState(() => _tool = tool.$3),
                      active: _tool == tool.$3,
                    ),
                  _toolButton(
                    c,
                    LibraryGlyph.trash,
                    '只清空我的笔画',
                    _locked ? null : _clearMine,
                  ),
                ],
              ),
              LibraryPress(
                onTap: _locked || widget.relay == null
                    ? null
                    : _drawWithPartner,
                child: _pill(
                  Row(
                    spacing: 5,
                    children: [
                      LibraryIcon(
                        LibraryGlyph.spark,
                        size: 14,
                        color: c.accent,
                      ),
                      Text(
                        uiLabel(context, '让 TA 续画'),
                        style: c.text(13, FontWeight.w600, c.accent),
                      ),
                    ],
                  ),
                  null,
                  c.accentSoft,
                  height: 36,
                  horizontal: 12,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _toolButton(
    _DrawColors c,
    LibraryGlyph glyph,
    String label,
    VoidCallback? tap, {
    bool active = false,
    bool header = false,
  }) => Semantics(
    label: uiLabel(context, label),
    button: true,
    selected: header ? null : active,
    child: LibraryPress(
      onTap: tap,
      scale: .88,
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(header ? 18 : 12),
          color: header
              ? c.bar
              : active
              ? c.surface
              : Colors.transparent,
        ),
        child: LibraryIcon(
          glyph,
          size: header ? 19 : 20,
          color: header || active ? c.ink : c.muted,
        ),
      ),
    ),
  );
}

class _PartnerPenDot extends StatefulWidget {
  const _PartnerPenDot(this.color);
  final Color color;

  @override
  State<_PartnerPenDot> createState() => _PartnerPenDotState();
}

class _PartnerPenDotState extends State<_PartnerPenDot>
    with SingleTickerProviderStateMixin {
  late final _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 375),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reducedMotion) {
      _glow.stop();
      _glow.value = 1;
    } else if (!_glow.isAnimating) {
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _glow.drive(Tween(begin: .45, end: 1.0)),
    child: ScaleTransition(
      scale: _glow.drive(Tween(begin: .8, end: 1.25)),
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
      ),
    ),
  );
}

class _Ink extends ChangeNotifier {
  _Ink(this.strokes);
  List<CoDrawStroke> strokes;
  CoDrawStroke? active;

  void start(CoDrawStroke stroke) {
    active = stroke;
    notifyListeners();
  }

  void append(Offset point) {
    active!.points.add(point);
    notifyListeners();
  }

  void appendAll(Iterable<Offset> points) {
    active!.points.addAll(points);
    notifyListeners();
  }

  void commit([CoDrawStroke? exact]) {
    final stroke = exact ?? active;
    active = null;
    if (stroke != null) replace([...strokes, stroke]);
  }

  void replace(List<CoDrawStroke> next) {
    strokes = next;
    notifyListeners();
  }
}

class _LiveCanvas extends StatefulWidget {
  const _LiveCanvas(this.ink, this.dark, {super.key});

  final _Ink ink;
  final bool dark;

  @override
  State<_LiveCanvas> createState() => _LiveCanvasState();
}

class _LiveCanvasState extends State<_LiveCanvas> {
  late _LiveInk _painter = _LiveInk(widget.ink, widget.dark);

  @override
  void didUpdateWidget(_LiveCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ink == widget.ink && oldWidget.dark == widget.dark) return;
    _painter.clear();
    _painter = _LiveInk(widget.ink, widget.dark);
  }

  @override
  void dispose() {
    _painter.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: _painter));
}

class _LiveInk extends CustomPainter {
  _LiveInk(this.ink, this.dark) : super(repaint: ink);
  final _Ink ink;
  final bool dark;
  ui.Picture? _committed;
  List<CoDrawStroke>? _rendered;
  CoDrawStroke? _active;
  Size? _size;
  Path _path = Path();
  int _processed = 0;

  void clear() {
    _committed?.dispose();
    _committed = null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Pointer and relay frames only extend the active path. Re-record finished
    // paths when a stroke is committed, undone or the paper size changes.
    if (_committed == null ||
        _size != size ||
        !identical(_rendered, ink.strokes)) {
      clear();
      final recorder = ui.PictureRecorder();
      _drawList(Canvas(recorder), size, ink.strokes, dark, 340);
      _committed = recorder.endRecording();
      _rendered = ink.strokes;
    }
    final stroke = ink.active;
    if (!identical(_active, stroke) || _size != size) {
      _active = stroke;
      _path = Path();
      _processed = 0;
    }
    _size = size;
    final erasing = stroke?.tool == CoDrawTool.eraser;
    if (erasing) canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawPicture(_committed!);
    if (stroke != null) {
      final points = stroke.points;
      if (_processed == 0) {
        final point = _scaled(points.first, size);
        _path.moveTo(point.dx, point.dy);
        _processed = 1;
      }
      for (; _processed < points.length - 1; _processed++) {
        final point = _scaled(points[_processed], size);
        final mid = (point + _scaled(points[_processed + 1], size)) / 2;
        _path.quadraticBezierTo(point.dx, point.dy, mid.dx, mid.dy);
      }
      final paint = _brush(stroke, size, dark, 340);
      if (points.length > 2) canvas.drawPath(_path, paint);
      final last = _scaled(points.last, size);
      final tail = points.length == 1
          ? last
          : _scaled(points[points.length - 2], size);
      canvas.drawLine(
        points.length > 2 ? (tail + last) / 2 : tail,
        last + const Offset(.01, .01),
        paint,
      );
    }
    if (erasing) canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiveInk oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.dark != dark;
}

class _StillInk extends CustomPainter {
  const _StillInk(this.strokes, this.dark);
  final List<CoDrawStroke> strokes;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) =>
      _drawList(canvas, size, strokes, dark, 260);

  @override
  bool shouldRepaint(covariant _StillInk oldDelegate) =>
      !identical(oldDelegate.strokes, strokes) || oldDelegate.dark != dark;
}

Offset _scaled(Offset point, Size size) =>
    Offset(point.dx * size.width, point.dy * size.height);

Paint _brush(CoDrawStroke stroke, Size size, bool dark, double base) {
  final scale = size.shortestSide / base;
  final color = dark ? _darkInk(stroke.color) : stroke.color;
  final (width, alpha) = switch (stroke.tool) {
    CoDrawTool.pen => (math.max(1.3, stroke.width * scale), .96),
    CoDrawTool.highlight => (
      math.max(4.0, stroke.width * 1.45 * scale),
      dark ? .42 : .34,
    ),
    CoDrawTool.eraser => (math.max(8.0, stroke.width * 2.4 * scale), 1.0),
  };
  return Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..strokeWidth = width
    ..blendMode = stroke.tool == CoDrawTool.eraser
        ? BlendMode.dstOut
        : BlendMode.srcOver
    ..color = color.withValues(alpha: alpha);
}

Color _darkInk(Color color) {
  for (final entry in _palette) {
    if (entry.$1 == color) return entry.$2;
  }
  return switch (color) {
    const Color(0xff6e6e78) => const Color(0xffb8b8c2),
    const Color(0xff79a8f6) => const Color(0xff8fb8ff),
    _ => color,
  };
}

void _drawList(
  Canvas canvas,
  Size size,
  List<CoDrawStroke> strokes,
  bool dark,
  double base,
) {
  final hasEraser = strokes.any((stroke) => stroke.tool == CoDrawTool.eraser);
  if (hasEraser) canvas.saveLayer(Offset.zero & size, Paint());
  for (final stroke in strokes) {
    final points = stroke.points;
    final first = _scaled(points.first, size);
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final point = _scaled(points[i], size);
      final mid = (point + _scaled(points[i + 1], size)) / 2;
      path.quadraticBezierTo(point.dx, point.dy, mid.dx, mid.dy);
    }
    final last = _scaled(points.last, size);
    path.lineTo(last.dx + .01, last.dy + .01);
    canvas.drawPath(path, _brush(stroke, size, dark, base));
  }
  if (hasEraser) canvas.restore();
}

class _Paper extends StatelessWidget {
  const _Paper({
    required this.colors,
    required this.radius,
    required this.grid,
    required this.child,
    this.border = false,
  });
  final _DrawColors colors;
  final double radius, grid;
  final bool border;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: colors.studioPanel(
      radius,
      color: colors.paper,
      shadow: !border,
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: border
              ? Border.all(width: .5, color: colors.paperBorder)
              : null,
        ),
        child: RepaintBoundary(
          child: CustomPaint(painter: _Dots(colors.dot, grid), child: child),
        ),
      ),
    ),
  );
}

class _Dots extends CustomPainter {
  const _Dots(this.color, this.spacing);
  final Color color;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = spacing / 2; y < size.height; y += spacing) {
      for (var x = spacing / 2; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), spacing == 16 ? 1.1 : 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Dots oldDelegate) =>
      oldDelegate.color != color || oldDelegate.spacing != spacing;
}

class _Duo extends StatelessWidget {
  const _Duo(
    this.partner,
    this.mine, {
    required this.size,
    required this.overlap,
    required this.rim,
  });
  final Widget partner;
  final Widget? mine;
  final double size, overlap;
  final Color rim;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: mine == null ? size : 2 * size - overlap,
    height: size,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        _avatar(partner, rim, size),
        if (mine != null)
          Positioned(left: size - overlap, child: _avatar(mine!, rim, size)),
      ],
    ),
  );
}

Widget _avatar(Widget child, Color rim, double size) => DecoratedBox(
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    boxShadow: [BoxShadow(color: rim, spreadRadius: 1.5)],
  ),
  child: SizedBox.square(
    dimension: size,
    child: ClipOval(child: child),
  ),
);

class _CursorTag extends StatelessWidget {
  const _CursorTag(this.name, this.avatar, this.c);
  final String name;
  final Widget avatar;
  final _DrawColors c;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.accent,
          boxShadow: [
            BoxShadow(color: c.accent.withValues(alpha: .25), spreadRadius: 3),
          ],
        ),
      ),
      _pill(
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            _avatar(avatar, c.card, 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 75),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: c.text(10.5, FontWeight.w600),
              ),
            ),
          ],
        ),
        null,
        c.card,
        height: 20,
        horizontal: 4,
      ),
    ],
  );
}

Widget _pill(
  Object content,
  TextStyle? style,
  Color color, {
  required double height,
  double horizontal = 15,
  bool shadow = false,
}) => Container(
  height: height,
  padding: EdgeInsets.symmetric(horizontal: horizontal),
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(100),
    color: color,
    boxShadow: shadow
        ? const [
            BoxShadow(
              color: Color(0x14000000),
              offset: Offset(0, 3),
              blurRadius: 10,
              spreadRadius: -2,
            ),
          ]
        : null,
  ),
  child: Center(
    widthFactor: 1,
    child: content is Widget
        ? content
        : Text(
            content as String,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
  ),
);

class _DrawColors {
  _DrawColors(BuildContext context) : dark = context.dark;
  final bool dark;
  Color get studio => dark ? const Color(0xff141418) : const Color(0xfff7f5f1);
  Color get card => dark ? const Color(0xff18181d) : Colors.white;
  Color get ink => dark ? const Color(0xfff3f3f7) : const Color(0xff141418);
  Color get soft => dark ? const Color(0xffc6c7d0) : const Color(0xff43444c);
  Color get muted => dark ? const Color(0xff8c8e9a) : const Color(0xff848692);
  Color get surface => dark ? const Color(0xff222229) : const Color(0xfff2f3f7);
  Color get paper => dark ? const Color(0xff1f1e22) : const Color(0xfffffdf8);
  Color get dot => dark ? const Color(0x17fff8ec) : const Color(0x2982725c);
  Color get paperBorder =>
      dark ? const Color(0x17ffffff) : const Color(0x2ea49076);
  Color get line => dark ? const Color(0x16ffffff) : const Color(0x1314141a);
  Color get accent => dark ? const Color(0xfff07e68) : const Color(0xffe66b54);
  Color get accentSoft => accent.withValues(alpha: dark ? .16 : .11);
  Color get bar => dark ? const Color(0xeb1e1e26) : const Color(0xe6ffffff);
  TextStyle text(double size, FontWeight weight, [Color? color]) =>
      TextStyle(fontSize: size, fontWeight: weight, color: color ?? ink);
  BoxDecoration panel(double radius) => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: line, width: .5),
    boxShadow: [
      BoxShadow(
        color: dark ? const Color(0x84000000) : const Color(0x1c12141e),
        blurRadius: dark ? 28 : 24,
        spreadRadius: -8,
        offset: Offset(0, dark ? 10 : 8),
      ),
    ],
  );
  BoxDecoration studioPanel(
    double radius, {
    Color? color,
    bool shadow = true,
  }) => BoxDecoration(
    color: color ?? bar,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: line, width: .5),
    boxShadow: shadow
        ? [
            BoxShadow(
              color: dark ? const Color(0x9e000000) : const Color(0x242a2218),
              blurRadius: dark ? 40 : 34,
              spreadRadius: -12,
              offset: Offset(0, dark ? 16 : 12),
            ),
          ]
        : null,
  );
}
