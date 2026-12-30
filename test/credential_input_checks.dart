import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void expectOrdinaryKeyInput(WidgetTester tester, Finder field, String value) {
  final config = tester.testTextInput.setClientArgs!;
  expect(config['inputType']['name'], 'TextInputType.text');
  expect(config['obscureText'], false);
  expect(config['enableSuggestions'], true);
  expect(config['autocorrect'], false);
  expect(config['enableIMEPersonalizedLearning'], false);
  expect(config['autofill'], isNull);
  final state = tester.state<EditableTextState>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  expect(state.widget.controller.text, value);
  expect(state.renderEditable.text!.toPlainText(), '•' * value.length);
}
