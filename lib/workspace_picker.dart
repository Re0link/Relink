import 'app_language.dart';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'workspace_location.dart';
import 'design_widgets.dart';

Future<WorkspaceLocation?> chooseWorkspace(
  BuildContext context, {
  WorkspaceLocation? current,
}) => designSheet<WorkspaceLocation>(
  context,
  (sheet) => WorkspacePicker(
    current: current,
    onChoose: (location) => Navigator.pop(sheet, location),
    onClose: () => Navigator.pop(sheet),
  ),
);

class WorkspacePicker extends StatefulWidget {
  const WorkspacePicker({
    super.key,
    required this.current,
    required this.onChoose,
    required this.onClose,
    this.embedded = false,
  });
  final WorkspaceLocation? current;
  final ValueChanged<WorkspaceLocation> onChoose;
  final VoidCallback onClose;
  final bool embedded;

  @override
  State<WorkspacePicker> createState() => _WorkspacePickerState();
}

const _directoryRowShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(14)),
);

class _WorkspacePickerState extends State<WorkspacePicker> {
  late final Future<Directory> _root = WorkspaceLocation.appDirectory();
  final _parents = <Directory>[];
  Future<List<Directory>>? _entries;
  bool _waiting = false;
  String? _error;

  Future<void> _browse() async {
    try {
      final root = await _root;
      if (!mounted) return;
      await root.create(recursive: true);
      if (mounted) _open(root);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开应用内目录');
    }
  }

  void _open(Directory folder) => setState(() {
    _parents.add(folder);
    _entries = _folders(folder);
  });

  Future<List<Directory>> _folders(Directory folder) async {
    final directories = await folder
        .list(followLinks: false)
        .where(
          (item) => item is Directory && !workspaceLeaf(item).startsWith('.'),
        )
        .cast<Directory>()
        .toList();
    if (_parents.length == 1)
      directories.removeWhere((entry) => workspaceLeaf(entry) == 'linked');
    return directories
      ..sort((a, b) => workspaceLeaf(a).compareTo(workspaceLeaf(b)));
  }

  Future<void> _external() async {
    setState(() {
      _waiting = true;
      _error = null;
    });
    try {
      final picked = await WorkspaceLocation.pickExternal();
      if (mounted && picked != null) {
        final current = widget.current;
        widget.onChoose(current?.uri == picked.uri ? current! : picked);
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? '无法选择目录');
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
  }

  void _back() {
    if (_parents.isEmpty) {
      widget.onClose();
      return;
    }
    setState(() {
      _parents.removeLast();
      _entries = _parents.isEmpty ? null : _folders(_parents.last);
    });
  }

  @override
  Widget build(BuildContext context) {
    final folder = _parents.lastOrNull;
    return PopScope(
      canPop: !widget.embedded && _parents.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: ListTileTheme(
        shape: _directoryRowShape,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              children: [
                if (folder != null)
                  IconButton(
                    tooltip: uiLabel(context, '上一级'),
                    onPressed: _back,
                    icon: const RpIcon('back', size: 18),
                  ),
                Expanded(
                  child: Text(
                    uiLabel(context, folder == null
                        ? '选择工作区'
                        : _parents.length == 1
                        ? '应用内目录'
                        : workspaceLeaf(folder)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: uiLabel(context, '关闭'),
                  onPressed: widget.onClose,
                  icon: const RpIcon('close', size: 18),
                ),
              ],
            ),
            if (folder == null) ...[
              if (widget.current case final current?)
                Text(
                  uiLabel(context, '当前 · {0}', [current.label]),
                  style: TextStyle(color: context.secondaryText),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ListTile(
                hoverColor: Colors.transparent,
                leading: const RpIcon('workspace_folder'),
                title: Text(uiLabel(context, '浏览应用内目录')),
                trailing: const RpIcon('chevron', size: 15),
                onTap: _browse,
              ),
              if (WorkspaceLocation.hasSystemPicker)
                ListTile(
                  hoverColor: Colors.transparent,
                  leading: const RpIcon('workspace_folder'),
                  title: Text(uiLabel(context, '选择手机上的目录')),
                  trailing: const RpIcon('chevron', size: 15),
                  onTap: _waiting ? null : _external,
                ),
            ] else ...[
              Flexible(
                child: FutureBuilder(
                  future: _entries,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return Text(uiLabel(context, '无法读取这个目录'));
                    if (!snapshot.hasData)
                      return const Center(child: CircularProgressIndicator());
                    final entries = snapshot.data!;
                    if (entries.isEmpty)
                      return Padding(
                        padding: EdgeInsets.all(18),
                        child: Text(uiLabel(context, '没有子目录')),
                      );
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      itemBuilder: (_, i) => ListTile(
                        hoverColor: Colors.transparent,
                        leading: const RpIcon('workspace_folder'),
                        title: Text(workspaceLeaf(entries[i])),
                        trailing: const RpIcon('chevron', size: 15),
                        onTap: () => _open(entries[i]),
                      ),
                    );
                  },
                ),
              ),
              FilledButton(
                onPressed: () {
                  final label = _parents.length == 1
                      ? '应用内工作区'
                      : '应用内 / ${_parents.skip(1).map(workspaceLeaf).join('/')}';
                  widget.onChoose(
                    WorkspaceLocation.internal(folder.path, label),
                  );
                },
                child: Text(uiLabel(context, '使用此目录')),
              ),
            ],
            if (_error case final error?)
              Text(
                uiLabel(context, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}
