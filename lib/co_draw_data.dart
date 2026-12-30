import 'dart:ui';

enum CoDrawTool { pen, highlight, eraser }

class CoDrawStroke {
  const CoDrawStroke(
    this.tool,
    this.color,
    this.width,
    this.points, {
    this.mine = false,
  });

  final CoDrawTool tool;
  final Color color;
  final double width;
  final List<Offset> points;
  final bool mine;

  Map<String, Object?> toJson() => {
    'tool': tool.name,
    'color': color.toARGB32() & 0xffffff,
    'width': width,
    'points': [
      for (final point in points) [point.dx, point.dy],
    ],
    if (mine) 'mine': true,
  };

  static CoDrawStroke? read(Object? value, {bool local = false}) {
    if (value
        case {
          'tool': final String name,
          'color': final int color,
          'width': final num width,
          'points': final List points,
        }
        when color >= 0 &&
            color <= 0xffffff &&
            width >= 1 &&
            width <= 12 &&
            points.isNotEmpty &&
            points.length <= 2048) {
      final tool = CoDrawTool.values
          .where((item) => item.name == name)
          .firstOrNull;
      if (tool == null || (!local && tool == CoDrawTool.eraser)) return null;
      final offsets = <Offset>[];
      for (final point in points) {
        if (point case [
          final num x,
          final num y,
        ] when x >= 0 && x <= 1 && y >= 0 && y <= 1) {
          offsets.add(Offset(x.toDouble(), y.toDouble()));
        } else {
          return null;
        }
      }
      return CoDrawStroke(
        tool,
        Color(0xff000000 | color),
        width.toDouble(),
        offsets,
        mine: local && (value as Map)['mine'] == true,
      );
    }
    return null;
  }

  static List<CoDrawStroke>? readList(Object? value, {bool local = false}) {
    if (value is! List || value.length > (local ? 480 : 24)) return null;
    final strokes = <CoDrawStroke>[];
    for (final entry in value) {
      final stroke = read(entry, local: local);
      if (stroke == null) return null;
      strokes.add(stroke);
    }
    return strokes;
  }
}

class CoDrawBoard {
  const CoDrawBoard(
    this.note,
    this.strokes, {
    this.shared = false,
    this.previousNotes = const [],
  });

  final String note;
  final List<CoDrawStroke> strokes;
  final bool shared;
  final List<String> previousNotes;

  Map<String, Object?> toJson({bool local = false}) => {
    'note': note,
    'strokes': [for (final stroke in strokes) stroke.toJson()],
    'shared': shared,
    if (local && previousNotes.isNotEmpty) 'previousNotes': previousNotes,
  };

  static CoDrawBoard? read(Object? value, {bool local = false}) {
    if (value case {
      'note': final String note,
      'strokes': final Object strokes,
    } when note.length <= 160) {
      final lines = CoDrawStroke.readList(strokes, local: local);
      if (lines == null) return null;
      final fields = value as Map;
      final previousNotes = local ? fields['previousNotes'] : null;
      return CoDrawBoard(
        note,
        lines,
        shared: local && fields['shared'] == true,
        previousNotes: previousNotes is List
            ? [
                for (final entry in previousNotes)
                  if (entry is String &&
                      entry.isNotEmpty &&
                      entry.length <= 160)
                    entry,
              ]
            : const [],
      );
    }
    return null;
  }
}
