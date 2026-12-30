import 'dart:async';
import 'dart:io';

import 'package:relink/chat_state.dart';
import 'package:relink/companion_reply.dart';
import 'package:relink/dsh_chat.dart';
import 'package:relink/dsh_companion.dart';
import 'package:relink/dsh_remote.dart';
import 'package:relink/sticker_message.dart';
import 'package:relink/voice_output.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _VoiceTestRemote implements DshRemote {
  final requests = <({String text, String? emotion})>[];
  final inFlight = <Completer<Uint8List>>[];
  final secondRequest = Completer<void>();
  int cancellations = 0;
  final stops = <String>[];

  @override
  Future<void> stopChat(String sessionId) async => stops.add(sessionId);

  @override
  Future<Uint8List> synthesizeVoice(
    Map<String, Object> profile,
    String text, {
    String? emotion,
    bool readAloud = false,
    Future<void>? cancelled,
  }) {
    requests.add((text: text, emotion: emotion));
    cancelled?.then((_) => cancellations++);
    final result = Completer<Uint8List>();
    inFlight.add(result);
    if (requests.length == 2) secondRequest.complete();
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('turn wait ignores old replies and ends on close or disposal', (
    tester,
  ) async {
    final chat = DshChat(_VoiceTestRemote(), 'long-reply');
    final state = chat.nodes.state;
    state.value = {
      'latestTurn': {'id': 2, 'status': 'closed'},
    };
    var completed = 0;
    final pending = chat.waitForTurn(2).then((_) => completed++);
    final opening = expectLater(
      chat.waitFor((_) => false),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(minutes: 3));
    await opening;
    expect(completed, 0);
    state.value = {
      'latestTurn': {'id': 3, 'status': 'closed'},
    };
    await pending;
    expect(completed, 1);
    final disposed = expectLater(
      chat.waitForTurn(3),
      throwsA(isA<DshRemoteError>()),
    );
    chat.dispose();
    await disposed;
  });

  testWidgets('long companion turn stays active and stoppable after 120s', (
    tester,
  ) async {
    final remote = _VoiceTestRemote();
    final chat = DshChat(remote, 'long-turn');
    addTearDown(chat.dispose);
    final turns = <int>[];
    var closed = 0;
    var active = true;
    var submissions = 0;
    final delivery = deliverDshCompanion(
      chat: chat,
      previousTurn: 3,
      pacing: null,
      isActive: () => active,
      submit: () async {
        submissions++;
        chat.nodes.state.value = {
          'latestTurn': {'id': 4, 'status': 'open'},
        };
      },
      onTurn: turns.add,
      onBubbles: (_, _, _) => null,
      onClosed: () async {
        closed++;
      },
      onNotice: fail,
    );
    await tester.pump();
    chat.status.value = 'DSH 正在重连…';
    await tester.pump(const Duration(seconds: 121));
    chat.status.value = null;
    for (var step = 0; step < 100; step++) {
      chat.nodes.state.value = {
        'latestTurn': {'id': 4, 'status': 'open', 'step': step},
      };
    }
    await tester.pump(const Duration(minutes: 5));
    expect(closed, 0);
    expect(turns, [4]);
    expect(submissions, 1);
    expect(chat.nodes.onSettledStep, isNotNull);
    active = false;
    await chat.stop();
    expect(remote.stops, ['long-turn']);
    expect(closed, 0);
    chat.nodes.state.value = {
      'latestTurn': {
        'id': 4,
        'status': 'closed',
        'reason': {'kind': 'interrupted'},
      },
    };
    await delivery;
    expect(closed, 1);
    expect(chat.nodes.onSettledStep, isNull);
  });

  testWidgets(
    'voice starts at its turn and following text keeps its typing delay',
    (tester) async {
      final chat = DshChat(_VoiceTestRemote(), 'voice-pacing');
      addTearDown(chat.dispose);
      final voice = Completer<void>();
      final shown = <String>[];
      var started = false;
      const before = '等一下';
      const after = '然后这句';
      final delivery = deliverDshCompanion(
        chat: chat,
        previousTurn: 0,
        pacing: CompanionPacing(),
        synthesizesVoice: true,
        isActive: () => true,
        submit: () async {
          chat.nodes.apply({
            'cursor': {'epoch': 'voice-pacing', 'version': 1},
            'snapshot': {
              'order': ['reply'],
              'latestTurn': {
                'id': 1,
                'status': 'closed',
                'reason': {'kind': 'completed'},
              },
              'nodes': [
                {
                  'node': {
                    'key': 'reply',
                    'kind': 'assistant-step',
                    'visibility': 'visible',
                    'data': {
                      'turn': 1,
                      'status': 'settled',
                      'blocks': [
                        {
                          'kind': 'text',
                          'text': '$before\n\n【语音】先听我说。\n\n$after',
                        },
                      ],
                    },
                  },
                },
              ],
            },
          });
        },
        onTurn: (_) {},
        onBubbles: (_, bubbles, _) {
          final text = bubbles.single.text;
          if (voiceLine(text) != null) {
            started = true;
            return voice.future.then((_) => shown.add('语音'));
          }
          shown.add(text);
          return null;
        },
        onClosed: () async {},
        onNotice: fail,
      );
      await tester.pump();
      expect(shown, isEmpty);
      expect(chat.nodes.replyOutput.value, isTrue);
      expect(started, false);
      await tester.pump(companionBubbleDelay(before));
      expect(shown, [before]);
      expect(started, true);
      await tester.pump(const Duration(seconds: 2));
      expect(shown, [before]);
      voice.complete();
      await tester.pump();
      expect(shown, [before, '语音']);
      await tester.pump(
        companionBubbleDelay(after) - const Duration(milliseconds: 1),
      );
      expect(shown, [before, '语音']);
      expect(chat.nodes.replyOutput.value, isTrue);
      await tester.pump(const Duration(milliseconds: 1));
      await delivery;
      expect(shown, [before, '语音', after]);
      expect(chat.nodes.replyOutput.value, isFalse);
    },
  );

  for (final stop in [false, true]) {
    test(
      'text stays behind its voice floor until it can appear (stop=$stop)',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'relink-voice-order-',
        );
        addTearDown(() => temp.delete(recursive: true));
        final output = VoiceOutput(
          null,
          (_) async {},
          storageDirectory: () async => temp,
        );
        addTearDown(output.dispose);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const playback = MethodChannel('app.rp.preview/voice_output');
        var durationReads = 0;
        messenger.setMockMethodCallHandler(playback, (call) async {
          if (call.method != 'duration') return null;
          durationReads++;
          return 10000;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(playback, null));
        final remote = _VoiceTestRemote();
        final turn = VoiceOutputTurn();
        final profile = VoiceOutputProfile(
          name: 'test',
          protocol: VoiceProtocol.elevenlabs,
          base: VoiceProtocol.elevenlabs.base,
          model: VoiceProtocol.elevenlabs.model,
          voice: 'voice',
        );
        final shown = <PreparedCompanionParagraph>[];
        final delivery = publishCompanionParagraphs(
          [
            for (final (index, text) in [
              '先跟你说',
              '【语音】你听这个',
              '再送一个',
              '【语音】还有一句',
            ].indexed)
              (index: index, text: text),
          ],
          isActive: () => !turn.cancelled,
          prepare: (paragraph) => switch (voiceLine(paragraph.text)) {
            final line? => output.prepareCompanion(remote, profile, line, turn),
            _ => null,
          },
          publish: shown.addAll,
        )!;
        expect(shown.map((item) => item.paragraph.index), [0]);
        expect(remote.requests, hasLength(1));
        expect(durationReads, 0);
        if (stop) {
          turn.cancel();
          await delivery;
          remote.inFlight.first.complete(Uint8List.fromList([73, 68, 51]));
          expect(shown.map((item) => item.paragraph.index), [0]);
          expect(remote.requests, hasLength(1));
          expect(durationReads, 0);
        } else {
          remote.inFlight.first.complete(Uint8List.fromList([73, 68, 51]));
          await remote.secondRequest.future.timeout(const Duration(seconds: 5));
          expect(shown.map((item) => item.paragraph.index), [0, 1, 2]);
          final voice = shown[1].media! as VoiceMessage;
          final loaded = output.clipDetails(voice.clip!);
          expect(loaded, isA<SynchronousFuture<VoiceClip?>>());
          expect((await loaded)?.duration.inSeconds, 10);
          expect(durationReads, 1);
          remote.inFlight.last.completeError(
            const DshRemoteError('voice', '合成失败'),
          );
          await delivery;
          expect(shown.map((item) => item.paragraph.index), [0, 1, 2, 3]);
          final failed = shown.last.media! as VoiceMessage;
          expect(failed.transcript, '还有一句');
          expect(await output.clipDetails(failed.clip!), isNull);
          expect(durationReads, 1);
        }
      },
    );
  }

  test(
    'a sticker is recognized after the paragraph closes and saves only its image id',
    () {
      const id = '0123456789abcdef0123456789abcdef';
      const proof = 'aBcdefghijklmnopqrstuv';
      final paragraphs = CompanionParagraphs();
      paragraphs.add('第一句\n\n【表情');
      paragraphs.add('包:$id:$proof】\n');
      expect(paragraphs.bubbles, ['第一句']);
      paragraphs.add('\n第三句');
      paragraphs.finish();
      expect(paragraphs.bubbles.map(stickerSelection), [
        null,
        (id: id, proof: proof),
        null,
      ]);
      expect(stickerSelection('【表情包:42】'), (id: '42', proof: ''));
      expect(stickerSelection('【表情包：2】'), (id: '2', proof: ''));
      expect(stickerSelection('【表情包:0】'), isNull);
      expect(stickerSelection('正文【表情包:2】'), isNull);
      expect(stickerSelection('正文【表情包:$id:$proof】'), isNull);
      final message = Message('sticker', '', user: false, stickerId: id);
      expect(message.toJson().values, isNot(contains(proof)));
      final reopened = Message.fromJson(message.toJson());
      expect(reopened.stickerId, id);
      expect(reopened.replyText(null), stickerPreview);
    },
  );

  for (final stop in [false, true]) {
    test(
      'companion delivery preserves order around a pending sticker (stop=$stop)',
      () async {
        final chat = DshChat(_VoiceTestRemote(), 'sticker-test');
        addTearDown(chat.dispose);
        final verified = Completer<void>();
        final published = <String>[];
        var active = true;
        DshJson row(String key, List<DshJson> blocks) => {
          'node': {
            'key': key,
            'kind': 'assistant-step',
            'visibility': 'visible',
            'data': {'turn': 1, 'status': 'settled', 'blocks': blocks},
          },
        };
        final delivery = deliverDshCompanion(
          chat: chat,
          previousTurn: 0,
          pacing: null,
          isActive: () => active,
          submit: () async {
            chat.nodes.apply({
              'cursor': {'epoch': 'sticker', 'version': 1},
              'snapshot': {
                'order': ['tool-step', 'final-step'],
                'latestTurn': {
                  'id': 1,
                  'status': 'closed',
                  'reason': {'kind': 'completed'},
                },
                'nodes': [
                  row('tool-step', [
                    {'kind': 'text', 'text': '图片'},
                    {'kind': 'tool-call', 'name': stickerSearchTool},
                  ]),
                  row('final-step', [
                    {'kind': 'text', 'text': '之后的文字'},
                  ]),
                ],
              },
            });
          },
          onTurn: (_) {},
          onBubbles: (_, bubbles, stage) {
            if (stage) {
              return verified.future.then((_) {
                if (active) published.add(bubbles.single.text);
              });
            }
            published.addAll(bubbles.map((bubble) => bubble.text));
            return null;
          },
          onClosed: () async {},
          onNotice: (notice) => fail(notice),
        );
        await Future<void>.delayed(Duration.zero);
        expect(published, isEmpty);
        active = !stop;
        verified.complete();
        await delivery;
        expect(published, stop ? isEmpty : ['图片', '之后的文字']);
      },
    );
  }

  test('blank lines split plain replies without a bubble limit', () {
    expect(companionBubbles('\n嗯\n\n第二句\r\n \t\r\n第三句\n\n\n第四句\n'), [
      '嗯',
      '第二句',
      '第三句',
      '第四句',
    ]);
    expect(companionBubbles('嗯'), ['嗯']);
    expect(companionBubbles(' \r\n\t\n '), isEmpty);
  });

  test(
    'single line breaks and literal punctuation stay in the same bubble',
    () {
      const multiline = '第一句\n第二句\r\n第三句';
      expect(companionBubbles(multiline), [multiline]);
      const literal = r'{"reply":"保留 \n 和引号"}';
      expect(companionBubbles(literal), [literal]);
    },
  );

  test(
    'inbox skips blank lines after a reaction and folds the reply into one line',
    () {
      // The reaction goes on the user's bubble. DSH leaves the paragraph breaks.
      const text = '\n\n给你点上啦——一个笑脸！😊✨\r\n\r\n还要别的吗？';
      expect(companionInboxPreview(text), '给你点上啦——一个笑脸！😊✨ 还要别的吗？');
      expect(companionInboxPreview('\t  第一段\u2028第二段  '), '第一段 第二段');
      expect(companionInboxPreview('\n' * 80 + '看得见'), '看得见');
      expect(companionInboxPreview(' \r\n '), isEmpty);
    },
  );

  test('the inbox preview truncates without splitting visible characters', () {
    const emoji = '👨‍👩‍👧';
    final visible = '${'中' * 47}$emoji';
    expect(companionInboxPreview(visible), visible);
    expect(companionInboxPreview('${visible}余下的正文'), '$visible…');
  });

  test(
    'voice output waits for completed paragraphs and saves the fallback',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'relink-voice-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final output = VoiceOutput(
        null,
        (_) async {},
        storageDirectory: () async => directory,
      );
      addTearDown(output.dispose);
      final profile = VoiceOutputProfile(
        name: 'test',
        protocol: VoiceProtocol.elevenlabs,
        base: VoiceProtocol.elevenlabs.base,
        model: VoiceProtocol.elevenlabs.model,
        voice: 'test-voice',
      );
      final remote = _VoiceTestRemote();
      final turn = VoiceOutputTurn();
      final paragraphs = CompanionParagraphs();
      final delivered = <VoiceMessage>[];
      var offset = 0;
      void feed(String fragment) {
        paragraphs.add(fragment);
        for (; offset < paragraphs.bubbles.length; offset++) {
          if (voiceLine(paragraphs.bubbles[offset]) case final line?) {
            delivered.add(output.receive(remote, profile, line, turn));
          }
        }
      }

      feed('先坐一会。\n\n【语音:[hap');
      feed('py]】你终于回来啦！\n');
      expect(remote.requests, isEmpty);
      feed('\n记得喝水。\n\n');
      expect(remote.requests, [(text: '你终于回来啦！', emotion: '[happy]')]);
      expect(paragraphs.bubbles, ['先坐一会。', '【语音:[happy]】你终于回来啦！', '记得喝水。']);
      const bytes = [73, 68, 51];
      remote.inFlight.single.complete(Uint8List.fromList(bytes));
      final saved = Message(
        'reply:1',
        '',
        user: false,
        voice: delivered.single,
      ).toJson();
      expect(
        await (await output.clip(delivered.single.clip!))!.readAsBytes(),
        bytes,
      );

      final restarted = VoiceOutput(
        null,
        (_) async {},
        storageDirectory: () async => directory,
      );
      addTearDown(restarted.dispose);
      final reopened = Message.fromJson(saved);
      expect(reopened.replyText(null), '你终于回来啦！');
      expect(
        await (await restarted.clip(reopened.voice!.clip!))!.readAsBytes(),
        bytes,
      );
      expect(remote.requests, hasLength(1));

      feed('【语音】先停一下。\n\n【语音:[sighs]】还没写完');
      expect(remote.requests, hasLength(2));
      turn.cancel();
      remote.inFlight.last.complete(Uint8List.fromList(bytes));
      expect(await output.clip(delivered.last.clip!), isNull);
      expect(remote.cancellations, 2);
      expect(remote.requests, hasLength(2));
      expect(delivered.last.transcript, '先停一下。');
    },
  );

  test('instant reply publishes new completed paragraphs from text deltas', () {
    final nodes = DshChatNodes();
    addTearDown(nodes.dispose);
    final deltas = <(int, List<String>)>[];
    nodes.onLiveCompanionBubbles = (_, start, bubbles) =>
        deltas.add((start, bubbles));
    List<String>? settled;
    nodes.onSettledStep = (row) => settled = row.companionReplies;

    DshJson row(Object text, {bool live = true}) => {
      'node': {
        'key': 'reply',
        'kind': 'assistant-step',
        'visibility': 'visible',
        'data': {
          'turn': 1,
          'status': live ? 'running' : 'settled',
          'blocks': [
            {'kind': 'text', 'text': text},
          ],
        },
      },
    };
    var version = 1;
    var text = '第一句\r\n \t\r';
    nodes.apply({
      'cursor': {'epoch': 'instant', 'version': version},
      'snapshot': {
        'order': ['reply'],
        'nodes': [row(text)],
      },
    });
    final first = nodes.watchCompanionBubble('reply', 0);
    final second = nodes.watchCompanionBubble('reply', 1);
    var firstChanges = 0;
    first.addListener(() => firstChanges++);
    void feed(String suffix, {bool live = true}) {
      nodes.apply({
        'cursor': {'epoch': 'instant', 'version': ++version},
        'changes': [
          {
            'version': version,
            'removed': [],
            'upserts': [
              row({'retain': text.length, 'append': suffix}, live: live),
            ],
          },
        ],
      });
      text += suffix;
    }

    expect(deltas, isEmpty);
    expect(first.value, isNull);
    feed('\n第二句');
    expect(deltas.single.$2, ['第一句']);
    expect(first.value, '第一句');
    feed('\n同一条气泡');
    expect(deltas, hasLength(1));
    expect(second.value, isNull);
    final liveBubbles = nodes.liveCompanionBubbles(nodes.row('reply').value!);
    feed('', live: false);
    expect(settled, same(liveBubbles));
    expect(liveBubbles, ['第一句', '第二句\n同一条气泡']);
    expect(second.value, '第二句\n同一条气泡');
    expect(firstChanges, 1);
  });

  test('typing speed scales the existing length-based delay', () {
    expect(
      CompanionTypingSpeed.values.map(
        (speed) => companionBubbleDelay('中' * 10, speed).inMilliseconds,
      ),
      [0, 550, 1050, 1700, 2450, 3450],
    );
  });

  testWidgets('Chinese typing delay uses the next whole bubble and can stop', (
    tester,
  ) async {
    final pacing = CompanionPacing();
    addTearDown(pacing.cancel);
    var shown = 0;
    pacing.wait('嗯').then((_) => shown++);
    await tester.pump(const Duration(milliseconds: 349));
    expect(shown, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(shown, 1);

    pacing.wait('这句话有六字').then((_) => shown++);
    await tester.pump(const Duration(milliseconds: 1099));
    expect(shown, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(shown, 2);

    expect(
      companionBubbleDelay('你👨‍👩‍👧'),
      const Duration(milliseconds: 500),
    );
    expect(companionBubbleDelay('中' * 10), const Duration(milliseconds: 1700));
    expect(companionBubbleDelay('长' * 35), const Duration(milliseconds: 5450));
    pacing.wait('长' * 35).then((_) => shown++);
    pacing.cancel();
    await tester.pump();
    expect(shown, 3);
  });

  testWidgets('waits for real draft content and settles each batch once', (
    tester,
  ) async {
    var calls = 0;
    var reads = 0;
    var hasContent = false;
    final queue = CompanionQueue(() => calls++);
    addTearDown(queue.dispose);
    bool readDraft() {
      reads++;
      return hasContent;
    }

    queue.add('first', readDraft);
    await tester.pump(const Duration(milliseconds: 600));
    queue.add('second', readDraft);
    await tester.pump(const Duration(milliseconds: 1199));
    expect((calls, reads), (0, 0));
    await tester.pump(const Duration(milliseconds: 1));
    expect((calls, reads), (1, 1));
    expect(queue.pending, ['first', 'second']);
    await tester.pump(const Duration(seconds: 4));
    expect((calls, reads), (1, 1));

    hasContent = true;
    queue.add('third', readDraft);
    await tester.pump(const Duration(milliseconds: 1200));
    expect((calls, reads), (1, 2));
    hasContent = false;
    queue.draftCleared();
    expect((calls, reads), (2, 2));

    hasContent = true;
    queue.add('fourth', readDraft);
    await tester.pump(const Duration(milliseconds: 3999));
    expect((calls, reads), (2, 3));
    await tester.pump(const Duration(milliseconds: 1));
    expect((calls, reads), (3, 3));
  });
}
