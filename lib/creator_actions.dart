part of 'chat_state.dart';

// The live local conversation owns all product reads and edits. No history
// replay or remote DSH connection may read a different role's raw template.
extension CreatorActions on ChatState {
  bool canHandleCreator(DshChat session, DshJson request) {
    final record = current;
    return !_disposed &&
        identical(localDshConnection, session.remote) &&
        record != null &&
        record.dshSession == session.sessionId &&
        record.workId == request['workId'] &&
        request['roleId'] != null &&
        existingRoleId(record.role) == request['roleId'];
  }

  DshJson _roleFields(ChatRole value) => {
    'roleId': existingRoleId(value.name),
    'name': value.name,
    'description': value.description,
    'opening': value.opening,
  };

  DshJson _appearance(ReplyMode mode) {
    final value = displayFor(mode).value;
    return {
      'mode': mode.name,
      'bubbles': value.bubbles,
      if (mode == ReplyMode.assistant) 'replyToolbar': value.replyToolbar,
      'names': value.names,
      'timeMode': value.timeMode.name,
      for (final metric in DisplayMetric.values)
        metric.name: value.metric(metric),
    };
  }

  DshJson _voiceAccount(VoiceOutputProfile p) => {
    'id': p.id,
    'provider': p.protocol.code,
    'label': p.name,
    'baseURL': p.base,
    'model': p.model,
  };

  Future<DshJson> readCreator(DshChat session, DshJson request) async {
    if (!canHandleCreator(session, request)) return {'status': 'unavailable'};
    final name = current!.role;
    try {
      switch (request['tool']) {
        case 'portrait.roles':
        case 'portrait.read':
          return _readPortrait(request);
        case 'account.voices':
          return {
            'status': 'applied',
            'data': {
              'accounts': voiceOutput.settings.value.profiles
                  .map(_voiceAccount)
                  .toList(),
            },
          };
        case 'account.voiceCurrent':
          final before = request['before'] as DshJson?;
          final matches = voiceOutput.settings.value.profiles.any(
            (p) => p.id == before?['id'] && mapEquals(_voiceAccount(p), before),
          );
          return {'status': matches ? 'applied' : 'conflict'};
        case 'font.list':
          await fonts.ready;
          if (!canHandleCreator(session, request))
            return {'status': 'unavailable'};
          return {'status': 'applied', 'data': fonts.snapshot()};
        case 'settings.read':
          return {
            'status': 'applied',
            'data': {'theme': appearance.name},
          };
        case 'beauty.list':
          return {
            'status': 'applied',
            'data': {
              'version': beauty.revision,
              'selected': {
                for (final part in BeautyPart.values)
                  part.name: beauty.selected(part),
              },
              'styles': {
                for (final part in BeautyPart.values)
                  part.name: {
                    for (final entry in beauty.styles(part).entries)
                      entry.key: entry.value.name,
                  },
              },
            },
          };
        case 'role.read':
          return {'status': 'applied', 'data': _roleFields(role(name))};
        case 'display.read':
          return {
            'status': 'applied',
            'data': _appearance(replyModeForRole(name)),
          };
        case 'space.list':
          await spaces.ready;
          await spaces.receivePublished();
          if (!canHandleCreator(session, request))
            return {'status': 'unavailable'};
          return {
            'status': 'applied',
            'data': {
              'items': [
                for (final item in spaces.all) spaces.metadata(item.spaceId!),
              ],
              'icons': SpaceLibrary.icons,
            },
          };
        default:
          return {'status': 'unavailable'};
      }
    } catch (_) {
      return {'status': 'failed'};
    }
  }

  Future<DshJson> applyCreator(
    DshChat session,
    DshJson request, {
    PortraitChange? portrait,
  }) async {
    const conflict = {'status': 'conflict'};
    if (!canHandleCreator(session, request)) return conflict;
    final draft = request['draft'] as DshJson;
    final before = request['before'] as DshJson?;
    final changes = draft['changes'] as DshJson?;
    final name = current!.role;
    switch (request['tool']) {
      case 'portrait.apply':
        return _applyPortrait(session, request, prepared: portrait);
      case 'font.apply':
      case 'font.download':
      case 'font.import':
        final version = before?['version'];
        if (version is! int) return conflict;
        bool active() =>
            canHandleCreator(session, request) &&
            session.review.value == request;
        if (!active()) return conflict;
        try {
          if (request['tool'] == 'font.apply') {
            await fonts.select(
              ui: changes!['ui'] as String?,
              chat: changes['chat'] as String?,
              repliesOnly: changes['repliesOnly'] as bool?,
              version: version,
              active: active,
            );
          } else if (request['tool'] == 'font.download') {
            await fonts.download(
              draft['id'] as String,
              target: draft['target'] as String,
              version: version,
              active: active,
            );
          } else {
            final root = await _workDirectory(
              session.remote,
              request['roleId'] as String,
              WorkspaceLocation.decode(current!.dshWorkspace),
            );
            await fonts.importWorkspace(
              root,
              draft['path'] as String,
              draft['hash'] as String,
              target: draft['target'] as String,
              version: version,
              active: active,
            );
          }
          return {'status': 'applied', 'data': fonts.snapshot()};
        } on StateError {
          return conflict;
        } on FormatException catch (error) {
          return {'status': 'failed', 'message': error.message};
        } catch (_) {
          return {'status': 'failed', 'message': '无法添加或切换字体，请检查文件和网络'};
        }
      case 'settings.patch':
        if (before?['theme'] != appearance.name) return conflict;
        final next = Appearance.values.byName(changes!['theme'] as String);
        try {
          await setAppearance(next);
        } catch (_) {
          return {'status': 'failed'};
        }
        return {'status': 'applied', 'theme': next.name};
      case 'beauty.apply':
        final version = before?['version'];
        if (version is! int) return conflict;
        final choices = {
          for (final entry in changes!.entries)
            BeautyPart.values.byName(entry.key): entry.value as String,
        };
        try {
          await beauty.select(choices, expectedRevision: version);
        } on StateError {
          return conflict;
        }
        if (_disposed ||
            choices.entries.any(
              (entry) => beauty.selected(entry.key) != entry.value,
            ))
          return {'status': 'unknown'};
        return {'status': 'applied', 'selected': changes};
      case 'role.create':
      case 'role.patch':
        final create = request['tool'] == 'role.create';
        final value = role(name);
        if (!create &&
            (draft['roleId'] != request['roleId'] ||
                !mapEquals(_roleFields(value), before)))
          return conflict;
        final next = create
            ? ChatRole(
                draft['name'] as String,
                draft['description'] as String,
                opening: draft['opening'] as String? ?? '',
              )
            : value.copyWith(
                description: changes!['description'] as String?,
                opening: changes['opening'] as String?,
              );
        final error = await saveRole(
          next,
          previousName: create ? null : name,
          preserveDescription: true,
        );
        if (error != null) return {'status': 'conflict', 'message': error};
        final saved = savedRole(next.name);
        if (saved == null ||
            saved.description != next.description ||
            saved.opening != next.opening)
          return {'status': 'unknown'};
        return {
          'status': 'applied',
          'roleId': existingRoleId(next.name),
          'name': next.name,
        };
      case 'space.patch':
        final id = draft['id'] as String;
        if (!await spaces.editMetadata(id, before!, changes!)) return conflict;
        return {'status': 'applied', 'data': spaces.metadata(id)};
      case 'display.patch':
        final mode = replyModeForRole(name);
        if (!mapEquals(_appearance(mode), before)) return conflict;
        final original = displayFor(mode).value;
        final next = ChatDisplay.restore(
          jsonEncode({
            for (final key in _appearance(mode).keys)
              if (key != 'mode' && changes!.containsKey(key)) key: changes[key],
          }),
          defaults: original,
        );
        if (next != original) {
          setDisplay(next, mode: mode, persist: false);
          try {
            await commitDisplay(mode);
          } catch (_) {
            if (identical(displayFor(mode).value, next))
              setDisplay(original, mode: mode, persist: false);
            return {'status': 'failed'};
          }
        }
        return {'status': 'applied', 'data': _appearance(mode)};
      default:
        return {'status': 'unavailable'};
    }
  }
}
