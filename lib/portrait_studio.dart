part of 'chat.dart';

class _AvatarEditor extends StatefulWidget {
  const _AvatarEditor(this.stage);
  final _CompanionStage stage;
  @override
  State<_AvatarEditor> createState() => _AvatarEditorState();
}

class _AvatarEditorState extends State<_AvatarEditor> {
  static String slotTitle(String key) =>
      portraitBasics[key]?.$1 ?? portraitEmotions[key]?.$1 ?? key;
  ChatRole get role => widget.stage.role;
  late final clips = {...role.clips};
  late final crops = {...role.clipCrops};
  bool emotions = false;
  String basic = 'idle', emotion = 'happy';
  String get selected => emotions ? emotion : basic;
  final thumbnails = <(String, int), Future<Uint8List?>>{};
  RolePhoto? cover;
  bool changed = false;
  ImageProvider? get coverImage =>
      cover?.image ??
      (widget.stage.draft == null
              ? widget.stage.chat.roleCover(role.name).value
              : widget.stage.draft!.cover())
          ?.image ??
      (role.card == null ? null : AssetImage('assets/characters/${role.card}'));

  late int mode =
      (widget.stage.draft != null &&
              role.motion.isEmpty &&
              role.clips.isEmpty) ||
          role.motion == 'static' ||
          (role.motion.isEmpty &&
              (role.image != null || widget.stage.photo.value != null))
      ? 1
      : 0;
  RolePhoto? draft;
  final created = <File>[];
  bool busy = false;
  @override
  void dispose() {
    cover?.evict();
    draft?.evict();
    for (final f in created) {
      unawaited(_discardFile(f));
    }
    super.dispose();
  }

  Future<PortraitCrop?> _crop(String path, PortraitCrop initial) =>
      Navigator.of(context).push<PortraitCrop>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/role/video/crop'),
          builder: (_) => _PortraitVideoEditor(path, initial),
        ),
      );

  Future<void> _recrop(String slot, String path) async {
    if (busy) return;
    busy = true;
    try {
      final original = crops[slot] ?? fullPortrait;
      final next = await _crop(path, original);
      if (mounted && next != null && next != original) {
        setState(() {
          crops[slot] = next;
          changed = true;
        });
      }
    } finally {
      busy = false;
    }
  }

  Future<void> replace(String slot) async {
    if (busy) return;
    busy = true;
    File? file;
    try {
      if (slot == 'cover') {
        final bytes = await cropRoleCover(context, coverImage);
        if (bytes != null && mounted)
          setState(() {
            cover?.evict();
            cover = RolePhoto(bytes);
            changed = true;
          });
        return;
      }
      if (slot == 'static') {
        final bytes = await pickCroppedAvatar(
          context,
          routeName: '/role/avatar/crop',
        );
        if (bytes != null && mounted)
          setState(() {
            draft?.evict();
            draft = RolePhoto(bytes);
            changed = true;
          });
        return;
      }
      final source = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: uiLabel(context, '动态形象（PNG 为 4×4 精灵图）'),
            extensions: portraitClipExtensions,
            mimeTypes: portraitClipMimes,
          ),
        ],
      );
      if (source == null || !mounted) return;
      final ext = source.name.split('.').last.toLowerCase();
      if (!portraitClipExtensions.contains(ext))
        throw const FormatException();
      final folder = await getApplicationSupportDirectory();
      file = File(
        '${folder.path}/portrait-${DateTime.now().microsecondsSinceEpoch}.$ext',
      );
      await source.saveTo(file.path);
      PortraitCrop? crop;
      if (isPortraitVideo(file.path)) {
        if (!mounted) return;
        crop = await _crop(file.path, fullPortrait);
        if (crop == null) return;
      } else {
        final codec = await ui.instantiateImageCodec(await file.readAsBytes());
        codec.dispose();
      }
      if (!mounted) return;
      created.add(file);
      final path = file.path;
      setState(() {
        clips[slot] = path;
        if (crop != null) {
          crops[slot] = crop;
        } else {
          crops.remove(slot);
        }
        changed = true;
      });
      file = null;
    } catch (_) {
      if (mounted) designNotice(context, '无法读取形象文件');
    } finally {
      if (file != null) await _discardFile(file);
      busy = false;
    }
  }

  Future<void> save({String? prompt}) async {
    if (busy) return;
    busy = true;
    final keep = created.where((f) => clips.containsValue(f.path)).toList();
    final photo = draft;
    final savedCover = cover;
    cover = null;
    created.removeWhere(keep.contains);
    if (photo != null) draft = null;
    final next = role.copyWith(
      motion: mode == 1 ? 'static' : 'dynamic',
      clips: Map.unmodifiable(clips),
      clipCrops: Map.unmodifiable(crops),
    );
    final poster = portraitPoster(next);
    final error = await widget.stage.save(
      next,
      portraitPreview: poster == null
          ? null
          : thumbnails[(poster.$1, poster.$2.startMs)],
      photo: photo,
      cover: savedCover,
    );
    if (error != null) {
      if (mounted) {
        created.addAll(keep);
        draft = photo;
        cover = savedCover;
        designNotice(context, error);
      } else {
        photo?.evict();
        savedCover?.evict();
        for (final file in keep) {
          await _discardFile(file);
        }
      }
    } else {
      if (mounted && ModalRoute.isCurrentOf(context) == true)
        Navigator.pop(context, prompt);
    }
    busy = false;
  }

  Widget avatar(double size) => RoleAvatar(
    name: role.name,
    size: size,
    imageProvider: draft?.image ?? widget.stage.photo.value?.image,
    image: role.image,
    showBorder: false,
  );

  Widget pill(String icon, String text, VoidCallback tap, {String? label}) {
    final c = CompanionColors(context);
    return CompanionPress(
      label: uiOptional(context, label),
      tap: tap,
      child: Container(
        height: 36,
        width: text.isEmpty ? 36 : null,
        padding: EdgeInsets.symmetric(horizontal: text.isEmpty ? 0 : 11),
        decoration: c.ring(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 5,
          children: [
            companionIcon(icon, icon == 'bigWand' ? 17 : 15, c.fg),
            if (text.isNotEmpty)
              Text(
                uiLabel(context, text),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget preview(CompanionColors c, bool compact) {
    final photo = mode == 1;
    final slot = (emotions ? portraitEmotions : portraitBasics)[selected]!;
    final source = photo ? null : clips[selected];
    final size = compact ? 72.0 : 84.0;
    final portrait = ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: source == null
            ? avatar(size)
            : _MotionVideo(
                source: source,
                clip: selected,
                crop: crops[selected] ?? fullPortrait,
                fallback: avatar(size),
              ),
      ),
    );
    final showPreview =
        photo ||
        source != null ||
        draft != null ||
        widget.stage.photo.value != null ||
        role.image != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        children: [
          if (showPreview) ...[
            if (source != null && isPortraitVideo(source))
              CompanionPress(
                label: uiLabel(context, '裁剪视频'),
                tap: () => _recrop(selected, source),
                child: Stack(
                  children: [
                    portrait,
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: c.ring(),
                        child: Icon(Icons.crop_rounded, size: 16, color: c.fg),
                      ),
                    ),
                  ],
                ),
              )
            else
              portrait,
            const SizedBox(height: 8),
          ],
          Text(
            uiLabel(context, photo ? '静态形象' : slot.$1),
            style: TextStyle(
              color: c.fg,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            photo ? '用于聊天对话与消息列表' : slot.$2,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: c.muted),
          ),
          const SizedBox(height: 13),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              if (photo)
                pill(
                  'share',
                  '更换图片',
                  () => replace('static'),
                  label: uiLabel(context, '更换静态头像'),
                )
              else ...[
                pill(
                  'share',
                  source == null ? '导入素材' : '更换素材',
                  () => replace(selected),
                ),
                pill(
                  'bigWand',
                  source == null ? 'AI 生成此动作' : 'AI 重做',
                  () => make(selected),
                ),
                if (source != null)
                  pill(
                    'trash',
                    '',
                    () => setState(() {
                      clips.remove(selected);
                      crops.remove(selected);
                      changed = true;
                    }),
                    label: uiLabel(context, '移除素材'),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget category(bool isEmotion, CompanionColors c) {
    final slots = isEmotion ? portraitEmotions : portraitBasics;
    final count = slots.keys.where(clips.containsKey).length;
    final active = emotions == isEmotion;
    return CompanionPress(
      tap: () => setState(() => emotions = isEmotion),
      cue: TouchCue.segment,
      child: Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            spacing: 4,
            children: [
              Text(
                uiLabel(context, isEmotion ? '情绪' : '基础'),
                style: TextStyle(
                  color: active ? c.fg : c.muted,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 15,
                ),
              ),
              Text(
                '$count/' + slots.length.toString(),
                style: TextStyle(
                  color: active ? c.muted : c.subtle,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: 22,
            height: 2,
            decoration: BoxDecoration(
              color: active ? c.fg : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }

  Widget createTile(CompanionColors c) => CompanionPress(
    label: uiLabel(context, '新建动态形象动作'),
    tap: () => make(null, create: true),
    child: CustomPaint(
      painter: _PortraitOutline(c.line),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          companionIcon('plus', 22, c.muted),
          Text(
            uiLabel(context, '新建'),
            style: TextStyle(fontSize: 13, color: c.muted),
          ),
        ],
      ),
    ),
  );

  Widget tile(String key, CompanionColors c) {
    final source = clips[key];
    final crop = crops[key] ?? fullPortrait;
    final active = selected == key;
    final radius = BorderRadius.circular(19);
    final title = slotTitle(key);
    return CompanionPress(
      label: uiLabel(context, title),
      tap: () => setState(() {
        if (emotions) {
          emotion = key;
        } else {
          basic = key;
        }
      }),
      child: AnimatedScale(
        scale: active && source != null ? 1.04 : 1,
        duration: Duration(milliseconds: context.reducedMotion ? 0 : 180),
        curve: companionEase,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: c.surface,
            boxShadow: active && source != null ? c.pill : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: source == null
              ? CustomPaint(
                  painter: _PortraitOutline(active ? c.muted : c.line),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 5,
                    children: [
                      companionIcon(
                        emotions ? 'stickerSmile' : 'circleUser',
                        21,
                        c.subtle,
                      ),
                      Text(
                        uiLabel(context, title),
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                      Text(
                        uiLabel(context, '待添加'),
                        style: TextStyle(fontSize: 11, color: c.subtle),
                      ),
                    ],
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: active ? 1 : .74,
                      child: FutureBuilder<Uint8List?>(
                        key: ValueKey((source, crop.startMs)),
                        future: thumbnails.putIfAbsent((
                          source,
                          crop.startMs,
                        ), () => portraitThumbnail(source, crop.startMs)),
                        builder: (_, snap) {
                          final bytes = snap.data;
                          if (bytes == null)
                            return Center(
                              child: companionIcon('play', 19, c.muted),
                            );
                          return _portraitStill(source, crop, bytes);
                        },
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.center,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0x99000000)],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 9,
                      bottom: 8,
                      right: 6,
                      child: Text(
                        uiLabel(context, title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (active)
                      Positioned(
                        top: 7,
                        right: 7,
                        child: Container(
                          width: 25,
                          height: 25,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c.elevated,
                          ),
                          child: companionIcon('audio', 15, c.fg),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget coverRow(CompanionColors c) {
    final image = coverImage;
    return CompanionPress(
      tap: () => replace('cover'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          spacing: 12,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox.square(
                dimension: 42,
                child: image == null
                    ? Center(child: companionIcon('image', 23, c.muted))
                    : Image(image: image, fit: BoxFit.cover),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    uiLabel(context, '角色封面'),
                    style: TextStyle(
                      color: c.fg,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    uiLabel(context, '用于角色列表，独立裁剪'),
                    style: TextStyle(color: c.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Text(
              uiLabel(context, '更换'),
              style: TextStyle(color: c.muted, fontSize: 13),
            ),
            companionIcon('chevR', 13, c.muted),
          ],
        ),
      ),
    );
  }

  Widget guide(CompanionColors c) => CompanionPress(
    tap: () => make(null),
    scale: .98,
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        spacing: 11,
        children: [
          Container(
            height: 40,
            width: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(14),
            ),
            child: companionIcon('bigWand', 18, c.fg),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  uiLabel(context, mode == 1 ? '用这张头像制作动态形象' : '用一张图制作动态形象'),
                  style: TextStyle(
                    fontSize: 13.5,
                    color: c.fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  uiLabel(context, '在创造对话里批量制作'),
                  style: TextStyle(fontSize: 12, height: 1.45, color: c.muted),
                ),
              ],
            ),
          ),
          companionIcon('chevR', 14, c.muted),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final compact = MediaQuery.sizeOf(context).height < 700;
    final keys = (emotions ? portraitEmotions : portraitBasics).keys.toList();
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                height: 44,
                child: NavigationToolbar(
                  middleSpacing: 8,
                  trailing: const SizedBox(width: 44),
                  leading: SizedBox(
                    width: 44,
                    child: companionButton(
                      context,
                      'back',
                      '返回',
                      () => Navigator.maybePop(context),
                      size: 19,
                    ),
                  ),
                  middle: _segment(const ['动态形象', '静态形象'], mode, (i) {
                    if (i != mode && !busy) {
                      setState(() {
                        mode = i;
                        changed = true;
                      });
                    }
                  }),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 22),
                child: Column(
                  children: [
                    preview(c, compact),
                    SizedBox(height: compact ? 12 : 20),
                    if (mode == 0) ...[
                      Row(
                        spacing: 22,
                        children: [category(false, c), category(true, c)],
                      ),
                      const SizedBox(height: 12),
                      GridView.builder(
                        physics: const NeverScrollableScrollPhysics(),
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        itemCount: keys.length + 1,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisExtent: emotions
                              ? null
                              : compact
                              ? 88
                              : 112,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                        ),
                        itemBuilder: (_, i) =>
                            i == keys.length ? createTile(c) : tile(keys[i], c),
                      ),
                    ] else
                      companionGroup(context, [coverRow(c)]),
                    SizedBox(height: compact ? 12 : 20),
                    guide(c),
                  ],
                ),
              ),
            ),
            if (changed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: companionActions(context, '保存生效', save),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> make(String? key, {bool create = false}) async {
    if (busy) return;
    final spec = portraitBasics[key] ?? portraitEmotions[key];
    final prompt = create
        ? '帮我为这个角色新增一个动态形象${emotions ? '情绪' : '动作'}，先发一张自定义动作填空卡。'
        : spec == null
        ? '帮我制作一套动态形象，包含待机、运行中和常用情绪。先发待机动作填空卡。'
        : '帮我${clips.containsKey(key) ? '重做' : '制作'}这个角色的「${spec.$1}」动态形象，先发这个动作的填空卡。';
    if (!changed) {
      Navigator.pop(context, prompt);
      return;
    }
    await save(prompt: prompt);
  }
}

class _PortraitOutline extends CustomPainter {
  const _PortraitOutline(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.6),
          const Radius.circular(18.5),
        ),
      );
    final metric = path.computeMetrics().first;
    for (double i = 0; i < metric.length; i += 7) {
      canvas.drawPath(metric.extractPath(i, i + 4), paint);
    }
  }

  @override
  bool shouldRepaint(_PortraitOutline old) => old.color != color;
}

Future<void> _discardFile(File f) async {
  try {
    await f.delete();
  } on FileSystemException {}
}

Widget _portraitStill(String source, PortraitCrop crop, Uint8List bytes) {
  final alignment = Alignment(crop.x, crop.y);
  final image = Image.memory(
    bytes,
    fit: BoxFit.cover,
    alignment: alignment,
    gaplessPlayback: true,
  );
  if (isPortraitVideo(source)) {
    return Transform.scale(
      scale: crop.zoom,
      alignment: alignment,
      child: image,
    );
  }
  return source.endsWith('.png')
      ? FractionallySizedBox(
          widthFactor: 4,
          heightFactor: 4,
          alignment: Alignment.topLeft,
          child: image,
        )
      : image;
}
