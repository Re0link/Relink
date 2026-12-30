import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_failure_ui.dart';
import 'controls.dart';
import 'dsh_chat.dart';

class PhoneChoiceCard extends StatefulWidget {
  const PhoneChoiceCard({
    super.key,
    required this.session,
    required this.request,
    required this.onStop,
    required this.availableHeight,
  });

  final DshChat session;
  final DshJson request;
  final VoidCallback? onStop;
  final double? availableHeight;

  @override
  State<PhoneChoiceCard> createState() => _PhoneChoiceCardState();
}

class _PhoneChoiceCardState extends State<PhoneChoiceCard> {
  int? _selected;
  bool _busy = false;

  Future<void> _choose(String choice) async {
    final session = widget.session;
    final request = widget.request;
    if (_busy || session.review.value != request) return;
    setState(() => _busy = true);
    try {
      await session.remote.answerPhoneChoice(
        session.sessionId,
        request['id'] as String,
        choice,
      );
    } catch (_) {
      if (mounted && session.review.value == request) {
        setState(() => _busy = false);
        showChatError(context, '未能确认选择，请重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.request['title'] as String;
    final options = (widget.request['options'] as List).cast<String>();
    final manual = options.length == 1;
    final selected = manual ? 0 : _selected;
    final bottom = widget.availableHeight != null
        ? 0.0
        : MediaQuery.viewPaddingOf(context).bottom;
    final height =
        widget.availableHeight ?? MediaQuery.sizeOf(context).height * .72;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 10, 14, bottom + 10),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: (height - bottom - 20).clamp(0.0, double.infinity),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.panel,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: context.dark ? const Color(0xff454545) : context.outline,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: context.dark ? .28 : .09),
                blurRadius: 20,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: Row(
                    children: [
                      Icon(
                        Icons.phone_android_rounded,
                        size: 17,
                        color: context.secondaryText,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          uiLabel(context, '手机操控'),
                          style: TextStyle(
                            color: context.secondaryText,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: uiLabel(context, '关闭并停止当前操控'),
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                        color: context.secondaryText,
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: widget.onStop == null
                            ? null
                            : () {
                                if (widget.session.review.value ==
                                    widget.request) {
                                  widget.onStop!();
                                }
                              },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: context.foreground,
                    ),
                  ),
                ),
                if (!manual)
                  for (var i = 0; i < options.length; ++i)
                    _option(context, i, options[i]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: context.bubble,
                        disabledForegroundColor: context.secondaryText,
                        minimumSize: const Size(90, 42),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _busy || selected == null
                          ? null
                          : () => _choose(options[selected]),
                      child: Text(
                        uiLabel(context, _busy
                            ? '确认中…'
                            : manual
                            ? options.single
                            : '确认'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _option(BuildContext context, int index, String label) {
    final selected = _selected == index;
    final tint = context.dark ? const Color(0xff89afff) : accent;
    final neutral = context.dark
        ? RelinkDarkColors.control
        : const Color(0xfff4f5f7);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: true,
        child: Material(
          color: selected
              ? Color.alphaBlend(tint.withValues(alpha: .10), context.panel)
              : neutral,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(
              color: selected
                  ? tint.withValues(alpha: .48)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: _busy || selected
                ? null
                : () => setState(() => _selected = index),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Container(
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? accent : context.panel,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '${index + 1}',
                      style: TextStyle(
                        color: selected ? Colors.white : context.secondaryText,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      uiLabel(context, label),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: context.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 19,
                    color: selected ? tint : context.subtle,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
