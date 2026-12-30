part of 'interactive_cards.dart';

const _trialPacketAmount = '52.00';

Widget _cardSample(RichTemplate template, {VoidCallback? onTap}) {
  return switch ((template.id, template.customized)) {
    ('redpacket', false) => _RedPacketCard(
      title: template.example,
      onTap: onTap,
    ),
    _ => LibraryPress(
      onTap: onTap,
      child: Builder(
        builder: (context) {
          final c = LibraryColors(context, cards: true);
          return Container(
            width: 242,
            height: 94,
            padding: const EdgeInsets.all(14),
            decoration: c.panel(12),
            child: Row(
              spacing: 10,
              children: [
                LibraryIcon(LibraryGlyph.cards, size: 30, color: c.ink),
                Expanded(
                  child: Text(
                    template.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: c.text(15, FontWeight.w600),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  };
}

class _Showcase extends StatelessWidget {
  const _Showcase({
    required this.template,
    required this.preview,
    this.onEdit,
    this.onMenu,
    this.onToggle,
    this.onAdd,
    this.plazaAdded,
  });

  final RichTemplate template;
  final Widget preview;
  final VoidCallback? onEdit, onToggle, onAdd;
  final bool? plazaAdded;
  final ValueChanged<BuildContext>? onMenu;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    final management = onMenu != null;
    final active = !management || template.active;
    final stage = ColoredBox(
      color: c.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 26, 16, 22),
        child: Center(child: preview),
      ),
    );
    final duration = context.reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 260);
    return DecoratedBox(
      decoration: c.panel(22),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                AnimatedOpacity(
                  duration: duration,
                  opacity: active ? 1 : .46,
                  child: AnimatedScale(
                    duration: duration,
                    scale: active ? 1 : .98,
                    child: active
                        ? stage
                        : ColorFiltered(
                            colorFilter: const ColorFilter.matrix([
                              .33105,
                              .60775,
                              .0612,
                              0,
                              0,
                              .18105,
                              .75775,
                              .0612,
                              0,
                              0,
                              .18105,
                              .60775,
                              .2112,
                              0,
                              0,
                              0,
                              0,
                              0,
                              1,
                              0,
                            ]),
                            child: TickerMode(enabled: false, child: stage),
                          ),
                  ),
                ),
                if (management)
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: Builder(
                      builder: (anchor) => _CardMoreButton(
                        label: uiLabel(context, '{0}的选项', [template.name]),
                        onTap: () => onMenu!(anchor),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                spacing: 14,
                children: [
                  Expanded(
                    child: LibraryPress(
                      onTap: onEdit,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            template.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: c.text(
                              15,
                              FontWeight.w600,
                              active ? c.ink : c.muted,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            template.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: c.text(12, FontWeight.w400, c.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (management)
                    RelinkToggle(
                      '开关 ${template.name}',
                      value: template.active,
                      onTap: onToggle,
                    ),
                  if (plazaAdded case final added?)
                    LibraryPress(
                      onTap: onAdd,
                      scale: .93,
                      child: Container(
                        height: 31,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: added ? c.surface : c.ink,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          uiLabel(context, added ? '已添加' : '添加'),
                          style: c.text(
                            12.5,
                            FontWeight.w600,
                            added ? c.muted : c.card,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardMoreButton extends StatelessWidget {
  const _CardMoreButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    return Semantics(
      label: uiLabel(context, label),
      button: true,
      child: LibraryPress(
        onTap: onTap,
        scale: .86,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: controlSurface(c.dark),
            child: LibraryIcon(
              LibraryGlyph.morePill,
              size: 18,
              color: c.dark ? const Color(0xccf4f4f8) : c.soft,
            ),
          ),
        ),
      ),
    );
  }
}

class _RedPacketCard extends StatelessWidget {
  const _RedPacketCard({required this.title, this.claimed = false, this.onTap});

  final String title;
  final bool claimed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    return LibraryPress(
      onTap: onTap,
      child: Container(
        width: defaultRedPacketWidth.toDouble(),
        decoration: BoxDecoration(
          color: claimed
              ? (c.dark ? const Color(0xff8b6947) : const Color(0xfff6cfa1))
              : const Color(0xfffa9d3b),
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            if (claimed)
              const BoxShadow(
                color: Color(0x29b4783c),
                offset: Offset(0, 2),
                blurRadius: 8,
                spreadRadius: -3,
              )
            else
              const BoxShadow(
                color: Color(0x47eb761e),
                offset: Offset(0, 4),
                blurRadius: 14,
                spreadRadius: -4,
              ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
              child: Row(
                spacing: 11,
                children: [
                  _EnvelopeIcon(claimed: claimed),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: c.text(15, FontWeight.w600, Colors.white),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          uiLabel(context, claimed ? '已领取' : '领取红包'),
                          style: c.text(
                            11.5,
                            FontWeight.w400,
                            const Color(0xd6ffffff),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: c.dark ? const Color(0xeb1c1c22) : const Color(0xf0ffffff),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    uiLabel(context, '红包'),
                    style: c.text(11, FontWeight.w400, const Color(0xff8e8e96)),
                  ),
                  if (claimed)
                    Text(
                      '¥$_trialPacketAmount',
                      style: c.text(
                        11,
                        FontWeight.w400,
                        const Color(0xff8e8e96),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EnvelopeIcon extends StatelessWidget {
  const _EnvelopeIcon({required this.claimed});
  final bool claimed;

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: 38,
      height: 44,
      decoration: BoxDecoration(
        color: claimed ? const Color(0xffd97e73) : const Color(0xffe24e3e),
        borderRadius: BorderRadius.circular(5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x3da82a1a),
            offset: Offset(0, 2),
            blurRadius: 6,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -8,
            right: -8,
            top: -12,
            height: 27,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xffef5e4e),
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.elliptical(26, 12),
                ),
                border: Border.all(width: 1.2, color: const Color(0xfff7d488)),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xfff6d27b),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(dimension: 11),
              ),
            ),
          ),
        ],
      ),
    );
    return claimed ? Opacity(opacity: .85, child: icon) : icon;
  }
}

class _CardAvatar extends StatelessWidget {
  const _CardAvatar(this.chat, this.size, {this.radius});
  final ChatState chat;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) => ProviderView(
    provider: userProfileProvider(chat),
    builder: (_, profile) => RoleAvatar(
      name: profile.displayName,
      imageProvider: profile.image,
      size: size,
      radius: radius,
      showBorder: false,
    ),
  );
}

ChatRole? _trialPartner(ChatState chat) => chat.current == null
    ? chat.savedRole(chat.activeRole)
    : chat.role(chat.activeRole);

class _CardPartnerAvatar extends StatelessWidget {
  const _CardPartnerAvatar(this.chat, this.role, this.size, {this.radius});

  final ChatState chat;
  final ChatRole? role;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final partner = role;
    if (partner == null) {
      final c = LibraryColors(context, cards: true);
      return SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(radius ?? size / 2),
          ),
          child: Center(
            child: RpIcon('dock_characters', size: size * .66, color: c.muted),
          ),
        ),
      );
    }
    return RoleAvatar(
      name: partner.name,
      image: partner.image,
      photo: chat.rolePhoto(partner.name),
      size: size,
      radius: radius,
      showBorder: false,
    );
  }
}

class _CardLibraryTabs extends StatelessWidget {
  const _CardLibraryTabs({required this.tab, required this.change});
  final _LibraryTab tab;
  final ValueChanged<_LibraryTab> change;

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    final width = MediaQuery.textScalerOf(context).scale(15) * 3;
    final reduced = context.reducedMotion;
    return SizedBox(
      height: 43,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 20,
              top: 1,
              bottom: 8,
            ),
            child: Row(
              spacing: 24,
              children: [
                for (final (index, label) in const ['模板', '已安装'].indexed)
                  Semantics(
                    button: true,
                    selected: tab.index == index,
                    child: LibraryPress(
                      onTap: () => change(_LibraryTab.values[index]),
                      scale: .97,
                      child: SizedBox(
                        width: width,
                        height: 34,
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            style: DefaultTextStyle.of(context).style.merge(
                              c.text(
                                15,
                                tab.index == index
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                tab.index == index ? c.ink : c.muted,
                              ),
                            ),
                            child: Text(uiLabel(context, label), maxLines: 1, softWrap: false),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          AnimatedPositionedDirectional(
            duration: reduced
                ? Duration.zero
                : const Duration(milliseconds: 260),
            curve: const Cubic(.22, 1.15, .36, 1),
            bottom: 8,
            start: 20 + (width - 18) / 2 + (width + 24) * tab.index,
            child: IgnorePointer(
              child: Container(
                width: 18,
                height: 2.4,
                decoration: BoxDecoration(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
