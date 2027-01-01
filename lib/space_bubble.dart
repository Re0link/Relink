import 'app_language.dart';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'chat_state.dart' show ChatState;
import 'lobby_tab.dart';
import 'plugin_web_surface.dart';
import 'rich_message.dart';
import 'space_library.dart';
import 'spaces.dart';
import 'space_icon.dart';

typedef _Preview = ({int version, Future<Uint8List?> image});
final _previews = Expando<_Preview>();
Future<void> _pending = Future.value();

// 滚动、改名和重开气泡共用同一版网页截图。只在网页内容变化时重新排队。
Future<Uint8List?> _thumbnail(SpaceLibrary library, String id, int version) {
  final source = library.version(id);
  final cached = _previews[source];
  if (cached != null && cached.version == version) return cached.image;
  final image = _pending
      .then((_) async {
        if (source.value != version || library.metadata(id) == null)
          return null;
        return spacePreview(await library.source(id));
      })
      .onError((Object _, StackTrace _) => null);
  _pending = image.then<void>((_) {});
  _previews[source] = (version: version, image: image);
  return image;
}

class SpaceBubble extends StatelessWidget {
  const SpaceBubble({
    super.key,
    required this.entry,
    required this.library,
    this.chat,
  });
  final ChatState? chat;
  final RichMessage entry;
  final SpaceLibrary? library;

  void _open(BuildContext context, SpaceLibrary library) {
    Navigator.push(
      context,
      pageRoute<void>(
        context,
        (ctx) => SpaceScreen(
          id: entry.id,
          library: library,
          chat: chat,
          onExit: () => Navigator.pop(ctx),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = library;
    if (store == null) return Text(entry.summary);
    final id = entry.id;
    return ValueListenableBuilder(
      valueListenable: store.label(id),
      builder: (context, label, _) {
        if (label == null)
          return Text(uiLabel(context, '{0} · 空间已移除', [entry.title]));
        final icon = label.icon;
        final ink =
            DefaultTextStyle.of(context).style.color ?? context.foreground;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context, store),
          onLongPress: () => SpaceMenu(
            tab: LobbyTab.space(id, label.title, icon),
            library: store,
          ).show(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ValueListenableBuilder(
                      valueListenable: store.version(id),
                      builder: (_, version, _) => FutureBuilder<Uint8List?>(
                        future: _thumbnail(store, id, version),
                        builder: (_, result) => result.data == null
                            ? ColoredBox(
                                color: ink.withValues(alpha: .05),
                                child: Center(
                                  child: SpaceIcon(icon, size: 44, color: ink),
                                ),
                              )
                            : Image.memory(
                                result.data!,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SpaceIcon(icon, size: 28, color: Colors.black),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            uiLabel(context, '空间'),
                            style: TextStyle(
                              color: ink.withValues(alpha: .62),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
