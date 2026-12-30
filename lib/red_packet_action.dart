import 'app_language.dart';
import 'dart:math' as math;

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'library_chrome.dart';
import 'library_icons.dart';

Future<bool> showRedPacketEnvelope(
  BuildContext context, {
  required String senderName,
  required Widget senderAvatar,
  required String blessing,
}) async =>
    (await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: const Color(0x70000000),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: context.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 300),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: .88, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      pageBuilder: (context, _, _) => Material(
        type: MaterialType.transparency,
        child: _PacketEnvelope(
          senderName: senderName,
          senderAvatar: senderAvatar,
          title: blessing,
        ),
      ),
    )) ==
    true;

Future<void> showRedPacketReceipt(
  BuildContext context, {
  required String senderName,
  required Widget senderAvatar,
  required Widget recipientAvatar,
  required String blessing,
  required String? amount,
  required DateTime? receivedAt,
}) => Navigator.of(context).push(
  libraryRoute<void>(
    context,
    (_) => _PacketReceipt(
      senderName: senderName,
      senderAvatar: senderAvatar,
      recipientAvatar: recipientAvatar,
      blessing: blessing,
      amount: amount,
      receivedAt: receivedAt,
    ),
    fromBottom: true,
  ),
);

class _PacketReceipt extends StatelessWidget {
  const _PacketReceipt({
    required this.senderName,
    required this.senderAvatar,
    required this.recipientAvatar,
    required this.amount,
    required this.blessing,
    required this.receivedAt,
  });

  final String senderName;
  final Widget senderAvatar, recipientAvatar;
  final String blessing;
  final String? amount;
  final DateTime? receivedAt;

  static const _headerInk = Color(0xfffce2b3);
  static const _gold = Color(0xffc99848);

  @override
  Widget build(BuildContext context) {
    final c = LibraryColors(context, cards: true);
    final padding = MediaQuery.paddingOf(context);
    final headerOffset = math.max(46.0, padding.top);
    final time = receivedAt == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(receivedAt!),
            alwaysUse24HourFormat: true,
          );
    final numberStyle = c
        .text(48, FontWeight.w600, _gold)
        .copyWith(
          height: 1,
          letterSpacing: -.96,
          fontFeatures: const [FontFeature.tabularFigures()],
        );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (c.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
          ),
      child: Scaffold(
        backgroundColor: c.card,
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: headerOffset + 92,
                  padding: EdgeInsets.fromLTRB(12, headerOffset, 12, 0),
                  decoration: BoxDecoration(
                    color: const Color(0xffd9493b),
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.elliptical(
                        (MediaQuery.sizeOf(context).width -
                                padding.horizontal) /
                            2,
                        34,
                      ),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LibraryIconButton(
                        LibraryGlyph.back,
                        '返回',
                        color: _headerInk,
                        onTap: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 11),
                          child: Semantics(
                            header: true,
                            child: Text(
                              uiLabel(context, '红包详情'),
                              textAlign: TextAlign.center,
                              style: c.text(15.5, FontWeight.w600, _headerInk),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 44),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 8,
                        children: [
                          senderAvatar,
                          Flexible(
                            child: Text(
                              uiLabel(context, '{0}的红包', [senderName]),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: c.text(16.5, FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        blessing,
                        textAlign: TextAlign.center,
                        style: c.text(13, FontWeight.w400, c.muted),
                      ),
                      const SizedBox(height: 22),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: amount ?? '金额未记录',
                              style: amount == null
                                  ? c.text(23, FontWeight.w600, _gold)
                                  : null,
                            ),
                            if (amount != null)
                              TextSpan(
                                text: ' 元',
                                style: c.text(15, FontWeight.w500, _gold),
                              ),
                          ],
                        ),
                        textAlign: TextAlign.center,
                        style: numberStyle,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 2,
                        children: [
                          Text(
                            uiLabel(context, '已存入零钱'),
                            style: c.text(13, FontWeight.w400, _gold),
                          ),
                          const LibraryIcon(
                            LibraryGlyph.chev,
                            size: 13,
                            color: _gold,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                ColoredBox(color: c.page, child: const SizedBox(height: 8)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                  child: Text(
                    uiLabel(context, '已领取 1/1 个'),
                    style: c.text(12, FontWeight.w400, c.muted),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: c.line, width: .5),
                    ),
                  ),
                  child: Row(
                    spacing: 11,
                    children: [
                      recipientAvatar,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text(uiLabel(context, '我'), style: c.text(14.5, FontWeight.w600)),
                            if (time != null)
                              Text(
                                time,
                                style: c.text(11.5, FontWeight.w400, c.muted),
                              ),
                          ],
                        ),
                      ),
                      if (amount != null)
                        Text(uiLabel(context, '{0}元', [amount]), style: c.text(15, FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PacketEnvelope extends StatefulWidget {
  const _PacketEnvelope({
    required this.senderName,
    required this.senderAvatar,
    required this.title,
  });
  final String senderName;
  final Widget senderAvatar;
  final String title;
  @override
  State<_PacketEnvelope> createState() => _PacketEnvelopeState();
}

class _PacketEnvelopeState extends State<_PacketEnvelope>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    if (!context.reducedMotion) {
      setState(() => _opening = true);
      try {
        await _spin.forward().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true)
      Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 298,
              height: 416,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xffdd4f3f), Color(0xffcd3c30)],
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x6b000000),
                    offset: Offset(0, 28),
                    blurRadius: 64,
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 380),
                    curve: const Cubic(.22, 1, .36, 1),
                    top: _opening ? -52 : -18,
                    left: -60,
                    right: -60,
                    height: 316,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xffe55644), Color(0xffd74336)],
                        ),
                        borderRadius: const BorderRadius.vertical(
                          bottom: Radius.elliptical(210, 120),
                        ),
                        border: Border.all(color: const Color(0x6bf6d186)),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 46,
                    left: 24,
                    right: 24,
                    child: Column(
                      spacing: 14,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 8,
                          children: [
                            widget.senderAvatar,
                            Flexible(
                              child: Text(
                                uiLabel(context, '{0}发出的红包', [widget.senderName]),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xfffce2b3),
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                            color: Color(0xfffce2b3),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 256,
                    child: AnimatedBuilder(
                      animation: _spin,
                      builder: (_, child) => Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..rotateY(_spin.value * math.pi * 2),
                        child: child,
                      ),
                      child: Semantics(
                        label: uiLabel(context, '拆开红包'),
                        button: true,
                        excludeSemantics: true,
                        enabled: !_opening,
                        onTap: _opening ? null : _open,
                        child: LibraryPress(
                          onTap: _opening ? null : _open,
                          scale: .93,
                          child: Container(
                            width: 80,
                            height: 80,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0x8cfff5d6),
                                width: 2,
                              ),
                              gradient: const RadialGradient(
                                center: Alignment(-.3, -.44),
                                colors: [
                                  Color(0xfffce4a8),
                                  Color(0xffecc374),
                                  Color(0xffd49e42),
                                ],
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x5970140e),
                                  blurRadius: 24,
                                  offset: Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Text(
                              uiLabel(context, '開'),
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w600,
                                color: Color(0xff3e2712),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            LibraryIconButton(
              LibraryGlyph.close,
              '关闭红包',
              extent: 36,
              color: Colors.white,
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    ),
  );
}
