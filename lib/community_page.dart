import 'app_language.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'controls.dart';
import 'design_widgets.dart';
import 'lobby_tab.dart';

class CommunityPage extends StatelessWidget {
  const CommunityPage({
    super.key,
    required this.onDrawer,
    required this.dockHeight,
  });
  final VoidCallback onDrawer;
  final double dockHeight;

  static const _group = '1141997219';
  static const _card =
      'mqqapi://card/show_pslcard?src_type=internal&version=1&uin=$_group&card_type=group&source=qrcode';
  static const _invite = 'https://qm.qq.com/q/fKBy7ohHPy';

  Future<void> _join(BuildContext context) async {
    for (final url in [
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) _card,
      _invite,
    ]) {
      try {
        if (await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        ))
          return;
      } on PlatformException {
        // Some Android devices report a missing handler as a platform error.
      } on MissingPluginException {
        break;
      }
      if (!context.mounted) return;
    }
    if (context.mounted) designNotice(context, '无法打开链接，请复制群号到 QQ 搜索');
  }

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(const ClipboardData(text: _group));
      if (context.mounted) designNotice(context, '已复制群号');
    } on PlatformException {
      if (context.mounted) designNotice(context, '复制失败，请手动输入群号');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      LobbyHeader(
        LobbyTab.community.label,
        actions: const [],
        onDrawer: onDrawer,
      ),
      Expanded(
        child: Padding(
          padding: EdgeInsets.only(bottom: dockHeight),
          child: Align(
            alignment: const Alignment(0, -.16),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SvgPicture.asset(
                    'assets/icons/rp_community_invite.svg',
                    width: 164,
                    height: 96,
                    theme: SvgTheme(currentColor: context.lobbyBackground),
                    excludeFromSemantics: true,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    uiLabel(context, 'Relink 官方群'),
                    style: TextStyle(
                      color: context.foreground,
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.3,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _copy(context),
                    style: TextButton.styleFrom(
                      foregroundColor: context.secondaryText,
                      minimumSize: const Size(0, 44),
                      shape: const RoundedRectangleBorder(),
                    ),
                    child: Semantics(
                      label: uiLabel(context, '复制 QQ 群号 {0}', [_group]),
                      excludeSemantics: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 7,
                        children: [
                          Flexible(
                            child: Text(
                              uiLabel(context, '群号 {0}', [_group]),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                          RpIcon(
                            'copy',
                            size: 15,
                            color: context.secondaryText,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),
                  FilledButton(
                    onPressed: () => _join(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      shape: const RoundedRectangleBorder(),
                      minimumSize: const Size(192, 48),
                      textStyle: Theme.of(context).textTheme.labelLarge!
                          .copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    child: Text(uiLabel(context, '加入 QQ 群')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
