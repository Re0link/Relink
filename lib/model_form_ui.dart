import 'app_language.dart';
import 'dart:ui' show FlutterView;

import 'package:flutter/rendering.dart' show PipelineOwner, RenderPadding;
import 'package:material_ui/material_ui.dart';

import 'controls.dart';

extension ModelFormColors on BuildContext {
  Color get modelCanvas =>
      dark ? RelinkDarkColors.background : const Color(0xfff3f3f5);
  Color get modelCard => dark ? RelinkDarkColors.surface : Colors.white;
  Color get modelInput =>
      dark ? RelinkDarkColors.panel : const Color(0xfff4f4f6);
  Color get modelInactive =>
      dark ? RelinkDarkColors.surface : const Color(0xfff7f7f9);
  Color get modelText =>
      dark ? RelinkDarkColors.foreground : const Color(0xff0d0d0d);
  Color get modelMuted =>
      dark ? RelinkDarkColors.secondary : const Color(0xff66666e);
  Color get modelSubtle =>
      dark ? RelinkDarkColors.muted : const Color(0xff96969f);
  Color get modelLine =>
      dark ? const Color(0x14ffffff) : const Color(0x11000000);
  Color get modelHover =>
      dark ? const Color(0x12ffffff) : const Color(0x0b000000);
  Color get modelDanger =>
      dark ? const Color(0xffff5c62) : const Color(0xffe5484d);
}

InputDecoration modelInputDecoration(
  BuildContext context, {
  String? hint,
  bool disabled = false,
  bool parameter = false,
  Widget? suffix,
  Widget? prefix,
}) {
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide.none,
  );
  return InputDecoration(
    isDense: true,
    constraints: BoxConstraints(minHeight: parameter ? 38 : 42),
    contentPadding: EdgeInsets.symmetric(
      horizontal: parameter ? 11 : 12,
      vertical: parameter ? 10 : 12,
    ),
    filled: true,
    fillColor: disabled ? context.modelInactive : context.modelInput,
    hintText: uiOptional(context, hint),
    hintStyle: TextStyle(color: context.modelSubtle),
    border: outline,
    enabledBorder: outline,
    disabledBorder: outline,
    focusedBorder: outline.copyWith(
      borderSide: BorderSide(
        width: 1.5,
        color: context.modelText.withValues(alpha: .24),
      ),
    ),
    errorBorder: outline.copyWith(
      borderSide: BorderSide(color: context.modelDanger),
    ),
    focusedErrorBorder: outline.copyWith(
      borderSide: BorderSide(color: context.modelDanger),
    ),
    suffixIcon: suffix,
    suffixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
    prefixIcon: prefix,
    prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
  );
}

class ModelFormCard extends StatelessWidget {
  const ModelFormCard({super.key, required this.child, this.radius = 14});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => Material(
    color: context.modelCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(
        color: context.modelText.withValues(alpha: context.dark ? .06 : .045),
        width: .5,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class ModelFormSection extends StatelessWidget {
  const ModelFormSection(this.title, this.child, {super.key, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              uiLabel(context, title),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: context.modelMuted,
              ),
            ),
            ?trailing,
          ],
        ),
      ),
      child,
    ],
  );
}

class ModelFormBlocks extends StatelessWidget {
  const ModelFormBlocks(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ModelFormCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index != 0) const ModelFormDivider(),
          child,
        ],
      ],
    ),
  );
}

class ModelFormDivider extends StatelessWidget {
  const ModelFormDivider({super.key, this.inset = 14});
  final double inset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: SizedBox(height: .5, child: ColoredBox(color: context.modelLine)),
  );
}

class ModelFormIconButton extends StatelessWidget {
  const ModelFormIconButton(
    this.icon,
    this.label,
    this.onTap, {
    super.key,
    this.color,
    this.size = 36,
  });
  final String icon, label;
  final VoidCallback? onTap;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      label: uiLabel(context, label),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        hoverColor: context.modelHover,
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: RpIcon(icon, color: color ?? context.modelText, size: 18),
          ),
        ),
      ),
    ),
  );
}

class ModelFormButton extends StatelessWidget {
  const ModelFormButton(
    this.label,
    this.onTap, {
    super.key,
    this.primary = false,
    this.danger = false,
    this.height = 42,
  });
  final String label;
  final VoidCallback? onTap;
  final bool primary, danger;
  final double height;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      minimumSize: Size(0, height),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: danger
          ? Colors.white
          : primary
          ? context.modelCard
          : context.modelText,
      backgroundColor: danger
          ? context.modelDanger
          : primary
          ? context.modelText
          : context.modelInput,
      disabledForegroundColor: primary
          ? context.modelMuted
          : context.modelSubtle,
      disabledBackgroundColor: primary && !context.dark
          ? const Color(0xffe7e7ec)
          : context.modelInput,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: TextStyle(
        fontSize: 14,
        fontWeight: primary || danger ? FontWeight.w600 : FontWeight.w500,
      ),
    ),
    child: Text(uiLabel(context, label)),
  );
}

Future<T?> showModelOverlay<T>(
  BuildContext context,
  WidgetBuilder builder, {
  double? sheetHeight,
  double sheetRadius = 22,
  bool serviceSheet = false,
}) {
  // Opening and closing the sheet changes focus repeatedly. Only read it
  // once so the underlying provider editor does not rebuild on each change.
  FocusScope.of(context, createDependency: false).focusedChild?.unfocus();
  final reduced = context.reducedMotion;
  // 键盘逐帧改变可用高度，复用面板内容，避免重建平台列表和模型搜索结果。
  final content = Builder(builder: builder);
  return showGeneralDialog<T>(
    context: context,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierDismissible: true,
    barrierColor: serviceSheet
        ? const Color(0x570c0c10)
        : const Color(0x5c000000),
    transitionDuration: reduced
        ? Duration.zero
        : Duration(
            milliseconds: serviceSheet
                ? 340
                : sheetHeight == null
                ? 220
                : 320,
          ),
    pageBuilder: (context, _, _) => Builder(
      builder: (context) {
        final covered = ModalRoute.isCurrentOf(context) == false;
        final padding = covered
            ? MediaQuery.viewPaddingOf(context)
            : MediaQuery.paddingOf(context);
        final bottom = covered ? 0.0 : MediaQuery.viewInsetsOf(context).bottom;
        final available =
            MediaQuery.sizeOf(context).height - padding.top - bottom;
        final sheet = sheetHeight != null;
        return Padding(
          padding: EdgeInsets.only(bottom: bottom, top: padding.top),
          child: Align(
            alignment: sheet ? Alignment.bottomCenter : Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: sheet ? 560 : 460),
              child: Padding(
                padding: sheet
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 24),
                child: Material(
                  color: serviceSheet
                      ? (context.dark
                            ? const Color(0xff111116)
                            : const Color(0xfff6f6f8))
                      : context.modelCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: sheet
                        ? BorderRadius.vertical(
                            top: Radius.circular(sheetRadius),
                          )
                        : BorderRadius.circular(18),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: sheet
                      ? ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: available * sheetHeight,
                          ),
                          child: Padding(
                            padding: EdgeInsets.only(bottom: padding.bottom),
                            child: content,
                          ),
                        )
                      : SingleChildScrollView(child: content),
                ),
              ),
            ),
          ),
        );
      },
    ),
    transitionBuilder: (context, animation, _, child) {
      if (reduced) return child;
      if (sheetHeight != null) {
        return SlideTransition(
          position:
              Tween<Offset>(begin: const Offset(0, 1.04), end: Offset.zero)
                  .chain(
                    CurveTween(
                      curve: serviceSheet
                          ? const Cubic(.22, 1.08, .36, 1)
                          : const Cubic(.22, 1, .36, 1),
                    ),
                  )
                  .animate(animation),
          child: child,
        );
      }
      return FadeTransition(
        opacity: animation.drive(
          CurveTween(curve: const Interval(0, .82, curve: Curves.ease)),
        ),
        child: ScaleTransition(
          scale: Tween<double>(begin: .93, end: 1)
              .chain(CurveTween(curve: const Cubic(.22, 1.15, .36, 1)))
              .animate(animation),
          child: child,
        ),
      );
    },
  );
}

class ModelEditorPage extends StatelessWidget {
  const ModelEditorPage({
    super.key,
    required this.title,
    required this.onBack,
    required this.save,
    required this.child,
  });

  final String title;
  final VoidCallback? onBack;
  final Widget save;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final screen = Scaffold(
      backgroundColor: context.modelCanvas,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            RepaintBoundary(
              child: SizedBox(
                key: const ValueKey('model-editor-toolbar'),
                height: 52,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: NavigationToolbar(
                    leading: Center(
                      widthFactor: 1,
                      child: ModelFormIconButton('back', '返回', onBack),
                    ),
                    middle: Text(
                      uiLabel(context, title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -.2475,
                      ),
                    ),
                    trailing: save,
                  ),
                ),
              ),
            ),
            Expanded(child: _EditorKeyboardPadding(child: child)),
          ],
        ),
      ),
    );
    return Builder(
      builder: (context) {
        final metrics = MediaQuery.of(context);
        return MediaQuery(
          data: metrics.copyWith(
            padding: metrics.padding.copyWith(
              bottom: metrics.viewPadding.bottom,
            ),
            viewInsets: metrics.viewInsets.copyWith(bottom: 0),
          ),
          child: screen,
        );
      },
    );
  }
}

class _EditorKeyboardPadding extends SingleChildRenderObjectWidget {
  const _EditorKeyboardPadding({required super.child});

  @override
  _RenderEditorKeyboardPadding createRenderObject(BuildContext context) =>
      _RenderEditorKeyboardPadding(View.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderEditorKeyboardPadding renderObject,
  ) {
    renderObject.view = View.of(context);
  }
}

class _RenderEditorKeyboardPadding extends RenderPadding
    with WidgetsBindingObserver {
  _RenderEditorKeyboardPadding(this._view) : super(padding: EdgeInsets.zero);

  FlutterView _view;

  set view(FlutterView view) {
    if (identical(_view, view)) return;
    _view = view;
    didChangeMetrics();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    WidgetsBinding.instance.addObserver(this);
    didChangeMetrics();
  }

  @override
  void detach() {
    WidgetsBinding.instance.removeObserver(this);
    super.detach();
  }

  @override
  void didChangeMetrics() {
    // SafeArea already reserves the resting system-bar space. Only the extra
    // keyboard obstruction resizes the scroll viewport on each inset frame.
    final extra = _view.viewInsets.bottom - _view.viewPadding.bottom;
    padding = EdgeInsets.only(
      bottom: extra > 0 ? extra / _view.devicePixelRatio : 0,
    );
  }
}

class ModelSheet extends StatelessWidget {
  const ModelSheet(
    this.title,
    this.body, {
    super.key,
    this.searchHint,
    this.onSearch,
  });
  final String title;
  final Widget body;
  final String? searchHint;
  final ValueChanged<String>? onSearch;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: context.modelLine,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                uiLabel(context, title),
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.2475,
                ),
              ),
            ),
            ModelFormIconButton('close', '关闭', () => Navigator.pop(context)),
          ],
        ),
      ),
      if (searchHint != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            onChanged: onSearch,
            style: TextStyle(fontSize: 14, color: context.modelText),
            decoration: modelInputDecoration(
              context,
              hint: uiOptional(context, searchHint),
              parameter: true,
              prefix: Center(
                widthFactor: 1.6,
                child: RpIcon('search', size: 16, color: context.modelSubtle),
              ),
            ),
          ),
        ),
      Flexible(child: body),
    ],
  );
}

class ModelSheetRow extends StatelessWidget {
  const ModelSheetRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.selected = false,
    this.onTap,
  });
  final String title;
  final String? subtitle;
  final Widget? leading, trailing;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          spacing: 11,
          children: [
            ?leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    uiLabel(context, title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.modelText,
                    ),
                  ),
                  if (subtitle case final String text)
                    Text(
                      uiLabel(context, text),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: context.modelMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (selected) RpIcon('check', size: 17, color: context.modelText),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

Future<T?> chooseModelOption<T>(
  BuildContext anchor,
  String title,
  List<(T, String)> choices,
  T? selected,
) {
  FocusScope.of(anchor).focusedChild?.unfocus();
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
  final field = anchor.findRenderObject()! as RenderBox;
  const gap = 6.0;
  const rowHeight = 44.0;
  final menuHeight = choices.length * rowHeight + 12;
  final width = field.size.width.clamp(160.0, 528.0);
  final safe = MediaQuery.viewPaddingOf(anchor);
  final rect = field.localToGlobal(Offset.zero, ancestor: overlay) & field.size;
  final above = rect.top - safe.top - gap - 8;
  final below = overlay.size.height - safe.bottom - rect.bottom - gap - 8;
  final upward = below < menuHeight && above > below;
  final height = (upward ? above : below).clamp(0.0, menuHeight);
  final y = upward ? rect.top - gap - height : rect.bottom + gap;
  return showMenu<T>(
    context: anchor,
    semanticLabel: title,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(rect.left, y, rect.width, height),
      Offset.zero & overlay.size,
    ),
    constraints: BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: height,
    ),
    popUpAnimationStyle: AnimationStyle.noAnimation,
    menuPadding: const EdgeInsets.all(6),
    color: anchor.modelCard,
    surfaceTintColor: Colors.transparent,
    elevation: 5,
    shadowColor: Colors.black26,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: anchor.modelLine),
    ),
    clipBehavior: Clip.antiAlias,
    items: [
      for (final (value, label) in choices)
        PopupMenuItem<T>(
          value: value,
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Semantics(
            selected: value == selected,
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    uiLabel(anchor, label),
                    style: TextStyle(fontSize: 14, color: anchor.modelText),
                  ),
                ),
                if (value == selected)
                  RpIcon('check', size: 17, color: anchor.modelText),
              ],
            ),
          ),
        ),
    ],
  );
}
