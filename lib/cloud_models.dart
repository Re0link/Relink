import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'dsh_models.dart';
import 'dsh_remote.dart';
import 'workspace_location.dart';

typedef MediaKeys = Future<Map<String, String>> Function(List<String>);

Future<Map<String, String>> _readMedia(List<String> refs) async {
  final raw = await workspaceChannel.invokeMethod<String>('cloudMedia', {
    'refs': refs,
  });
  return (jsonDecode(raw!) as Map).cast<String, String>();
}

class CloudModels {
  CloudModels(
    this.target, {
    required this.load,
    required this.save,
    this.readMedia = _readMedia,
  });
  final DshRemote target;
  final Future<String?> Function() load;
  final Future<void> Function(String) save;
  final MediaKeys readMedia;
  bool usesDeepSeekAccount = false;
  final _sent = <String, Digest>{};
  static const _namespaces = [
    'llm-deepseek',
    DshModels.customNamespace,
    DshModels.pluginNamespace,
    DshModels.preferencesNamespace,
    'agent-default-model',
  ];

  Future<void> sync(DshRemote source, List<String> voices) async {
    final previous = jsonDecode(await load() ?? '{}') as Map;
    final refs = <String>{};
    final models = await DshModels.load(
      source,
      catalog: source.modelCatalog(),
      settings: source.describeSettings(),
    );
    usesDeepSeekAccount =
        (models.catalog['default'] as ModelJson?)?['provider'] ==
        'deepseek-account';
    final destination = await target.describeSettings();
    final rows = {
      for (final row in (destination['namespaces'] as List).cast<ModelJson>())
        row['ns']: row,
    };
    final fields = <String, List<String>>{};
    for (final ns in _namespaces) {
      if (models.namespaces[ns] == null) continue;
      final input = models.namespaces[ns]!['user'] as ModelJson? ?? const {};
      final old = (previous[ns] as List? ?? const []).cast<String>();
      if (input.isEmpty && old.isEmpty) continue;
      final row = rows[ns]!;
      final current = row['user'] as ModelJson? ?? const {};
      // Keep cloud-only providers intact. The manifest owns individual
      // provider paths, never the whole provider dictionary.
      final changes = <ModelJson>[];
      final owned = <String>[];
      void field(List<String> path, Object? value, Object? before) {
        owned.add(jsonEncode(path));
        if (jsonEncode(before) != jsonEncode(value)) {
          changes.add({'op': 'set', 'path': path, 'value': value});
        }
      }

      for (final entry in input.entries) {
        if (entry.key == 'providers' && entry.value is ModelJson) {
          final dest = current['providers'] as ModelJson? ?? const {};
          for (final provider in (entry.value as ModelJson).entries) {
            field(
              ['providers', provider.key],
              provider.value,
              dest[provider.key],
            );
          }
        } else {
          field([entry.key], entry.value, current[entry.key]);
        }
      }
      for (final encoded in old.toSet().difference(owned.toSet())) {
        final path = (jsonDecode(encoded) as List).cast<String>();
        Object? before = current;
        for (final k in path) {
          before = (before as ModelJson?)?[k];
        }
        if (before != null) changes.add({'op': 'unset', 'path': path});
      }
      if (changes.isNotEmpty)
        await target.mutateSettings(ns, row['revision'] as int, changes);
      fields[ns] = owned;
    }
    Future<void> write(String ref, String key) async {
      if (key.isEmpty || !refs.add(ref)) return;
      final digest = sha256.convert(utf8.encode(key));
      if (_sent[ref] == digest) return;
      await target.putCredential(ref, key);
      _sent[ref] = digest;
    }

    for (final p in models.providers) {
      if (!p.configured ||
          !p.hasKey ||
          !p.keyConfigured ||
          !_namespaces.contains(p.namespace) ||
          refs.contains(p.keyRef))
        continue;
      await write(p.keyRef, await source.revealModelKey(p.id));
    }
    final catalog = await source.mediaCatalog();
    final media = <String, ModelJson>{};
    final oldMedia = previous['media'] as Map? ?? const {};
    final mirrored = <String, String>{};
    String identity(ModelJson item) => jsonEncode([
      item['video'] == true,
      item['provider'],
      item['baseURL'],
      item['model'],
      if (item['model'] == '') item['label'],
      item['size'],
      item['steps'],
    ]);
    for (final kind in ['image', 'video']) {
      for (final item
          in (catalog['${kind}Profiles'] as List? ?? const [])
              .cast<ModelJson>()) {
        if (item['pending'] == true ||
            (item['provider'] as String).startsWith('plugin:'))
          continue;
        final rev = item['revision'];
        if (item['pendingPage'] == true) {
          final id = identity(item);
          if (oldMedia[id] case final String ref) mirrored[id] = ref;
          continue;
        }
        final hash = sha256
            .convert(utf8.encode('${item['id']}\x00${item['baseURL']}\x00$rev'))
            .toString()
            .substring(0, 32);
        media['RELINK_${kind.toUpperCase()}_${hash.toUpperCase()}'] = item;
      }
    }
    if (voices.isNotEmpty) {
      final keys = await readMedia(voices);
      for (final ref in voices) {
        if (keys[ref] case final key?) await write(ref, key);
      }
    }
    if (media.isNotEmpty || oldMedia.isNotEmpty) {
      final cloud = await target.mediaCatalog();
      final existing = <ModelJson>[
        for (final kind in ['image', 'video'])
          ...(cloud['${kind}Profiles'] as List? ?? const []).cast<ModelJson>(),
      ];
      final byId = {
        for (final item in existing)
          if (item['pending'] != true) identity(item): item,
      };
      final needed = [
        for (final e in media.entries)
          if (!byId.containsKey(identity(e.value)) ||
              oldMedia[identity(e.value)] != e.key)
            e.key,
      ];
      final keys = needed.isEmpty
          ? const <String, String>{}
          : await readMedia(needed);
      for (final e in media.entries) {
        final item = e.value;
        final id = identity(item);
        final video = item['video'] == true;
        final match = byId[id];
        if (match == null || oldMedia[id] != e.key) {
          final data = <String, Object?>{...item};
          data.remove('id');
          data.remove('revision');
          if (match != null) {
            data['id'] = match['id'];
            data['revision'] = match['revision'];
          } else if (data['model'] == '') {
            data.remove('model');
          }
          data['apiKey'] = keys[e.key]!;
          data['direct'] = true;
          await (video ? target.saveVideoProfile : target.saveImageProfile)(
            data,
          );
        }
        mirrored[id] = e.key;
      }
      for (final item in byId.values) {
        final id = identity(item);
        if (oldMedia.containsKey(id) && !mirrored.containsKey(id)) {
          await (item['video'] == true
              ? target.saveVideoProfile
              : target.saveImageProfile)({
            'id': item['id'],
            'revision': item['revision'],
            'remove': true,
          });
        }
      }
    }
    for (final ref in (previous['refs'] as List? ?? const []).cast<String>()) {
      if (!refs.contains(ref)) {
        await target.removeCredential(ref);
        _sent.remove(ref);
      }
    }
    final next = jsonEncode({
      ...fields,
      'refs': refs.toList(),
      'media': mirrored,
    });
    if (next != jsonEncode(previous)) await save(next);
  }
}
