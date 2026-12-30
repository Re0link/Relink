import 'app_language.dart';
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'controls.dart';
import 'dsh_chat.dart';
import 'image_preview.dart';
import 'message_frame.dart' show SelectableMessage;
import 'streaming_reply_text.dart';

List<DshJson> _children(DshJson node) =>
    (node['children'] as List? ?? const []).cast<DshJson>();
String _value(DshJson node) => node['value'] as String? ?? '';
String _label(DshJson node) =>
    node['label'] as String? ?? node['identifier'] as String? ?? '';
final _fenceLanguage = RegExp(r'^[\w-]+');

/// Uses the AST sent by the official DSH parser. Frozen nodes keep the same
/// object and Widget identity, so streaming, scrolling and IME never reparse them.
class DshMarkdown extends StatefulWidget {
  const DshMarkdown(
    this.blocks, {
    super.key,
    required this.style,
    required this.live,
    this.revealBackground,
    this.animateFirstText = false,
  });

  final List<DshJson> blocks;
  final TextStyle style;
  final bool live;
  final Color? revealBackground;
  final bool animateFirstText;

  @override
  State<DshMarkdown> createState() => _DshMarkdownState();
}

class _DshMarkdownState extends State<DshMarkdown> {
  var _cache = Expando<Widget>();
  late ColorScheme _scheme;
  Map<String, DshJson> _definitions = const {};
  List<DshJson> _footnotes = const [];
  final _pacing = <Object>{};
  bool _draining = false;
  bool get _live => widget.live || _draining;
  final _seenBlocks = <Object?>{};
  bool _hasBuilt = false;

  void _onPacing(Object block, bool active) {
    if (active) {
      _pacing.add(block);
    } else if (_pacing.remove(block) && _pacing.isEmpty && _draining) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_draining || _pacing.isNotEmpty) return;
        setState(() {
          _draining = false;
          _cache = Expando();
        });
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheme = Theme.of(context).colorScheme;
    _cache = Expando();
  }

  @override
  void didUpdateWidget(DshMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasLive = oldWidget.live || _draining;
    _draining = !widget.live && wasLive && _pacing.isNotEmpty;
    if (oldWidget.style != widget.style ||
        wasLive != _live ||
        oldWidget.revealBackground != widget.revealBackground)
      _cache = Expando();
  }

  @override
  Widget build(BuildContext context) {
    if (!_live) {
      _seenBlocks.clear();
      _definitions = {
        for (final node in widget.blocks)
          if (node['type'] == 'definition') _label(node).toLowerCase(): node,
      };
      _footnotes = widget.blocks
          .where((node) => node['type'] == 'footnoteDefinition')
          .toList();
    }
    final children = <Widget>[];
    String? previous;
    for (final node in widget.blocks) {
      final type = node['type'] as String?;
      if (type == 'definition' || type == 'footnoteDefinition') continue;
      if (previous != null) {
        children.add(
          SizedBox(
            height: type == 'code'
                ? 16
                : previous == 'code'
                ? 11
                : 8,
          ),
        );
      }
      // Keep spacing between blocks. Giving each block bottom padding adds
      // a phantom gap above reply actions and complicates the streamed tail.
      final key = node['key'];
      final newBlock =
          _live &&
          _seenBlocks.add(key) &&
          (_hasBuilt || widget.animateFirstText);
      children.add(
        _cache[node] ??= KeyedSubtree(
          key: ValueKey(key),
          child: _block(node, animateFirstText: newBlock),
        ),
      );
      previous = type;
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...children,
        if (_footnotes.isNotEmpty) ...[
          const Divider(),
          for (final node in _footnotes)
            _textBlock(node, prefix: '[${_label(node)}] '),
        ],
      ],
    );
    _hasBuilt = true;
    return _live ? content : SelectableMessage(child: content);
  }

  Widget _block(DshJson node, {bool animateFirstText = false}) {
    final style = widget.style;
    final String type = node['type'] as String? ?? '';
    final Widget child = switch (type) {
      'heading' => Semantics(
        header: true,
        child: _textBlock(
          node,
          reveal: _live,
          animateFirstText: animateFirstText,
          style: style.copyWith(
            fontSize: switch (node['depth']) {
              1 => 24,
              2 => 21,
              _ => 18,
            },
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
      ),
      'paragraph' => _textBlock(
        node,
        reveal: _live,
        animateFirstText: animateFirstText,
      ),
      'code' => _fence(node),
      'math' => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: _math(_value(node), style, MathStyle.display),
      ),
      'thematicBreak' => const Divider(),
      'blockquote' => _Quote(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [for (final block in _children(node)) _block(block)],
        ),
      ),
      'list' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          for (final (index, item) in _children(node).indexed)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (item['checked']) {
                  true => '☑',
                  false => '☐',
                  _ =>
                    node['ordered'] == true
                        ? '${(node['start'] as int? ?? 1) + index}.'
                        : '•',
                }, style: style),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      for (final itemBlock in _children(item))
                        _block(itemBlock),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      'table' => _table(node),
      'html' => Text(_value(node), style: style),
      _ => _textBlock(node),
    };
    return child;
  }

  Widget _fence(DshJson node) {
    final language = _fenceLanguage.stringMatch(node['lang'] as String? ?? '');
    final value = _value(node);
    if (!_live && language == 'math' && value.isNotEmpty) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: _math(value, widget.style, MathStyle.display),
      );
    }
    return _CodeBlock(value: value, language: language);
  }

  Widget _textBlock(
    DshJson node, {
    TextStyle? style,
    String prefix = '',
    bool reveal = false,
    bool animateFirstText = false,
  }) {
    final spans = <InlineSpan>[
      if (prefix.isNotEmpty) TextSpan(text: prefix),
      for (final item in _children(node)) _inline(item),
    ];
    final text = Text.rich(
      TextSpan(children: spans),
      style: style ?? widget.style,
    );
    return reveal
        ? StreamingReplyText(
            background: widget.revealBackground,
            animateFirstText: animateFirstText,
            onPacing: _onPacing,
            child: text,
          )
        : text;
  }

  InlineSpan _inline(DshJson node) {
    final children = _children(node);
    final scheme = _scheme;
    return switch (node['type']) {
      'strong' => TextSpan(
        style: const TextStyle(fontWeight: FontWeight.w700),
        children: children.map(_inline).toList(),
      ),
      'emphasis' => TextSpan(
        style: const TextStyle(fontStyle: FontStyle.italic),
        children: children.map(_inline).toList(),
      ),
      'delete' => TextSpan(
        style: const TextStyle(decoration: TextDecoration.lineThrough),
        children: children.map(_inline).toList(),
      ),
      'inlineCode' => TextSpan(
        text: _value(node),
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: (widget.style.fontSize ?? 16) * .875,
          backgroundColor: context.dark
              ? const Color(0xff292929)
              : const Color(0xfffafafa),
        ),
      ),
      'inlineMath' => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: _math(_value(node), widget.style, MathStyle.text),
      ),
      'break' => const TextSpan(text: '\n'),
      'link' || 'linkReference' => _link(node),
      'image' || 'imageReference' => _image(node),
      'footnoteReference' => TextSpan(
        text: '[${_label(node)}]',
        style: TextStyle(fontSize: 12, color: scheme.primary),
      ),
      _ => TextSpan(
        text: _value(node),
        children: children.map(_inline).toList(),
      ),
    };
  }

  Uri? _target(DshJson node) {
    final target =
        node['url'] as String? ??
        _definitions[_label(node).toLowerCase()]?['url'] as String?;
    final uri = Uri.tryParse(target ?? '');
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  InlineSpan _link(DshJson node) {
    final uri = _live ? null : _target(node);
    final label = _plain(node);
    return uri == null
        ? TextSpan(children: _children(node).map(_inline).toList())
        : WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _MarkdownLink(uri, label, widget.style),
          );
  }

  void _openImages(DshJson selected, Uri source, BuildContext tile) {
    // Collect only on tap. The streaming AST cache must never scan the
    // entire message just to paint one image.
    final items = <PreviewMedia>[];
    int? start;
    void visit(DshJson node) {
      if (node['type'] == 'image' || node['type'] == 'imageReference') {
        final uri = _target(node);
        if (uri != null) {
          if (identical(node, selected)) start = items.length;
          items.add(PreviewMedia.network('图片', uri.toString()));
        }
      } else {
        _children(node).forEach(visit);
      }
    }

    widget.blocks.forEach(visit);
    if (start == null)
      return unawaited(
        openMediaPreview(context, [
          PreviewMedia.network('图片', source.toString()),
        ], thumbnail: tile),
      );
    openMediaPreview(context, items, index: start!, thumbnail: tile);
  }

  InlineSpan _image(DshJson node) {
    final uri = _live ? null : _target(node);
    final alt = node['alt'] as String? ?? '图片';
    return uri == null
        ? TextSpan(text: alt)
        : WidgetSpan(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: Builder(
                builder: (tile) => GestureDetector(
                  onTap: () => _openImages(node, uri, tile),
                  child: Image.network(
                    uri.toString(),
                    semanticLabel: alt,
                    errorBuilder: (_, _, _) => Text(alt),
                  ),
                ),
              ),
            ),
          );
  }

  String _plain(DshJson node) =>
      '${_value(node)}${_children(node).map(_plain).join()}';

  Widget _table(DshJson node) {
    final rows = _children(node);
    final count = rows.firstOrNull == null ? 0 : _children(rows.first).length;
    if (count == 0) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(
          color: Theme.of(context).dividerColor,
          borderRadius: BorderRadius.circular(8),
        ),
        children: [
          for (final (index, row) in rows.indexed)
            TableRow(
              children: [
                for (var column = 0; column < count; column++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: column < _children(row).length
                        ? _textBlock(
                            _children(row)[column],
                            style: index == 0
                                ? widget.style.copyWith(
                                    fontWeight: FontWeight.w700,
                                  )
                                : null,
                          )
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _math(String value, TextStyle style, MathStyle mode) => Math.tex(
    value,
    textStyle: style,
    mathStyle: mode,
    onErrorFallback: (_) => Text(value, style: style),
  );
}

class _MarkdownLink extends StatefulWidget {
  const _MarkdownLink(this.uri, this.label, this.style);
  final Uri uri;
  final String label;
  final TextStyle style;

  @override
  State<_MarkdownLink> createState() => _MarkdownLinkState();
}

class _MarkdownLinkState extends State<_MarkdownLink> {
  final _tap = TapGestureRecognizer();

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _tap.onTap = () =>
        unawaited(launchUrl(widget.uri, mode: LaunchMode.externalApplication));
    return Text.rich(
      TextSpan(text: widget.label, recognizer: _tap),
      style: widget.style.copyWith(
        color: accent,
        decoration: TextDecoration.underline,
      ),
    );
  }
}

class _Quote extends StatelessWidget {
  const _Quote({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        left: BorderSide(color: Theme.of(context).dividerColor, width: 3),
      ),
    ),
    child: Padding(padding: const EdgeInsets.only(left: 12), child: child),
  );
}

class _CodeBlock extends StatefulWidget {
  const _CodeBlock({required this.value, this.language});
  final String value;
  final String? language;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _wrapped = true;
  Timer? _confirmation;

  Future<void> _copy() async {
    final value = widget.value;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted || widget.value != value) return;
    _confirmation?.cancel();
    setState(() {
      _confirmation = Timer(const Duration(seconds: 1), () {
        setState(() => _confirmation = null);
      });
    });
  }

  @override
  void dispose() {
    _confirmation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // DSH's chat passes toolbarLabels, selecting the CodeCard layout. Its
    // header and code use the same background token in each theme.
    final text = Text(
      widget.value,
      softWrap: _wrapped,
      textDirection: TextDirection.ltr,
      style: TextStyle(
        color: context.foreground,
        fontFamily: 'monospace',
        fontSize: 11,
        height: 19 / 11,
      ),
    );
    final copied = _confirmation != null;
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: context.dark ? const Color(0xff1b1b1c) : const Color(0xfff9fafb),
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.value.isNotEmpty)
              SelectionContainer.disabled(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 22, end: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          uiLabel(context, widget.language ?? '代码'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.secondaryText,
                            fontFamily: 'monospace',
                            fontSize: 11,
                            height: 18 / 11,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: uiLabel(context, _wrapped ? '关闭自动换行' : '开启自动换行'),
                        onPressed: () => setState(() => _wrapped = !_wrapped),
                        icon: RpIcon(
                          _wrapped ? 'nowrap' : 'wrap',
                          size: 14,
                          color: context.secondaryText,
                        ),
                      ),
                      Semantics(
                        label: uiLabel(context, copied ? '已复制' : '复制代码'),
                        child: IconButton(
                          onPressed: _copy,
                          icon: RpIcon(
                            copied ? 'check' : 'copy',
                            size: 14,
                            color: context.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 20),
              child: _wrapped
                  ? text
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      primary: false,
                      child: text,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
