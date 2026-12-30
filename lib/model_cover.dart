part of 'model_settings.dart';

class _ModelCover extends StatelessWidget {
  const _ModelCover(this.chat);
  final ChatState chat;

  @override
  Widget build(BuildContext context) {
    final edge = MediaQuery.paddingOf(context).top + 152;
    final background = context.lobbyBackground;
    final blank = BoxDecoration(
      gradient: LinearGradient(
        begin: const Alignment(-.85, -1),
        end: const Alignment(.62, 1),
        colors: context.dark
            ? const [Color(0xff242529), Color(0xff323338), Color(0xff1e1f22)]
            : const [Color(0xffe8ebf0), Color(0xfff4f5f7), Color(0xffdce0e6)],
      ),
    );
    return Stack(
      alignment: Alignment.topCenter,
      children: [
        SizedBox(
          width: double.infinity,
          height: edge + 12,
          child: RepaintBoundary(
            key: const ValueKey('model-cover-art'),
            child: ValueListenableBuilder(
              valueListenable: chat.modelCover,
              builder: (context, photo, _) => photo == null
                  ? DecoratedBox(decoration: blank)
                  : DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x99071021),
                            Color(0x70071021),
                            Color(0x00071021),
                          ],
                          stops: [0, .38, .78],
                        ),
                      ),
                      child: Image.memory(
                        photo,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            DecoratedBox(decoration: blank),
                      ),
                    ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: edge,
          bottom: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: background,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(12),
              ),
            ),
          ),
        ),
        _ModelContent(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, edge - 22, 16, 0),
            child: ProviderView(
              provider: userProfileProvider(chat),
              builder: (context, user) => Semantics(
                button: true,
                label: uiLabel(context, '编辑个人资料'),
                child: GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    pageRoute<void>(context, (_) => ProfileSettingsPage(chat)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 12,
                    children: [
                      Container(
                        key: const ValueKey('model-profile-avatar'),
                        width: 68,
                        height: 68,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: background,
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x20000000),
                              blurRadius: 18,
                              offset: Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: user.photo == null
                              ? ColoredBox(
                                  color: context.dark
                                      ? context.modelCard
                                      : const Color(0xfff1f2f4),
                                  child: Icon(
                                    Icons.person_outline_rounded,
                                    color: context.subtle,
                                    size: 29,
                                  ),
                                )
                              : Image.memory(user.photo!, fit: BoxFit.cover),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            user.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.18,
                              color: context.foreground,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 16,
          top: edge - 50,
          child: _ChangeCover(chat, () => context.size!.width / (edge + 12)),
        ),
      ],
    );
  }
}

class _ChangeCover extends StatefulWidget {
  const _ChangeCover(this.chat, this.aspectRatio);
  final ChatState chat;
  final double Function() aspectRatio;

  @override
  State<_ChangeCover> createState() => _ChangeCoverState();
}

class _ChangeCoverState extends State<_ChangeCover> {
  bool _busy = false;

  Future<void> _change() async {
    if (_busy) return;
    _busy = true;
    final chat = widget.chat;
    try {
      if (chat.modelCover.value != null) {
        final reset = await companionMenu<bool>(context, const [
          (false, 'image', '更换封面'),
          (true, 'undo', '恢复默认封面'),
        ]);
        if (!mounted || reset == null) return;
        if (reset) {
          await chat.saveModelCover(null);
          return;
        }
      }
      final image = await pickCroppedAvatar(
        context,
        routeName: '/models/cover/crop',
        coverAspectRatio: widget.aspectRatio(),
      );
      if (image != null && mounted) await chat.saveModelCover(image);
    } catch (_) {
      if (mounted) designNotice(context, '封面保存失败');
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      onTap: _change,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        height: 44,
        child: Center(
          child: ValueListenableBuilder(
            valueListenable: widget.chat.modelCover,
            builder: (context, photo, _) {
              final onPhoto = photo != null;
              final ink = onPhoto ? Colors.white : context.secondaryText;
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: onPhoto
                      ? const Color(0x800a1426)
                      : context.dark
                      ? const Color(0x14ffffff)
                      : const Color(0x99ffffff),
                  border: Border.all(
                    color: context.dark
                        ? const Color(0x22ffffff)
                        : const Color(0x88ffffff),
                    width: .7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(Icons.image_outlined, size: 14, color: ink),
                    Text(
                      uiLabel(context, '换封面'),
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: ink,
                        fontSize: 11,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}
