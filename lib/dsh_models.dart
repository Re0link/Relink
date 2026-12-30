import 'dart:math';

import 'dsh_remote.dart';

typedef ModelJson = Map<String, Object?>;

String reasoningEffortLabel(String effort) => switch (effort) {
  'off' => '关闭',
  'minimal' => '极低',
  'low' => '低',
  'medium' => '中',
  'high' => '高',
  'xhigh' => '极高',
  'max' => '最高',
  _ => effort,
};

class DshModels {
  const DshModels(
    this.remote,
    this.writable,
    this.namespaces,
    this.providers,
    this.catalog,
  );

  static const customNamespace = 'llm-pi-ai';
  static const pluginNamespace = 'relink-chat-platforms';
  static const preferencesNamespace = 'relink-model-preferences';
  static const compactionNamespace = 'compaction-basic';
  final DshRemote remote;
  final bool writable;
  final Map<String, ModelJson> namespaces;
  final List<ModelProvider> providers;
  final ModelJson catalog;

  static Future<DshModels> load(
    DshRemote remote, {
    required Future<ModelJson> catalog,
    required Future<ModelJson> settings,
  }) async {
    // Query configuration on page entry and after writes. Chat deltas and
    // editor keystrokes neither refetch settings nor rebuild the directory.
    final (description, directory, models) = await (
      settings,
      remote.configurableProviders(),
      catalog,
    ).wait;
    final namespaces = {
      for (final row in (description['namespaces'] as List).cast<ModelJson>())
        row['ns'] as String: row,
    };
    final providers = <ModelProvider>[];
    final directoryIds = <String, Set<String>>{};
    for (final group
        in (models['groups'] as List? ?? const []).cast<ModelJson>()) {
      for (final row in (group['models'] as List).cast<ModelJson>()) {
        final provider = (row['provider'] ?? group['id']) as String;
        (directoryIds[provider] ??= {}).add(
          (row['model'] ?? row['id']) as String,
        );
      }
    }
    final defaultRoute = models['default'] as ModelJson?;
    for (final entry in directory) {
      final ns = entry['settingsNs'] as String;
      final namespace = namespaces[ns];
      if (namespace == null) continue;
      final id = entry['provider'] as String;
      final path = (entry['settingsPath'] as List).cast<String>();
      final value = _at(namespace['value'], path);
      if (id == 'deepseek-account' && !directoryIds.containsKey(id)) continue;
      final preference = _at(namespaces[preferencesNamespace]?['value'], [
        'providers',
        id,
      ]);
      final configured = (value?['models'] as List?)?.cast<ModelJson>();
      final ids = configured != null && configured.isNotEmpty
          ? configured.map((row) => row['id'] as String)
          : directoryIds[id] ?? const <String>{};
      final selected = preference?['selectedModel'] as String?;
      final fallback = defaultRoute?['provider'] == id
          ? defaultRoute!['model'] as String?
          : null;
      providers.add(
        ModelProvider(
          id: id,
          selectedModel: selected != null && ids.contains(selected)
              ? selected
              : fallback != null && ids.contains(fallback)
              ? fallback
              : ids.firstOrNull,
          name:
              preference?['name'] as String? ??
              (ns == pluginNamespace
                  ? (value?['displayName'] as String?)
                  : null) ??
              entry['displayName'] as String? ??
              id,
          createdAt: preference?['createdAt'] as int?,
          namespace: ns,
          path: path,
          settings: value,
          defaultUrl: entry['defaultBaseURL'] as String?,
          catalogBacked: entry['declared'] == false || ns == 'llm-deepseek',
          removable:
              path.isNotEmpty &&
              _at(namespace['user'], path) != null &&
              _at(namespace['base'], path) == null,
        ),
      );
    }
    final byRef = <String, List<ModelProvider>>{};
    for (final p in providers) {
      if (p.configured && p.hasKey) (byRef[p.keyRef] ??= []).add(p);
    }
    final refs = byRef.keys.toList();
    for (var offset = 0; offset < refs.length; offset += 64) {
      final batch = refs.skip(offset).take(64).toList();
      final credentials = await remote.describeCredentials(batch);
      for (final ref in batch) {
        if (credentials[ref] case final ModelJson credential
            when credential['configured'] == true) {
          final owners = byRef[ref]!;
          for (final provider in owners) {
            provider.keyConfigured = true;
            provider.keyRemovable =
                owners.length == 1 &&
                credential['source'] == 'file' &&
                credential['writable'] == true;
          }
        }
      }
    }
    return DshModels(
      remote,
      description['writable'] == true,
      namespaces,
      providers,
      models,
    );
  }

  static List<ModelChoice> availableModels(ModelJson catalog) => [
    for (final group
        in (catalog['groups'] as List? ?? const []).cast<ModelJson>())
      for (final model in (group['models'] as List).cast<ModelJson>())
        ModelChoice(
          model['provider'] as String? ?? group['id'] as String,
          model['model'] as String? ?? model['id'] as String,
          model['name'] as String? ??
              model['model'] as String? ??
              model['id'] as String,
        ),
  ];

  List<String> get protocols {
    final schema = namespaces[customNamespace]?['schema'] as ModelJson?;
    if (schema == null) return const [];
    final refs = schema['refs'] as ModelJson;
    ModelJson? node(Object? id) => refs['$id'] as ModelJson?;
    Object? field(ModelJson? type, String key) =>
        (type?['dict'] as ModelJson?)?[key];
    final providerMap = node(field(node(schema['uid']), 'providers'));
    final profile = node(providerMap?['inner']);
    final api = node(field(profile, 'api'));
    return [
      for (final id in api?['list'] as List? ?? const [])
        if (node(id)?['value'] case final String value) value,
    ];
  }

  ModelProvider newCustomProvider() {
    final random = Random.secure();
    final configured = _at(namespaces[customNamespace]?['value'], [
      'providers',
    ]);
    String id;
    do {
      final suffix = StringBuffer();
      for (var i = 0; i < 6; i++) {
        suffix.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
      }
      id = 'config-$suffix';
    } while (configured?.containsKey(id) == true ||
        providers.any(
          (provider) =>
              provider.id == id ||
              provider.keyRef == ModelProvider.deriveKeyRef(id),
        ));
    return ModelProvider(
      id: id,
      name: '自定义提供商',
      namespace: customNamespace,
      path: ['providers', id],
    );
  }

  Map<String, ModelJson> parametersFor(String provider) {
    final rows = _at(namespaces[preferencesNamespace]?['value'], [
      'providers',
      provider,
      'parameters',
    ]);
    return {
      for (final entry in rows?.entries ?? const <MapEntry<String, Object?>>[])
        entry.key: Map<String, Object?>.of(entry.value as ModelJson),
    };
  }

  List<ModelJson> catalogFor(String provider) {
    final groups = (catalog['groups'] as List? ?? const []).cast<ModelJson>();
    return [
      for (final group in groups)
        for (final row in (group['models'] as List).cast<ModelJson>())
          if ((row['provider'] ?? group['id']) == provider)
            {...row, 'id': (row['model'] ?? row['id']) as String},
    ];
  }

  Future<int> saveCompaction(
    String provider,
    int revision,
    Map<String, double?> changes,
  ) async {
    final current =
        (namespaces[compactionNamespace]?['value']
                as ModelJson?)?['modelPolicies']
            as List? ??
        const [];
    final policies = <ModelJson>[];
    final remaining = Map.of(changes);
    for (final old in current.cast<ModelJson>()) {
      final model = old['model'];
      if (old['provider'] != provider || !remaining.containsKey(model)) {
        policies.add(old);
        continue;
      }
      final threshold = remaining.remove(model);
      final updated = Map<String, Object?>.of(old)..remove('thresholdRatio');
      if (threshold != null) updated['thresholdRatio'] = threshold;
      if (updated.length > 2) policies.add(updated);
    }
    for (final entry in remaining.entries) {
      if (entry.value != null)
        policies.add({
          'provider': provider,
          'model': entry.key,
          'thresholdRatio': entry.value,
        });
    }
    final updated = await remote.mutateSettings(compactionNamespace, revision, [
      _set(['modelPolicies'], policies),
    ]);
    return updated['revision'] as int;
  }

  Future<int> savePreferences(
    String provider,
    int revision, {
    String? name,
    String? selectedModel,
    int? createdAt,
    Map<String, ModelJson>? parameters,
  }) async {
    final updated = await remote.mutateSettings(
      preferencesNamespace,
      revision,
      [
        if (name != null) _set(['providers', provider, 'name'], name),
        if (selectedModel != null)
          _set(['providers', provider, 'selectedModel'], selectedModel),
        if (createdAt != null)
          _set(['providers', provider, 'createdAt'], createdAt),
        if (parameters != null)
          _set(['providers', provider, 'parameters'], parameters),
      ],
    );
    return updated['revision'] as int;
  }

  Future<int> saveProvider({
    required ModelProvider provider,
    required int revision,
    required ModelJson changes,
    required String key,
    required void Function(int) commitRevision,
  }) async {
    if (provider.namespace == customNamespace &&
        key.isNotEmpty &&
        provider.settings?['apiKeyEnv'] == null) {
      changes['apiKeyEnv'] = provider.keyRef;
    }
    if (changes.isNotEmpty || !provider.configured) {
      final updated = await remote.mutateSettings(
        provider.namespace,
        revision,
        [
          if (!provider.configured)
            _set(
              provider.path,
              Map.of(changes)..removeWhere((_, value) => value == null),
            )
          else
            for (final entry in changes.entries)
              if (entry.value == null)
                {
                  'op': 'unset',
                  'path': [...provider.path, entry.key],
                }
              else
                _set([...provider.path, entry.key], entry.value),
        ],
      );
      revision = updated['revision'] as int;
      commitRevision(revision);
    }
    if (key.isNotEmpty) await remote.putCredential(provider.keyRef, key);
    return revision;
  }

  Future<void> remove(ModelProvider provider, int revision) async {
    if (!writable || !provider.removable) throw StateError('服务不可删除');
    final namespace = namespaces[provider.namespace]!;
    final changes = <ModelJson>[
      if (provider.path.isNotEmpty)
        {'op': 'unset', 'path': provider.path}
      else
        for (final key in (namespace['user'] as ModelJson? ?? const {}).keys)
          {
            'op': 'unset',
            'path': [key],
          },
    ];
    if (changes.isNotEmpty) {
      await remote.mutateSettings(provider.namespace, revision, changes);
    }
    // A reply can record a model's tool settings while the editor is open.
    final prefs = !namespaces.containsKey(preferencesNamespace)
        ? null
        : ((await remote.describeSettings())['namespaces'] as List)
              .cast<ModelJson>()
              .where((row) => row['ns'] == preferencesNamespace)
              .firstOrNull;
    final path = ['providers', provider.id];
    if (_at(prefs?['user'], path) != null) {
      await remote.mutateSettings(
        preferencesNamespace,
        prefs!['revision'] as int,
        [
          {'op': 'unset', 'path': path},
        ],
      );
    }
    final compaction = namespaces[compactionNamespace];
    final policies =
        (compaction?['user'] as ModelJson?)?['modelPolicies'] as List?;
    if (policies != null) {
      final remaining = policies
          .cast<ModelJson>()
          .where((policy) => policy['provider'] != provider.id)
          .toList();
      if (remaining.length != policies.length) {
        await remote.mutateSettings(
          compactionNamespace,
          compaction!['revision'] as int,
          [
            if (remaining.isEmpty)
              {
                'op': 'unset',
                'path': ['modelPolicies'],
              }
            else
              _set(['modelPolicies'], remaining),
          ],
        );
      }
    }
    if (provider.keyRemovable && provider.keyRef == provider.ownedKeyRef) {
      await remote.removeCredential(provider.keyRef);
    }
  }

  static ModelJson _set(List<String> path, Object? value) => {
    'op': 'set',
    'path': path,
    'value': value,
  };

  static ModelJson? _at(Object? parent, List<String> path) {
    for (final segment in path) {
      parent = parent is ModelJson ? parent[segment] : null;
    }
    return parent as ModelJson?;
  }
}

class ModelProvider {
  ModelProvider({
    required this.id,
    required this.name,
    required this.namespace,
    required this.path,
    this.settings,
    this.defaultUrl,
    this.createdAt,
    this.selectedModel,
    bool removable = false,
    this.catalogBacked = false,
  }) : _userOnly = removable;

  final String id;
  final String name;
  final String namespace;
  final List<String> path;
  final ModelJson? settings;
  final String? defaultUrl;
  final int? createdAt;
  final String? selectedModel;
  final bool _userOnly;
  bool get _dedicated =>
      id == 'deepseek-official' && namespace == 'llm-deepseek';
  String get ownedKeyRef => _dedicated ? 'DEEPSEEK_API_KEY' : deriveKeyRef(id);
  bool get removable =>
      _userOnly || (_dedicated && keyRemovable && keyRef == ownedKeyRef);
  final bool catalogBacked;
  bool keyConfigured = false;
  bool keyRemovable = false;

  bool get configured => settings != null;
  bool get hasKey => id != 'deepseek-account';
  String get keyRef => settings?['apiKeyEnv'] as String? ?? ownedKeyRef;
  static String deriveKeyRef(String id) =>
      '${id.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')}_API_KEY';
}

class ModelChoice {
  const ModelChoice(this.provider, this.id, this.name);
  final String provider;
  final String id;
  final String name;
}
