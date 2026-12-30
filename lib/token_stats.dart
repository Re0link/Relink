import 'app_language.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'chat_mist.dart' show mistActionSize;
import 'controls.dart';
import 'dsh_chat.dart' show DshContextMeter, DshJson;
import 'relink_dialog.dart';

final _separator = RegExp(r'\B(?=(\d{3})+(?!\d))');
String _tokens(int n) => n.toString().replaceAll(_separator, ',');
String _percent(DshContextMeter meter) =>
    '${(meter.used * 100 / meter.capacity).round().clamp(0, 100)}%';

class ContextMeterButton extends StatelessWidget {
  const ContextMeterButton(this.source, {required this.groupId, super.key});
  final Object groupId;
  final ValueListenable<DshContextMeter?> source;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: source,
    builder: (context, meter, _) {
      if (meter == null) return const SizedBox.shrink();
      final value = (meter.used / meter.capacity).clamp(0.0, 1.0);
      return _MeterAnchor(
        key: ObjectKey(source),
        groupId: groupId,
        meter: meter,
        value: value,
      );
    },
  );
}

class _MeterAnchor extends StatefulWidget {
  const _MeterAnchor({
    super.key,
    required this.groupId,
    required this.meter,
    required this.value,
  });
  final Object groupId;
  final DshContextMeter meter;
  final double value;
  @override
  State<_MeterAnchor> createState() => _MeterAnchorState();
}

class _MeterAnchorState extends State<_MeterAnchor> {
  final _portal = OverlayPortalController();

  void _toggle() => setState(_portal.toggle);

  @override
  Widget build(BuildContext context) {
    final meter = widget.meter;
    final value = widget.value;
    // IME frames change the anchor transform, not the token breakdown.
    // Keep the contents outside the layout callback (composer_test.dart).
    final panel = _portal.isShowing ? _panel(context) : null;
    return PopScope<Object?>(
      canPop: !_portal.isShowing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _portal.isShowing) _toggle();
      },
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: _portal,
        overlayChildBuilder: (context, info) {
          final safe = MediaQuery.viewPaddingOf(context);
          final screen = info.overlaySize;
          final point = MatrixUtils.transformPoint(
            info.childPaintTransform,
            Offset(info.childSize.width / 2, 0),
          );
          final available = math.max(0.0, screen.width - safe.horizontal - 24);
          final width = math.min(284.0, available);
          final left = safe.left + 12;
          final top = math.max(safe.top + 8, point.dy - 8);
          return TextFieldTapRegion(
            groupId: widget.groupId,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ModalBarrier(
                  onDismiss: () {
                    if (_portal.isShowing) _toggle();
                  },
                  semanticsLabel: MaterialLocalizations.of(
                    context,
                  ).modalBarrierDismissLabel,
                ),
                Positioned(
                  bottom: screen.height - top,
                  width: width,
                  left: (point.dx - width / 2).clamp(
                    left,
                    left + (available - width),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(0, top - safe.top - 8),
                    ),
                    child: panel,
                  ),
                ),
              ],
            ),
          );
        },
        child: Semantics(
          button: true,
          label: uiLabel(context, '上下文已用 {0}', [_percent(meter)]),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: SizedBox.square(
              dimension: mistActionSize,
              child: Center(
                child: ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: 17,
                    child: CircularProgressIndicator(
                      value: value,
                      strokeWidth: 2.7,
                      strokeCap: StrokeCap.round,
                      backgroundColor: context.foreground.withValues(
                        alpha: context.dark ? .25 : .15,
                      ),
                      color: context.dark ? const Color(0xff81adff) : accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) => Material(
    key: const ValueKey('context-meter-popup'),
    color: context.drawer,
    elevation: 9,
    shadowColor: Colors.black38,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: context.outline, width: .6),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(17),
      child: _ContextDetails(widget.meter),
    ),
  );
}

class _ContextDetails extends StatelessWidget {
  const _ContextDetails(this.meter);
  final DshContextMeter meter;

  @override
  Widget build(BuildContext context) {
    final parts = [
      (
        '系统提示词',
        meter.system,
        context.dark ? const Color(0xff9aa4b5) : const Color(0xffa2aab6),
      ),
      (
        '工具定义',
        meter.tools,
        context.dark ? const Color(0xffb8a0ff) : const Color(0xff9674ed),
      ),
      ('对话消息', meter.messages, context.dark ? const Color(0xff73a4ff) : accent),
    ];
    final total = parts.fold(0, (sum, p) => sum + (p.$2 ?? 0));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatLine('上下文已用', _percent(meter), header: true),
        const SizedBox(height: 5),
        Text(
          uiLabel(context, '约 {0} / {1} tok', [_tokens(meter.used), _tokens(meter.capacity)]),
          style: TextStyle(color: context.secondaryText, fontSize: 13),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: ColoredBox(
            color: context.highlight,
            child: FractionallySizedBox(
              widthFactor: (meter.used / meter.capacity).clamp(0.0, 1.0),
              alignment: Alignment.centerLeft,
              child: SizedBox(
                height: 6,
                child: total == 0
                    ? const ColoredBox(color: accent)
                    : Row(
                        children: [
                          for (final (_, count, color) in parts)
                            if ((count ?? 0) > 0)
                              Expanded(
                                flex: count!,
                                child: ColoredBox(
                                  color: color,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        for (final (label, count, color) in parts)
          if (count != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _StatLine(label, '约 ${_tokens(count)} tok', dot: color),
            ),
      ],
    );
  }
}

String _hit(int read, int prompt) {
  if (read == prompt) return '100%';
  final value = 100 * read / prompt;
  if (value >= 99.95) return '>99.9%';
  if (value > 0 && value < .05) return '<0.1%';
  return '${value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%';
}

Future<void> showTurnUsage(BuildContext context, DshJson? data) =>
    showRelinkDialog<void>(
      context: context,
      requestFocus: false,
      builder: (context) => RelinkDialogFrame(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: _UsageDetails(data),
        ),
      ),
    );

class _UsageDetails extends StatelessWidget {
  const _UsageDetails(this.data);
  final DshJson? data;

  @override
  Widget build(BuildContext context) {
    final usage = data;
    final total = usage?['totalTokens'] as int?;
    final output = usage?['outputTokens'] as int?;
    final prompt = total != null && output != null ? total - output : 0;
    final read = usage?['cacheReadTokens'] as int?;
    final routes = [
      for (final route in (usage?['routes'] as List? ?? const []))
        if (route case {
          'provider': final String provider,
          'model': final String model,
        })
          '$provider/$model',
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            RpIcon(
              'token_usage',
              size: 21,
              color: context.dark ? const Color(0xff81adff) : accent,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: _StatLine(
                '本轮用量',
                total == null ? '' : '${_tokens(total)} tok',
                header: true,
              ),
            ),
          ],
        ),
        Divider(height: 26, color: context.outline, thickness: .6),
        if (total == null)
          Text(uiLabel(context, '这轮对话没有用量记录'), style: TextStyle(color: context.secondaryText))
        else ...[
          if (routes.isNotEmpty) _StatLine('提供方 / 模型', routes.join('\n')),
          if (read != null && prompt > 0) _StatLine('缓存命中', _hit(read, prompt)),
          for (final (label, key) in const [
            ('未缓存输入', 'uncachedInputTokens'),
            ('缓存读取', 'cacheReadTokens'),
            ('缓存写入', 'cacheWriteTokens'),
            ('输出', 'outputTokens'),
            ('其中推理', 'reasoningTokens'),
          ])
            if (usage?[key] case final int count)
              _StatLine(label, '${_tokens(count)} tok'),
        ],
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            uiLabel(context, '关闭'),
            style: TextStyle(color: accent, fontSize: 15),
          ),
        ),
      ],
    );
  }
}

class _StatLine extends StatelessWidget {
  const _StatLine(this.label, this.value, {this.header = false, this.dot});
  final String label, value;
  final bool header;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: header ? 16 : 14,
      color: context.foreground,
      fontWeight: header ? FontWeight.w600 : FontWeight.w400,
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: header || dot != null ? 0 : 5),
      child: Row(
        children: [
          if (dot != null) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dot,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            flex: 4,
            child: Text(
              uiLabel(context, label),
              style: header
                  ? style
                  : style.copyWith(color: context.secondaryText),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 7,
            child: Text(value, textAlign: TextAlign.end, style: style),
          ),
        ],
      ),
    );
  }
}
