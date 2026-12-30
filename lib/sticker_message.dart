const stickerSearchTool = 'relink_sticker_search';
const stickerPreview = '[表情包]';
const stickerMaxMiB = 32;
const stickerMaxBytes = stickerMaxMiB * 1024 * 1024;

final _numbered = RegExp(r'^【表情包[:：]([1-9][0-9]*)】$');
final _marker = RegExp(r'^【表情包:([a-f0-9]{32}):([\w-]{22})】$');
final _assetId = RegExp(r'^[a-f0-9]{32}$');

typedef StickerSelection = ({String id, String proof});

StickerSelection? stickerSelection(String paragraph) {
  if (!paragraph.startsWith('【表情包')) return null;
  // Numbered choices are resolved against this turn's list, without a tool proof.
  final number = _numbered.firstMatch(paragraph);
  if (number != null) return (id: number[1]!, proof: '');
  final match = _marker.firstMatch(paragraph);
  return match == null ? null : (id: match[1]!, proof: match[2]!);
}

String? readStickerId(Object? id) =>
    id is String && _assetId.hasMatch(id) ? id : null;
