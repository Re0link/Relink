import 'package:material_ui/material_ui.dart';

class CredentialController extends TextEditingController {
  CredentialController({super.text, this.masked = true});

  bool masked;
  String _dots = '';

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!masked) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // Selection and IME composing changes reuse the same UTF-16 offsets.
    if (_dots.length != text.length) _dots = '•' * text.length;
    return TextSpan(style: style, text: _dots);
  }
}

class CredentialInput extends StatelessWidget {
  const CredentialInput({
    super.key,
    required this.controller,
    required this.decoration,
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines = 1,
    this.textInputAction,
    this.cursorColor,
    this.readOnly = false,
    this.onChanged,
    this.onSubmitted,
    this.formKey,
    this.selectAllOnFocus = false,
    this.validator,
  });

  final CredentialController controller;
  final InputDecoration decoration;
  final TextStyle? style;
  final TextAlign textAlign;
  final int maxLines;
  final TextInputAction? textInputAction;
  final Color? cursorColor;
  final bool readOnly, selectAllOnFocus;
  final ValueChanged<String>? onChanged, onSubmitted;
  final GlobalKey<FormFieldState<String>>? formKey;
  final FormFieldValidator<String>? validator;

  static Widget _menu(BuildContext context, EditableTextState field) {
    if (!(field.widget.controller as CredentialController).masked) {
      return AdaptiveTextSelectionToolbar.editableText(
        editableTextState: field,
      );
    }
    final items = field.contextMenuButtonItems
        .where(
          (item) =>
              item.type == ContextMenuButtonType.paste ||
              item.type == ContextMenuButtonType.selectAll,
        )
        .toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  Widget build(BuildContext context) {
    // On Android both obscureText and disabling suggestions request password
    // input. Keep the mask in the controller and the keyboard in text mode.
    final field = formKey == null
        ? TextField(
            controller: controller,
            textAlign: textAlign,
            maxLines: maxLines,
            minLines: maxLines > 1 ? 1 : null,
            textInputAction: textInputAction,
            cursorColor: cursorColor,
            readOnly: readOnly,
            keyboardType: TextInputType.text,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            autofillHints: null,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            contextMenuBuilder: _menu,
            style: style,
            decoration: decoration,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
          )
        : TextFormField(
            key: formKey,
            controller: controller,
            textAlign: textAlign,
            maxLines: maxLines,
            minLines: maxLines > 1 ? 1 : null,
            textInputAction: textInputAction,
            cursorColor: cursorColor,
            readOnly: readOnly,
            keyboardType: TextInputType.text,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            autofillHints: null,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            contextMenuBuilder: _menu,
            style: style,
            decoration: decoration,
            onChanged: onChanged,
            onFieldSubmitted: onSubmitted,
            selectAllOnFocus: selectAllOnFocus,
            validator: validator,
          );
    return Semantics(
      obscured: controller.masked,
      child: Actions(
        actions: {
          if (controller.masked)
            CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
              onInvoke: (_) => null,
            ),
        },
        child: field,
      ),
    );
  }
}
