import 'app_language.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_state.dart';
import 'controls.dart';
import 'companion_chrome.dart' show CompanionColors;

class ReplyModeSegment extends StatelessWidget {
  const ReplyModeSegment({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final ReplyMode mode;
  final ValueChanged<ReplyMode> onChanged;

  @override
  Widget build(BuildContext context) => SettingsSegment<ReplyMode>(
    options: ReplyMode.values,
    label: (option) => option.label,
    value: mode,
    onChanged: onChanged,
    thumbKey: const ValueKey('reply-mode-thumb'),
  );
}

class SettingsSegment<T> extends StatelessWidget {
  const SettingsSegment({
    super.key,
    required this.options,
    required this.label,
    required this.value,
    required this.onChanged,
    this.thumbKey,
  }) : assert(options.length == 2);
  final List<T> options;
  final String Function(T) label;
  final T value;
  final ValueChanged<T> onChanged;
  final Key? thumbKey;
  @override
  Widget build(BuildContext context) {
    final duration = context.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final colors = CompanionColors(context);
    final thumbRadius = BorderRadius.circular(99);
    final slideDirection = Directionality.of(context) == TextDirection.ltr
        ? 1.0
        : -1.0;
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            height: 44,
            width: double.infinity,
            child: DecoratedBox(
              decoration: controlSurface(colors.dark),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                // Only the thumb moves between frames. Its size changes with
                // the track, so keep the animation in the paint phase.
                child: RepaintBoundary(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: .5,
                      heightFactor: 1,
                      child: AnimatedSlide(
                        key: thumbKey,
                        offset: value == options.first
                            ? Offset.zero
                            : Offset(slideDirection, 0),
                        duration: duration,
                        curve: const Cubic(.22, 1, .36, 1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: thumbRadius,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            left: 3,
            right: 3,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final option in options)
                  Expanded(
                    child: Semantics(
                      inMutuallyExclusiveGroup: true,
                      selected: value == option,
                      button: true,
                      child: InkWell(
                        borderRadius: thumbRadius,
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        splashFactory: NoSplash.splashFactory,
                        onTap: () => onChanged(option),
                        child: Center(
                          child: Text(
                            uiLabel(context, label(option)),
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: value == option
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: value == option ? colors.fg : colors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
