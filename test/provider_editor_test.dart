import 'dart:async';
import 'package:relink/user_profile.dart';

import 'package:relink/chat_state.dart';
import 'package:relink/plugin_web_surface.dart';
import 'package:relink/controls.dart' show RpIcon, HeaderSaveButton, accent;
import 'package:relink/design_widgets.dart';
import 'package:relink/dsh_models.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/model_form_ui.dart';
import 'package:relink/media_form.dart';
import 'package:relink/model_account_cards.dart';
import 'package:relink/model_identity.dart';
import 'package:relink/model_key_card.dart';
import 'package:relink/rich_message.dart';
import 'package:relink/model_providers.dart';
import 'package:relink/model_service_picker.dart' show ServiceIcon;
import 'package:relink/model_settings.dart';
import 'package:relink/provider_editor.dart';
import 'package:relink/relink_dialog.dart';
import 'package:relink/settings.dart';
import 'package:relink/voice_output.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/rendering.dart'
    show RenderSliver, debugPrintLayouts, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderContainer, ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'credential_input_checks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await MediaCatalog.load('voice', 'minimax');
  });
  testWidgets('plugin chat key card saves to the registered provider', (
    tester,
  ) async {
    final host = _CustomProviderRemote(plugin: true);
    final message = RichMessage.read({
      'type': 'model-key',
      'id': 'abc123abc123',
      'kind': 'chat',
      'title': '离线对话',
      'provider': 'relink-story',
      'baseURL': 'https://studio.invalid/talk',
      'model': 'test-model',
    })!;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ModelKeyCard(
                message: message,
                remote: host,
                output: null,
                style: const TextStyle(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('填写密钥'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'offline');
    await tester.pumpAndSettle();
    expectOrdinaryKeyInput(tester, find.byType(TextField), 'offline');
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(host.savedPath, ['providers', 'relink-story']);
    expect(host.writtenCredential, 'RELINK_STORY_API_KEY');
    expect(host.savedProfile, {
      'displayName': '离线对话',
      'baseURL': 'https://studio.invalid/talk',
    });
    expect(find.text('已添加'), findsOneWidget);
  });

  testWidgets(
    'plugin chat platform uses its own endpoint and model directory',
    (tester) async {
      _reduceModelMotion(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 890);
      addTearDown(tester.view.reset);
      final remote = _CustomProviderRemote(plugin: true);
      final chat = _ConnectedChat(remote);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap(find.text('离线对话'));
      expect(find.text('插件协议'), findsOneWidget);
      expect(find.text('添加模型', skipOffstage: false), findsNothing);
      final inputs = find.descendant(
        of: find.byType(ProviderEditor),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(inputs.at(1)).readOnly, isTrue);
      await tester.enterText(inputs.first, '故事助手');
      await tester.enterText(inputs.at(2), 'test-key');
      await tap(find.widgetWithText(TextButton, '保存'));
      expect(remote.savedPath, ['providers', 'relink-story']);
      expect(remote.writtenCredential, 'RELINK_STORY_API_KEY');
      expect(remote.savedProfile, {
        'displayName': '故事助手',
        'baseURL': 'https://studio.invalid/talk',
      });
      expect(remote.discoveryId, isNull);
      expect(find.text('故事助手'), findsOneWidget);
      await tap(find.text('故事助手'));
      expect(find.text('test-model', skipOffstage: false), findsWidgets);
      final read = find.text('读取模型', skipOffstage: false);
      await tester.ensureVisible(read);
      await tester.pumpAndSettle();
      await tester.tap(read);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(remote.discoveryId, 'relink-story');
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'image draft appears in Models and saving refreshes just image services',
    (tester) async {
      _reduceModelMotion(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 890);
      addTearDown(tester.view.reset);
      final remote = _ServiceDirectoryRemote()
        ..imageProfiles = [
          {
            'id': 'image.example',
            'provider': 'openai-compatible',
            'hasPage': true,
            'revision': '1',
            'label': '本地样例',
            'baseURL': 'https://example.invalid/v1',
            'model': 'offline',
            'pending': true,
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('offline · 未填密钥'), findsOneWidget);
      final chatReads = remote.catalogReads;
      await tester.ensureVisible(find.text('本地样例'));
      await tester.tap(find.text('本地样例'));
      await tester.pumpAndSettle();
      final web = tester.widget<PluginWebSurface>(
        find.byType(PluginWebSurface),
      );
      expect(await web.document, contains('AI 页面'));
      expect(remote.pageReads, 1);
      expect(find.byKey(const ValueKey('image-apiKey')), findsNothing);
      expect(await web.onRequest('ready', {}), isNot(contains('apiKey')));
      await expectLater(web.onRequest('save', {}), throwsUnsupportedError);
      for (final bottom in [100.0, 160.0, 220.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
        expect(
          tester.widget<PluginWebSurface>(find.byType(PluginWebSurface)),
          same(web),
        );
      }
      final back = web.onRequest('review', {'steps': '25'});
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await back, false);
      expect(
        tester.widget<PluginWebSurface>(find.byType(PluginWebSurface)),
        same(web),
      );
      expect(remote.pageReads, 1);
      final saving = web.onRequest('review', {
        'steps': '28',
        'id': 'bad',
        'apiKey': 'ignore',
      });
      await tester.pumpAndSettle();
      expect(find.text('确认生图服务'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('image-apiKey')),
        'local-test-only',
      );
      await tester.pump();
      expectOrdinaryKeyInput(
        tester,
        find.byKey(const ValueKey('image-apiKey')),
        'local-test-only',
      );
      await tester.pumpAndSettle();
      expect(remote.imageReads, 1);
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('offline'), findsOneWidget);
      expect(await saving, true);
      expect(remote.imageProfiles.single['steps'], 28);
      expect(remote.imageProfiles.single['id'], 'image.example');
      expect(remote.imageReads, 2);
      expect(remote.catalogReads, chatReads);
    },
  );

  testWidgets(
    'video service saves from a preset and newest keeps creation order',
    (tester) async {
      _reduceModelMotion(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final remote = _ServiceDirectoryRemote()
        ..hasDeepSeekKey = true
        ..imageProfiles = [
          {
            'id': 'image.test',
            'label': 'Art',
            'model': 'art-test',
            'createdAt': 200,
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      final voice = VoiceOutputProfile(
        name: 'Voice',
        protocol: VoiceProtocol.elevenlabs,
        base: VoiceProtocol.elevenlabs.base,
        model: 'voice-test',
        voice: '',
        createdAt: 100,
      );
      await chat.voiceOutput.configure(VoiceOutputSettings([voice], voice.id));
      expect(
        VoiceOutputSettings.restore(
          chat.voiceOutput.settings.value.encoded,
        ).profiles.single.createdAt,
        100,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.bySemanticsLabel('添加服务'));
      await tap(find.text('视频模型'));
      expect(find.text('AI 辅助接入'), findsNothing);
      await tap(find.text('火山方舟'));
      expect(find.byType(PluginWebSurface), findsNothing);
      expect(find.text('doubao-seedance-2-0-260128'), findsOneWidget);
      expect(find.text('ark.cn-beijing.volces.com'), findsOneWidget);
      await tap(find.text('接口地址'));
      expect(
        find.text(
          'https://ark.cn-beijing.volces.com/api/v3',
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tap(find.text('接口地址'));
      await tester.enterText(find.byKey(const ValueKey('media-label')), 'Film');
      await tap(find.text('保存'));
      expect(remote.videoProfiles, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('video-apiKey')),
        'test-only',
      );
      await tester.pump();
      expectOrdinaryKeyInput(
        tester,
        find.byKey(const ValueKey('video-apiKey')),
        'test-only',
      );
      await tap(find.text('保存'));
      expect(remote.videoProfiles.single['provider'], 'bytedance');
      expect(find.text('4 项'), findsOneWidget);
      expect(find.text('doubao-seedance-2-0-260128'), findsOneWidget);
      await tap(find.text('排序'));
      expect(find.text('类别'), findsNothing);
      await tap(find.text('最近新建'));
      double top(String label) => tester.getTopLeft(find.text(label)).dy;
      expect(top('Film'), lessThan(top('Art')));
      expect(top('Art'), lessThan(top('Voice')));
      expect(top('Voice'), lessThan(top('deepseek-flash')));
      await tap(find.text('Film'));
      await tester.enterText(
        find.byKey(const ValueKey('media-label')),
        'Film 2',
      );
      await tap(find.text('保存'));
      expect(find.text('Film 2'), findsOneWidget);
      await tap(find.byTooltip('更多').first);
      await tap(find.text('删除'));
      await tap(find.text('删除'));
      expect(remote.videoProfiles, isEmpty);
      expect(find.text('3 项'), findsOneWidget);
      expect(
        (remote.directoryReads, remote.catalogReads, remote.imageReads),
        (1, 1, 4),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'the Models service picker offers a custom connection only for chat',
    (tester) async {
      _reduceModelMotion(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(376, 780);
      addTearDown(tester.view.reset);
      final remote = _ServiceDirectoryRemote();
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek'), findsOneWidget);
      expect(find.text('待设置密钥'), findsNothing);
      expect(find.text('添加对话、语音或生图服务'), findsNothing);
      expect(find.text('0 项'), findsOneWidget);
      expect(find.text('添加聊天服务'), findsNothing);
      expect(find.text('添加语音配音服务'), findsNothing);
      expect(find.text('添加画图生图服务'), findsNothing);
      await tester.tap(find.bySemanticsLabel('添加服务'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('添加服务')).dx, closeTo(188, 1));
      expect(find.textContaining('角色对话、思考'), findsNothing);
      expect(find.textContaining('角色发语音条'), findsNothing);
      expect(find.textContaining('角色立绘'), findsNothing);
      expect(find.text('视频模型'), findsOneWidget);
      expect(find.textContaining('动态立绘'), findsNothing);
      final chatRow = find.text('通用模型');
      final voiceRow = find.text('语音模型');
      final imageRow = find.text('绘图模型');
      expect(
        tester.getCenter(chatRow).dy,
        lessThan(tester.getCenter(voiceRow).dy),
      );
      expect(
        tester.getCenter(voiceRow).dy,
        lessThan(tester.getCenter(imageRow).dy),
      );
      expect(
        tester.getCenter(find.text('视频模型')).dy - tester.getCenter(imageRow).dy,
        56,
      );
      await tester.tap(chatRow);
      await tester.pumpAndSettle();
      final custom = find.text('连接中转站 / 自定义接口');
      final popular = find.text('常用平台');
      final more = find.text('更多内置平台');
      expect(
        tester.getTopLeft(custom).dy,
        lessThan(tester.getTopLeft(popular).dy),
      );
      expect(find.text('OpenRouter'), findsNothing);
      await tester.tap(more);
      await tester.pumpAndSettle();
      Finder row(Finder label) =>
          find.ancestor(of: label, matching: find.byType(InkWell)).first;
      final headingBounds = tester.getRect(row(more));
      final firstBounds = tester.getRect(row(find.text('OpenRouter')));
      expect(firstBounds.left, headingBounds.left);
      expect(firstBounds.right, headingBounds.right);
      expect(firstBounds.top - headingBounds.bottom, .5);
      expect(find.text('xAI (Grok)'), findsOneWidget);
      expect(find.text('Ollama 本地模型'), findsNothing);
      expect(find.text('Gemini'), findsNothing);
      expect(find.text('user-relay'), findsNothing);
      for (final MapEntry(:key, :value)
          in _ServiceDirectoryRemote.icons.entries) {
        final icon = find.descendant(
          of: row(find.text(key)),
          matching: find.byType(ServiceIcon),
        );
        expect(tester.widget<ServiceIcon>(icon).icon, value, reason: key);
      }
      final search = find.byType(TextField).last;
      await tester.enterText(search, 'xiaomi-token-plan-cn');
      await tester.pumpAndSettle();
      expect(find.text('搜索结果（1）'), findsOneWidget);
      expect(
        tester
            .widget<ServiceIcon>(
              find.descendant(
                of: row(find.text('xiaomi-token-plan-cn')),
                matching: find.byType(ServiceIcon),
              ),
            )
            .icon,
        'xiaomimimo',
      );
      expect(remote.directoryReads, 1);
      await tester.tap(row(find.text('xiaomi-token-plan-cn')));
      await tester.pumpAndSettle();
      expect(find.text('内置提供商'), findsNothing);
      expect(find.byType(ModelEditorPage), findsOneWidget);
      expect(find.byType(ModelSheet), findsNothing);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('搜索结果（1）'), findsOneWidget);
      expect(
        tester.widget<TextField>(search).controller!.text,
        'xiaomi-token-plan-cn',
      );
      expect(tester.testTextInput.isVisible, isFalse);
      expect(remote.directoryReads, 1);
      await tester.tap(find.byTooltip('上一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('绘图模型').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('MiniMax'));
      await tester.pumpAndSettle();
      expect(find.text('MiniMax-H3-Image'), findsOneWidget);
      expect(find.byType(PluginWebSurface), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Meta Muse'), findsOneWidget);
      expect(find.text('Google'), findsOneWidget);
      expect(find.text('OpenAI'), findsOneWidget);
      expect(find.text('AI 辅助接入'), findsNothing);
      expect(find.text('更多内置平台'), findsNothing);
      await tester.tap(find.byTooltip('上一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('语音模型').last);
      await tester.pumpAndSettle();
      expect(find.text('AI 辅助接入'), findsNothing);
      expect(find.text('Fish Audio'), findsOneWidget);
      await tester.tap(find.text('ElevenLabs'));
      await tester.pumpAndSettle();
      expect(find.text('连接 ElevenLabs'), findsOneWidget);
      expect(find.byType(HeaderSaveButton), findsOneWidget);
      final save = tester.widget<TextButton>(
        find.widgetWithText(TextButton, '保存'),
      );
      expect(save.style!.foregroundColor!.resolve({}), accent);
      expect(save.style!.backgroundColor!.resolve({}), Colors.transparent);
      expect(find.text('API Key（密钥）'), findsOneWidget);
      expect(find.byType(ModelEditorPage), findsOneWidget);
      expect(find.byType(ModelSheet), findsNothing);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('添加语音模型'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      final deck = tester.widget(find.byType(ModelAccountCards));
      final voice = VoiceOutputProfile(
        name: '已有的配音账号',
        protocol: VoiceProtocol.elevenlabs,
        base: VoiceProtocol.elevenlabs.base,
        model: VoiceProtocol.elevenlabs.model,
        voice: '',
      );
      await chat.voiceOutput.configure(VoiceOutputSettings([voice], voice.id));
      await tester.pumpAndSettle();
      expect(find.text('已有的配音账号'), findsOneWidget);
      expect(voiceRow, findsNothing);
      expect(find.text('1 项'), findsOneWidget);
      expect(tester.widget(find.byType(ModelAccountCards)), same(deck));
      expect(find.text('添加对话、语音或生图服务'), findsNothing);
      expect(find.text('DeepSeek'), findsOneWidget);
      await tester.tap(find.text('已有的配音账号'));
      await tester.pumpAndSettle();
      expect(find.text('保存修改'), findsOneWidget);
      expect(find.byType(ModelEditorPage), findsOneWidget);
      expect(find.byType(ModelSheet), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('media-label')),
        '改名后的配音',
      );
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      expect(find.text('改名后的配音'), findsOneWidget);
      expect(remote.directoryReads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'new voice settings save from a full page and only update voice profiles',
    (tester) async {
      _reduceModelMotion(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.reset);
      final remote = _ServiceDirectoryRemote();
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.bySemanticsLabel('添加服务'));
      await tap(find.text('语音模型'));
      final platform = find.text('ElevenLabs');
      final platformTitle = tester.element(platform);
      await tap(platform);
      expect(find.byType(ModelSheet), findsNothing);
      expect(find.byType(ModelEditorPage), findsOneWidget);
      final save = find.text('保存');
      final savePosition = tester.getCenter(save);
      final key = find.byKey(const ValueKey('voice-apiKey'));
      await tester.enterText(key, 'voice-test-key');
      await tester.pump();
      expectOrdinaryKeyInput(tester, key, 'voice-test-key');
      final editor = tester.element(find.byType(ModelEditorPage));
      final scaffold = tester.element(
        find.descendant(
          of: find.byType(ModelEditorPage),
          matching: find.byType(Scaffold),
        ),
      );
      await tester.pumpAndSettle();
      final toolbar = find.byKey(const ValueKey('model-editor-toolbar'));
      final toolbarElement = tester.element(toolbar);
      final toolbarRender = tester.renderObject(toolbar);
      final renderId = toolbarRender.toStringShort();
      final oldBuild = debugOnRebuildDirtyWidget;
      final oldPaint = debugOnProfilePaint;
      final oldLayouts = debugPrintLayouts;
      final oldPrint = debugPrint;
      var builds = 0, layouts = 0, paints = 0, coveredBuilds = 0;
      debugOnRebuildDirtyWidget = (element, built) {
        oldBuild?.call(element, built);
        if (element == editor ||
            element == scaffold ||
            element == toolbarElement)
          builds++;
        if (element == platformTitle) coveredBuilds++;
      };
      debugOnProfilePaint = (object) {
        if (object == toolbarRender) paints++;
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message != null &&
            message.startsWith('Laying out') &&
            message.contains(renderId))
          layouts++;
      };
      try {
        for (final inset in [80.0, 160.0, 260.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump();
          expect(tester.getCenter(save), savePosition);
        }
      } finally {
        debugOnRebuildDirtyWidget = oldBuild;
        debugOnProfilePaint = oldPaint;
        debugPrintLayouts = oldLayouts;
        debugPrint = oldPrint;
      }
      expect((builds, layouts, paints, coveredBuilds), (0, 0, 0, 0));
      await tap(save);
      expect(find.byType(ModelEditorPage), findsNothing);
      expect(find.text('添加语音模型'), findsNothing);
      expect(find.text('eleven_v3'), findsOneWidget);
      expect(
        chat.voiceOutput.settings.value.profiles.single.name,
        'ElevenLabs',
      );
      expect(
        (remote.directoryReads, remote.catalogReads, remote.voiceReads),
        (1, 1, 1),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('SDK voice choices, parameter isolation and persisted defaults', (
    tester,
  ) async {
    _reduceModelMotion(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final remote = _ServiceDirectoryRemote();
    final chat = _ConnectedChat(remote, const _ServiceStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.bySemanticsLabel('添加服务'));
    await tap(find.text('语音模型'));
    await tap(find.text('MiniMax'));
    expect(find.byType(Slider), findsNWidgets(3));
    expect(find.text('语音模型'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tap(find.text('默认模型'));
    await tap(find.text('speech-2.8-hd'));
    expect(find.text('speech-2.8-hd'), findsOneWidget);
    final key = find.byKey(const ValueKey('voice-apiKey'));
    for (final value in ['v', 'voice', 'voice-test-key']) {
      await tester.enterText(key, value);
      await tester.pump();
    }
    expect(remote.voiceReads, 0);
    await tap(find.text('选择音色'));
    expect(remote.voiceReads, 1);
    expect(find.text('克隆音色'), findsOneWidget);
    await tap(find.text('小雨'));
    expect(find.byTooltip('试听'), findsOneWidget);
    final connection = tester.widget(find.byType(MediaConnection));
    final speed = find.byType(Slider).first;
    await tester.drag(speed, const Offset(61, 0));
    await tester.pumpAndSettle();
    expect(tester.widget(find.byType(MediaConnection)), same(connection));
    expect(remote.voiceReads, 1);
    await tap(find.text('保存'));
    expect(remote.voiceReads, 1);
    final saved = VoiceOutputSettings.restore(
      chat.voiceOutput.settings.value.encoded,
    ).profiles.single;
    expect(saved.model, 'speech-2.8-hd');
    expect(saved.voice, 'clone');
    expect(saved.voiceName, '小雨');
    expect(saved.settings['speed'], isNotNull);
    expect(saved.settings['speed'], isNot(1));
    await tap(find.text('MiniMax'));
    expect(find.text('小雨'), findsOneWidget);
    expect(tester.widget<Slider>(speed).value, saved.settings['speed']);
    expect(find.text('取消默认配音'), findsNothing);
    final remove = find.text('移除此服务');
    final defaultSwitch = find.text('设为默认配音服务');
    final removeCard = find.ancestor(
      of: remove,
      matching: find.byType(ModelFormCard),
    );
    final controls = find.ancestor(
      of: speed,
      matching: find.byType(ModelFormCard),
    );
    expect(
      tester.getTopLeft(removeCard).dy - tester.getBottomLeft(controls).dy,
      18,
    );
    expect(
      tester.widget<Text>(remove).style?.color,
      tester.element(remove).modelDanger,
    );
    await tap(defaultSwitch);
    expect(chat.voiceOutput.settings.value.defaultId, saved.id);
    expect(tester.widget<Slider>(speed).value, saved.settings['speed']);
    await tap(find.text('保存修改'));
    expect(chat.voiceOutput.settings.value.defaultId, isEmpty);
    expect(chat.voiceOutput.settings.value.forRole(saved.id)?.voice, 'clone');
    await tap(find.text('MiniMax'));
    await tap(defaultSwitch);
    await tap(find.text('保存修改'));
    expect(chat.voiceOutput.settings.value.defaultId, saved.id);
    expect(remote.voiceReads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'installed voice platform uses its own voice list and survives account reload',
    (tester) async {
      _reduceModelMotion(tester);
      const provider = 'plugin:@relink/creator-demo:narrator:voice';
      final remote = _ServiceDirectoryRemote()
        ..platforms = [
          {
            'provider': provider,
            'kind': 'voice',
            'label': '测试配音',
            'model': 'speak-v1',
            'baseURL': 'https://studio.invalid/audio',
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.last);
        await tester.pumpAndSettle();
      }

      await tap(find.text('测试配音'));
      expect(find.text('https://studio.invalid/audio'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('voice-apiKey')),
        'voice-test-key',
      );
      expect(remote.voiceReads, 0);
      await tap(find.text('选择音色'));
      await tap(find.text('林间'));
      await tap(find.text('保存'));
      expect(remote.voiceReads, 1);
      final saved = VoiceOutputSettings.restore(
        chat.voiceOutput.settings.value.encoded,
      ).profiles.single;
      expect(saved.protocol.code, provider);
      expect(saved.request['voice'], 'forest');
      expect(saved.request['model'], 'speak-v1');
      expect(find.text('测试配音'), findsOneWidget);
      await tap(find.text('测试配音'));
      expect(find.text('林间'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'delete a plugin platform without a profile or shared credential',
    (tester) async {
      _reduceModelMotion(tester);
      const id = 'plugin:@relink/studio:novelai:image';
      final remote = _ServiceDirectoryRemote()
        ..hasDeepSeekKey = true
        ..platforms = [
          {
            'provider': id,
            'label': 'NovelAI',
            'kind': 'image',
            'model': 'nai-diffusion-4-5-full',
            'platformRevision': 'rev',
            'baseURL': 'https://studio.invalid',
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('platform:$id'));
      final other = find.byKey(const ValueKey('deepseek-official'));
      final untouched = tester.widget(other);
      final more = find.descendant(of: row, matching: find.byTooltip('更多'));
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(more);
      await tap(find.text('置顶'));
      await tap(more);
      await tap(find.text('删除'));
      expect(find.textContaining('仅移除这个模型入口'), findsOneWidget);
      await tap(find.text('取消'));
      expect(remote.deletedPlatforms, isEmpty);
      expect(remote.imageReads, 1);
      await tap(more);
      await tap(find.text('删除'));
      await tap(find.text('删除'));
      expect(remote.deletedPlatforms, [(id, 'rev')]);
      expect(remote.removedRefs, isEmpty);
      expect(remote.imageReads, 2);
      expect(row, findsNothing);
      expect(tester.widget(other), same(untouched));
      expect(chat.modelPins.value, isNot(contains('platform:$id')));
    },
  );

  testWidgets(
    'installed media platform creates an account without reloading on input',
    (tester) async {
      _reduceModelMotion(tester);
      final remote = _ServiceDirectoryRemote()
        ..platforms = [
          {
            'provider': 'plugin:@relink/creator-demo:demo:image',
            'platformRevision': 'rev',
            'label': '离线画室',
            'kind': 'image',
            'model': 'demo-v1',
            'baseURL': 'https://example.invalid/test',
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.tap(target.last);
        await tester.pumpAndSettle();
      }

      await tap(find.text('离线画室'));
      expect(find.text('https://example.invalid/test'), findsOneWidget);
      for (var i = 0; i < 20; i++) {
        await tester.enterText(
          find.byKey(const ValueKey('media-label')),
          '账号$i',
        );
      }
      await tester.enterText(
        find.byKey(const ValueKey('image-apiKey')),
        'test',
      );
      expect((remote.imageReads, remote.pageReads), (1, 0));
      await tap(find.text('保存'));
      expect(remote.imageProfiles.single['platformRevision'], 'rev');
      expect(
        remote.imageProfiles.single['provider'],
        remote.platforms.single['provider'],
      );
      expect(remote.imageReads, 2);
      expect(find.text('账号19'), findsOneWidget);
      expect(find.text('离线画室'), findsNothing);
      await tap(find.bySemanticsLabel('添加服务'));
      await tap(find.text('绘图模型'));
      expect(find.text('添加绘图模型'), findsOneWidget);
      expect(find.text('离线画室'), findsNothing);
      expect(remote.imageReads, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('SDK image and video options follow the selected model', (
    tester,
  ) async {
    _reduceModelMotion(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 800);
    addTearDown(tester.view.reset);
    final remote = _ServiceDirectoryRemote();
    final chat = _ConnectedChat(remote, const _ServiceStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<void> add(String kind, String platform) async {
      await tester.tap(find.bySemanticsLabel('添加服务'));
      await tester.pumpAndSettle();
      await tap(kind);
      await tap(platform);
    }

    await add('绘图模型', 'OpenAI');
    expect(find.text('绘图模型'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tap('画质');
    await tap('高');
    await tap('图片尺寸');
    await tap('1536 × 1024');
    await tester.enterText(find.byKey(const ValueKey('image-apiKey')), 'test');
    await tap('保存');
    expect(remote.imageProfiles.single['options'], {
      'quality': 'high',
      'size': '1536x1024',
    });
    await add('视频模型', 'MiniMax');
    expect(find.text('视频模型'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tap('分辨率');
    await tap('2K');
    await tap('默认模型');
    await tap('MiniMax-H3-Max');
    expect(find.text('2K'), findsNothing);
    await tap('分辨率');
    expect(find.text('2K'), findsNothing);
    await tap('480P');
    await tap('默认模型');
    await tap('MiniMax-H3');
    expect(find.text('2K'), findsOneWidget);
    await tap('默认模型');
    await tap('MiniMax-H3-Max');
    expect(find.text('480P'), findsOneWidget);
    await tap('视频时长');
    await tap('8 秒');
    await tester.enterText(find.byKey(const ValueKey('video-apiKey')), 'test');
    await tap('保存');
    expect(remote.videoProfiles.single['options'], {
      'resolution': '480P',
      'duration': 8,
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('model menus match library first frame and row transitions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final remote = _ServiceDirectoryRemote()
      ..imageProfiles = [
        {'id': 'art', 'label': 'Art', 'model': 'art-test', 'pending': false},
      ];
    final chat = _ConnectedChat(remote, const _ServiceStore());
    addTearDown(chat.dispose);
    Future<void> finishMotion() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await finishMotion();
    for (final (button, last) in [('全部', '视频模型'), ('排序', '最近新建')]) {
      await tester.tap(find.text(button));
      await tester.pump();
      final option = find.text(last);
      expect(option.hitTestable(), findsOneWidget, reason: '$button 首帧可点最后一项');
      final first = tester.getRect(option);
      await finishMotion();
      expect(tester.getRect(option), first);
      await tester.tapAt(const Offset(8, 8));
      await tester.pump();
      expect(option, findsNothing);
      await finishMotion();
    }

    final count = find.text('1 项');
    final countElement = tester.element(count);
    final countRender = tester.renderObject(count);
    final countId = countRender.toStringShort();
    final previousBuild = debugOnRebuildDirtyWidget;
    final previousPaint = debugOnProfilePaint;
    final previousLayouts = debugPrintLayouts;
    final previousPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, built) {
      previousBuild?.call(element, built);
      if (element == countElement) builds++;
    };
    debugOnProfilePaint = (render) {
      if (render == countRender) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out') &&
          message.contains(countId))
        layouts++;
    };
    final edit = find.text('编辑配置');
    try {
      final more = find.byTooltip('更多');
      final anchor = tester.getRect(more);
      await tester.tap(more);
      await tester.pump();
      final surface = find
          .ancestor(of: edit, matching: find.byType(Material))
          .first;
      final scale = tester.widget<ScaleTransition>(
        find
            .ancestor(of: surface, matching: find.byType(ScaleTransition))
            .first,
      );
      expect(scale.alignment, Alignment.topRight);
      expect(scale.scale.value, closeTo(.84, .001));
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: edit, matching: find.byType(FadeTransition)).first,
      );
      await tester.pump(const Duration(milliseconds: 105));
      expect(scale.scale.value, inExclusiveRange(.84, 1));
      expect(fade.opacity.value, closeTo(.5, .01));
      await tester.pump(const Duration(milliseconds: 105));
      expect(scale.scale.value, 1);
      final panel = tester.getRect(surface);
      expect(panel.right, closeTo(360 - 8, .01));
      expect(panel.top, closeTo(anchor.bottom + 8, .01));
      expect(find.text('删除').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 105));
      expect(scale.scale.value, inExclusiveRange(.84, 1));
      expect(fade.opacity.value, closeTo(.5, .01));
      await finishMotion();
    } finally {
      debugOnRebuildDirtyWidget = previousBuild;
      debugOnProfilePaint = previousPaint;
      debugPrintLayouts = previousLayouts;
      debugPrint = previousPrint;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    expect(edit, findsNothing);
    expect(
      (remote.directoryReads, remote.catalogReads, remote.imageReads),
      (1, 1, 1),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'service filters reuse real rows and leave account tiles and catalogs alone',
    (tester) async {
      _reduceModelMotion(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final remote = _ServiceDirectoryRemote()
        ..hasDeepSeekKey = true
        ..imageProfiles = [
          {'id': 'art', 'label': 'Art', 'model': 'nai-test', 'pending': false},
        ]
        ..services = [
          {
            'id': 'art',
            'label': '重复',
            'capabilities': ['image'],
          },
          {
            'id': 'film',
            'label': 'Film',
            'capabilities': ['image', 'video'],
          },
        ];
      final chat = _ConnectedChat(remote, const _ServiceStore());
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final deck = tester.element(find.byType(ModelAccountCards));
      final header = tester.element(find.byType(LobbyHeader));
      final chatRow = find.byKey(const ValueKey('deepseek-official'));
      final original = tester.widget(chatRow);
      final chatElement = tester.element(chatRow);
      final art = tester.widget(find.text('Art'));
      expect(find.text('重复'), findsNothing);
      expect(find.text('3 项'), findsOneWidget);
      expect(tester.getTopLeft(find.text('deepseek-flash')).dx, 55);
      expect(tester.getSize(chatRow).height, 60);
      Finder pill(String label) => find
          .ancestor(of: find.text(label), matching: find.byType(Container))
          .first;
      void expectNeutralPill(String label) {
        final target = pill(label);
        final box =
            tester.widget<Container>(target).decoration as BoxDecoration;
        expect(box.border!.top, const BorderSide(color: Color(0xffe9eaeb)));
        expect(box.color, Colors.white);
        const ink = Color(0xff111112);
        expect(tester.widget<Text>(find.text(label)).style!.color, ink);
        final arrow = find.descendant(
          of: target,
          matching: find.byType(RpIcon),
        );
        expect(tester.widget<RpIcon>(arrow).color, ink);
      }

      expectNeutralPill('全部');
      expectNeutralPill('排序');
      final card = find.byKey(const ValueKey('model-deepseek-card'));
      expect(
        tester.getTopLeft(pill('全部')).dy - tester.getBottomLeft(card).dy,
        closeTo(20, .5),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final previous = debugOnRebuildDirtyWidget;
      var shellBuilds = 0, rowBuilds = 0;
      debugOnRebuildDirtyWidget = (element, built) {
        previous?.call(element, built);
        if (element == header || element == deck) shellBuilds++;
        if (element == chatElement) rowBuilds++;
      };
      try {
        final voice = VoiceOutputProfile(
          name: 'Beta',
          protocol: VoiceProtocol.elevenlabs,
          base: VoiceProtocol.elevenlabs.base,
          model: 'eleven_v3',
          voice: '',
        );
        final profiles = [voice];
        await chat.voiceOutput.configure(
          VoiceOutputSettings(profiles, voice.id),
        );
        await tester.pumpAndSettle();
        expect(find.text('4 项'), findsOneWidget);
        expect(find.text('eleven_v3'), findsOneWidget);
        expect(tester.widget(find.text('Art')), same(art));
        final count = find.text('4 项');
        final counter = tester.element(count);
        final render = tester.renderObject(count);
        final renderId = render.toStringShort();
        final oldPaint = debugOnProfilePaint;
        final oldLayouts = debugPrintLayouts;
        final oldPrint = debugPrint;
        final oldBuild = debugOnRebuildDirtyWidget;
        var builds = 0, layouts = 0, paints = 0;
        debugOnRebuildDirtyWidget = (element, built) {
          oldBuild?.call(element, built);
          if (element == counter) builds++;
        };
        debugOnProfilePaint = (object) {
          if (object == render) paints++;
        };
        debugPrintLayouts = true;
        debugPrint = (message, {wrapWidth}) {
          if (message != null &&
              message.startsWith('Laying out') &&
              message.contains(renderId))
            layouts++;
        };
        try {
          for (var i = 0; i < 4; i++) {
            await chat.voiceOutput.configure(
              VoiceOutputSettings(profiles, i.isEven ? '' : voice.id),
            );
            await tester.pump();
          }
        } finally {
          debugOnRebuildDirtyWidget = oldBuild;
          debugOnProfilePaint = oldPaint;
          debugPrintLayouts = oldLayouts;
          debugPrint = oldPrint;
        }
        expect((builds, layouts, paints), (0, 0, 0));
        await tap(find.text('排序'));
        await tap(find.text('名称'));
        expect(
          tester.getTopLeft(find.text('Art')).dy,
          lessThan(tester.getTopLeft(chatRow).dy),
        );
        expect(tester.widget(chatRow), same(original));
        expect(tester.widget(find.text('Art')), same(art));
        expect(rowBuilds, 0);
        await tap(find.byTooltip('更多').at(1));
        await tap(find.text('置顶'));
        expect(
          tester.getTopLeft(find.text('Beta')).dy,
          lessThan(tester.getTopLeft(find.text('Art')).dy),
        );
        expect(chat.modelPins.value, {'voice:${voice.id}'});
        await tap(find.byTooltip('更多').first);
        await tap(find.text('删除'));
        await tap(find.text('取消'));
        expect(find.text('Beta'), findsOneWidget);
        await tap(find.byTooltip('服务类型'));
        for (final name in ['通用模型', '语音模型', '绘图模型', '视频模型']) {
          expect(find.text(name), findsOneWidget);
        }
        await tap(find.text('视频模型'));
        expectNeutralPill('视频模型');
        expectNeutralPill('名称');
        expect(find.text('1 项'), findsOneWidget);
        expect(find.text('Film'), findsOneWidget);
        expect(find.text('Art'), findsNothing);
        await tap(find.byTooltip('服务类型'));
        await tap(find.text('绘图模型'));
        expect(find.text('2 项'), findsOneWidget);
        await tap(find.byTooltip('服务类型'));
        await tap(find.text('全部'));
        expect(find.text('4 项'), findsOneWidget);
        await tap(find.byTooltip('更多').first);
        await tap(find.text('删除'));
        await tap(find.text('删除'));
        expect(find.text('3 项'), findsOneWidget);
        expect(chat.modelPins.value, isEmpty);
        expect(chat.voiceOutput.settings.value.profiles, isEmpty);
        expect(remote.removedRefs, [voice.credential]);
        expect(shellBuilds, 0);
        expect(
          (remote.catalogReads, remote.directoryReads, remote.imageReads),
          (1, 1, 1),
        );
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DeepSeek account sheet uses official links and signs out independently',
    (tester) async {
      final host = _AccountRemote();
      final opened = <String>[];
      const browser = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(browser, (call) async {
        expect(call.method, 'launch');
        opened.add((call.arguments as Map)['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(browser, null));
      var changes = 0;
      _reduceModelMotion(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 344,
                child: ModelAccountCards(
                  host: host,
                  readVersion: () async => '0.1.0',
                  onAccountChanged: () => changes++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final official = find.byKey(const ValueKey('model-deepseek-card'));
      final own = find.byKey(const ValueKey('model-relink-card'));
      expect(tester.getTopLeft(official).dy, tester.getTopLeft(own).dy);
      expect(tester.getSize(official), const Size(168, 52));
      expect(tester.getSize(own), tester.getSize(official));
      expect(
        find.descendant(of: own, matching: find.text('Relink')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: own, matching: find.text('暂未开放')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('暂未开放')).dy,
        tester.getTopLeft(find.text('登录')).dy,
      );
      await tester.tap(own);
      await tester.pumpAndSettle();
      expect(host.starts, 0);
      expect(opened, isEmpty);
      await tester.tap(official);
      await tester.pump();
      expect(host.starts, 1);
      expect(opened, [
        'https://platform.deepseek.com/dsh/authorize?request=fixture',
      ]);
      final wallet = host.balanceGate = Completer<void>();
      host.completed = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(host.initializations, 1);
      expect(host.balanceReads, 1);
      expect(changes, 1);
      await tester.tap(official);
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek 官方账号'), findsOneWidget);
      expect(find.text('可用额度'), findsOneWidget);
      expect(tester.getCenter(find.text('DeepSeek 官方账号')).dy, greaterThan(280));
      wallet.complete();
      await tester.pumpAndSettle();
      expect(find.text('¥ 8.20'), findsNWidgets(2));
      expect(
        find.descendant(of: own, matching: find.text('¥ 8.20')),
        findsNothing,
      );
      for (final (name, path) in [('用量', 'usage'), ('充值', 'topup')]) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        expect(opened.last, 'https://platform.deepseek.com/$path');
        await tester.tap(official);
        await tester.pumpAndSettle();
      }
      expect(host.balanceReads, 1);
      await tester.tap(find.text('退出 DeepSeek 登录'));
      await tester.pumpAndSettle();
      expect(host.signOuts, 1);
      expect(changes, 2);
      expect(find.text('¥ 8.20'), findsNothing);
      expect(find.text('登录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('model landing uses tablet width and keeps phone margins', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final remote = _ServiceDirectoryRemote()..hasDeepSeekKey = true;
    final chat = _ConnectedChat(remote, const _ServiceStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cards = find.byType(ModelAccountCards);
    final account = tester.state(cards);
    final avatar = find.byKey(const ValueKey('model-profile-avatar'));
    final left = find.byKey(const ValueKey('model-deepseek-card'));
    final right = find.byKey(const ValueKey('model-relink-card'));
    for (final (size, inset) in const [
      (Size(390, 844), 16.0),
      (Size(844, 390), 158.0),
      (Size(600, 960), 16.0),
      (Size(800, 1280), 16.0),
      (Size(1280, 800), 16.0),
      (Size(1024, 768), 16.0),
      (Size(480, 800), 16.0),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.getRect(avatar).left, inset);
      expect(tester.getRect(left).left, inset);
      expect(tester.getRect(right).right, size.width - inset);
      expect(tester.getSize(left).width, tester.getSize(right).width);
      expect(tester.getRect(find.byTooltip('服务类型')).left, inset);
      expect(tester.state(cards), same(account));
      expect(remote.catalogReads, 1);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('model cover scroll reuses art and account tiles', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(374, 280);
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.reset);
    final remote = _ServiceDirectoryRemote()..hasDeepSeekKey = true;
    final chat = _ConnectedChat(remote, const _ServiceStore());
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final art = find.byKey(const ValueKey('model-cover-art'));
    final avatar = find.byKey(const ValueKey('model-profile-avatar'));
    final cards = find.byType(ModelAccountCards);
    final header = find.byType(LobbyHeader);
    expect(tester.getTopLeft(art).dy, 0);
    expect(tester.getTopLeft(avatar), const Offset(16, 162));
    expect(tester.getSize(avatar), const Size.square(68));
    expect(tester.getTopLeft(cards).dy, 242);
    expect(tester.widget<LobbyHeader>(header).showDivider, isFalse);
    expect(find.text('换封面').hitTestable(), findsOneWidget);
    final elements = [
      tester.element(art),
      tester.element(cards),
      tester.element(header),
    ];
    final renders = [
      tester.renderObject(
        find.descendant(of: art, matching: find.byType(DecoratedBox)),
      ),
      tester.renderObject(cards),
    ];
    final ids = renders.map((r) => r.toStringShort()).toList();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    final oldLayouts = debugPrintLayouts;
    final oldPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, built) {
      oldBuild?.call(element, built);
      if (elements.contains(element)) builds++;
    };
    debugOnProfilePaint = (object) {
      if (renders.contains(object)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out') &&
          ids.any(message.contains))
        layouts++;
    };
    try {
      for (var i = 1; i <= 6; i++) {
        position.jumpTo(i * 8);
        await tester.pump();
      }
      expect((builds, layouts, paints), (0, 0, 0));
      final originalAvatar = tester.widget(avatar);
      await chat.saveProfile(const UserProfile(persona: '喜欢听雨'));
      await tester.pumpAndSettle();
      expect(tester.widget(avatar), same(originalAvatar));
      await chat.saveProfile(const UserProfile(fullName: '测试昵称'));
      await tester.pumpAndSettle();
      expect(find.text('测试昵称'), findsOneWidget);
      expect((builds, layouts, paints), (0, 0, 0));
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayouts;
      debugPrint = oldPrint;
    }
    position.jumpTo(90);
    await tester.pumpAndSettle();
    expect(tester.widget<LobbyHeader>(header).showDivider, isTrue);
    expect(remote.catalogReads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  test('model cover publishes after save and restores separately', () async {
    final store = _CoverStore();
    final chat = ChatState(store);
    addTearDown(chat.dispose);
    final bytes = Uint8List.fromList([1, 2, 3]);
    final saving = chat.saveModelCover(bytes);
    expect(chat.modelCover.value, isNull);
    store.ready.complete();
    await saving;
    expect(chat.modelCover.value, same(bytes));
    expect(store.saved.keys, ['modelCover']);
    final restored = ChatState(store, saved: store.saved);
    addTearDown(restored.dispose);
    expect(restored.modelCover.value, bytes);
    store.fail = true;
    await expectLater(restored.saveModelCover(null), throwsStateError);
    expect(restored.modelCover.value, bytes);
    store.fail = false;
    await restored.saveModelCover(null);
    expect(restored.modelCover.value, isNull);
    expect(store.saved['modelCover'], '');
  });

  testWidgets(
    'the DeepSeek card restores its balance while checking the same host',
    (tester) async {
      _reduceModelMotion(tester);
      final host = _AccountRemote()..completed = true;
      final firstCheck = host.stateGate = Completer<void>();
      final firstBalance = host.balanceGate = Completer<void>();

      Future<void> mount() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelAccountCards(
              host: host,
              readVersion: () async => '0.1.0',
            ),
          ),
        ),
      );
      final card = find.byKey(const ValueKey('model-deepseek-card'));
      Finder caption(String text) =>
          find.descendant(of: card, matching: find.text(text));
      await mount();
      await tester.pump();
      expect(caption('未登录'), findsNothing);
      expect(caption('登录'), findsNothing);
      firstCheck.complete();
      await tester.pumpAndSettle();
      expect(host.balanceReads, 1);
      expect(caption('¥ 8.20'), findsNothing);
      final details = card;
      final beforeBalance = tester.getRect(details);
      final buttonElement = tester.element(details);
      firstBalance.complete();
      await tester.pumpAndSettle();
      expect(caption('¥ 8.20'), findsWidgets);
      final afterBalance = tester.getRect(details);
      expect(afterBalance.top, closeTo(beforeBalance.top, .01));
      expect(afterBalance.size, beforeBalance.size);
      expect(tester.element(details), same(buttonElement));
      await tester.pumpWidget(const SizedBox.shrink());

      final returnCheck = host.stateGate = Completer<void>();
      await mount();
      await tester.pump();
      expect(caption('¥ 8.20'), findsWidgets);
      expect(caption('未登录'), findsNothing);
      expect(host.balanceReads, 1);
      host.completed = false;
      returnCheck.complete();
      await tester.pumpAndSettle();
      expect(caption('¥ 8.20'), findsNothing);
      expect(caption('登录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'model browser, picker and settings share one catalog per connection',
    () async {
      final host = _Remote();
      final other = _Remote();
      final container = ProviderContainer.test();
      final browser = container.listen(
        availableModelsProvider(host),
        (_, _) {},
      );
      final picker = container.listen(
        chatModelCatalogProvider(host),
        (_, _) {},
      );
      final settings = container.listen(modelSettingsProvider(host), (_, _) {});
      final otherCatalog = container.listen(
        modelCatalogProvider(other),
        (_, _) {},
      );
      addTearDown(browser.close);
      addTearDown(picker.close);
      addTearDown(settings.close);
      addTearDown(otherCatalog.close);

      Future<void> ready() async {
        await container.read(chatModelCatalogProvider(host).future);
        await container.read(modelSettingsProvider(host).future);
      }

      await ready();
      await container.read(modelCatalogProvider(other).future);
      expect((host.catalogReads, host.reads, other.catalogReads), (1, 1, 1));
      expect(browser.read().value, hasLength(2));
      expect(picker.read().value?.defaultModel?.model, 'deepseek-flash');

      final cached = picker.read().value;
      host.defaultModel = 'deepseek-pro';
      final opened = await readFreshChatModelCatalog(container, host);
      expect(opened.defaultModel?.model, 'deepseek-pro');
      expect(picker.read().value, same(cached));
      expect((host.catalogReads, host.reads, other.catalogReads), (2, 1, 1));

      refreshModelSettings(container, host);
      await ready();
      expect((host.catalogReads, host.reads, other.catalogReads), (3, 2, 1));
    },
  );

  testWidgets(
    'model home edits providers and settings omit the separate default picker',
    (tester) async {
      _reduceModelMotion(tester);
      final ready = Completer<void>();
      final remote = _Remote()
        ..catalogGate = ready.future
        ..hasDeepSeekKey = true;
      final chat = _ConnectedChat(remote);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: ModelSettingsPage(
                  chat,
                  onLobbyDrawer: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SettingsPage(chat: chat, version: 'test'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('默认模型'), findsNothing);
      expect(find.text('添加提供商'), findsNothing);
      expect(find.textContaining('正在读取'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      ready.complete();
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek'), findsNWidgets(2));
      expect(find.text('deepseek-flash'), findsOneWidget);
      for (final label in [
        '新对话',
        '新对话默认模型',
        '模型提供商',
        'DeepSeek Flash',
        'DeepSeek Pro',
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('Anthropic'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final modelScroll = find.byKey(const PageStorageKey('lobby-models'));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 170);
      addTearDown(tester.view.reset);
      await tester.pump();
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: modelScroll, matching: find.byType(Scrollable)),
          )
          .position;
      bool overCover() =>
          !tester.widget<LobbyHeader>(find.byType(LobbyHeader)).showDivider;
      expect(position.maxScrollExtent, greaterThan(70));
      expect(overCover(), isTrue);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(overCover(), isFalse);
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(overCover(), isTrue);
      tester.view.resetPhysicalSize();
      await tester.pump();
      expect(remote.catalogReads, 1);
      expect(remote.reads, 1);

      await tester.tap(find.bySemanticsLabel('搜索模型'));
      await tester.pumpAndSettle();
      final search = find.byType(InlineSearchBar);
      final searchBar = tester.widget(search);
      final field = find.byType(EditableText);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'FLASH');
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek Flash'), findsOneWidget);
      expect(find.text('DeepSeek Pro'), findsNothing);
      final result = tester.widget(find.text('DeepSeek Flash'));
      await tester.enterText(field, ' flash ');
      await tester.pumpAndSettle();
      expect(tester.widget(find.text('DeepSeek Flash')), same(result));
      expect(tester.widget(search), same(searchBar));
      await tester.enterText(field, 'deepseek-pro');
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek Flash'), findsNothing);
      expect(find.text('DeepSeek Pro'), findsOneWidget);
      await tester.enterText(field, 'missing');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的模型'), findsOneWidget);
      await tester.enterText(field, 'deepseek-pro');
      await tester.pumpAndSettle();
      await tester.tap(find.text('DeepSeek Pro'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderEditor), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek'), findsNWidgets(2));
      expect(remote.catalogReads, 1);
      expect(remote.reads, 1);

      await tester.tap(find.bySemanticsLabel('侧边栏'));
      await tester.pumpAndSettle();
      expect(find.text('回复偏好'), findsOneWidget);
      expect(find.text('模型偏好'), findsNothing);
      expect(find.text('新对话默认模型'), findsNothing);
      await tester.tap(find.bySemanticsLabel('返回'));
      await tester.pumpAndSettle();
      expect((remote.writes, remote.catalogReads, remote.reads), (0, 1, 1));
      await tester.tap(
        find.descendant(
          of: find.byType(LobbyHeader),
          matching: find.bySemanticsLabel('添加服务'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('通用模型').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claude'));
      await tester.pumpAndSettle();
      expect(find.byType(ProviderEditor), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('saving from model settings refreshes the provider list', (
    tester,
  ) async {
    _reduceModelMotion(tester);
    final remote = _Remote()..hasDeepSeekKey = true;
    final chat = _ConnectedChat(remote);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(remote.reads, 1);
    expect(find.bySemanticsLabel('刷新模型列表'), findsNothing);
    expect(find.text('新对话默认模型'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('deepseek-official')));
    await tester.pumpAndSettle();
    expect(find.text('Provider ID', skipOffstage: false), findsNothing);
    expect(find.text('支持推理档位', skipOffstage: false), findsNothing);
    final toolbar = tester.getRect(
      find.byKey(const ValueKey('model-editor-toolbar')),
    );
    final saveFinder = find.widgetWithText(TextButton, '保存');
    final disabled = tester.widget<TextButton>(saveFinder);
    expect(disabled.onPressed, isNull);
    expect(
      disabled.style!.backgroundColor!.resolve({WidgetState.disabled}),
      Colors.transparent,
    );
    expect(
      disabled.style!.foregroundColor!.resolve({WidgetState.disabled}),
      isNot(accent),
    );
    final save = tester.getRect(saveFinder);
    expect(save.right, closeTo(toolbar.right - 14, .01));
    expect(save.left, greaterThan(tester.getRect(find.text('模型配置')).right));
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'https://gateway.example/api',
    );
    await tester.pump();
    final enabled = tester.widget<TextButton>(saveFinder);
    expect(enabled.style!.foregroundColor!.resolve({}), accent);
    expect(enabled.style!.backgroundColor!.resolve({}), Colors.transparent);
    expect(tester.getRect(saveFinder), save);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(find.byType(ProviderEditor), findsNothing);
    expect(remote.reads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'deleting a custom configuration keeps shared keys and other model policies',
    () async {
      final remote = _SharedCredentialRemote();
      final settings = await DshModels.load(
        remote,
        catalog: remote.modelCatalog(),
        settings: remote.describeSettings(),
      );
      final custom = settings.providers.singleWhere((p) => p.id == 'shared');
      final deep = settings.providers.singleWhere(
        (p) => p.id == 'deepseek-official',
      );
      expect(deep.keyConfigured, isTrue);
      expect(deep.removable, isFalse);
      expect(custom.removable, isTrue);
      expect(custom.keyRemovable, isFalse);
      await settings.remove(custom, 1);
      expect(remote.removedRefs, isEmpty);
      expect(remote.removedPreferences, [
        {'op':'unset', 'path':['providers','shared']},
      ]);
      expect(remote.policies, [
        {'provider': deep.id, 'model': 'other'},
      ]);
    },
  );

  testWidgets(
    'saved DeepSeek configuration can be removed without deleting the platform',
    (tester) async {
      final remote = _CredentialRemote();
      final chat = _ConnectedChat(remote);
      addTearDown(chat.dispose);
      _reduceModelMotion(tester);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('deepseek-official'));
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(row);
      expect(find.byTooltip('删除配置'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final more = find.descendant(of: row, matching: find.byTooltip('更多'));
      await tap(more);
      await tap(find.text('删除'));
      await tap(find.text('取消'));
      expect(remote.removedRefs, isEmpty);
      expect(remote.reads, 1);
      await tap(more);
      await tap(find.text('删除'));
      await tap(find.text('删除'));
      expect(remote.removedRefs, ['DEEPSEEK_API_KEY']);
      expect(remote.reads, 2);
      expect(row, findsNothing);
      expect(find.bySemanticsLabel('添加服务'), findsOneWidget);
    },
  );

  testWidgets(
    'clearing a stored key on save refreshes the shared model catalog',
    (tester) async {
      final remote = _CredentialRemote();
      final chat = _ConnectedChat(remote);
      addTearDown(chat.dispose);
      _reduceModelMotion(tester);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = find.byKey(const ValueKey('deepseek-official'));
      final container = ProviderScope.containerOf(tester.element(view));
      final catalog = container.listen(
        chatModelCatalogProvider(remote),
        (_, _) {},
      );
      await tester.pumpAndSettle();
      expect(catalog.read().value?.groups.map((group) => group.id), [
        'deepseek-official',
        'deepseek-account',
      ]);
      await tester.tap(view);
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextFormField, '••••••••');
      expect(field, findsOneWidget);
      expect(find.byTooltip('清空已保存的 API Key'), findsNothing);
      expect(find.byTooltip('撤销清空 API Key'), findsNothing);
      await tester.ensureVisible(field);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(remote.removedRefs, isEmpty);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(remote.removedRefs, ['DEEPSEEK_API_KEY']);
      expect(remote.catalogReads, 2);
      expect(catalog.read().value?.groups.map((group) => group.id), [
        'deepseek-account',
      ]);
      expect(view, findsNothing);
      expect(find.text('0 项'), findsOneWidget);
      expect(find.bySemanticsLabel('添加服务'), findsOneWidget);
      catalog.close();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'loading failure has a retry in the body and no toolbar refresh',
    (tester) async {
      _reduceModelMotion(tester);
      final remote = _Remote()..failNextCatalogRead = true;
      final chat = _ConnectedChat(remote);
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('刷新模型列表'), findsNothing);
      expect(find.text('未能读取模型配置'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsNothing);
      expect(find.text('0 项'), findsOneWidget);
      expect(find.bySemanticsLabel('添加服务'), findsOneWidget);
      expect(remote.catalogReads, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a custom provider discovers and saves under one generated ID', (
    tester,
  ) async {
    // Keep animations enabled. Settling both routes would miss a picker
    // flashing through the editor as it slides away.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 820);
    addTearDown(tester.view.reset);
    final remote = _CustomProviderRemote();
    final chat = _ConnectedChat(remote);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('添加服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('连接中转站 / 自定义接口'));
    await tester.pumpAndSettle();
    expect(find.text('Provider ID', skipOffstage: false), findsNothing);

    expect(find.byType(ModelEditorPage), findsOneWidget);
    expect(find.byType(ModelSheet), findsNothing);
    final saveButton = find.widgetWithText(TextButton, '保存');
    expect(tester.widget<TextButton>(saveButton).onPressed, isNull);
    final savePosition = tester.getCenter(saveButton);
    final toolbar = find.byKey(const ValueKey('model-editor-toolbar'));
    expect(savePosition.dy, tester.getCenter(toolbar).dy);
    expect(find.text('自定义提供商'), findsOneWidget);
    expect(find.text('自定义 API'), findsNothing);
    final format = find.text('OpenAI Responses');
    expect(format.hitTestable(), findsOneWidget);
    final field = find
        .ancestor(of: format, matching: find.byType(InkWell))
        .first;
    final bounds = tester.getRect(field);
    await tester.tap(format);
    await tester.pumpAndSettle();
    expect(find.byType(ModelSheet), findsNothing);
    final menu = find.byType(PopupMenuItem<String>);
    expect(menu, findsNWidgets(4));
    for (final label in const [
      'OpenAI Chat Completions',
      'OpenAI Responses',
      'Anthropic Messages',
      'Gemini API',
    ]) {
      expect(
        find.descendant(of: menu, matching: find.text(label)),
        findsOneWidget,
      );
    }
    final options = tester.getRect(menu.first);
    expect(options.top, closeTo(bounds.bottom + 12, 1));
    await tester.tap(find.text('Anthropic Messages'));
    await tester.pumpAndSettle();
    expect(find.text('Anthropic Messages'), findsOneWidget);
    expect(menu, findsNothing);
    expect(tester.getCenter(saveButton), savePosition);
    final fields = find.descendant(
      of: find.byType(ProviderEditor),
      matching: find.byType(TextFormField, skipOffstage: false),
      skipOffstage: false,
    );
    await tester.enterText(fields.at(1), 'https://gateway.example/v1');
    await tester.enterText(fields.at(2), 'test-key');
    await tester.pump();
    final active = tester.widget<TextButton>(saveButton);
    expect(active.onPressed, isNotNull);
    expect(active.style!.backgroundColor!.resolve({}), Colors.transparent);
    expect(active.style!.foregroundColor!.resolve({}), accent);
    final discover = find.text('读取模型', skipOffstage: false);
    await tester.ensureVisible(discover);
    await tester.pumpAndSettle();
    await tester.tap(discover);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final id = remote.discoveryId;
    expect(id, matches(RegExp(r'^config-[0-9a-f]{12}$')));
    expect(remote.writes, 0);

    expect(find.text('导入'), findsNothing);
    expect(find.byType(ModelSheet), findsOneWidget);
    expect(find.text('搜索读取到的模型'), findsOneWidget);
    expect(find.text('test-model'), findsWidgets);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();

    final add = find.text('添加模型', skipOffstage: false);
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(RelinkDialog), findsOneWidget);
    expect(find.text('填写服务商提供的完整模型名'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'handwritten-model');
    await tester.tap(find.text('添加并使用'));
    await tester.pumpAndSettle();
    final manual = find.text('handwritten-model', skipOffstage: false);
    await tester.ensureVisible(manual);
    await tester.pumpAndSettle();
    await tester.tap(manual);
    await tester.pumpAndSettle();
    expect(find.byType(ModelSheet), findsOneWidget);
    expect(find.text('搜索模型'), findsOneWidget);
    expect(find.byTooltip('删除模型 test-model'), findsNothing);
    await tester.tap(find.byTooltip('删除模型 handwritten-model'));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(ModelSheet),
            matching: find.text('test-model'),
          )
          .last,
    );
    await tester.pumpAndSettle();

    final high = find.text('高', skipOffstage: false);
    await tester.ensureVisible(high);
    await tester.pumpAndSettle();
    await tester.tap(high);
    await tester.pumpAndSettle();
    final upstream = find.text('上游默认', skipOffstage: false);
    await tester.ensureVisible(upstream);
    await tester.pumpAndSettle();
    await tester.tap(upstream);
    await tester.pumpAndSettle();
    expect(find.byType(ModelSheet), findsNothing);
    await tester.tap(find.descendant(of: menu, matching: find.text('高')));
    await tester.pumpAndSettle();
    expect(tester.getCenter(saveButton), savePosition);
    await tester.tap(find.text('保存'));
    await tester.pump();
    var exposedFrames = 0;
    final scrim = find.byWidgetPredicate(
      (widget) => widget is ModalBarrier && (widget.color?.a ?? 0) > 0,
    );
    for (var i = 0; i < 23; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.text('添加服务').evaluate().isNotEmpty ||
          find.text('添加通用模型').evaluate().isNotEmpty ||
          scrim.evaluate().isNotEmpty) {
        exposedFrames++;
      }
    }
    expect(exposedFrames, 0);
    await tester.pumpAndSettle();
    expect(find.text('添加通用模型', skipOffstage: false), findsNothing);
    expect(find.text('添加服务', skipOffstage: false), findsNothing);
    expect(find.byType(ProviderEditor), findsNothing);
    expect(remote.savedPath, ['providers', id]);
    expect(remote.savedProfile?['displayName'], 'gateway.example');
    expect(remote.savedProfile?['api'], 'anthropic-messages');
    expect(remote.savedProfile?['models'], [
      {
        'id': 'test-model',
        'reasoningEfforts': {'high': 'high'},
      },
    ]);
    expect(remote.savedCreatedAt, isPositive);
    expect(remote.savedParameters, {
      'test-model': {'reasoningEffort': 'high'},
    });
    expect(remote.writtenCredential, ModelProvider.deriveKeyRef(id!));
    expect(find.text('gateway.example'), findsOneWidget);
    expect(find.text('新对话默认模型'), findsNothing);
    await tester.tap(find.bySemanticsLabel('搜索模型'));
    await tester.pumpAndSettle();
    expect(find.text('test-model'), findsOneWidget);
    expect(remote.catalogReads, 2);
    expect(remote.savedProfile?['apiKeyEnv'], remote.writtenCredential);
  });

  testWidgets('model choice alone saves and reopens on the selected model', (
    tester,
  ) async {
    _reduceModelMotion(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    final remote = _CustomProviderRemote()
      ..savedPath = ['providers', 'config-lin']
      ..savedProfile = {
        'displayName': 'lin',
        'baseURL': 'https://gateway.example/v1',
        'api': 'anthropic-messages',
        'models': [
          {'id': 'claude-fable-5', 'contextWindow': 12000},
          {'id': 'claude-opus-5', 'contextWindow': 24000},
        ],
      };
    final chat = _ConnectedChat(remote);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ModelSettingsPage(chat, onLobbyDrawer: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    final save = find.widgetWithText(TextButton, '保存');
    bool enabled() => tester.widget<TextButton>(save).onPressed != null;
    final sheet = find.byType(ModelSheet);
    Future<void> choose(String from, String to) async {
      await tap(find.text(from, skipOffstage: false).last);
      await tap(find.descendant(of: sheet, matching: find.text(to)));
    }

    await tap(find.text('lin'));
    expect(enabled(), isFalse);
    final editor = tester.element(find.byType(ProviderEditor));
    final connectionFields = find
        .byType(TextFormField, skipOffstage: false)
        .evaluate()
        .take(3)
        .toSet();
    expect(connectionFields.length, 3);
    final renders = connectionFields.map((e) => e.findRenderObject()!).toSet();
    final ids = renders.map((r) => r.toStringShort()).toList();
    final oldBuild = debugOnRebuildDirtyWidget;
    final oldPaint = debugOnProfilePaint;
    final oldLayouts = debugPrintLayouts;
    final oldPrint = debugPrint;
    var builds = 0, layouts = 0, paints = 0;
    debugOnRebuildDirtyWidget = (element, built) {
      oldBuild?.call(element, built);
      if (identical(element, editor) || connectionFields.contains(element))
        builds++;
    };
    debugOnProfilePaint = (object) {
      if (renders.contains(object)) paints++;
    };
    debugPrintLayouts = true;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.startsWith('Laying out') &&
          ids.any(message.contains))
        layouts++;
    };
    try {
      await choose('claude-fable-5', 'claude-fable-5');
      expect(enabled(), isFalse);
      await choose('claude-fable-5', 'claude-opus-5');
      expect(enabled(), isTrue);
      expect(
        find.widgetWithText(TextFormField, '24000', skipOffstage: false),
        findsOneWidget,
      );
      await choose('claude-opus-5', 'claude-fable-5');
      expect(enabled(), isFalse);
      await choose('claude-fable-5', 'claude-opus-5');
    } finally {
      debugOnRebuildDirtyWidget = oldBuild;
      debugOnProfilePaint = oldPaint;
      debugPrintLayouts = oldLayouts;
      debugPrint = oldPrint;
    }
    expect((builds, layouts, paints), (0, 0, 0));
    expect(
      (remote.catalogReads, remote.writes, remote.preferenceWrites),
      (1, 0, 0),
    );
    await tap(save);
    expect(remote.savedSelection, 'claude-opus-5');
    expect(remote.writtenCredential, isNull);
    expect(
      (remote.catalogReads, remote.writes, remote.preferenceWrites),
      (2, 0, 1),
    );
    expect(find.text('claude-opus-5'), findsOneWidget);
    await tap(find.text('lin'));
    expect(find.text('claude-opus-5'), findsOneWidget);
    expect(enabled(), isFalse);
    final read = find.text('读取模型', skipOffstage: false);
    await tester.ensureVisible(read);
    await tester.pumpAndSettle();
    await tester.tap(read);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('claude-fable-5')),
    );
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    await tap(save);
    expect(remote.savedSelection, 'claude-fable-5');
    expect(
      (remote.catalogReads, remote.writes, remote.preferenceWrites),
      (3, 0, 2),
    );
    await tap(find.text('lin'));
    await tester.enterText(find.byType(TextFormField).first, 'lin edited');
    await tester.pumpAndSettle();
    await choose('claude-fable-5', 'claude-opus-5');
    await choose('claude-opus-5', 'claude-fable-5');
    expect(enabled(), isTrue);
    expect(
      find.widgetWithText(TextFormField, 'lin edited', skipOffstage: false),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      (remote.catalogReads, remote.writes, remote.preferenceWrites),
      (3, 0, 2),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('typing in the provider name only rebuilds that form field', (
    tester,
  ) async {
    await tester.pumpWidget(_editor(_Remote()));
    await tester.tap(find.text('打开编辑器'));
    await tester.pumpAndSettle();

    expect(find.text('官方 API'), findsNothing);
    expect(find.text('Anthropic Messages'), findsOneWidget);
    final name = find.byType(TextFormField).first;
    await tester.showKeyboard(name);
    await tester.pumpAndSettle();
    final edited = tester.element(name);
    var otherRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is TextFormField && !identical(element, edited))
        otherRebuilds++;
    };
    try {
      for (final text in ['Alpha', 'Alpha M', 'Alpha Model']) {
        tester.testTextInput.enterText(text);
        await tester.pump();
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    expect(otherRebuilds, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing the model list keeps the API Key keyboard hidden', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 920);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_editor(_Remote()));
    await tester.tap(find.text('打开编辑器'));
    await tester.pumpAndSettle();

    final apiKey = find.descendant(
      of: find.byKey(const ValueKey('chat-apiKey')),
      matching: find.byType(TextField),
    );
    await tester.enterText(apiKey, 'draft-key');
    await tester.pump();
    expectOrdinaryKeyInput(tester, apiKey, 'draft-key');
    final field = tester.widget<TextField>(apiKey);
    final controller = field.controller!;
    const selection = TextSelection(baseOffset: 1, extentOffset: 4);
    final focus = tester
        .widget<EditableText>(
          find.descendant(of: apiKey, matching: find.byType(EditableText)),
        )
        .focusNode;
    controller.selection = selection;
    await tester.pump();
    tester.testTextInput.log.clear();
    for (final show in [true, false]) {
      await tester.tap(find.byTooltip(show ? '显示 API Key' : '隐藏 API Key'));
      await tester.pumpAndSettle();
      final state = tester.state<EditableTextState>(
        find.descendant(of: apiKey, matching: find.byType(EditableText)),
      );
      expect(
        state.renderEditable.text!.toPlainText(),
        show ? 'draft-key' : '•' * 9,
      );
      expect(state.widget.controller, same(controller));
      expect(controller.selection, selection);
      expect(state.widget.focusNode, same(focus));
      expect(focus.hasFocus, isTrue);
    }
    expect(
      tester.testTextInput.log.where(
        (call) =>
            call.method == 'TextInput.setClient' ||
            call.method == 'TextInput.updateConfig',
      ),
      isEmpty,
    );
    final list = find.byType(ModelSheet);
    for (final dismiss in ['关闭', '返回', '选择']) {
      await tester.showKeyboard(apiKey);
      controller.selection = selection;
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(focus.hasFocus, isTrue);
      tester.testTextInput.log.clear();

      await tester.tap(find.text('model-0').hitTestable());
      await tester.pumpAndSettle();
      expect(list, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);

      if (dismiss == '关闭') {
        await tester.tap(find.byTooltip('关闭'));
      } else if (dismiss == '返回') {
        final search = find.descendant(
          of: list,
          matching: find.byType(TextField),
        );
        await tester.enterText(search, 'model-1');
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        tester.testTextInput.log.clear();
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(
          find.descendant(of: list, matching: find.text('model-1')),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpAndSettle();
      expect(list, findsNothing);
      expect(focus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(
        tester.testTextInput.log.where(
          (call) => call.method == 'TextInput.show',
        ),
        isEmpty,
      );
      expect(tester.widget<TextField>(apiKey).controller, same(controller));
      expect(controller.text, 'draft-key');
      expect(controller.selection, selection);
    }
    expect(find.text('model-1').hitTestable(), findsOneWidget);
    await tester.tap(apiKey);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('save stays fixed and scrolling skips offscreen sections', (
    tester,
  ) async {
    final remote = _Remote();
    await tester.pumpWidget(_editor(remote));
    await tester.tap(find.text('打开编辑器'));
    await tester.pumpAndSettle();

    final toolbar = find.byKey(const ValueKey('model-editor-toolbar'));
    final save = find.widgetWithText(TextButton, '保存');
    expect(save.hitTestable(), findsOneWidget);
    expect(tester.getCenter(save).dy, tester.getCenter(toolbar).dy);
    expect(find.byType(ModelIdentityIcon, skipOffstage: false), findsOneWidget);
    final scroller = find.byType(CustomScrollView);
    final below = find
        .ancestor(
          of: find.text('网络', skipOffstage: false),
          matching: find.byType(SliverToBoxAdapter, skipOffstage: false),
        )
        .last;
    expect(tester.renderObject<RenderSliver>(below).geometry!.visible, isFalse);

    await tester.ensureVisible(find.text('model-0', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model-0'));
    await tester.pumpAndSettle();
    expect(find.byType(ModelIdentityIcon).evaluate().length, lessThan(30));
    await tester.tap(find.text('model-1').last);
    await tester.pumpAndSettle();

    final contextWindow = find.byKey(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, '10001', skipOffstage: false),
          )
          .key!,
      skipOffstage: false,
    );
    await tester.ensureVisible(contextWindow);
    await tester.enterText(contextWindow, '0');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('输入大于零的整数'), findsOneWidget);
    expect(remote.writes, 0);
    await tester.enterText(contextWindow, '16384');

    final position = tester.getCenter(save);
    await tester.drag(scroller, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(tester.getCenter(save), position);
    addTearDown(tester.view.resetViewInsets);
    final screen = find.descendant(
      of: find.byType(ProviderEditor),
      matching: find.byType(Scaffold),
    );
    final scaffold = tester.element(screen);
    final form = scroller;
    final height = tester.getSize(form).height;
    var shellRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (identical(element, scaffold)) shellRebuilds++;
    };
    try {
      for (final bottom in [60.0, 160.0, 240.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();
        expect(tester.getCenter(save), position);
        expect(
          tester.getBottomLeft(form).dy,
          closeTo(
            (tester.view.physicalSize.height - bottom) /
                tester.view.devicePixelRatio,
            .01,
          ),
        );
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    expect(shellRebuilds, 0);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.getSize(form).height, height);
    expect(tester.getCenter(save), position);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(ProviderEditor), findsNothing);
    expect(remote.writes, 1);
    expect(remote.contextWindow, 16384);
  });
}

Widget _editor(_Remote remote) {
  final provider = ModelProvider(
    id: 'deepseek-official',
    name: 'DeepSeek',
    namespace: 'llm-deepseek',
    path: const [],
    settings: {
      'models': [
        for (var i = 0; i < 180; i++)
          {'id': 'model-$i', 'contextWindow': 10000 + i},
      ],
    },
  );
  final models = DshModels(
    remote,
    true,
    const {
      'llm-deepseek': {'revision': 1},
    },
    [provider],
    const {},
  );
  return ProviderScope(
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ProviderEditor(models, provider),
              ),
            ),
            child: const Text('打开编辑器'),
          ),
        ),
      ),
    ),
  );
}

void _reduceModelMotion(WidgetTester tester) {
  final dispatcher = tester.platformDispatcher;
  dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
    disableAnimations: true,
  );
  addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
}

class _Remote implements DshRemote {
  List<ModelJson> platforms = [];
  List<ModelJson> imageProfiles = [];
  List<ModelJson> services = [];
  List<ModelJson> videoProfiles = [];
  int imageReads = 0;
  int pageReads = 0;
  @override
  Future<String> imageSettingsPage(String id, String revision) async {
    pageReads++;
    expect(id, 'image.example');
    expect(revision, '1');
    return '<html><form>AI 页面</form></html>';
  }

  @override
  Future<ModelJson> mediaCatalog() async {
    imageReads++;
    return {
      'platforms': platforms,
      'imageProfiles': imageProfiles,
      'videoProfiles': videoProfiles,
      'services': services,
    };
  }

  @override
  Future<void> saveImageProfile(ModelJson profile) async {
    imageProfiles = [
      {'id': 'image.test', 'revision': 'r1', ...profile, 'pending': false}
        ..remove('apiKey'),
    ];
  }

  @override
  Future<void> saveVideoProfile(ModelJson profile) async {
    expect(profile.containsKey('steps'), isFalse);
    expect(profile.containsKey('size'), isFalse);
    if (profile['remove'] == true) {
      videoProfiles = [];
      return;
    }
    videoProfiles = [
      {
        ...profile,
        'id': 'clip',
        'video': true,
        'createdAt': 300,
        'pending': false,
        'revision': 'v1',
      }..remove('apiKey'),
    ];
  }

  Future<void>? catalogGate;
  bool failNextCatalogRead = false;
  bool hasDeepSeekKey = false;
  int reads = 0;
  int catalogReads = 0;
  int writes = 0;
  int? contextWindow;
  var defaultModel = 'deepseek-flash';

  @override
  Future<ModelJson> describeSettings() async {
    reads++;
    return {
      'writable': true,
      'namespaces': [
        {
          'ns': 'llm-deepseek',
          'revision': 1,
          'value': {
            'apiKeyEnv': 'DEEPSEEK_API_KEY',
            'models': [
              {'id': 'deepseek-flash'},
            ],
          },
        },
        {'ns': 'llm-catalog', 'revision': 1, 'value': <String, Object?>{}},
      ],
    };
  }

  @override
  Future<List<ModelJson>> configurableProviders() async => [
    {
      'provider': 'deepseek-official',
      'displayName': 'DeepSeek',
      'settingsNs': 'llm-deepseek',
      'settingsPath': <String>[],
    },
    {
      'provider': 'anthropic',
      'displayName': 'Anthropic',
      'settingsNs': 'llm-catalog',
      'settingsPath': ['anthropic'],
      'declared': false,
    },
  ];

  @override
  Future<ModelJson> modelCatalog() async {
    catalogReads++;
    if (failNextCatalogRead) {
      failNextCatalogRead = false;
      throw StateError('catalog unavailable');
    }
    if (catalogGate case final gate?) await gate;
    return {
      'default': {'provider': 'deepseek-official', 'model': defaultModel},
      'groups': const [
        {
          'id': 'deepseek-official',
          'models': [
            {'id': 'deepseek-flash', 'name': 'DeepSeek Flash'},
            {'id': 'deepseek-pro', 'name': 'DeepSeek Pro'},
          ],
        },
      ],
    };
  }

  @override
  Future<ModelJson> describeCredentials(List<String> refs) async => {
    if (hasDeepSeekKey && refs.contains('DEEPSEEK_API_KEY'))
      'DEEPSEEK_API_KEY': {'configured': true},
  };

  @override
  Future<Map<String, Object?>> mutateSettings(
    String namespace,
    int revision,
    List<Map<String, Object?>> operations,
  ) async {
    writes++;
    for (final operation in operations) {
      if (operation['path'] is List &&
          (operation['path'] as List).lastOrNull == 'models') {
        final models = (operation['value'] as List).cast<ModelJson>();
        contextWindow =
            models
                    .where((row) => row['id'] == 'model-1')
                    .firstOrNull?['contextWindow']
                as int?;
      }
    }
    return {'revision': revision + 1};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CredentialRemote extends _Remote {
  final removedRefs = <String>[];

  @override
  Future<ModelJson> describeCredentials(List<String> refs) async => {
    if (removedRefs.isEmpty && refs.contains('DEEPSEEK_API_KEY'))
      'DEEPSEEK_API_KEY': {
        'configured': true,
        'source': 'file',
        'writable': true,
      },
  };

  @override
  Future<void> removeCredential(String ref) async => removedRefs.add(ref);

  @override
  Future<ModelJson> modelCatalog() async {
    final catalog = await super.modelCatalog();
    return {
      ...catalog,
      'groups': [
        if (removedRefs.isEmpty) ...catalog['groups'] as List,
        {
          'id': 'deepseek-account',
          'models': [
            {'id': 'deepseek-flash', 'name': 'DeepSeek Flash'},
          ],
        },
      ],
    };
  }
}

class _SharedCredentialRemote extends _CredentialRemote {
  Object? policies;
  Object? removedPreferences;
  @override
  Future<ModelJson> describeSettings() async {
    final settings = await super.describeSettings();
    final providers = {
      'shared': {'apiKeyEnv': 'DEEPSEEK_API_KEY'},
    };
    (settings['namespaces'] as List).addAll(<Map<String, Object>>[
      {
        'ns': DshModels.preferencesNamespace,
        'revision': reads,
        if (reads > 1)
          'user': {'providers': {'shared': {'toolOverrides': {'@example': {'chat:role': <String>[]}}}}},
      },
      {
        'ns': DshModels.customNamespace,
        'revision': 1,
        'value': {'providers': providers},
        'user': {'providers': providers},
      },
      {
        'ns': DshModels.compactionNamespace,
        'revision': 1,
        'user': {
          'modelPolicies': [
            {'provider': 'shared', 'model': 'example'},
            {'provider': 'deepseek-official', 'model': 'other'},
          ],
        },
      },
    ]);
    return settings;
  }

  @override
  Future<List<ModelJson>> configurableProviders() async => [
    ...await super.configurableProviders(),
    {
      'provider': 'shared',
      'settingsNs': DshModels.customNamespace,
      'settingsPath': ['providers', 'shared'],
    },
  ];
  @override
  Future<ModelJson> mutateSettings(
    String namespace,
    int revision,
    List<ModelJson> operations,
  ) async {
    if (namespace == DshModels.compactionNamespace)
      policies = operations.single['value'];
    if (namespace == DshModels.preferencesNamespace) {
      expect(revision, 2);
      removedPreferences = operations;
    }
    return super.mutateSettings(namespace, revision, operations);
  }
}

class _CoverStore extends PreviewStore {
  final ready = Completer<void>();
  final saved = <String, Object?>{};
  bool fail = false;

  @override
  Future<void> save(Map<String, Object?> changed) async {
    await ready.future;
    if (fail) throw StateError('save failed');
    saved.addAll(changed);
  }
}

class _AccountRemote extends _Remote {
  int signOuts = 0;

  @override
  Future<ModelJson> signOutDeepSeek(ModelJson client) async {
    expect(client['version'], '0.1.0');
    signOuts++;
    completed = false;
    return {'status': 'signed-out'};
  }

  int starts = 0, initializations = 0, balanceReads = 0;
  bool completed = false;
  Completer<void>? balanceGate;
  Completer<void>? stateGate;

  @override
  Future<ModelJson> deepSeekAccountState() async {
    await stateGate?.future;
    return {
      'status': completed ? 'credential-stored' : 'signed-out',
      'links': {
        'usageUrl': 'https://platform.deepseek.com/usage',
        'topUpUrl': 'https://platform.deepseek.com/topup',
      },
      if (starts != 0)
        'attempt': {
          'id': 'fixture-id',
          'phase': completed ? 'succeeded' : 'waiting-browser',
          if (!completed)
            'authorizeUrl':
                'https://platform.deepseek.com/dsh/authorize?request=fixture',
        },
    };
  }

  @override
  Future<ModelJson> startDeepSeekSignIn(ModelJson client) {
    starts++;
    expect(client['version'], '0.1.0');
    return deepSeekAccountState();
  }

  @override
  Future<void> initializeAccountModel() async => initializations++;

  @override
  Future<ModelJson> deepSeekBalance(ModelJson client) async {
    balanceReads++;
    await balanceGate?.future;
    return {
      'status': 'ready',
      'value': [
        {'currency': 'CNY', 'balance': '8.20'},
      ],
    };
  }
}

const _protocolSchema = {
  'uid': 0,
  'refs': {
    '0': {
      'dict': {'providers': 1},
    },
    '1': {'inner': 2},
    '2': {
      'dict': {'api': 3},
    },
    '3': {
      'list': [5, 4, 6, 7],
    },
    '4': {'value': 'openai-responses'},
    '5': {'value': 'openai-completions'},
    '6': {'value': 'anthropic-messages'},
    '7': {'value': 'google-generative-ai'},
  },
};

class _ServiceDirectoryRemote extends _Remote {
  final deletedPlatforms = <(String, String)>[];
  @override
  Future<void> removeMediaPlatform(String provider, String revision) async {
    deletedPlatforms.add((provider, revision));
    platforms = platforms.where((p) => p['provider'] != provider).toList();
  }

  int voiceReads = 0;
  @override
  Future<ModelJson> draftVoices(
    Map<String, Object> profile,
    String apiKey, {
    String? cursor,
  }) {
    expect(apiKey, 'voice-test-key');
    return listAccountVoices(profile, cursor: cursor);
  }

  @override
  Future<void> putCredential(String ref, String value) async {
    expect(value, 'voice-test-key');
  }

  @override
  Future<ModelJson> listAccountVoices(
    Map<String, Object> profile, {
    String? cursor,
  }) async {
    voiceReads++;
    return {
      'voices': [
        if (profile['protocol'] == 'plugin:@relink/creator-demo:narrator:voice')
          {'id': 'forest', 'name': '林间', 'category': ''},
        if (profile['protocol'] == 'minimax')
          {'id': 'clone', 'name': '小雨', 'category': 'voice_cloning'},
      ],
      'controls': [],
    };
  }

  final removedRefs = <String>[];

  @override
  Future<void> removeCredential(String ref) async => removedRefs.add(ref);

  static const icons = {
    'qwen-token-plan': 'qwen',
    'qwen-token-plan-cn': 'qwen',
    'qwen-token-plan-individual': 'qwen',
    'radius': 'radius',
    'together': 'together',
    'vercel-ai-gateway': 'vercel',
    'xiaomi': 'xiaomimimo',
    'xiaomi-token-plan-ams': 'xiaomimimo',
    'xiaomi-token-plan-cn': 'xiaomimimo',
    'xiaomi-token-plan-sgp': 'xiaomimimo',
    'zai': 'zai',
    'zai-coding-cn': 'zai',
  };

  var directoryReads = 0;

  @override
  Future<ModelJson> describeSettings() async {
    final settings = await super.describeSettings();
    return {
      ...settings,
      'namespaces': [
        ...settings['namespaces'] as List,
        {
          'ns': DshModels.customNamespace,
          'revision': 1,
          'value': <String, Object?>{},
          'schema': _protocolSchema,
        },
      ],
    };
  }

  @override
  Future<List<ModelJson>> configurableProviders() async {
    directoryReads++;
    return [
      ...await super.configurableProviders(),
      for (final id in ['openrouter', 'xai', ...icons.keys, 'user-relay'])
        {
          'provider': id,
          'settingsNs': DshModels.customNamespace,
          'settingsPath': ['providers', id],
          'declared': id == 'user-relay',
        },
    ];
  }
}

class _CustomProviderRemote extends _Remote {
  _CustomProviderRemote({this.plugin = false});
  final bool plugin;
  String get providerNamespace =>
      plugin ? DshModels.pluginNamespace : DshModels.customNamespace;
  String? discoveryId, writtenCredential;
  List<String>? savedPath;
  ModelJson? savedProfile;
  ModelJson? savedParameters;
  int? savedCreatedAt;
  int preferenceWrites = 0;
  String? savedSelection;

  @override
  Future<ModelJson> describeSettings() async => {
    'writable': true,
    'namespaces': [
      {
        'ns': DshModels.preferencesNamespace,
        'revision': 1,
        'value': {
          'providers': {
            if (savedSelection != null)
              savedPath!.last: {'selectedModel': savedSelection},
          },
        },
      },
      {
        'ns': providerNamespace,
        'revision': 1,
        'value': {
          'providers': {if (savedPath != null) savedPath!.last: savedProfile},
        },
        'schema': _protocolSchema,
      },
    ],
  };

  @override
  Future<List<ModelJson>> configurableProviders() async => [
    if (plugin)
      {
        'provider': 'relink-story',
        'displayName': '离线对话',
        'settingsNs': providerNamespace,
        'settingsPath': ['providers', 'relink-story'],
        'declared': false,
        'defaultBaseURL': 'https://studio.invalid/talk',
      }
    else if (savedPath case final path?)
      {
        'provider': path.last,
        'displayName': savedProfile?['displayName'],
        'settingsNs': DshModels.customNamespace,
        'settingsPath': path,
      },
  ];

  @override
  Future<ModelJson> modelCatalog() async {
    final catalog = await super.modelCatalog();
    final id = savedPath?.last;
    if (id == null) return catalog;
    return {
      ...catalog,
      'groups': [
        ...(catalog['groups'] as List),
        {
          'id': id,
          'models': plugin
              ? [
                  {'id': 'test-model'},
                ]
              : savedProfile?['models'] ?? const [],
        },
      ],
    };
  }

  @override
  Future<List<ModelJson>> discoverModels(ModelJson draft) async {
    discoveryId = draft['provider'] as String;
    if (plugin) expect(draft.containsKey('apiKey'), isFalse);
    if (savedProfile?['models'] case final List models)
      return models.cast<ModelJson>();
    return [
      {'id': 'test-model'},
    ];
  }

  @override
  Future<ModelJson> mutateSettings(
    String namespace,
    int revision,
    List<ModelJson> operations,
  ) async {
    if (namespace == DshModels.preferencesNamespace) {
      preferenceWrites++;
      for (final op in operations) {
        final path = op['path'] as List;
        if (path.last == 'selectedModel') {
          expect(path, ['providers', savedPath!.last, 'selectedModel']);
          savedSelection = op['value'] as String;
        }
        if (path.last == 'parameters')
          savedParameters = op['value'] as ModelJson;
        if (path.last == 'createdAt') savedCreatedAt = op['value'] as int;
      }
      return {'revision': revision + 1};
    }
    expect(namespace, providerNamespace);
    writes++;
    savedPath = (operations.single['path'] as List).cast<String>();
    savedProfile = operations.single['value'] as ModelJson;
    return {'revision': revision + 1};
  }

  @override
  Future<void> putCredential(String ref, String value) async {
    writtenCredential = ref;
  }
}

class _ConnectedChat extends ChatState {
  _ConnectedChat(
    this.dshConnection, [
    PreviewStore store = const PreviewStore(),
  ]) : super(store);

  @override
  final DshRemote dshConnection;
}

class _ServiceStore extends PreviewStore {
  const _ServiceStore();

  @override
  Future<void> save(Map<String, Object?> changed) async {}
}
