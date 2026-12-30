part of 'chat.dart';

class _CompanionProfile extends StatelessWidget {
  const _CompanionProfile({
    required this.stage,
    required this.motion,
    required this.tab,
    required this.stickerKey,
    required this.select,
  });
  final _CompanionStage stage;
  final Animation<double> motion;
  Widget reveal(Widget body, int delay) => AnimatedBuilder(
    animation: motion,
    child: body,
    builder: (_, child) {
      final elapsed = 415 * motion.value - delay;
      return Opacity(
        opacity: Curves.ease.transform((elapsed / 280).clamp(0, 1)),
        child: Transform.translate(
          offset: Offset(
            0,
            20 * (1 - companionEase.transform((elapsed / 360).clamp(0, 1))),
          ),
          child: child,
        ),
      );
    },
  );
  final int tab;
  final GlobalKey stickerKey;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final role = stage.role, chat = stage.chat;
    final speed = context.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    final draft = stage.draft;
    const draftTabs = [('heart', '角色设定', 21.0), ('audio', '声音', 22.0)];
    const allTabs = [
      ...draftTabs,
      ('monitor', '专属设备', 22.0),
      ('image', '聊天背景', 22.0),
      ('stickerSmile', '表情包', 22.0),
    ];
    final tabs = draft == null ? allTabs : draftTabs;
    final body = switch (tab) {
      0 => _PersonaCards(stage),
      1 => companionVoice(chat, role, stage.save),
      2 => _Devices(stage),
      3 => ChatBackgroundPicker(
        library: chat.backgrounds,
        scope: chat.chatBackgroundScope(role.name),
        cover: chat.roleCover(role.name),
        coverAsset: role.card,
        portrait: backgroundPortrait(role, chat.rolePhoto(role.name)),
        pick: chat.store.pickChatBackgrounds,
        inline: true,
      ),
      4 => RoleStickers(chat: chat, roleName: role.name, panelKey: stickerKey),
      _ => const SizedBox.shrink(),
    };
    const sides = EdgeInsets.symmetric(horizontal: 18);
    return Column(
      children: [
        reveal(
          Container(
            height: 56,
            margin: sides,
            padding: const EdgeInsets.all(6),
            decoration: c.ring(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedAlign(
                  duration: speed,
                  curve: companionEase,
                  alignment: Alignment(tab * 2 / (tabs.length - 1) - 1, 0),
                  child: FractionallySizedBox(
                    widthFactor: 1 / tabs.length,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (int i = 0; i < tabs.length; i++)
                      Expanded(
                        child: Semantics(
                          selected: i == tab,
                          child: CompanionPress(
                            cue: tab == i ? null : TouchCue.segment,
                            label: tabs[i].$2,
                            tap: () {
                              if (i != tab) select(i);
                            },
                            child: Center(
                              child: companionIcon(
                                tabs[i].$1,
                                tabs[i].$3,
                                i == tab ? c.fg : c.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          0,
        ),
        const SizedBox(height: 14),
        Expanded(
          child: reveal(
            AnimatedSwitcher(
              layoutBuilder: (current, old) => Stack(
                alignment: Alignment.topCenter,
                fit: StackFit.expand,
                children: [...old, ?current],
              ),
              duration: speed,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: a.drive(
                    Tween(begin: const Offset(0, .035), end: Offset.zero),
                  ),
                  child: child,
                ),
              ),
              child: tab == 1 || tab == 3 || tab == 4
                  ? KeyedSubtree(
                      key: ValueKey(tab),
                      child: tab == 1
                          ? Padding(padding: sides, child: body)
                          : body,
                    )
                  : SingleChildScrollView(
                      key: ValueKey(tab),
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 34),
                      child: body,
                    ),
            ),
            55,
          ),
        ),
      ],
    );
  }
}

// Four swatches per fabric, from shadow through highlight to reflected light.
typedef _Fabric = (int, int, int, int);
typedef _Pair = (_Fabric, _Fabric);

const _fabrics = <_Pair>[
  // 青花瓷蓝 / 蓝绿
  (
    (0x1a2a4a, 0x406094, 0xa6c6e8, 0x6c86b0),
    (0x123044, 0x2e6c86, 0x92ceda, 0x4c76b2),
  ),
  // 玫瑰铜 / 暮紫
  (
    (0x4e3436, 0x94665c, 0xe0ae98, 0x6e6072),
    (0x181054, 0x52229c, 0xb066e8, 0x3a76e0),
  ),
  // 陶粉 / 雾蓝
  (
    (0x66484c, 0xae807e, 0xeac4bc, 0x8e7e92),
    (0x36406a, 0x707eb8, 0xc2ccf0, 0x947cbc),
  ),
  // 孔雀绿 / 香槟金
  (
    (0x0b3537, 0x1f6967, 0x97cbc1, 0x477888),
    (0x4a362a, 0x9c724e, 0xe8c492, 0x7a564a),
  ),
  // 酒红 / 豆沙粉
  (
    (0x3e1428, 0x85304e, 0xe2929b, 0x883f65),
    (0x653c4e, 0xa06271, 0xeab9b3, 0x996d85),
  ),
  // 鼠尾草绿 / 暖棕
  (
    (0x2e4a46, 0x628e86, 0xb6d8ce, 0x7c9ca8),
    (0x362e3e, 0x7c6662, 0xdac094, 0x586a90),
  ),
];

class _PersonaCards extends StatefulWidget {
  const _PersonaCards(this.stage);
  final _CompanionStage stage;

  @override
  State<_PersonaCards> createState() => _PersonaCardsState();
}

class _PersonaCardsState extends State<_PersonaCards>
    with SingleTickerProviderStateMixin {
  // Draw once per visit. Rebuilding a profile or returning from the editor
  // keeps the same pair. No preferences or changes to the role are needed.
  static final _last = Expando<int>();
  static final _random = math.Random();
  static int _pick(ChatState chat) {
    final last = _last[chat];
    var index = 0;
    if (last != null) {
      index = _random.nextInt(_fabrics.length - 1);
      if (index >= last) index++;
    }
    _last[chat] = index;
    return index;
  }

  late final index = _pick(widget.stage.chat);
  late final fabric = _fabrics[index];
  // The shader's four oscillators meet again at t = 40π (0.55 units/s).
  late final time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 228479),
  );
  final ready = ValueNotifier(false);
  late final persona = _Silk(time, ready, fabric.$1, .4);
  late final memory = _Silk(time, ready, fabric.$2, 2.3);

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/persona_silk.frag',
      );
      if (!mounted) return;
      persona.load(program);
      memory.load(program);
      ready.value = true;
      _syncMotion();
    } catch (error) {
      debugPrint('Persona silk shader: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  void _syncMotion() {
    if (context.reducedMotion || !ready.value) {
      time.stop();
    } else if (!time.isAnimating) {
      time.repeat();
    }
  }

  @override
  void dispose() {
    time.dispose();
    ready.dispose();
    persona.dispose();
    memory.dispose();
    super.dispose();
  }

  void open(CompanionDocument kind) {
    final stage = widget.stage;
    final role = stage.role;
    final draft = stage.draft;
    openCompanionDocument(
      context,
      stage.chat,
      role,
      kind: kind,
      saveDraft: draft == null
          ? null
          : (value) => draft.save(
              kind == CompanionDocument.opening
                  ? role.copyWith(opening: value)
                  : role.copyWith(description: value),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    final stage = widget.stage;
    final role = stage.role, chat = stage.chat;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CompanionPress(
          tap: () => open(CompanionDocument.opening),
          scale: .985,
          child: Container(
            height: 54,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                companionIcon('pencil', 16, c.fg),
                Text(
                  uiLabel(context, '开场白'),
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          key: ValueKey('silk-pair-$index'),
          spacing: 12,
          children: [
            Expanded(
              child: _SilkCard(
                silk: persona,
                date: role.personaEdited,
                excerpt: role.description,
                tap: () => open(CompanionDocument.persona),
              ),
            ),
            Expanded(
              child: stage.draft == null
                  ? _MemoryCard(
                      chat,
                      role,
                      memory,
                      key: ValueKey((role.name, chat.dshConnection)),
                    )
                  : _SilkCard(silk: memory, isMemory: true),
            ),
          ],
        ),
      ],
    );
  }
}

class _MemoryCard extends StatefulWidget {
  const _MemoryCard(this.chat, this.role, this.silk, {super.key});
  final ChatState chat;
  final ChatRole role;
  final _Silk silk;
  @override
  State<_MemoryCard> createState() => _MemoryCardState();
}

class _MemoryCardState extends State<_MemoryCard> {
  late var summary = readSummary();

  Future<({DateTime? date, int count})?> readSummary() async {
    final chat = widget.chat;
    final connection = chat.dshConnection;
    if (connection == null) return null;
    final data = await connection.memoryCore(chat.roleIdFor(widget.role.name));
    return (
      date: DateTime.tryParse(data['savedAt'] as String? ?? ''),
      count: (data['entries'] as List?)?.length ?? 0,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: summary,
    builder: (_, snapshot) {
      final count = snapshot.data?.count ?? 0;
      return _SilkCard(
        silk: widget.silk,
        isMemory: true,
        date: snapshot.data?.date ?? widget.role.personaEdited,
        tap: () async {
          await openMemoryFiles(context, widget.chat, widget.role);
          if (mounted) setState(() => summary = readSummary());
        },
        excerpt: count == 0 ? '' : '$count 条长期记忆',
      );
    },
  );
}

class _SilkCard extends StatelessWidget {
  const _SilkCard({
    required this.silk,
    this.isMemory = false,
    this.date,
    this.excerpt = '',
    this.tap,
  });

  final _Silk silk;
  final bool isMemory;
  final DateTime? date;
  final String excerpt;
  final VoidCallback? tap;

  @override
  Widget build(BuildContext context) {
    final edited = date?.toLocal();
    final text = excerpt.trim().characters.take(100).toString();
    const radius = BorderRadius.all(Radius.circular(26));
    const body = TextStyle(
      fontSize: 12.5,
      height: 1.5,
      color: Color(0xccffffff),
    );
    final card = AspectRatio(
      aspectRatio: .96,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Color(0x19121622),
              offset: Offset(0, 10),
              blurRadius: 28,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  key: ValueKey(isMemory ? 'memory-silk' : 'persona-silk'),
                  painter: silk,
                ),
              ),
              if (text.isEmpty)
                Center(
                  child: Text(
                    uiLabel(context, isMemory ? 'TA 记得的你...' : '你心里的 TA...'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 17, 16, 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      uiLabel(context, isMemory ? '记忆' : '人设'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17.5,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.26,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: text.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              text,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: body,
                            ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: edited == null
                              ? const SizedBox.shrink()
                              : Text(
                                  '${edited.year}/${edited.month}/${edited.day}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: .12,
                                    color: Color(0xb8ffffff),
                                  ),
                                ),
                        ),
                        companionIcon(
                          isMemory ? 'memoryBook' : 'personaBadge',
                          isMemory ? 20 : 21,
                          const Color(0xe6ffffff),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final tap = this.tap;
    return tap == null
        ? card
        : CompanionPress(tap: tap, scale: .98, duration: 240, child: card);
  }
}

class _Silk extends CustomPainter {
  _Silk(this.time, ValueNotifier<bool> ready, this.fabric, this.seed)
    : super(repaint: Listenable.merge([time, ready]));

  final Animation<double> time;
  final _Fabric fabric;
  final double seed;
  late final brush = Paint()..color = Color(0xff000000 | fabric.$2);
  ui.FragmentShader? shader;
  Size? dimensions;

  void load(ui.FragmentProgram program) {
    final effect = program.fragmentShader()..setFloat(3, seed);
    var slot = 4;
    for (final rgb in [fabric.$1, fabric.$2, fabric.$3, fabric.$4]) {
      effect
        ..setFloat(slot++, (rgb >> 16) / 255)
        ..setFloat(slot++, ((rgb >> 8) & 255) / 255)
        ..setFloat(slot++, (rgb & 255) / 255);
    }
    brush.shader = shader = effect;
  }

  void dispose() => shader?.dispose();

  @override
  void paint(Canvas canvas, Size size) {
    // Only time changes per frame. Keep palette, shader, text and the
    // memory request off the ticker (see "profile card animation").
    final effect = shader;
    if (effect != null) {
      if (size != dimensions) {
        dimensions = size;
        effect
          ..setFloat(0, 1 / size.width)
          ..setFloat(1, 1 / size.height);
      }
      effect.setFloat(2, time.value * 40 * math.pi);
    }
    canvas.drawRect(Offset.zero & size, brush);
  }

  @override
  bool shouldRepaint(_Silk old) => old != this;
}
