import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        ValueNotifier,
        defaultTargetPlatform,
        kIsWeb,
        mapEquals;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart' hide MenuAnchor;

import 'relink_dialog.dart';
import 'state_providers.dart';
import 'app_info_menu.dart';
import 'companion_chrome.dart';
import 'beauty_settings.dart';
import 'chat_state.dart';
import 'app_language.dart';
import 'chat_model_picker.dart' show ChatModelCatalog;
import 'dsh_models.dart' show ModelJson;
import 'dsh_remote.dart';
import 'model_form_ui.dart'
    show ModelSheet, ModelSheetRow, showModelOverlay, chooseModelOption;
import 'font_settings.dart';
import 'design_widgets.dart';
import 'display_settings.dart';
import 'controls.dart';
import 'profile_settings.dart';
import 'reply_mode_segment.dart';

part 'android_settings.dart';
part 'auxiliary_settings.dart';
part 'service_settings.dart';

Color _menuBackground(BuildContext context) =>
    context.dark ? context.settings : const Color(0xffeeeeee);

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.chat, required this.version});
  final ChatState chat;
  final String version;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _menuBackground(context),
    body: SafeArea(
      child: Column(
        children: [
          SettingsTopBar('设置', trailing: AppInfoMenu(version)),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                _SettingsGroup([
                  _SettingsEntry(
                    '个人资料',
                    avatar: true,
                    leading: ProviderView(
                      provider: userProfileProvider(chat),
                      builder: (_, profile) => RoleAvatar(
                        name: profile.displayName,
                        imageProvider: profile.image,
                        size: 36,
                      ),
                    ),
                    onTap: () => _openSetting(
                      context,
                      '/settings/profile',
                      ProfileSettingsPage(chat),
                    ),
                  ),
                  _SettingsEntry(
                    '外观',
                    leading: const AppearanceGlyph(),
                    value: ProviderView(
                      provider: appearanceProvider(chat),
                      builder: (_, appearance) =>
                          Text(uiLabel(context, appearance.label)),
                    ),
                    onTap: () => _openSetting(
                      context,
                      '/settings/appearance',
                      _AppearanceSettings(chat),
                    ),
                  ),
                ]),
                const SizedBox(height: 24),
                _SettingsGroup([
                  _SettingsEntry(
                    '虚拟形象',
                    leading: const RpIcon('settings_avatar'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/portrait',
                      _PortraitSettings(chat),
                    ),
                  ),
                  _SettingsEntry(
                    '语言',
                    leading: const RpIcon('settings_language'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/language',
                      _LanguageSettings(chat),
                    ),
                  ),
                  _SettingsEntry(
                    '聊天显示',
                    leading: const RpIcon('settings_chat'),
                    onTap: () => openDisplaySettings(context, chat),
                  ),
                  _SettingsEntry(
                    '字体',
                    leading: const RpIcon('settings_font'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/fonts',
                      FontSettings(chat.fonts),
                    ),
                  ),
                  _SettingsEntry(
                    '美化',
                    leading: const RpIcon('settings_beauty'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/beauty',
                      BeautySettings(chat: chat),
                    ),
                  ),
                  _SettingsEntry(
                    '回复偏好',
                    leading: const RpIcon('settings_sliders'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/reply-preferences',
                      _ReplyPreferences(chat),
                    ),
                  ),
                  _SettingsEntry(
                    '辅助模型',
                    leading: const RpIcon('settings_auxiliary'),
                    onTap: () => _openSetting(
                      context,
                      '/settings/auxiliary-model',
                      _AuxiliarySettings(chat),
                    ),
                  ),
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.android)
                    for (final page in _AndroidPage.values)
                      _SettingsEntry(
                        page.title,
                        leading: RpIcon(page.icon),
                        onTap: () => _openSetting(
                          context,
                          '/settings/${page.name}',
                          _AndroidSettings(page),
                        ),
                      ),
                ]),
                if (chat.localDshEnabled) ...[
                  const SizedBox(height: 24),
                  _SettingsGroup([
                    _SettingsEntry(
                      '本机服务',
                      leading: companionIcon(
                        'phoneDevice',
                        24,
                        context.foreground,
                      ),
                      value: _ServiceStatus(chat),
                      onTap: () => _openService(context, chat),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android)
                      const _KeepAliveEntry(),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _LanguageSettings extends StatelessWidget {
  const _LanguageSettings(this.chat);
  final ChatState chat;

  Future<void> _select(BuildContext context, AppLanguage choice) async {
    Navigator.pop(context);
    if (chat.languageChanges.value == choice) return;
    try {
      await chat.setLanguage(choice);
    } on Exception {
      if (context.mounted) designNotice(context, '无法保存语言设置');
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = AppLanguage.of(context);
    return _SettingsDetail(
      '语言',
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final language in AppLanguage.values)
            Semantics(
              selected: current == language,
              child: ListTile(
                key: ValueKey(language),
                title: Text(language.label),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                trailing: current == language
                    ? companionIcon('check', 18, accent)
                    : null,
                onTap: () => _select(context, language),
              ),
            ),
        ],
      ),
    );
  }
}

class AppearanceGlyph extends StatelessWidget {
  const AppearanceGlyph({super.key, this.color, this.size = 24});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final reduced = context.reducedMotion;
    Widget glyph(String asset, bool visible, double hiddenTurns) =>
        AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: Duration(milliseconds: reduced ? 0 : 200),
          curve: Curves.ease,
          child: AnimatedRotation(
            turns: visible ? 0 : hiddenTurns,
            duration: Duration(milliseconds: reduced ? 0 : 280),
            curve: Curves.easeOutCubic,
            child: RpIcon(asset, size: size, color: color),
          ),
        );
    return Stack(
      alignment: Alignment.center,
      children: [glyph('sun', !dark, .25), glyph('moon', dark, -.25)],
    );
  }
}

Future<void> _openSetting(BuildContext context, String route, Widget page) =>
    Navigator.of(context).push(
      pageRoute<void>(
        context,
        (_) => page,
        settings: RouteSettings(name: route),
      ),
    );

class _SettingsEntry extends StatelessWidget {
  const _SettingsEntry(
    this.title, {
    required this.leading,
    required this.onTap,
    this.value,
    this.avatar = false,
  });

  final String title;
  final Widget leading;
  final Widget? value;
  final bool avatar;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: EdgeInsetsDirectional.fromSTEB(avatar ? 6 : 12, 8, 16, 8),
        child: Row(
          children: [
            leading,
            SizedBox(width: avatar ? 4 : 10),
            Expanded(
              child: Text(
                uiLabel(context, title),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w400,
                  color: context.foreground,
                ),
              ),
            ),
            if (value case final detail?)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .35,
                ),
                child: DefaultTextStyle.merge(
                  style: TextStyle(fontSize: 14, color: context.secondaryText),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: detail,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup(this.items);
  final List<Widget> items;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 2,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, item) in items.indexed)
        Material(
          color: context.panel,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(index == 0 ? 16 : 2),
            bottom: Radius.circular(index == items.length - 1 ? 16 : 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: item,
        ),
    ],
  );
}

class _SettingsDetail extends StatelessWidget {
  const _SettingsDetail(this.title, this.content);
  final String title;
  final Widget content;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.settings,
    body: SafeArea(
      child: Column(
        children: [
          SettingsTopBar(title),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Material(
                  color: context.panel,
                  borderRadius: BorderRadius.circular(22),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: content,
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

class _PortraitSettings extends StatelessWidget {
  const _PortraitSettings(this.chat);
  final ChatState chat;

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    '虚拟形象',
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(uiLabel(context, '尺寸'), style: TextStyle(fontSize: 15)),
        const SizedBox(height: 8),
        ProviderView(
          provider: portraitSizeProvider(chat),
          builder: (_, size) => Column(
            children: [
              for (final choice in portraitLabels.entries)
                Semantics(
                  selected: size == choice.key,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 46,
                    title: Text(
                      uiLabel(context, choice.value),
                      style: const TextStyle(fontSize: 15),
                    ),
                    trailing: size == choice.key
                        ? companionIcon('check', 18, accent)
                        : null,
                    onTap: () => chat.setPortraitSize(choice.key),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings(this.chat);
  final ChatState chat;

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    '外观',
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(uiLabel(context, '颜色模式'), style: TextStyle(fontSize: 15)),
        const SizedBox(height: 12),
        ProviderView(
          provider: appearanceProvider(chat),
          builder: (_, selected) => Row(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final choice in [
                Appearance.light,
                Appearance.dark,
                Appearance.system,
              ])
                Expanded(
                  child: _ThemeChoice(
                    choice,
                    selected == choice,
                    () => chat.setAppearance(choice),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ReplyPreferences extends StatelessWidget {
  const _ReplyPreferences(this.chat);
  final ChatState chat;

  @override
  Widget build(BuildContext context) => _SettingsDetail(
    '回复偏好',
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(uiLabel(context, '新角色默认回复模式'), style: TextStyle(fontSize: 15)),
        const SizedBox(height: 8),
        ProviderView(
          provider: defaultReplyModeProvider(chat),
          builder: (_, mode) =>
              ReplyModeSegment(mode: mode, onChanged: chat.setDefaultReplyMode),
        ),
      ],
    ),
  );
}

Future<void> openRelinkSettings(
  BuildContext context,
  ChatState chat,
  String version,
) => Navigator.of(context).push(
  pageRoute<void>(context, (_) => SettingsPage(chat: chat, version: version)),
);

class SettingsTopBar extends StatelessWidget {
  const SettingsTopBar(this.title, {super.key, this.onBack, this.trailing});

  final String title;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => DesignHeader(
    title: Semantics(
      header: true,
      child: Text(
        uiLabel(context, title),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    leading: RoundAction(
      'back',
      '返回',
      onBack ?? () => Navigator.maybePop(context),
      style: RoundStyle.floating,
      iconSize: 20,
    ),
    trailing: trailing,
    titleSize: 19,
    sidePadding: 12,
  );
}

class SettingsSection extends StatelessWidget {
  const SettingsSection(this.title, this.items, {super.key, this.rowRadius});
  final String title;
  final List<Widget> items;
  final double? rowRadius;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, bottom: 10),
        child: Semantics(
          header: true,
          child: Text(
            uiLabel(context, title),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: context.secondaryText,
            ),
          ),
        ),
      ),
      SettingsRows(items, rowRadius: rowRadius),
    ],
  );
}

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice(this.choice, this.selected, this.onTap);
  final Appearance choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(13);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Column(
          children: [
            SizedBox(
              height: 54,
              width: double.infinity,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: selected ? accent : context.outline,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: CustomPaint(painter: _ThemePreview(choice)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 7, bottom: 3),
              child: Text(
                uiLabel(context, choice.label),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: selected ? context.foreground : context.secondaryText,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemePreview extends CustomPainter {
  const _ThemePreview(this.choice);
  final Appearance choice;

  @override
  void paint(Canvas canvas, Size size) {
    void draw(bool dark) {
      final w = size.width;
      final h = size.height;
      final paint = Paint()
        ..color = dark ? RelinkDarkColors.background : const Color(0xfff7f7f7);
      canvas.drawRect(Offset.zero & size, paint);
      void shape(
        double x,
        double y,
        double width,
        double height,
        double corner,
        Color color,
      ) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * x, h * y, w * width, h * height),
            Radius.circular(h * corner),
          ),
          paint..color = color,
        );
      }

      final text = dark ? RelinkDarkColors.secondary : const Color(0xff767c88);
      shape(
        .12,
        .16,
        .66,
        .38,
        .12,
        dark ? RelinkDarkColors.panel : Colors.white,
      );
      shape(.20, .26, .42, .06, .035, text);
      shape(.20, .37, .26, .06, .035, text);
      shape(.54, .65, .34, .17, .12, dark ? const Color(0xff6c97ff) : accent);
    }

    draw(choice == Appearance.dark);
    if (choice == Appearance.system) {
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(size.width / 2, 0, size.width, size.height),
      );
      draw(true);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ThemePreview oldDelegate) => choice != oldDelegate.choice;
}
