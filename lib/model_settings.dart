import 'app_language.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'relink_dialog.dart';
import 'avatar_crop.dart';
import 'plugin_web_surface.dart';
import 'chat_state.dart';
import 'companion_chrome.dart' show CompanionColors, companionMenu;
import 'credential_input.dart';
import 'controls.dart';
import 'dsh_models.dart';
import 'design_widgets.dart';
import 'dsh_remote.dart';
import 'model_identity.dart';
import 'model_account_cards.dart';
import 'model_providers.dart';
import 'model_form_ui.dart';
import 'media_form.dart';
import 'model_service_picker.dart';
import 'profile_settings.dart';
import 'provider_editor.dart';
import 'settings.dart' show SettingsTopBar;
import 'state_providers.dart';
import 'voice_output.dart';
import 'voice_output_widgets.dart' show openVoiceServiceEditor;

part 'image_service_editor.dart';
part 'model_service_list.dart';
part 'model_cover.dart';

class ModelSettingsPage extends StatelessWidget {
  const ModelSettingsPage(
    this.chat, {
    super.key,
    required this.onLobbyDrawer,
    this.bottomPadding = 28,
  });
  final ChatState chat;
  final VoidCallback onLobbyDrawer;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) => ProviderView(
    provider: hostStatusProvider(chat),
    builder: (context, status) {
      final host = chat.dshConnection;
      if (host != null) {
        return _ConnectedModels(
          key: ObjectKey(host),
          host: host,
          chat: chat,
          onLobbyDrawer: onLobbyDrawer,
          bottomPadding: bottomPadding,
        );
      }
      final starting = chat.localDshEnabled && status != DshHostStatus.failed;
      final retry = status == DshHostStatus.failed ? chat.startLocalDsh : null;
      final body = starting
          ? const _ModelLoading()
          : _ModelUnavailable('模型服务不可用', onRetry: retry);
      return _ModelConfigScreen(
        chat: chat,
        onLobbyDrawer: onLobbyDrawer,
        child: LobbyList(
          child: _ModelScroll(
            bottomPadding: bottomPadding,
            child: _ModelLanding(chat: chat, details: body),
          ),
        ),
      );
    },
  );
}

class _ModelConfigScreen extends StatelessWidget {
  const _ModelConfigScreen({
    required this.chat,
    required this.onLobbyDrawer,
    this.onSearch,
    this.onAdd,
    required this.child,
  });

  final ChatState chat;
  final VoidCallback onLobbyDrawer;
  final LobbySearchResults? onSearch;
  final VoidCallback? onAdd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LobbyPage(
      '模型',
      cover: (extent: 70, image: chat.modelCover),
      onDrawer: onLobbyDrawer,
      searchLabel: uiLabel(context, '搜索模型'),
      searchHint: uiOptional(context, onSearch == null ? null : '搜索模型'),
      searchResults: onSearch,
      actions: [LobbyHeaderAction('plus', '添加服务', onAdd)],
      child: child,
    );
  }
}

class _ModelSearch extends StatefulWidget {
  const _ModelSearch(
    this.models,
    this.editableProviders,
    this.query,
    this.onSelected,
    this.bottom,
  );
  final ValueListenable<String> query;
  final ValueChanged<String> onSelected;
  final double bottom;

  final List<ModelChoice> models;
  final Set<String> editableProviders;

  @override
  State<_ModelSearch> createState() => _ModelSearchState();
}

class _ModelSearchState extends State<_ModelSearch> {
  @override
  void didUpdateWidget(_ModelSearch old) {
    super.didUpdateWidget(old);
    if (!identical(widget.models, old.models)) _index = _buildIndex();
  }

  late var _index = _buildIndex();
  List<({ModelChoice model, String name, String id})> _buildIndex() => [
    for (final model in widget.models)
      (
        model: model,
        name: model.name.toLowerCase(),
        id: model.id.toLowerCase(),
      ),
  ];
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.query,
    builder: (context, query, _) => _ModelList(
      onSelected: widget.onSelected,
      bottom: widget.bottom,
      models: query.isEmpty
          ? widget.models
          : [
              for (final entry in _index)
                if (entry.name.contains(query) || entry.id.contains(query))
                  entry.model,
            ],
      emptyLabel: query.isEmpty ? '暂无模型' : '没有匹配的模型',
      editableProviders: widget.editableProviders,
    ),
  );
}

class _ModelList extends StatelessWidget {
  const _ModelList({
    required this.models,
    required this.editableProviders,
    required this.emptyLabel,
    required this.onSelected,
    required this.bottom,
  });
  final ValueChanged<String> onSelected;
  final double bottom;
  final List<ModelChoice> models;
  final Set<String> editableProviders;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) => models.isEmpty
      ? Center(child: Text(uiLabel(context, emptyLabel)))
      : Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 528),
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(16, 8, 16, bottom + 16),
              itemCount: models.length,
              itemBuilder: (context, index) {
                final model = models[index];
                final canEdit = editableProviders.contains(model.provider);
                return ListTile(
                  leading: _ModelDisc(
                    ModelIdentityIcon(
                      model.provider,
                      model: model.id,
                      modelName: model.name,
                      size: 19,
                    ),
                  ),
                  title: Text(model.name),
                  subtitle: model.name == model.id ? null : Text(model.id),
                  trailing: canEdit ? const RpIcon('chevron', size: 16) : null,
                  onTap: canEdit
                      ? () {
                          FocusScope.of(context).unfocus();
                          onSelected(model.provider);
                        }
                      : null,
                );
              },
            ),
          ),
        );
}

class _ConnectedModels extends ConsumerStatefulWidget {
  const _ConnectedModels({
    super.key,
    required this.host,
    required this.chat,
    required this.onLobbyDrawer,
    required this.bottomPadding,
  });
  final DshRemote host;
  final ChatState chat;
  final VoidCallback onLobbyDrawer;
  final double bottomPadding;

  @override
  ConsumerState<_ConnectedModels> createState() => _ConnectedModelsState();
}

class _ConnectedModelsState extends ConsumerState<_ConnectedModels> {
  void _refresh() => refreshModelSettings(
    ProviderScope.containerOf(context, listen: false),
    widget.host,
  );

  Future<bool?> _openProvider(
    BuildContext context,
    DshModels models,
    ModelProvider? provider,
  ) => Navigator.of(
    context,
  ).push(pageRoute<bool>(context, (_) => ProviderEditor(models, provider)));

  Future<void> _edit(DshModels models, ModelProvider provider) async {
    final changed = await _openProvider(context, models, provider);
    if (mounted && changed == true) _refresh();
  }

  Future<void> _selectModel(String id) async {
    final latest = ref.read(modelSettingsProvider(widget.host));
    final current = latest.value;
    if (latest.isLoading || latest.hasError || current?.writable != true) {
      return;
    }
    for (final provider in current!.providers) {
      if (provider.id == id && provider.configured && provider.hasKey) {
        await _edit(current, provider);
        return;
      }
    }
  }

  Future<void> _addProvider(DshModels models) async {
    final directory = {
      for (final provider in models.providers)
        if (provider.hasKey) provider.id: provider,
    };
    final selected = await showModelServicePicker(
      context,
      chatProviders: models.providers,
      customChat: models.protocols.isNotEmpty,
      openEditor: (context, choice) => switch (choice.service) {
        ModelService.chat => _openProvider(
          context,
          models,
          directory[choice.preset],
        ),
        ModelService.voice => openVoiceServiceEditor(
          context,
          widget.host,
          widget.chat.voiceOutput,
          preset: VoiceProtocol.values.byName(choice.preset!),
        ),
        ModelService.image || ModelService.video => _openMediaSettings(
          context,
          widget.host,
          preset: choice.preset,
          video: choice.service == ModelService.video,
        ),
      },
    );
    if (!mounted || selected == null) return;
    if (selected == ModelService.image || selected == ModelService.video) {
      ref.invalidate(mediaCatalogProvider(widget.host));
    } else if (selected == ModelService.chat) {
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(modelSettingsProvider(widget.host));
    final models = snapshot.value;
    Widget landing(Widget child) => LobbyList(
      child: _ModelScroll(
        key: const PageStorageKey('lobby-models'),
        bottomPadding: widget.bottomPadding,
        child: _ModelLanding(
          chat: widget.chat,
          host: widget.host,
          onAccountChanged: _refresh,
          details: child,
        ),
      ),
    );
    if (models == null || snapshot.hasError) {
      return _ModelConfigScreen(
        chat: widget.chat,
        onLobbyDrawer: widget.onLobbyDrawer,
        child: landing(
          snapshot.hasError
              ? _ModelUnavailable('未能读取模型配置', onRetry: _refresh)
              : const _ModelLoading(),
        ),
      );
    }
    final choices =
        ref.watch(availableModelsProvider(widget.host)).value ??
        const <ModelChoice>[];
    final refreshing = snapshot.isLoading;
    final canWrite = models.writable && !refreshing;
    final add = canWrite ? () => unawaited(_addProvider(models)) : null;
    return _ModelConfigScreen(
      chat: widget.chat,
      onLobbyDrawer: widget.onLobbyDrawer,
      onSearch: (query, close) => _ModelSearch(
        choices,
        {
          if (canWrite)
            for (final provider in models.providers)
              if (provider.configured && provider.hasKey) provider.id,
        },
        query,
        (id) {
          close();
          unawaited(_selectModel(id));
        },
        widget.bottomPadding,
      ),
      onAdd: add,
      child: landing(
        _ServiceDirectory(
          chat: widget.chat,
          models: models,
          canWrite: canWrite,
          edit: _edit,
          refresh: _refresh,
        ),
      ),
    );
  }
}

class _ModelDisc extends StatelessWidget {
  const _ModelDisc(this.icon);
  final Widget icon;

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: 36, child: Center(child: icon));
}

class _ModelScroll extends StatelessWidget {
  const _ModelScroll({super.key, required this.child, this.bottomPadding = 28});
  final Widget child;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.only(bottom: bottomPadding),
    child: child,
  );
}

bool _isTabletLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide >= 600;

class _ModelContent extends StatelessWidget {
  const _ModelContent({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: _isTabletLayout(context)
        ? const BoxConstraints()
        : const BoxConstraints(maxWidth: 560),
    child: child,
  );
}

class _ModelLanding extends StatelessWidget {
  const _ModelLanding({
    required this.chat,
    required this.details,
    this.host,
    this.onAccountChanged,
  });
  final ChatState chat;
  final Widget details;
  final DshRemote? host;
  final VoidCallback? onAccountChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      RepaintBoundary(child: _ModelCover(chat)),
      _ModelContent(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: RepaintBoundary(
                child: ModelAccountCards(
                  key: ObjectKey(host),
                  host: host,
                  readVersion: chat.store.version,
                  onAccountChanged: onAccountChanged,
                ),
              ),
            ),
            details,
          ],
        ),
      ),
    ],
  );
}

class _ModelLoading extends StatelessWidget {
  const _ModelLoading();

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        strokeCap: StrokeCap.round,
        color: context.foreground,
        semanticsLabel: uiLabel(context, '正在加载模型配置'),
      ),
    ),
  );
}

class _ModelUnavailable extends StatelessWidget {
  const _ModelUnavailable(this.label, {this.onRetry});

  final String label;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final tablet = _isTabletLayout(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tablet ? 16 : 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: tablet
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(uiLabel(context, label)),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: Text(uiLabel(context, '重试'))),
        ],
      ),
    );
  }
}
