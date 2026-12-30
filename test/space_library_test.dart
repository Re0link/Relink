import 'dart:convert';
import 'dart:io';

import 'package:relink/space_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('spaces-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  SpaceLibrary open() => SpaceLibrary(root: () async => root);
  const html = '<html><body>play</body></html>';
  test(
    'published artwork follows its space and preserves manual changes',
    () async {
      final library = open();
      await library.ready;
      final incoming = await Directory('${root.path}/spaces/incoming').create();
      final id = 'a' * 32;
      final title = base64Url.encode(utf8.encode('星球')).replaceAll('=', '');
      Future<void> publish(int serial, String icon) async {
        final rev = '180000000000$serial-${'b' * 32}';
        await File('${incoming.path}/$rev.icon').writeAsString(icon);
        await File('${incoming.path}/$id.$rev.$title.html').writeAsString(html);
        await library.receivePublished();
        expect(await incoming.list().isEmpty, isTrue);
      }

      const artwork =
          '<svg viewBox="0 0 64 64"><circle cx="32" cy="32" r="28" fill="#673AB7"/></svg>';
      await publish(1, artwork);
      await library.setSidebar(id, true);
      expect(library.tabs.single.icon, artwork);
      expect(library.label(id).value?.icon, artwork);
      expect(await library.source(id), html);
      var changes = 0;
      library.label(id).addListener(() => changes++);
      await library.changeIcon(id, '🌸');
      await library.changeIcon(id, '🌸');
      await publish(2, '🪐');
      expect(changes, 1);
      final restored = open();
      await restored.ready;
      expect(restored.tab(id)!.icon, '🌸');
      expect(restored.originalIcon(id), '🪐');
      await restored.changeIcon(id, restored.originalIcon(id)!);
      expect(restored.tabs.single.icon, '🪐');
    },
  );
  test(
    'creator checks the space inside the write queue and notifies once',
    () async {
      final library = open();
      await library.ready;
      final id = await library.install('小游戏', html);
      await library.save(id, {'level': 3});
      final before = library.metadata(id)!;
      var updates = 0;
      library.addListener(() => updates++);
      final edit = library.editMetadata(id, before, {
        'title': '花园',
        'sidebar': true,
        'icon': '🌱',
      });
      final stale = library.editMetadata(id, before, {'title': '覆盖'});
      expect(await edit, isTrue);
      expect(await stale, isFalse);
      expect(updates, 1);
      final restored = open();
      await restored.ready;
      expect(restored.tabs.single.icon, '🌱');
      expect(restored.title(id), '花园');
      expect(await restored.load(id), {'level': 3});
    },
  );
  test('each space has its own stable sidebar identity', () async {
    final library = open();
    await library.ready;
    expect(library.tabs, isEmpty);
    final id = await library.install('测试', html);
    expect(library.tabs, isEmpty);
    await library.setSidebar(id, true);
    await library.changeIcon(id, '🌙');
    final restored = open();
    await restored.ready;
    expect(restored.tabs.single.spaceId, id);
    expect(restored.tabs.single.icon, '🌙');
    await File('${root.path}/spaces/$id.html').delete();
    final missing = open();
    await missing.ready;
    expect(missing.tabs, isEmpty);
  });
  test(
    'space list survives restarts and saves are scoped and ordered',
    () async {
      final first = open();
      await first.ready;
      int changes = 0;
      first.addListener(() => changes++);
      expect(first.tabs, isEmpty);
      final a = await first.install('游戏', html, sourceKey: 'a');
      final b = await first.install('游戏', html);

      await Future.wait([
        for (int i = 0; i < 10; i++) first.save(a, {'i': i}),
      ]);
      expect(changes, 2);
      final second = open();
      await second.ready;
      expect(second.all.map((tab) => tab.spaceId), [a, b]);
      expect(await second.load(a), {'i': 9});
      expect(await second.load(b), isNull);
      final version = second.version(a);
      final otherVersion = second.version(b);
      await second.rename(a, '新名字');
      expect(version.value, 0);
      expect(
        await second.install('游戏', '<html>changed</html>', sourceKey: 'a'),
        a,
      );
      expect((version.value, otherVersion.value), (1, 0));
      expect(await second.source(a), '<html>changed</html>');
      expect(second.title(a), '新名字');
      await expectLater(second.save(a, 'a' * 131073), throwsFormatException);
      expect(await second.load(a), {'i': 9});
      await second.remove(a);
      final third = open();
      await third.ready;
      expect(third.all.single.spaceId, b);
      expect(await third.source(b), html);
      await expectLater(third.load(a), throwsStateError);
      await expectLater(third.source('../index'), throwsStateError);
      await expectLater(third.remove('phone'), throwsStateError);
      await expectLater(
        third.install('bad', 'not a page'),
        throwsFormatException,
      );
    },
  );
}
