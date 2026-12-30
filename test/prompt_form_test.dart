import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart'
    show debugPrintLayouts, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relink/chat_state.dart';
import 'package:relink/chat_display.dart';
import 'package:relink/message_menu.dart' show ReplyMenu;
import 'package:relink/message_frame.dart' show MessageReplyActions;
import 'package:relink/voice_output_widgets.dart' show VoiceReadAloudButton;
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/prompt_form_card.dart';
import 'package:relink/dsh_timeline.dart';
import 'package:relink/role_catalog.dart';
import 'package:relink/rich_message.dart';

const portrait = {
  'id': '123456789abc',
  'type': 'prompt-form',
  'title': '动态形象',
  'prompt': true,
  'intro': '请根据参考图制作一段动态头像。',
  'fields': [
    {'label': '用户需求', 'hint': '例如，圣诞节主题'},
    {
      'label': '动作类型',
      'options': ['待机', '运行中', '开心'],
      'initial': '开心',
    },
    {'label': '动作描述', 'optional': true, 'hint': '选填，留空让 AI 发挥'},
    {
      'label': '循环方式',
      'options': ['自然循环，首尾衔接', '播放一次，自然收尾'],
      'initial': '播放一次，自然收尾',
    },
  ],
  'outro': '让画面适合正方形头像。',
};
const generic = {
  'id': '123456789abd',
  'type': 'prompt-form',
  'title': '搭配衣服',
  'fields': [
    {'label': '主题', 'hint': '自己填写'},
    {
      'label': '色系',
      'options': ['冷色', '暖色'],
      'initial': '暖色',
    },
    {'label': '饰品', 'optional': true},
  ],
};

class _Remote implements DshRemote {
  _Remote([this.card = portrait]);
  final Map<String, Object> card;
  int resolves = 0;
  @override
  Future<Object?> resolveRichMessage(
    String sessionId,
    String requestId,
    String id,
  ) async {
    resolves++;
    return card;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Chat extends ChatState {
  _Chat({this.work = true}) : super(const PreviewStore());
  final bool work;
  final sent = <String>[];
  @override
  String get activeRole => '小测';
  @override
  Conversation get current => Conversation(
    'id',
    '小测',
    [],
    dshSession: 'room',
    workId: work ? 'work' : null,
  );
  @override
  bool send(String text, {bool Function()? hasDraft}) {
    sent.add(text);
    return true;
  }
}

Widget view(RichMessage msg, _Chat chat) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: PromptFormCard(message: msg, role: '小测', chat: chat),
    ),
  ),
);

void main() {
  test(
    'prompt forms are separate from quick replies and survive history',
    () async {
      final remote = _Remote();
      final row = DshChatRow({
        'node': <String, Object?>{
          'kind': 'assistant-step',
          'key': 'step',
          'visibility': 'visible',
          'data': <String, Object?>{
            'turn': 2,
            'status': 'settled',
            'blocks': [
              <String, Object?>{
                'kind': 'text',
                'text': '【富消息:123456789abc】\n\n【富消息:123456789abc】',
              },
            ],
          },
        },
      });
      final rows = await assistantCardReply(
        remote,
        'room',
        'request',
        row,
        'm',
      );
      expect(remote.resolves, 1);
      final restored = decodeConversations(
        encodeConversations([Conversation('id', '小测', rows!, workId: 'work')]),
      );
      final rich = restored.single.messages.last.richMessage!;
      expect(rich.isTemplate, isFalse);
      expect(rich.choices, isNull);
      expect(rich.toJson(), portrait);
      expect(RichMessage.read(generic)!.toJson(), generic);
      expect(RichMessage.read({...generic, 'prompt': 'true'}), isNull);
      expect(
        RichMessage.read({
          ...generic,
          'fields': [
            {
              'label': '动作类型',
              'options': ['待机', '运行中'],
              'initial': '挥手告别',
            },
          ],
        })!.form!.fields.single.initial,
        '挥手告别',
      );
      for (final f in [
        {'label': '【富消息:123456789abc】'},
        {
          'label': '主题',
          'options': ['a', 'a'],
        },
        {'label': '主题', 'optional': 'yes'},
      ]) {
        expect(
          RichMessage.read({
            ...generic,
            'fields': [f],
          }),
          isNull,
        );
      }
      expect(RichMessage.read({...portrait, 'fields': []}), isNull);
    },
  );
  testWidgets(
    'prompt form keeps sibling editors and submits exactly the copied text only on send',
    (t) async {
      t.view.physicalSize = const Size(320, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final chat = _Chat();
      addTearDown(chat.dispose);
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      final msg = RichMessage.read(portrait)!;
      await t.pumpWidget(view(msg, chat));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final button = find.text(label).last;
        await t.ensureVisible(button);
        await t.pumpAndSettle();
        await t.tap(button);
        await t.pumpAndSettle();
      }

      final input = find.byType(TextField).first;
      final sibling = find.byKey(const ValueKey(2));
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(t.widget<TextField>(sibling).controller!.text, isEmpty);
      final other = t.widget<TextField>(sibling);
      final title = t.widget(find.text('动态形象'));
      final editor = t.state<EditableTextState>(
        find.byType(EditableText).first,
      );
      await t.enterText(input, '圣诞');
      await t.pumpAndSettle();
      final header = t.renderObject(find.text('动态形象'));
      final headerName = '${header.toStringShort()} ';
      final prevPrint = debugPrint,
          prevLayout = debugPrintLayouts,
          prevPaint = debugOnProfilePaint,
          prevBuild = debugOnRebuildDirtyWidget;
      int builds = 0, layouts = 0, paints = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is PromptFormCard ||
            identical(element.widget, title))
          builds++;
        prevBuild?.call(element, builtOnce);
      };
      debugPrintLayouts = true;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('Laying out (') ?? false) {
          if (message!.contains(headerName)) layouts++;
          return;
        }
        prevPrint(message, wrapWidth: wrapWidth);
      };
      debugOnProfilePaint = (obj) {
        if (identical(obj, header)) paints++;
        prevPaint?.call(obj);
      };
      try {
        for (int i = 1; i <= 20; i++) {
          await t.enterText(input, '圣诞节主题' * i);
          await t.pump();
          expect(t.widget<TextField>(sibling), same(other));
          expect(t.widget(find.text('动态形象')), same(title));
          expect(
            t.state<EditableTextState>(find.byType(EditableText).first),
            same(editor),
          );
        }
      } finally {
        debugOnRebuildDirtyWidget = prevBuild;
        debugPrintLayouts = prevLayout;
        debugPrint = prevPrint;
        debugOnProfilePaint = prevPaint;
      }
      expect([builds, layouts, paints], [0, 0, 0]);
      await t.enterText(input, '圣诞节主题');
      await t.pumpAndSettle();
      expect(find.text('播放一次，自然收尾'), findsOneWidget);
      expect(find.byType(OutlinedButton), findsWidgets);
      await t.tap(find.byTooltip('动作类型建议'));
      await t.pumpAndSettle();
      await tap('运行中');
      expect(find.text('运行中'), findsOneWidget);
      await t.tap(find.byTooltip('动作类型建议'));
      await t.pumpAndSettle();
      await tap('自己输入');
      final action = t.widget<TextField>(find.byKey(const ValueKey(1)));
      expect(action.focusNode!.hasFocus, isTrue);
      expect(
        action.controller!.selection.textInside(action.controller!.text),
        '运行中',
      );
      await t.enterText(find.byKey(const ValueKey(1)), '转圈撒花');
      await t.tap(find.byTooltip('循环方式建议'));
      await t.pumpAndSettle();
      await tap('自然循环，首尾衔接');
      expect(find.text('自然循环，首尾衔接'), findsOneWidget);
      await tap('复制提示词');
      expect(copied, contains('用户需求：圣诞节主题'));
      expect(copied, contains('动作类型：转圈撒花'));
      expect(copied, isNot(contains('动作描述')));
      await tap('完全自定义');
      expect(t.widget<TextField>(input).controller!.text, copied);
      await t.enterText(input, '自由创作\n让围巾飘起来');
      await tap('返回填空');
      expect(t.widget<TextField>(input).controller!.text, '圣诞节主题');
      await tap('完全自定义');
      await tap('复制提示词');
      expect(copied, '自由创作\n让围巾飘起来');
      expect(chat.sent, isEmpty);
      await tap('发送');
      expect(chat.sent, [copied]);
      await t.pumpWidget(view(msg, chat));
      expect(chat.sent, hasLength(1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
    },
  );
  testWidgets('work timeline shows the form and sends only the filled reply', (
    t,
  ) async {
    final remote = _Remote();
    final owner = _Chat();
    final session = DshChat(remote, 'room');
    addTearDown(owner.dispose);
    addTearDown(session.dispose);
    session.nodes.apply({
      'cursor': {'epoch': 'forms', 'version': 1},
      'snapshot': {
        'order': ['in', 'out'],
        'nodes': [
          {
            'node': {
              'key': 'in',
              'kind': 'user',
              'visibility': 'visible',
              'data': {
                'turn': 1,
                'source': {'kind': 'user', 'rpcId': 'request'},
                'content': [
                  {'type': 'text', 'text': '帮我做开心的动态形象'},
                ],
              },
            },
          },
          {
            'node': {
              'key': 'out',
              'kind': 'assistant-step',
              'visibility': 'visible',
              'data': {
                'turn': 1,
                'status': 'settled',
                'blocks': [
                  {'kind': 'text', 'text': '【富消息:123456789abc】'},
                ],
              },
            },
          },
        ],
      },
    });
    final messages = await assistantCardReply(
      remote,
      'room',
      'request',
      session.nodes.row('out').value!,
      'answer',
    );
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: session,
            role: const ChatRole('小测', ''),
            choiceChat: owner,
            companionMessages: messages!,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(PromptFormCard), findsOneWidget);
    expect(find.textContaining('【富消息:'), findsNothing);
    await t.enterText(find.byType(TextField).first, '下雪的圣诞夜');
    await t.enterText(find.byKey(const ValueKey(1)), '抱着热可可打喷嚏');
    await t.pumpAndSettle();
    expect(owner.sent, isEmpty);
    await t.ensureVisible(find.text('发送'));
    await t.pumpAndSettle();
    await t.tap(find.text('发送'));
    await t.pumpAndSettle();
    expect(
      owner.sent.single,
      '请根据参考图制作一段动态头像。\n用户需求：下雪的圣诞夜\n动作类型：抱着热可可打喷嚏\n循环方式：播放一次，自然收尾\n让画面适合正方形头像。',
    );
    expect(remote.resolves, 1);
    expect(t.takeException(), isNull);
  });
  for (final kind in ['prompt form', 'quick replies', 'model key']) {
    final form = kind == 'prompt form';
    final keyCard = kind == 'model key';
    testWidgets('assistant toolbar for $kind uses the actual card once', (
      t,
    ) async {
      t.view.physicalSize = const Size(410, 1150);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final owner = _Chat();
      addTearDown(owner.dispose);
      final remote = _Remote(
        keyCard
            ? const {
                'id': '123456789abc',
                'type': 'model-key',
                'title': 'Cloud',
                'kind': 'chat',
                'provider': 'openai-completions',
                'model': 'test-model',
                'baseURL': 'https://studio.invalid/v1',
              }
            : form
            ? portrait
            : const {
                'id': '123456789abc',
                'type': 'choices',
                'title': '去哪里？',
                'kind': 'reply',
                'options': ['海边', '公园'],
              },
      );
      final session = DshChat(remote, 'room');
      addTearDown(session.dispose);
      session.messageActions.value = true;
      DshJson node(String key, String kind, DshJson data) => {
        'node': {
          'key': key,
          'kind': kind,
          'visibility': 'visible',
          'data': {'turn': 1, ...data},
        },
      };
      final reply = <String, Object?>{
        'turn': 1,
        'status': 'settled',
        'blocks': [
          {
            'kind': 'text',
            'text': '${form ? "" : "看一下这些选项。\n\n"}【富消息:123456789abc】',
          },
        ],
      };
      session.nodes.apply({
        'cursor': {'epoch': 'test', 'version': 1},
        'snapshot': {
          'order': ['in', 'out', 'tail'],
          'nodes': [
            node('in', 'user', {
              'seq': 1,
              'source': {'kind': 'user', 'rpcId': 'req'},
              'content': [
                {'type': 'text', 'text': '给我一张卡'},
              ],
            }),
            node('out', 'assistant-step', reply),
            node('tail', 'turn-tail', {
              'seq': 5,
              'closing': reply,
              'tokenUsage': {
                'totalTokens': 16110,
                'uncachedInputTokens': 177,
                'cacheReadTokens': 15744,
                'cacheWriteTokens': 0,
                'outputTokens': 189,
                'reasoningTokens': 36,
                'routes': [
                  {'provider': 'deepseek-account', 'model': 'deepseek-flash'},
                ],
              },
            }),
          ],
        },
      });
      final messages = (await assistantCardReply(
        remote,
        'room',
        'req',
        session.nodes.row('out').value!,
        'out',
      ))!;
      final calls = <ReplyAction>[];
      final retried = <DshChatRow>[];
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      Widget page(bool toolbar, {bool busy = false}) => MaterialApp(
        home: Scaffold(
          body: DshTimeline(
            chat: session,
            choiceChat: owner,
            layout: ReplyMode.assistant,
            display: ChatDisplay(replyToolbar: toolbar),
            showNewTurn: busy,
            companionMessages: messages,
            role: const ChatRole('小测', ''),
            voiceOutput: owner.voiceOutput,
            onRetry: retried.add,
            onQuote: (_) {},
            replyMenu: (input, message) => ReplyMenu((action, text, _) async {
              expect(message, same(messages.last));
              expect(input.inputRequestId, 'req');
              expect(text, copied);
              calls.add(action);
            }),
          ),
        ),
      );
      await t.pumpWidget(page(true));
      await t.pumpAndSettle();
      final bar = find.byType(MessageReplyActions);
      expect(bar, findsOneWidget);
      final actions = t.widget<MessageReplyActions>(bar);
      final voice = actions.voice as VoiceReadAloudButton;
      expect(voice.text, actions.text);
      for (final label in ['复制回复', '重新生成', '更多消息操作']) {
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      if (form) {
        await t.enterText(find.byType(TextField).first, '未提交的草稿');
        await t.pumpAndSettle();
        expect(t.widget(bar), same(actions));
      }
      await t.pumpWidget(page(true, busy: true));
      await t.pump();
      expect(t.widget<MessageReplyActions>(bar).busy, isTrue);
      for (final label in ['复制回复', '重新生成', '更多消息操作']) {
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      await t.tap(find.bySemanticsLabel('重新生成'), warnIfMissed: false);
      expect(retried, isEmpty);
      await t.pumpWidget(page(true));
      await t.pumpAndSettle();
      if (form) expect(find.text('未提交的草稿'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('复制回复'));
      await t.pumpAndSettle();
      if (keyCard) {
        expect(find.text('填写密钥'), findsOneWidget);
        expect(copied, isNot(contains('studio.invalid')));
      }
      expect(
        copied,
        contains(
          keyCard
              ? 'Cloud'
              : form
              ? '动作类型：开心'
              : '去哪里？\n海边\n公园',
        ),
      );
      expect(copied, isNot(contains('【富消息:')));
      expect(copied, isNot(contains('未提交的草稿')));
      await t.tap(find.bySemanticsLabel('重新生成'));
      expect(retried.single.inputRequestId, 'req');
      await t.tap(find.bySemanticsLabel('更多消息操作'));
      await t.pumpAndSettle();
      expect(find.text('编辑消息'), findsOneWidget);
      expect(find.text('删除消息'), findsOneWidget);
      expect(
        t.getCenter(find.text('用量')).dy,
        lessThan(t.getCenter(find.text('删除消息')).dy),
      );
      await t.tap(find.text('用量'));
      await t.pumpAndSettle();
      for (final value in [
        '本轮用量',
        '16,110 tok',
        'deepseek-account/deepseek-flash',
        '98.9%',
        '177 tok',
        '15,744 tok',
        '0 tok',
        '189 tok',
        '36 tok',
      ]) {
        expect(find.text(value), findsOneWidget);
      }
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      expect(calls, isEmpty);
      await t.tap(find.bySemanticsLabel('更多消息操作'));
      await t.pumpAndSettle();
      await t.tap(find.text('在新聊天中创建分支'));
      await t.pumpAndSettle();
      expect(calls, [ReplyAction.branch]);
      await t.pumpWidget(page(false));
      await t.pumpAndSettle();
      expect(bar, findsNothing);
      if (!form) {
        final title = find.text(keyCard ? 'Cloud' : '去哪里？');
        await t.longPress(title);
        await t.pumpAndSettle();
        await t.tap(find.text('选择文字'));
        await t.pumpAndSettle();
        final area = t.state<SelectionAreaState>(
          find.ancestor(of: title, matching: find.byType(SelectionArea)).first,
        );
        expect(area.selectableRegion.selectionEndpoints, hasLength(2));
      }
      expect(remote.resolves, 1);
      expect(owner.sent, isEmpty);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'setup form selects captions and edits fields without opening message actions',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view.physicalSize = const Size(400, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final chat = _Chat(work: false);
      addTearDown(chat.dispose);
      const url = 'https://api.example.test/v1';
      const intro = '先确认一下接口信息';
      final card = RichMessage.read({
        ...generic,
        'title': '第三方生图服务信息',
        'intro': intro,
        'fields': [
          {'label': '服务名'},
          {'label': '接口地址'},
          {'label': '模型名'},
        ],
        'outro': '填好后我接着配。',
      })!;
      final messenger = t.binding.defaultBinaryMessenger;
      String? clipboard;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map)['text'] as String;
            return null;
          case 'Clipboard.hasStrings':
            return {'value': clipboard != null};
          case 'Clipboard.getData':
            return {'text': clipboard};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DshTimeline(
              chat: null,
              choiceChat: chat,
              layout: ReplyMode.assistant,
              role: const ChatRole('小测', ''),
              onQuote: (_) {},
              companionMessages: [
                Message(
                  'card',
                  '',
                  user: false,
                  companionGroup: 'card-reply:form',
                  richMessage: card,
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('完全自定义'), findsNothing);
      expect(find.text('复制提示词'), findsNothing);
      expect(find.text('发送'), findsNothing);
      final name = find.byKey(const ValueKey(0));
      final address = find.byKey(const ValueKey(1));
      final model = find.byKey(const ValueKey(2));
      final controller = t.widget<TextField>(name).controller!;
      final local = MaterialLocalizations.of(t.element(name));
      await t.enterText(name, url);
      await t.pumpAndSettle();
      await t.longPress(find.text(intro));
      await t.pumpAndSettle();
      expect(find.text('复制文字'), findsOneWidget);
      expect(find.text('引用'), findsOneWidget);
      await t.tap(find.text('选择文字'));
      await t.pumpAndSettle();
      final area = t.state<SelectionAreaState>(
        find.ancestor(
          of: find.text(intro),
          matching: find.byType(SelectionArea),
        ),
      );
      expect(area.selectableRegion.selectionEndpoints, hasLength(2));
      expect(controller.text, url);
      await t.tap(find.text(intro));
      await t.pumpAndSettle();
      await t.tap(name);
      await t.pumpAndSettle();
      await t.longPressAt(
        t.getTopLeft(find.byType(EditableText).first) + const Offset(24, 10),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-message-menu')), findsNothing);
      expect(controller.selection.isCollapsed, isFalse);
      if (controller.selection.textInside(url) != url) {
        if (find.text(local.selectAllButtonLabel).evaluate().isEmpty) {
          await t.tap(find.byTooltip(local.moreButtonTooltip));
          await t.pumpAndSettle();
        }
        await t.tap(find.text(local.selectAllButtonLabel));
        await t.pumpAndSettle();
      }
      expect(controller.selection.textInside(url), url);
      await t.tap(find.text(local.cutButtonLabel));
      await t.pumpAndSettle();
      expect(clipboard, url);
      expect(controller.text, isEmpty);
      await t.longPress(address);
      await t.pumpAndSettle();
      await t.tap(find.text(local.pasteButtonLabel));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(address).controller!.text, url);
      await t.enterText(name, '示例');
      await t.enterText(model, 'demo');
      await t.pumpAndSettle();
      expect(chat.sent, isEmpty);
      await t.tap(find.text('提交给助手'));
      await t.pumpAndSettle();
      expect(chat.sent, ['服务名：示例\n接口地址：$url\n模型名：demo']);
      expect(find.text('已提交'), findsOneWidget);
      expect(t.widget<TextField>(address).readOnly, isTrue);
      await t.longPressAt(
        t.getTopLeft(find.byType(EditableText).at(1)) + const Offset(24, 10),
      );
      await t.pumpAndSettle();
      expect(find.text(local.copyButtonLabel), findsOneWidget);
      expect(find.text(local.cutButtonLabel), findsNothing);
      expect(chat.sent, hasLength(1));
    },
  );

  testWidgets('ordinary chat submits generic fields only by explicit send', (
    t,
  ) async {
    final chat = _Chat(work: false);
    addTearDown(chat.dispose);
    await t.pumpWidget(view(RichMessage.read(generic)!, chat));
    await t.enterText(find.byType(TextField).first, '夏天');
    await t.pumpAndSettle();
    expect(chat.sent, isEmpty);
    await t.tap(find.text('提交给助手'));
    await t.pumpAndSettle();
    expect(chat.sent, ['主题：夏天\n色系：暖色']);
  });
}
