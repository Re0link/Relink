import 'app_language.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_beauty.dart';
import 'controls.dart';

class MessageQuote {
  MessageQuote(this.author, this.text);
  final String author;
  final String text;
  static final _voice = RegExp(r'^\[语音 (\d+)″\]');
  late final int? seconds = text.startsWith('[语音 ')
      ? int.tryParse(_voice.firstMatch(text)?.group(1) ?? '')
      : null;
  static final _spaces = RegExp(r'\s+');
  static final _bold = RegExp(r'\*\*([^*\r\n]+)\*\*');
  static final _listItem = RegExp(r'^[ \t]*[-*+][ \t]+', multiLine: true);

  // The composer and timeline only need a short excerpt. Keep the full text for sending and editing.
  String _excerpt() {
    const limit = 320;
    final prefix = text.length > limit
        ? text.characters.take(limit).string
        : text;
    final line = prefix
        .replaceAll(_listItem, '• ')
        .replaceAllMapped(_bold, (match) => match[1]!)
        .replaceAll(_spaces, ' ')
        .trim();
    return prefix.length < text.length ? '$line…' : line;
  }

  late final String preview = seconds == null
      ? _excerpt()
      : '语音 ${seconds! ~/ 60}:${(seconds! % 60).toString().padLeft(2, '0')}';

  static ValueChanged<String>? handler(
    ValueChanged<MessageQuote>? receive,
    String author,
  ) => receive == null
      ? null
      : (text) => receive(MessageQuote(author, text.trim()));
}

const _quotePrefix = '> 回复「';

String withMessageQuote(String text, MessageQuote? quote) {
  if (quote == null) return text;
  final name = quote.author.replaceAll('\n', ' ').replaceAll('」：', '」:');
  final original = quote.text.replaceAll('\n', '\n> ');
  return '$_quotePrefix$name」：$original\n\n$text';
}

({MessageQuote? quote, String body}) splitMessageQuote(String text) {
  final plain = (quote: null, body: text);
  if (!text.startsWith(_quotePrefix)) return plain;
  final end = text.indexOf('\n\n');
  final separator = text.indexOf('」：', _quotePrefix.length);
  if (separator <= _quotePrefix.length || end <= separator + 2) return plain;
  final name = text.substring(_quotePrefix.length, separator);
  final original = text.substring(separator + 2, end);
  if (name.contains('\n') || original.contains(RegExp(r'\n(?!> )')))
    return plain;
  return (
    quote: MessageQuote(name, original.replaceAll('\n> ', '\n')),
    body: text.substring(end + 2),
  );
}

class _ReplyArrow extends StatelessWidget {
  const _ReplyArrow(this.size, this.color);
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">'
    '<path fill="none" stroke="black" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.8" '
    'd="M3.2 10L10.2 4.2V7.5C15.9 7.5 20.3 10.9 20.8 18.6C18.3 14.6 14.8 12.6 10.2 12.6V15.8L3.2 10Z"/></svg>',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

class MessageQuoteStrip extends StatelessWidget {
  const MessageQuoteStrip(this.quote, this.clear, {super.key});
  final MessageQuote quote;
  final VoidCallback clear;

  @override
  Widget build(BuildContext context) {
    final ink = context.secondaryText;
    return Padding(
      padding: const EdgeInsets.fromLTRB(5, 5, 5, 0),
      child: Container(
        height: 36,
        padding: const EdgeInsets.only(left: 11),
        decoration: BoxDecoration(
          color: context.foreground.withValues(
            alpha: context.dark ? .075 : .052,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            _ReplyArrow(14, ink),
            const SizedBox(width: 7),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${quote.author}：',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: quote.preview),
                  ],
                ),
                style: TextStyle(color: ink, fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: uiLabel(context, '取消引用'),
              onPressed: clear,
              style: IconButton.styleFrom(
                fixedSize: const Size.square(36),
                minimumSize: Size.zero,
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Container(
                width: 19,
                height: 19,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.dark
                      ? const Color(0x52ffffff)
                      : const Color(0x57000000),
                ),
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: context.dark ? Colors.black : Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SentMessageQuote extends StatelessWidget {
  const SentMessageQuote(
    this.quote, {
    super.key,
    required this.wallpaper,
    this.corners,
    this.tail,
    required this.child,
  });
  final MessageQuote quote;
  final bool wallpaper;
  final BorderRadius? corners;
  final BubbleTailClipper? tail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final ink = context.secondaryText;
    final label = wallpaper ? context.foreground.withValues(alpha: .8) : ink;
    final shadow = dark ? Colors.black : Colors.white;
    return _QuoteStack(
      corners: corners,
      tail: tail,
      color: dark
          ? RelinkDarkColors.surface.withAlpha(wallpaper ? 230 : 255)
          : wallpaper
          ? const Color(0xe0f0f1f5)
          : const Color(0xffeceef2),
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 4, bottom: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ReplyArrow(16, label),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  uiLabel(context, '你回复了{0}', [quote.author]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: label,
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    shadows: wallpaper
                        ? [
                            Shadow(color: shadow, blurRadius: 2),
                            Shadow(
                              color: shadow,
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          key: const ValueKey('sent-quote'),
          padding: EdgeInsets.fromLTRB(13, 8, 13, corners == null ? 8 : 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (quote.seconds != null) ...[
                Icon(Icons.mic_none_rounded, size: 15, color: ink),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  quote.preview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: ink, fontSize: 12.5, height: 1.42),
                ),
              ),
            ],
          ),
        ),
        child,
      ],
    );
  }
}

class _QuoteStack extends MultiChildRenderObjectWidget {
  const _QuoteStack({
    required this.color,
    required this.corners,
    required this.tail,
    required super.children,
  });
  final Color color;
  final BorderRadius? corners;
  final BubbleTailClipper? tail;

  @override
  _RenderQuoteStack createRenderObject(BuildContext context) =>
      _RenderQuoteStack(color, corners, tail);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderQuoteStack renderObject,
  ) {
    renderObject.update(color, corners, tail);
  }
}

class _RenderQuoteStack extends RenderFlex {
  _RenderQuoteStack(this._color, this._corners, this._tail)
    : super(
        direction: Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        textDirection: TextDirection.ltr,
      );
  Color _color;
  BorderRadius? _corners;
  BubbleTailClipper? _tail;
  Path? _background;

  void update(Color color, BorderRadius? corners, BubbleTailClipper? tail) {
    if (_corners != corners ||
        _tail?.firstLineHeight != tail?.firstLineHeight ||
        _tail?.user != tail?.user) {
      _corners = corners;
      _tail = tail;
      _background = null;
      markNeedsPaint();
    }
    if (color != _color) {
      _color = color;
      markNeedsPaint();
    }
  }

  @override
  void performLayout() {
    super.performLayout();
    _background = null;
  }

  Path _outline() {
    final reply = lastChild!;
    final quote = childBefore(reply)!;
    final origin = (quote.parentData! as FlexParentData).offset;
    final corners = _corners;
    final rect =
        origin &
        Size(quote.size.width, quote.size.height + (corners == null ? 0 : 11));
    final background = Path()
      ..addRRect(
        const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(5),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ).toRRect(rect),
      );
    if (corners == null) return background;
    final offset = (reply.parentData! as FlexParentData).offset;
    final cutout =
        _tail?.getClip(reply.size).shift(offset) ??
        (Path()..addRRect(corners.toRRect(offset & reply.size).scaleRadii()));
    return Path.combine(PathOperation.difference, background, cutout);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Scrolling repaints the same pair. Only a layout or bubble contour change needs a new cutout.
    final path = _background ??= _outline();
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawPath(path, Paint()..color = _color)
      ..restore();
    super.paint(context, offset);
  }
}
