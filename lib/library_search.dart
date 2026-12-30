import 'app_language.dart';
import 'package:material_ui/material_ui.dart';
import 'design_widgets.dart';
import 'library_chrome.dart';
import 'library_icons.dart';

class LibrarySearchHeader extends StatefulWidget {
  const LibrarySearchHeader({
    super.key,
    required this.title,
    required this.hint,
    this.tabs,
    this.leading,
    required this.actions,
    required this.onQueryChanged,
    this.cards = false,
  });

  final String title, hint;
  final Widget? tabs, leading;
  final List<Widget> actions;
  final ValueChanged<String> onQueryChanged;
  final bool cards;

  @override
  State<LibrarySearchHeader> createState() => _LibrarySearchHeaderState();
}

class _LibrarySearchHeaderState extends State<LibrarySearchHeader> {
  bool _open = false;
  void _cancel() {
    setState(() => _open = false);
    widget.onQueryChanged('');
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_open,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && _open) _cancel();
    },
    child: Column(
      children: [
        if (_open)
          InlineSearchBar(
            height: widget.cards ? 50 : 48,
            hint: uiLabel(context, widget.hint),
            onChanged: (value) =>
                widget.onQueryChanged(value.trim().toLowerCase()),
            onCancel: _cancel,
          )
        else
          LibraryHeader(
            widget.title,
            leading: widget.leading,
            sidePadding: widget.leading == null ? 10 : 0,
            height: widget.cards ? 50 : 48,
            actionSpacing: widget.cards ? 0 : 2,
            actionEnd: widget.cards ? 0 : 4,
            titleWeight: widget.cards ? FontWeight.w700 : FontWeight.w600,
            actions: [
              LibraryIconButton(
                LibraryGlyph.search,
                widget.cards ? '搜索模板' : '搜索',
                onTap: () => setState(() => _open = true),
                width: widget.cards ? 44 : 38,
              ),
              ...widget.actions,
            ],
          ),
        if (widget.tabs case final tabs?) tabs,
      ],
    ),
  );
}
