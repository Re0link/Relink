import 'app_language.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import 'relink_dialog.dart';
import 'chat_mist.dart';
import 'chat_state.dart' show ChatState, ReplyMode;
import 'companion_reply.dart' show CompanionTypingSpeed;
import 'composer_geometry.dart';
import 'controls.dart';
import 'dsh_models.dart';
import 'dsh_remote.dart';
import 'model_form_ui.dart';
import 'model_identity.dart';
import 'reply_mode_segment.dart';
import 'state_providers.dart' show ProviderView, roleReplyModeProvider;

typedef ChatModelAnchor = ({
  BuildContext context,
  BuildContext target,
  LayerLink link,
  ComposerKeyboard? keyboard,
});

typedef ChatReplyModePicker = ({
  String role,
  ProviderListenable<ReplyMode> selection,
  ValueChanged<ReplyMode> onChanged,
  ValueListenable<CompanionTypingSpeed> typingSpeed,
  ValueChanged<CompanionTypingSpeed> onTypingSpeedChanged,
  VoidCallback commitTypingSpeed,
});

ChatReplyModePicker chatReplyModePicker(
  ChatState chat,
  String role,
  bool Function() isCurrent,
) => (
  role: role,
  selection: roleReplyModeProvider((chat, role)),
  typingSpeed: chat.roleTypingSpeed(role),
  onChanged: (mode) {
    if (isCurrent()) chat.setRoleReplyMode(role, mode);
  },
  onTypingSpeedChanged: (speed) {
    if (isCurrent()) chat.previewRoleTypingSpeed(role, speed);
  },
  commitTypingSpeed: chat.commitRoleTypingSpeeds,
);

class ChatModelCatalog {
  ChatModelCatalog(ModelJson json, [ModelJson? settings])
    : defaultModel = DshModelSelectionJson.read(json['default']),
      groups = [
        for (final group
            in (json['groups'] as List? ?? const []).cast<ModelJson>())
          (
            id: group['id'] as String,
            name: (group['name'] ?? group['id']) as String,
            models: [
              for (final row in (group['models'] as List).cast<ModelJson>())
                (
                  route: (
                    (row['provider'] ?? group['id']) as String,
                    (row['model'] ?? row['id']) as String,
                  ),
                  name: (row['name'] ?? row['model'] ?? row['id']) as String,
                  details: row,
                ),
            ],
          ),
      ] {
    byRoute = {
      for (final group in groups)
        for (final row in group.models) row.route: row,
    };
    final namespaces = (settings?['namespaces'] as List? ?? const [])
        .cast<ModelJson>();
    final preferences =
        namespaces
                .where((row) => row['ns'] == DshModels.preferencesNamespace)
                .firstOrNull?['value']
            as ModelJson?;
    _providers = (preferences?['providers'] as ModelJson?) ?? const {};
    providerNames = {
      for (final group in groups)
        group.id:
            (_providers[group.id] as ModelJson?)?['name'] as String? ??
            group.name,
    };
  }

  final DshModelSelection? defaultModel;
  final List<({String id, String name, List<_CatalogModel> models})> groups;
  late final Map<ModelRoute, _CatalogModel> byRoute;
  late final Map<String, String> providerNames;

  late final ModelJson _providers;

  ModelJson parametersFor(ModelRoute route) {
    final provider = _providers[route.$1] as ModelJson?;
    return ((provider?['parameters'] as ModelJson?)?[route.$2] as ModelJson?) ??
        const {};
  }

  static Future<ChatModelCatalog> load(DshRemote host) =>
      fromRequests(host.modelCatalog(), host.describeSettings());

  static Future<ChatModelCatalog> fromRequests(
    Future<ModelJson> catalog,
    Future<ModelJson> preferences,
  ) async {
    final (models, settings) = await (
      catalog,
      preferences.then<ModelJson?>(
        (value) => value,
        onError: (Object error) => null,
      ),
    ).wait;
    return ChatModelCatalog(models, settings);
  }
}

typedef _CatalogModel = ({ModelRoute route, String name, ModelJson details});

class ChatModelBadge extends StatelessWidget {
  const ChatModelBadge(
    this.catalog,
    this.selection, {
    super.key,
    this.iconOnly = false,
  });
  final bool iconOnly;

  final Future<ChatModelCatalog>? catalog;
  final DshModelSelection? selection;

  @override
  Widget build(BuildContext context) => FutureBuilder<ChatModelCatalog>(
    future: catalog,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final active = selection ?? data?.defaultModel;
      if (active == null)
        return iconOnly
            ? const ModelIdentityIcon('', size: composerTrailingIconSize)
            : Text(uiLabel(context, '模型'));
      final details = data?.byRoute[(active.provider, active.model)];
      final name = details?.name ?? active.model;
      final providerName = data?.providerNames[active.provider] ?? '';
      final asset = iconOnly
          ? null
          : ModelIdentityIcon.assetFor(
              active.provider,
              providerName: providerName,
              model: active.model,
              modelName: name,
            );
      final segments = name.characters;
      final short = segments.length <= 9 ? name : '${segments.take(8)}…';
      return Tooltip(
        message: name,
        child: Semantics(
          label: name,
          excludeSemantics: true,
          child: iconOnly || asset != null
              ? ModelIdentityIcon(
                  active.provider,
                  providerName: providerName,
                  model: active.model,
                  modelName: name,
                  size: iconOnly ? composerTrailingIconSize : 26,
                )
              : Text(short, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    },
  );
}

typedef MediaEngineAction = ({String title, String value, VoidCallback open});

enum ChatPickerStart { main, models, permissions }

Future<void> showChatModelPicker(
  ChatModelAnchor anchor,
  DshRemote remote,
  Future<ChatModelCatalog> catalog,
  DshModelSelection? selection,
  FutureOr<void> Function(DshModelSelection) onSelect, {
  ModelJson Function(ModelRoute)? readParameters,
  void Function(ModelRoute, ModelJson)? saveParameters,
  Future<DshChatPermissions> Function()? readPermissions,
  Future<void> Function(String)? savePermission,
  bool savesDefaultPermission = false,
  ChatPickerStart start = ChatPickerStart.main,
  bool mist = false,
  Future<ChatModelCatalog> Function()? reloadCatalog,
  ChatReplyModePicker? replyMode,
  MediaEngineAction? mediaEngine,
}) {
  final context = anchor.context;
  final overlay = Navigator.of(context, rootNavigator: true).overlay!;
  final container = overlay.context.findRenderObject()! as RenderBox;
  final button = context.findRenderObject()! as RenderBox;
  final buttonBounds =
      button.localToGlobal(Offset.zero, ancestor: container) & button.size;
  final target = anchor.target.findRenderObject()! as RenderBox;
  final targetBounds =
      target.localToGlobal(Offset.zero, ancestor: container) & target.size;
  return showGeneralDialog<void>(
    context: context,
    requestFocus: false,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: Duration(
      milliseconds: context.reducedMotion
          ? 0
          : mist
          ? 200
          : 140,
    ),
    transitionBuilder: (_, animation, _, child) => mist
        ? mistPopupTransition(
            animation,
            child,
            buttonBounds.topLeft + const Offset(0, -8),
            top: false,
          )
        : FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => _ChatModelPicker(
      start,
      anchor.link,
      anchor.keyboard,
      buttonBounds,
      targetBounds,
      remote,
      catalog,
      selection,
      onSelect,
      readParameters,
      saveParameters,
      readPermissions,
      savePermission,
      savesDefaultPermission,
      reloadCatalog ?? () => ChatModelCatalog.load(remote),
      replyMode,
      mediaEngine,
      mist,
    ),
  );
}

enum _Pane { main, models, effort, parameters, replyMode, permissions }

class _ChatModelPicker extends StatefulWidget {
  const _ChatModelPicker(
    this.start,
    this.link,
    this.keyboard,
    this.buttonBounds,
    this.targetBounds,
    this.remote,
    this.catalog,
    this.selection,
    this.onSelect,
    this.readParameters,
    this.saveParameters,
    this.readPermissions,
    this.savePermission,
    this.savesDefaultPermission,
    this.reloadCatalog,
    this.replyMode,
    this.mediaEngine,
    this.mist,
  );
  final bool mist;

  final ChatPickerStart start;
  final LayerLink link;
  final ComposerKeyboard? keyboard;
  final Rect buttonBounds, targetBounds;
  final DshRemote remote;
  final Future<ChatModelCatalog> catalog;
  final DshModelSelection? selection;
  final FutureOr<void> Function(DshModelSelection) onSelect;
  final ModelJson Function(ModelRoute)? readParameters;
  final void Function(ModelRoute, ModelJson)? saveParameters;
  final Future<DshChatPermissions> Function()? readPermissions;
  final Future<void> Function(String)? savePermission;
  final bool savesDefaultPermission;
  final Future<ChatModelCatalog> Function() reloadCatalog;
  final ChatReplyModePicker? replyMode;
  final MediaEngineAction? mediaEngine;

  @override
  State<_ChatModelPicker> createState() => _ChatModelPickerState();
}

class _ChatModelPickerState extends State<_ChatModelPicker> {
  late Future<ChatModelCatalog> _load = widget.catalog;
  ChatModelCatalog? _freshChoices;
  _Pane _pane = _Pane.main;
  bool _closing = false;
  bool _refreshingChoices = false;
  bool _openingModels = false;
  bool _choicesLoadFailed = false;
  String _query = '';
  DshModelSelection? _savingModel;
  String? _modelError;
  Future<DshChatPermissions>? _permissionRead;
  DshChatPermissions? _permissions;
  String? _savingPermission;
  String? _permissionError;

  @override
  void initState() {
    super.initState();
    widget.keyboard?.addListener(_checkAnchor);
    switch (widget.start) {
      case ChatPickerStart.models:
        _openModels();
      case ChatPickerStart.permissions:
        _openPermissions();
      case ChatPickerStart.main:
        break;
    }
  }

  @override
  void dispose() {
    widget.keyboard?.removeListener(_checkAnchor);
    super.dispose();
  }

  void _checkAnchor() {
    if (widget.keyboard!.value.progress > composerModelRevealStart) return;
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closing = false;
      if (!mounted ||
          widget.keyboard!.value.progress > composerModelRevealStart)
        return;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
  }

  void _open(_Pane pane) => setState(() {
    _pane = pane;
    _openingModels = false;
    _query = '';
    _modelError = null;
    _permissionRead = null;
    _permissionError = null;
  });

  Future<void> _openModels() async {
    if (_openingModels) return;
    if (_freshChoices != null) {
      _open(_Pane.models);
      return;
    }
    setState(() {
      _openingModels = true;
      _choicesLoadFailed = false;
    });
    if (_refreshingChoices) return;
    _refreshingChoices = true;
    try {
      // Credentials can change at the Host. Keep this menu in place until
      // fresh choices are ready, then reuse them for search and IME updates.
      final choices = await widget.reloadCatalog();
      if (!mounted) return;
      _freshChoices = choices;
      if (_openingModels) _open(_Pane.models);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _openingModels = false;
        _choicesLoadFailed = true;
      });
    } finally {
      _refreshingChoices = false;
    }
  }

  Future<void> _openPermissions() async {
    if (_permissionRead != null || _savingPermission != null) return;
    final pending = Future.sync(widget.readPermissions!);
    setState(() {
      _openingModels = false;
      _permissionRead = pending;
      _permissionError = null;
    });
    try {
      final data = await pending;
      if (!mounted || !identical(_permissionRead, pending)) return;
      setState(() {
        _permissions = data;
        _permissionRead = null;
        _pane = _Pane.permissions;
      });
    } catch (_) {
      if (!mounted || !identical(_permissionRead, pending)) return;
      setState(() {
        _permissionRead = null;
        _permissionError = '加载失败，点按重试';
      });
    }
  }

  Future<void> _select([DshModelSelection? selection]) async {
    if (_savingModel != null) return;
    if (selection == null) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _savingModel = selection;
      _modelError = null;
    });
    try {
      await widget.onSelect(selection);
    } catch (error) {
      if (mounted) {
        setState(() {
          _savingModel = null;
          _modelError = error is DshRemoteError ? error.message : '未能保存默认模型';
        });
      }
      return;
    }
    if (mounted) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      } else {
        setState(() => _savingModel = null);
      }
    }
  }

  Widget _row(
    String label, {
    String? value,
    VoidCallback? onTap,
    bool pending = false,
  }) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: widget.mist ? 38 : 34),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.mist ? 10 : 8,
          vertical: 5,
        ),
        child: Row(
          children: [
            Text(uiLabel(context, label), style: const TextStyle(fontSize: 13)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value ?? '',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: context.modelMuted),
              ),
            ),
            if (pending || onTap != null) ...[
              const SizedBox(width: 10),
              if (pending)
                const _MenuProgress(size: 12)
              else
                const RpIcon('chevron', size: 12),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _option(
    String label, {
    required bool selected,
    required VoidCallback? onTap,
    Widget? icon,
    bool pending = false,
  }) => Semantics(
    selected: selected,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            children: [
              if (icon != null) ...[icon, const SizedBox(width: 8)],
              Expanded(
                child: Text(
                  uiLabel(context, label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              if (pending || selected) ...[
                const SizedBox(width: 8),
                if (pending)
                  const _MenuProgress(size: 13)
                else
                  const RpIcon('check', size: 13),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  bool _matches(String text) {
    if (_query.isEmpty) return true;
    var end = -1;
    final candidate = text.toLowerCase();
    for (final unit in _query.codeUnits) {
      end = candidate.indexOf(String.fromCharCode(unit), end + 1);
      if (end < 0) return false;
    }
    return true;
  }

  Widget _models(ChatModelCatalog catalog, ModelRoute? active) {
    final rows = <({String name, String? group, ModelRoute? route})>[];
    for (final group in catalog.groups) {
      final name = catalog.providerNames[group.id] ?? group.name;
      final groupMatches = _matches(name);
      final modelRows = [
        for (final row in group.models)
          if (groupMatches || _matches(row.name) || _matches(row.route.$2))
            (name: row.name, group: null, route: row.route),
      ];
      if (modelRows.isEmpty) continue;
      rows.add((name: name, group: group.id, route: null));
      rows.addAll(modelRows);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 3),
          child: TextField(
            onChanged: (text) {
              final query = text.trim().toLowerCase();
              if (_query != query) setState(() => _query = query);
            },
            style: const TextStyle(fontSize: 15),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              hintText: uiLabel(context, '搜索模型…'),
              hintStyle: TextStyle(color: context.modelSubtle),
            ),
          ),
        ),
        Flexible(
          child: Scrollbar(
            child: ListView.builder(
              primary: true,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: math.max(1, rows.length),
              itemBuilder: (context, index) {
                if (rows.isEmpty) {
                  return Padding(
                    padding: EdgeInsets.all(10),
                    child: Text(uiLabel(context, '没有匹配的模型')),
                  );
                }
                final row = rows[index];
                if (row.route case (final provider, final id)) {
                  final selected = active == row.route;
                  final desired = (
                    provider: provider,
                    model: id,
                    effort: selected
                        ? (widget.selection ?? catalog.defaultModel)?.effort
                        : null,
                  );
                  return _option(
                    row.name,
                    selected: selected,
                    pending: _savingModel == desired,
                    onTap: _savingModel == null
                        ? () => _select(
                            selected && desired == catalog.defaultModel
                                ? null
                                : desired,
                          )
                        : null,
                  );
                }
                return Padding(
                  padding: EdgeInsets.fromLTRB(8, index == 0 ? 5 : 12, 8, 3),
                  child: Row(
                    spacing: 6,
                    children: [
                      ModelIdentityIcon(
                        row.group!,
                        providerName: row.name,
                        size: 16,
                      ),
                      Expanded(
                        child: Text(
                          row.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.modelMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _body(ChatModelCatalog catalog) {
    final effective = widget.selection ?? catalog.defaultModel;
    final active = effective == null
        ? null
        : (effective.provider, effective.model);
    final entry = catalog.byRoute[active];
    final reasoning = entry?.details['reasoning'] as ModelJson?;
    final efforts = {
      for (final row
          in (reasoning?['efforts'] as List? ?? const []).cast<ModelJson>())
        if (row['id'] case final String id)
          id:
              row['name'] as String? ??
              (id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}'),
    };
    final configured = active == null
        ? null
        : catalog.parametersFor(active)['reasoningEffort'];
    final effort =
        widget.selection?.effort ??
        (efforts.containsKey(configured) ? configured as String : null) ??
        effective?.effort ??
        reasoning?['defaultEffort'] as String?;
    return PopScope(
      canPop: _pane == _Pane.main && _savingModel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _pane != _Pane.main && _savingModel == null) {
          _open(_Pane.main);
        }
      },
      child: switch (_pane) {
        _Pane.models => _models(catalog, active),
        _Pane.effort => ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            for (final option in efforts.entries)
              _option(
                option.value,
                selected: effort == option.key,
                pending: _savingModel?.effort == option.key,
                onTap: _savingModel == null
                    ? () => effort == option.key
                          ? _select()
                          : _select((
                              provider: effective!.provider,
                              model: effective.model,
                              effort: option.key,
                            ))
                    : null,
              ),
          ],
        ),
        _Pane.main => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(
                widget.mediaEngine == null ? '模型' : '构思模型',
                value: _choicesLoadFailed
                    ? '加载失败，点按重试'
                    : entry?.name ?? effective?.model,
                onTap: _openingModels ? null : _openModels,
                pending: _openingModels,
              ),
              if (widget.mediaEngine case final engine?)
                _row(
                  engine.title,
                  value: engine.value,
                  onTap: () {
                    Navigator.pop(context);
                    engine.open();
                  },
                ),
              if (efforts.isNotEmpty)
                _row(
                  '推理等级',
                  value: efforts[effort] ?? '上游默认',
                  onTap: () => _open(_Pane.effort),
                ),
              if (active != null)
                _row('参数', onTap: () => _open(_Pane.parameters)),
              if (widget.replyMode case final reply?)
                ProviderView(
                  provider: reply.selection,
                  builder: (_, mode) => _row(
                    '回复模式',
                    value: mode.label,
                    onTap: () => _open(_Pane.replyMode),
                  ),
                ),
              if (widget.readPermissions != null &&
                  widget.savePermission != null)
                _row(
                  '权限',
                  value: _permissionError,
                  onTap: _permissionRead == null ? _openPermissions : null,
                  pending: _permissionRead != null,
                ),
            ],
          ),
        ),
        _Pane.parameters => _parameters(
          catalog,
          active!,
          entry?.details ?? const {},
        ),
        _Pane.replyMode => _replyModePane(widget.replyMode!),
        _Pane.permissions => _permissionPane(),
      },
    );
  }

  Widget _replyModePane(ChatReplyModePicker reply) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
    children: [
      SizedBox(
        height: 38,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            InkWell(
              onTap: () => _open(_Pane.main),
              child: Row(
                spacing: 4,
                children: [
                  Icon(
                    Icons.chevron_left,
                    size: 16,
                    color: context.secondaryText,
                  ),
                  Text(
                    uiLabel(context, '回复模式'),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                uiLabel(context, '仅{0}', [reply.role]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.subtle),
              ),
            ),
          ],
        ),
      ),
      ProviderView(
        provider: reply.selection,
        builder: (_, mode) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReplyModeSegment(mode: mode, onChanged: reply.onChanged),
            if (mode == ReplyMode.companion) _TypingSpeedSection(reply),
          ],
        ),
      ),
    ],
  );

  Widget _permissionPane() {
    final data = _permissions!;
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        _row('权限', value: _permissionError, onTap: () => _open(_Pane.main)),
        if (!data.options.any((option) => option.id == data.current))
          _row('当前权限', value: _permissionName(data.current, data.current)),
        for (final option in data.options)
          _option(
            _permissionName(option.id, option.name),
            selected: data.current == option.id,
            icon: _permissionIcon(option.id),
            pending: _savingPermission == option.id,
            onTap: _savingPermission != null
                ? null
                : () {
                    if (data.current == option.id) {
                      _select();
                    } else {
                      _choosePermission(option);
                    }
                  },
          ),
      ],
    );
  }

  Widget? _permissionIcon(String id) {
    final name = switch (id) {
      'read-only' => 'permission_read_only',
      'workspace-write' => 'permission_workspace_write',
      'danger-full-access' => 'permission_full_access',
      'auto' => 'permission_auto_review',
      _ => null,
    };
    return name == null ? null : RpIcon(name, size: 16);
  }

  String _permissionName(String id, String name) => switch (id) {
    'read-only' => '仅可查看',
    'workspace-write' => '工作区内修改',
    'danger-full-access' => '完全权限',
    'auto' => '自动审查',
    'custom' => '自定义',
    _ => name,
  };

  Future<void> _choosePermission(DshPermissionOption option) async {
    if (_savingPermission != null) return;
    final id = option.id;
    if (id == 'danger-full-access' || id == 'auto') {
      final confirmed = await confirmRelink(
        context,
        title: '启用${_permissionName(id, option.name)}？',
        detail: id == 'auto'
            ? '部分权限请求将由 DSH 自动审查。'
            : widget.savesDefaultPermission
            ? '此对话和今后新建的本机对话可在工作区之外操作，且无需逐次审批。'
            : '此对话的工具可在工作区之外操作，且无需逐次审批。',
        action: '启用',
        requestFocus: false,
      );
      if (confirmed != true || !mounted || _pane != _Pane.permissions) return;
    }
    setState(() {
      _savingPermission = id;
      _permissionError = null;
    });
    try {
      await widget.savePermission!(id);
      if (mounted &&
          _pane == _Pane.permissions &&
          ModalRoute.of(context)?.isCurrent == true) {
        _select();
        return;
      }
    } catch (error) {
      if (mounted && _pane == _Pane.permissions) {
        setState(() {
          _permissionError = error is DshRemoteError
              ? error.message
              : '权限修改失败，请重试';
        });
      }
    }
    if (mounted) setState(() => _savingPermission = null);
  }

  Widget _parameters(
    ChatModelCatalog catalog,
    ModelRoute route,
    ModelJson details,
  ) {
    final limits = details['context'] as ModelJson?;
    final contextWindow =
        (details['contextWindow'] ?? limits?['contextWindow']) as num?;
    final parameters = catalog.parametersFor(route);
    return _ParameterFields(
      initial: widget.readParameters?.call(route) ?? const {},
      defaults: {
        ...parameters,
        'contextWindow': contextWindow,
        'maxTokens':
            details['defaultMaxTokens'] ??
            details['maxTokens'] ??
            limits?['maxOutputTokens'],
      },
      onCancel: () => _open(_Pane.main),
      onSave: widget.saveParameters == null
          ? null
          : (changes) {
              widget.saveParameters!(route, changes);
              _open(_Pane.main);
            },
    );
  }

  Widget _surface(BuildContext context, Widget child) {
    if (widget.mist)
      return MistSurface(
        radius: 18,
        blur: true,
        color: context.dark ? const Color(0xeb1e1e24) : const Color(0xebffffff),
        shadow: const [
          BoxShadow(
            offset: Offset(0, 14),
            blurRadius: 38,
            color: Color(0x24000000),
          ),
        ],
        child: Material(type: MaterialType.transparency, child: child),
      );
    return Material(
      color: context.modelCard,
      elevation: 5,
      shadowColor: const Color(0x1a000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.modelLine, width: .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final parameters = _pane == _Pane.parameters;
    final availableWidth = size.width - safe.horizontal;
    final margin = math.min(12.0, availableWidth / 2);
    final width = math.min(
      parameters
          ? 288.0
          : widget.mist
          ? 252.0
          : 240.0,
      availableWidth - margin * 2,
    );
    final center = widget.buttonBounds.center.dx.clamp(
      safe.left + margin + width / 2,
      size.width - safe.right - margin - width / 2,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: width,
          child: CompositedTransformFollower(
            link: widget.link,
            targetAnchor: Alignment.bottomCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: Offset(
              center - widget.targetBounds.center.dx,
              widget.buttonBounds.top - widget.targetBounds.bottom - 8,
            ),
            showWhenUnlinked: false,
            child: _surface(
              context,
              Padding(
                padding: EdgeInsets.all(widget.mist ? 8 : 4),
                child: _PopupHeight(
                  anchorTop: widget.buttonBounds.top,
                  limit: parameters ? 480 : 360,
                  child: FutureBuilder<ChatModelCatalog>(
                    future: _load,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done)
                        return const _Loading();
                      final catalog = _freshChoices ?? snapshot.data;
                      if (catalog != null) {
                        final body = _body(catalog);
                        final error = _modelError;
                        return error == null
                            ? body
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(child: body),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(uiLabel(context, error)),
                                  ),
                                ],
                              );
                      }
                      return snapshot.hasError
                          ? TextButton(
                              onPressed: () {
                                final next = widget.reloadCatalog();
                                setState(() {
                                  _load = next;
                                });
                              },
                              child: Text(uiLabel(context, '模型列表加载失败，重试')),
                            )
                          : const _Loading();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TypingSpeedSection extends StatelessWidget {
  const _TypingSpeedSection(this.reply);

  final ChatReplyModePicker reply;

  void _changeSpeed(double value) {
    final next = CompanionTypingSpeed.values[value.round()];
    if (next == reply.typingSpeed.value) return;
    reply.onTypingSpeedChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.secondaryText, fontSize: 12.5);
    final endpoint = TextStyle(color: context.subtle, fontSize: 10.5);
    return Column(
      children: [
        Divider(height: 16, thickness: .5, color: context.outline),
        ValueListenableBuilder(
          valueListenable: reply.typingSpeed,
          builder: (context, speed, _) => Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(uiLabel(context, '打字速度'), style: muted),
                  Text(
                    uiLabel(context, '{0} · {1}', [speed.index, uiLabel(context,speed.label)]),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Semantics(
                label: uiLabel(context, '打字速度'),
                child: RelinkSlider(
                  value: speed.index.toDouble(),
                  max: (CompanionTypingSpeed.values.length - 1).toDouble(),
                  divisions: CompanionTypingSpeed.values.length - 1,
                  semanticFormatterCallback: (value) =>
                      CompanionTypingSpeed.values[value.round()].label,
                  onChanged: _changeSpeed,
                  onChangeEnd: (_) => reply.commitTypingSpeed(),
                ),
              ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(uiLabel(context, '0 即时'), style: endpoint),
            Text(uiLabel(context, '5 慢'), style: endpoint),
          ],
        ),
      ],
    );
  }
}

class _PopupHeight extends StatelessWidget {
  const _PopupHeight({
    required this.anchorTop,
    required this.limit,
    required this.child,
  });

  final double anchorTop, limit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final safeTop = MediaQuery.viewPaddingOf(context).top;
    final top = math.min(anchorTop, size.height - keyboard - 62);
    final height = math.min(limit, math.max(64.0, top - safeTop - 12));
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: child,
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(14),
    child: Center(heightFactor: 1, child: _MenuProgress(size: 18)),
  );
}

class _MenuProgress extends StatelessWidget {
  const _MenuProgress({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(strokeWidth: size < 16 ? 1.5 : 2),
  );
}

class _ParameterFields extends StatefulWidget {
  const _ParameterFields({
    required this.initial,
    required this.defaults,
    required this.onCancel,
    required this.onSave,
  });

  final ModelJson initial, defaults;
  final VoidCallback onCancel;
  final ValueChanged<ModelJson>? onSave;

  @override
  State<_ParameterFields> createState() => _ParameterFieldsState();
}

class _ParameterFieldsState extends State<_ParameterFields> {
  static const _fields = {
    'temperature': '温度',
    'topP': 'Top P',
    'contextWindow': '上下文窗口',
    'compactAt': '自动压缩阈值',
    'maxTokens': '单次最大输出',
  };
  late final _draft = {
    for (final key in _fields.keys) key: widget.initial[key]?.toString() ?? '',
  };

  num? _number(String key) {
    final text = _draft[key]!.trim();
    return key == 'temperature' || key == 'topP'
        ? double.tryParse(text)
        : int.tryParse(text);
  }

  bool _valid(String key) {
    if (_draft[key]!.trim().isEmpty) return true;
    final value = _number(key);
    if (value == null || !value.isFinite) return false;
    return switch (key) {
      'temperature' => value >= 0 && value <= 2,
      'topP' => value >= 0 && value <= 1,
      _ => value > 0 && value <= 9007199254740991,
    };
  }

  num? get _window =>
      _number('contextWindow') ?? widget.defaults['contextWindow'] as num?;

  Widget _field(String key) {
    final decimal = key == 'temperature' || key == 'topP';
    final hint = key == 'compactAt'
        ? widget.defaults['autoCompactTokenLimit'] ??
              (_window == null ? null : (_window! * .8).floor())
        : widget.defaults[key];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Text(
          _fields[key]!,
          style: TextStyle(fontSize: 12, color: context.modelMuted),
        ),
        TextFormField(
          initialValue: _draft[key],
          onChanged: (value) => setState(() => _draft[key] = value),
          style: const TextStyle(fontSize: 13),
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          decoration: modelInputDecoration(
            context,
            parameter: true,
            hint: uiLabel(context, hint?.toString() ?? (decimal ? '上游默认' : '自动')),
            suffix: decimal
                ? null
                : Center(
                    widthFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        'Token',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.modelMuted,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final changes = {
      for (final key in _fields.keys)
        if (_number(key) != null) key: _number(key),
    };
    final threshold = _number('compactAt');
    final withinWindow =
        threshold == null || _window == null || threshold <= _window!;
    final valid = _fields.keys.every(_valid) && withinWindow;
    final changed =
        changes.length != widget.initial.length ||
        changes.entries.any(
          (entry) => widget.initial[entry.key] != entry.value,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                spacing: 10,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      Expanded(child: _field('temperature')),
                      Expanded(child: _field('topP')),
                    ],
                  ),
                  _field('contextWindow'),
                  _field('compactAt'),
                  _field('maxTokens'),
                  if (!valid)
                    Text(
                      uiLabel(context, withinWindow ? '请输入有效的参数' : '压缩阈值不能超过上下文窗口'),
                      style: TextStyle(
                        fontSize: 12,
                        color: context.modelDanger,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: widget.onCancel,
                child: Text(uiLabel(context, '取消')),
              ),
              FilledButton(
                onPressed: valid && changed && widget.onSave != null
                    ? () => widget.onSave!(changes)
                    : null,
                child: Text(uiLabel(context, '保存')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
