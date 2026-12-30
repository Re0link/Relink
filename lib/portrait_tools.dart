part of 'chat_state.dart';

class PortraitChange {
  PortraitChange._(
    this.request,
    this.role,
    this.preview,
    this.file,
    this.pose,
    this.summary,
  );
  final DshJson request;
  final ChatRole role;
  final Uint8List? preview;
  final File? file;
  final PortraitCrop pose;
  final String summary;
  bool get cover => (request['draft'] as DshJson)['action'] == 'cover';
  bool get sprite => file?.path.endsWith('.png') == true;
}

extension PortraitTools on ChatState {
  ChatRole? _portraitRole(String name) =>
      savedRole(name) ??
      (current?.role == name || conversationForRole(name) != null
          ? role(name)
          : null);

  String _portraitVersion(String name) => [
    existingRoleId(name),
    identityHashCode(savedRole(name)),
    identityHashCode(_rolePhotos[name]?.value),
    identityHashCode(_roleCovers[name]?.value),
  ].join('/');

  DshJson _portraitData(ChatRole target) => {
    'name': target.name,
    'revision': _portraitVersion(target.name),
    'mode': target.motion == 'static' || target.clips.isEmpty
        ? 'static'
        : 'dynamic',
    'avatar': _rolePhotos[target.name]?.value != null || target.image != null,
    'cover': _roleCovers[target.name]?.value != null || target.card != null,
    'slots': {
      for (final e in {...portraitBasics, ...portraitEmotions}.entries)
        e.key: e.value.$1,
    },
    'clips': {
      for (final e in target.clips.entries)
        e.key: {
          'format': e.value.split('.').last,
          if (isPortraitVideo(e.value))
            'crop': (target.clipCrops[e.key] ?? fullPortrait).toJson(),
        },
    },
  };

  DshJson _readPortrait(DshJson request) {
    if (request['tool'] == 'portrait.roles') {
      return {
        'status': 'applied',
        'data': {
          'current': current!.role,
          'roles': {
            current!.role,
            for (final role in roles) role.name,
          }.toList(),
        },
      };
    }
    final name =
        (request['draft'] as DshJson?)?['role'] as String? ?? current!.role;
    final target = _portraitRole(name);
    if (target == null)
      return {'status': 'failed', 'message': '没有找到这个角色，请先用 roles 查询全名'};
    return {'status': 'applied', 'data': _portraitData(target)};
  }

  bool _currentPortrait(DshChat session, DshJson request) {
    if (!canHandleCreator(session, request) ||
        session.review.value != request ||
        request['tool'] != 'portrait.apply')
      return false;
    final before = request['before'] as DshJson?;
    final name = (request['draft'] as DshJson)['role'];
    return name is String &&
        before?['name'] == name &&
        _portraitRole(name) != null &&
        before?['revision'] == _portraitVersion(name);
  }

  Future<PortraitChange> preparePortrait(
    DshChat session,
    DshJson request,
  ) async {
    if (!_currentPortrait(session, request)) throw StateError('角色形象已变更');
    final draft = request['draft'] as DshJson;
    final target = _portraitRole(draft['role'] as String)!;
    final action = draft['action'];
    final slot = draft['slot'] as String?;
    final label =
        portraitBasics[slot]?.$1 ?? portraitEmotions[slot]?.$1 ?? slot;
    final old = target.clips[slot];
    final base = action == 'crop'
        ? target.clipCrops[slot] ?? fullPortrait
        : fullPortrait;
    final PortraitCrop pose = (
      zoom: (draft['zoom'] as num?)?.toDouble() ?? base.zoom,
      x: (draft['x'] as num?)?.toDouble() ?? base.x,
      y: (draft['y'] as num?)?.toDouble() ?? base.y,
      startMs: draft['startMs'] as int? ?? base.startMs,
      endMs: draft.containsKey('endMs') ? draft['endMs'] as int? : base.endMs,
    );
    if (!(pose.zoom >= 1 &&
            pose.zoom <= 5 &&
            pose.x.abs() <= 1 &&
            pose.y.abs() <= 1) ||
        pose.startMs < 0 ||
        (pose.endMs != null && pose.endMs! <= pose.startMs)) {
      throw const FormatException('请检查取景范围和起止时间');
    }
    final mode =
        draft['mode'] ??
        (action == 'avatar'
            ? 'static'
            : action == 'setClip'
            ? 'dynamic'
            : null);
    if (mode != null && mode != 'static' && mode != 'dynamic')
      throw const FormatException('形象模式无效');
    if (mode == 'dynamic' && action != 'setClip' && target.clips.isEmpty)
      throw const FormatException('请先添加动态素材');
    if (action == 'mode' && mode == null)
      throw const FormatException('需要指定形象模式');
    final lines = <String>[target.name];
    File? source;
    Uint8List? preview;
    if (action == 'avatar' || action == 'cover' || action == 'setClip') {
      final id = draft['resourceId'];
      if (id is! String || !portraitResourceId.hasMatch(id))
        throw const FormatException('素材编号无效');
      final root = await getApplicationSupportDirectory();
      source = File('${root.path}/resources-chat/$id');
      if (!await source.exists()) throw const FormatException('找不到素材，请重新选择');
    }
    switch (action) {
      case 'avatar':
      case 'cover':
        final cover = action == 'cover';
        lines.add(cover ? '更换角色封面' : '更换静态头像');
        final codec = await ui.instantiateImageCodec(
          await source!.readAsBytes(),
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            final ratio = cover ? target.portraitRatio : 1.0;
            final w = image.width.toDouble(), h = image.height.toDouble();
            final width = min(w, h * ratio) / pose.zoom;
            final center = ui.Offset(
              (w + (w - width) * pose.x) / 2,
              (h + (h - width / ratio) * pose.y) / 2,
            );
            preview = await renderRolePicture(
              image,
              center: center,
              zoom: pose.zoom,
              coverAspectRatio: cover ? ratio : null,
            );
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
        source = null;
        break;
      case 'mode':
        break;
      case 'removeClip':
        if (old == null) throw const FormatException('该动作没有素材');
        lines.add('移除「$label」动作素材');
        break;
      case 'crop':
      case 'setClip':
        if (slot == null ||
            slot.trim().isEmpty ||
            RegExp(r'[\x00-\x1f]').hasMatch(slot))
          throw const FormatException('动作名称无效');
        if (action == 'crop') {
          if (old == null || !isPortraitVideo(old))
            throw const FormatException('请选择已有的视频动作');
          source = File(old);
        }
        final path = source!.path;
        lines.add(
          '${action == "crop"
              ? "裁剪"
              : old == null
              ? "添加"
              : "更换"}「$label」',
        );
        if (isPortraitVideo(path)) {
          final info = await _platform.invokeMapMethod<String, dynamic>(
            'resourceThumbnail',
            {'path': path, 'startMs': pose.startMs},
          );
          final duration = info?['duration'] as int?;
          preview = info?['bytes'] as Uint8List?;
          if (duration == null || duration <= 0 || preview == null)
            throw const FormatException('无法读取视频');
          final end = pose.endMs ?? duration;
          if (end > duration || end - pose.startMs < min(100, duration))
            throw FormatException('视频长 $duration 毫秒，请调整起止时间');
          lines.add(
            '${pose.startMs / 1000} 秒至 ${end / 1000} 秒 · ${pose.zoom} 倍',
          );
        } else {
          if (!RegExp(r'\.(gif|png|webp)$').hasMatch(path))
            throw const FormatException('动态图片需要 GIF、WebP 或 4×4 PNG');
          final codec = await ui.instantiateImageCodec(
            await source.readAsBytes(),
            targetWidth: source.path.endsWith('.png') ? 1024 : 256,
            allowUpscaling: false,
          );
          try {
            final image = (await codec.getNextFrame()).image;
            try {
              preview = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!.buffer.asUint8List();
            } finally {
              image.dispose();
            }
          } finally {
            codec.dispose();
          }
        }
        break;
      default:
        throw const FormatException('不支持的形象操作');
    }
    if (mode != null) lines.add(mode == 'dynamic' ? '使用动态形象' : '使用静态形象');
    if (!_currentPortrait(session, request)) throw StateError('角色形象已变更');
    return PortraitChange._(
      request,
      target,
      preview,
      source,
      pose,
      lines.join('\n'),
    );
  }

  Future<DshJson> _applyPortrait(
    DshChat session,
    DshJson request, {
    PortraitChange? prepared,
  }) async {
    const conflict = {'status': 'conflict'};
    File? created;
    try {
      if (!_currentPortrait(session, request)) return conflict;
      final plan = prepared ?? await preparePortrait(session, request);
      if (!identical(plan.request, request)) return conflict;
      final original = plan.role;
      final draft = request['draft'] as DshJson;
      final action = draft['action'];
      final slot = draft['slot'] as String?;
      final mode =
          draft['mode'] as String? ??
          (action == 'avatar'
              ? 'static'
              : action == 'setClip'
              ? 'dynamic'
              : null);
      var next = original.copyWith(motion: mode);
      if (slot != null) {
        final clips = {...original.clips};
        final crops = {...original.clipCrops};
        final bindings = {...original.portraitBindings};
        if (action == 'removeClip') {
          clips.remove(slot);
          crops.remove(slot);
          bindings.removeWhere((_, v) => v == slot);
        } else {
          if (action == 'setClip') {
            final dir = await getApplicationSupportDirectory();
            final ext = plan.file!.path.split('.').last;
            created = File(
              '${dir.path}${Platform.pathSeparator}portrait-${DateTime.now().microsecondsSinceEpoch}.$ext',
            );
            await plan.file!.copy(created.path);
            clips[slot] = created.path;
          }
          if (isPortraitVideo(clips[slot]!)) {
            crops[slot] = plan.pose;
          } else {
            crops.remove(slot);
          }
        }
        next = next.copyWith(
          clips: Map.unmodifiable(clips),
          clipCrops: Map.unmodifiable(crops),
          portraitBindings: Map.unmodifiable(bindings),
          motion: clips.isEmpty ? 'static' : null,
        );
      }
      if (!_currentPortrait(session, request)) return conflict;
      final error = await saveRole(
        next,
        previousName: original.name,
        portraitPreview:
            slot != null &&
                (action == 'setClip' || action == 'crop') &&
                next.clips[slot] == portraitPoster(next)?.$1
            ? SynchronousFuture(plan.preview)
            : null,
        preserveDescription: true,
        photo: action == 'avatar' ? RolePhoto(plan.preview!) : null,
        cover: action == 'cover' ? RolePhoto(plan.preview!) : null,
      );
      if (error != null) return {'status': 'conflict', 'message': error};
      created = null;
      return {'status': 'applied', 'data': _portraitData(next)};
    } on FormatException catch (e) {
      return {'status': 'failed', 'message': e.message};
    } on StateError {
      return conflict;
    } catch (_) {
      return {'status': 'failed', 'message': '未能保存角色形象，请检查素材'};
    } finally {
      if (created != null) await discardPortraitClips([created.path]);
    }
  }
}
