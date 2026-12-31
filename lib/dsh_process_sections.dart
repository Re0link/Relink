part of 'dsh_process_ui.dart';

class _ProcessSections extends StatelessWidget {
  const _ProcessSections(
    this.nodes,
    this.entries, {
    this.process,
    this.response,
  });
  final DshChatNodes nodes;
  final List<DshFlowEntry> entries;
  final DshTurnProcess? process;
  final Widget Function(DshChatRow, String)? response;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    for (final e in entries) {
      final key = ValueKey((e.key, e.part));
      if (e.group) {
        parts.add(
          _ProcessSection(
            key: key,
            nodes: nodes,
            group: nodes.flowGroup(e.key),
            process: process,
          ),
        );
      } else if (e.part == 'response') {
        parts.add(
          SliverToBoxAdapter(
            key: key,
            child: RepaintBoundary(
              child: ValueListenableBuilder(
                valueListenable: nodes.timelineRow(e.key),
                builder: (context, row, _) {
                  if (row == null || !row.visible)
                    return const SizedBox.shrink();
                  // A step may start with separators after reasoning. Keep the
                  // original message and interior paragraphs intact. Only this
                  // row's listener handles text updates, never the entire flow.
                  final text = row.text.trim();
                  if (text.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child:
                        response?.call(row, text) ??
                        Text(
                          text,
                          style: TextStyle(
                            color: context._processForeground,
                            fontSize: 15,
                            height: 1.6,
                          ),
                        ),
                  );
                },
              ),
            ),
          ),
        );
      } else {
        parts.add(
          SliverToBoxAdapter(
            key: key,
            child: _ProcessPanelRow(
              nodes: nodes,
              row: nodes.row(e.key),
              inline: true,
              inSheet: true,
              hasPrevious: false,
              hasNext: false,
            ),
          ),
        );
      }
    }
    return CustomScrollView(
      key: const ValueKey('process-scroll'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverMainAxisGroup(slivers: parts),
        ),
      ],
    );
  }
}

class _ProcessCaret extends StatelessWidget {
  const _ProcessCaret(this.open);
  final bool open;
  @override
  Widget build(BuildContext context) => RotatedBox(
    quarterTurns: open ? 3 : 1,
    child: CustomPaint(
      size: const Size.square(16),
      painter: ProcessGlyphPainter(
        ProcessGlyph.chevron,
        context._processSubtle,
      ),
    ),
  );
}

class _ProcessSection extends StatefulWidget {
  const _ProcessSection({
    super.key,
    required this.nodes,
    required this.group,
    this.process,
  });
  final DshTurnProcess? process;
  final DshChatNodes nodes;
  final ValueListenable<DshJson?> group;
  @override
  State<_ProcessSection> createState() => _ProcessSectionState();
}

class _ProcessSectionState extends State<_ProcessSection> {
  bool _open = false;
  Widget? _body;
  List? _lastMembers;
  Widget? _memberList;

  @override
  void didUpdateWidget(_ProcessSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group != widget.group || oldWidget.nodes != widget.nodes) {
      _body = null;
      _lastMembers = null;
      _memberList = null;
    }
  }

  @override
  Widget build(BuildContext context) => SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(
        // A stage text change can lay out the viewport again without
        // changing this header. Reuse its paint until its own state changes.
        child: RepaintBoundary(
          child: DshInlineProcessGroup(
            group: widget.group,
            sheetExpanded: _open,
            process: widget.process,
            onTap: () => setState(() => _open = !_open),
          ),
        ),
      ),
      // A live summary may change on every tool delta. Materialize members only
      // after first disclosure, keeping translation and disclosure state on close.
      if (_open || _body != null)
        SliverVisibility(
          visible: _open,
          maintainState: true,
          sliver: _body ??= ValueListenableBuilder(
            valueListenable: widget.group,
            builder: (_, group, _) {
              final raw = group?['members'] as List? ?? const [];
              if (identical(_lastMembers, raw)) return _memberList!;
              _lastMembers = raw;
              final members = raw.cast<DshJson>();
              // The sheet owns the viewport. A nested list clips later steps
              // before the bottom of the sheet. Build only the visible rows.
              return _memberList = SliverList.builder(
                itemCount: members.length,
                itemBuilder: (_, i) {
                  final member = members[i];
                  final id = member['key'] as String;
                  final row = widget.nodes.row(id);
                  return _ProcessPanelRow(
                    nodes: widget.nodes,
                    key: ValueKey(id),
                    row: row,
                    preview: true,
                    inline: true,
                    inSheet: true,
                    hasPrevious: i > 0,
                    hasNext: i + 1 < members.length,
                  );
                },
              );
            },
          ),
        ),
    ],
  );
}

String? _contextLabel(Object? value) {
  if (value is! String) return null;
  final label = value.trim();
  return label.isEmpty ? null : label;
}

String _contextTitle(DshJson data, AppLanguage language) {
  final source = data['source'];
  final producer = data['producer'];
  final label = switch (source) {
    {'kind': 'tool-registry'} => language.text('工具变更'),
    final String name => _contextLabel(name),
    _ =>
      _contextLabel(source is Map ? source['name'] : null) ??
          _contextLabel(producer is Map ? producer['label'] : null) ??
          _contextLabel(source is Map ? source['kind'] : null),
  };
  return label == null
      ? language.text('上下文注入')
      : language.text('上下文注入 · {0}', [label]);
}

String _contextDetails(DshChatRow row, AppLanguage language) {
  final result = StringBuffer();
  var previousText = false;
  for (final block in row.content) {
    final type = _contextLabel(block['kind'] ?? block['type']);
    final text = block['text'];
    if (type == 'text' && text is String) {
      if (text.isEmpty) continue;
      if (!previousText && result.isNotEmpty) result.writeln();
      result.write(text);
      previousText = true;
      continue;
    }
    if (result.isNotEmpty) result.writeln();
    previousText = false;
    switch (type) {
      case 'tool-addition' || 'tool-removal' || 'tool-call':
        final action = switch (type) {
          'tool-addition' => '新增工具',
          'tool-removal' => '移除工具',
          _ => '工具调用',
        };
        result.write(language.text(action));
        final name = _contextLabel(block['toolName'] ?? block['name']);
        if (name != null) {
          final label = processToolActivity(name).label;
          result.write(' · ');
          if (label == name) {
            result.write(name);
          } else {
            result.write(
              language.text('{0}（{1}）', [language.text(label), name]),
            );
          }
        }
      case 'file' || 'image':
        result.write(language.text(type == 'image' ? '图片' : '文件'));
        final attachment = block['attachment'];
        final name = _contextLabel(
          attachment is Map ? attachment['name'] : null,
        );
        if (name != null) {
          result.write(' · $name');
        }
      default:
        // Opaque plugin payloads may contain credentials or encoded bytes.
        result.write(
          type == null
              ? language.text('未知类型')
              : language.text('内容类型 · {0}', [type]),
        );
    }
  }
  final value = result.toString();
  return value.trim().isEmpty ? language.text('没有可显示的内容') : value;
}

class _SectionHeader extends StatefulWidget {
  const _SectionHeader({
    required this.expanded,
    required this.live,
    required this.label,
    required this.glyph,
    required this.onTap,
  });
  final bool expanded, live;
  final String label;
  final ProcessGlyph glyph;
  final VoidCallback onTap;
  @override
  State<_SectionHeader> createState() => _SectionHeaderState();
}

class _SectionHeaderState extends State<_SectionHeader>
    with SingleTickerProviderStateMixin {
  AnimationController? _motion;
  void _sync() {
    if (widget.live && !context.reducedMotion && !widget.expanded) {
      final motion = _motion ??= AnimationController(
        vsync: this,
        duration: const Duration(seconds: 1),
      );
      if (!motion.isAnimating) motion.repeat();
    } else {
      _motion?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_SectionHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.expanded
        ? context._processForeground
        : context._processMuted;
    return Semantics(
      button: true,
      expanded: widget.expanded,
      child: InkWell(
        onTap: widget.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            spacing: 7,
            children: [
              if (widget.expanded)
                const SizedBox(
                  width: 20,
                  child: Center(child: _ProcessCaret(true)),
                )
              else
                _ProcessStepIcon(
                  widget.glyph,
                  color: color,
                  motion: _motion?.isAnimating == true ? _motion : null,
                ),
              Expanded(
                child: Text(
                  uiLabel(context, widget.label),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: color, height: 1.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final _sensitiveDetail = RegExp(
  r'key|token|authorization|bearer |password|secret',
  caseSensitive: false,
);
String? _shortDetail(String value) {
  final line = value
      .substring(0, math.min(120, value.length))
      .trim()
      .split('\n')
      .first;
  if (line.isEmpty || _sensitiveDetail.hasMatch(line)) return null;
  return line;
}

String? _thoughtPreview(DshChatRow? row) {
  for (final block in row?.content ?? const []) {
    if (block case {'kind': 'reasoning', 'text': final String text})
      return _shortDetail(text);
  }
  return null;
}

String? _toolPreview(DshJson tool) {
  final raw = tool['argsRaw'] ?? (tool['call'] as DshJson?)?['argsRaw'];
  if (raw is! String || raw.length > 4096) return null;
  try {
    final args = jsonDecode(raw);
    if (args is Map) {
      for (final field in const [
        'cmd',
        'command',
        'path',
        'query',
        'file_path',
      ]) {
        if (args[field] case final String text) return _shortDetail(text);
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}
