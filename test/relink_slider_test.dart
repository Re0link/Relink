import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/controls.dart';

void main() {
  testWidgets('continuous slider keeps precision and ticks only across bands', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final cues = <Object?>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') cues.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    final value = ValueNotifier(3.0);
    addTearDown(value.dispose);
    var saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 424,
              child: ValueListenableBuilder(
                valueListenable: value,
                builder: (_, zoom, _) => RelinkSlider(
                  value: zoom,
                  min: 1,
                  max: 5,
                  onChanged: (next) => value.value = next,
                  onChangeEnd: (_) => saves++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(Slider);
    final style = SliderTheme.of(tester.element(slider));
    expect(style.activeTrackColor, accent);
    expect(style.inactiveTrackColor, RelinkDarkColors.panel);
    expect(style.thumbColor, Colors.white);
    final center = tester.getCenter(slider);
    final drag = await tester.startGesture(center);
    await tester.pump();
    expect(cues, isEmpty);
    await drag.moveTo(center + const Offset(40, 0));
    for (var i = 1; i <= 5; i++) {
      await drag.moveTo(center + Offset(40.0 + i, 0));
    }
    await tester.pump();
    expect(value.value, closeTo(3.45, .001));
    expect(cues, ['HapticFeedbackType.selectionClick']);
    await drag.moveTo(center + const Offset(64, 0));
    await tester.pump();
    expect(value.value, closeTo(3.64, .001));
    expect(saves, 0);
    await drag.up();
    await tester.pumpAndSettle();
    expect(saves, 1);
    value.value = 2.0;
    await tester.pumpAndSettle();
    expect(cues, List.filled(2, 'HapticFeedbackType.selectionClick'));
  });
}
