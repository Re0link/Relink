part of 'sticker_widgets.dart';

enum _StickerGlyph {
  back,
  folderPlus,
  folderPlain,
  upload,
  plus,
  morePill,
  rename,
  move,
  trash,
  check,
  clearX,
}

const _stickerGlyphSvg = {
  _StickerGlyph.back:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M16.8 6.8L9.8 14L16.8 21.2" stroke="#000000" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  _StickerGlyph.folderPlus:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M4.6 9.8C4.6 7.5 6.3 5.8 8.6 5.8H11.3C12.3 5.8 13.1 6.2 13.7 6.9L14.8 8.2C15.2 8.65 15.75 8.9 16.35 8.9H19.4C21.7 8.9 23.4 10.6 23.4 12.9V18.4C23.4 20.7 21.7 22.4 19.4 22.4H8.6C6.3 22.4 4.6 20.7 4.6 18.4V9.8Z" stroke="#000000" stroke-width="2.45" stroke-linejoin="round"/><path d="M14 12.6V18.2M11.2 15.4H16.8" stroke="#000000" stroke-width="2.45" stroke-linecap="round"/></svg>',
  _StickerGlyph.folderPlain:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M4.6 9.8C4.6 7.5 6.3 5.8 8.6 5.8H11.3C12.3 5.8 13.1 6.2 13.7 6.9L14.8 8.2C15.2 8.65 15.75 8.9 16.35 8.9H19.4C21.7 8.9 23.4 10.6 23.4 12.9V18.4C23.4 20.7 21.7 22.4 19.4 22.4H8.6C6.3 22.4 4.6 20.7 4.6 18.4V9.8Z" stroke="#000000" stroke-width="2.45" stroke-linejoin="round"/></svg>',
  _StickerGlyph.upload:
      '<svg viewBox="0 0 28 28" fill="none"><rect x="4.5" y="4.8" width="19" height="18.4" rx="6.6" stroke="#000000" stroke-width="2.45"/><path d="M14 17.6V10.6M10.8 13.4L14 10.2L17.2 13.4" stroke="#000000" stroke-width="2.45" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  _StickerGlyph.plus:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M14 7.4V20.6M7.4 14H20.6" stroke="#000000" stroke-width="2.75" stroke-linecap="round"/></svg>',
  _StickerGlyph.morePill:
      '<svg viewBox="0 0 28 28" fill="#000000"><rect x="4.2" y="11.8" width="4.6" height="4.4" rx="2.2"/><rect x="11.7" y="11.8" width="4.6" height="4.4" rx="2.2"/><rect x="19.2" y="11.8" width="4.6" height="4.4" rx="2.2"/></svg>',
  _StickerGlyph.rename:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6.4 21.6H11.2L20.4 12.4C21.5 11.3 21.5 9.5 20.4 8.4L19.6 7.6C18.5 6.5 16.7 6.5 15.6 7.6L6.4 16.8V21.6Z" stroke="#000000" stroke-width="2.4" stroke-linejoin="round"/><path d="M14.2 9.4L18.6 13.8" stroke="#000000" stroke-width="2.3" stroke-linecap="round"/></svg>',
  _StickerGlyph.move:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M4.8 10.2C4.8 8 6.4 6.4 8.6 6.4H11.4C12.3 6.4 13.1 6.8 13.7 7.5L14.6 8.5C15 9 15.6 9.2 16.2 9.2H19.4C21.6 9.2 23.2 10.8 23.2 13V18.2C23.2 20.4 21.6 22 19.4 22H8.6C6.4 22 4.8 20.4 4.8 18.2V10.2Z" stroke="#000000" stroke-width="2.35" stroke-linejoin="round"/><path d="M11.6 15.6H16.6M14.5 13.4L16.8 15.6L14.5 17.8" stroke="#000000" stroke-width="2.35" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  _StickerGlyph.trash:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6.2 8.4H21.8" stroke="#000000" stroke-width="2.45" stroke-linecap="round"/><path d="M10.8 8.4V6.4C10.8 5.5 11.5 4.8 12.4 4.8H15.6C16.5 4.8 17.2 5.5 17.2 6.4V8.4" stroke="#000000" stroke-width="2.35"/><path d="M8 8.4L8.9 19.8C9.05 21.4 10.35 22.6 11.95 22.6H16.05C17.65 22.6 18.95 21.4 19.1 19.8L20 8.4" stroke="#000000" stroke-width="2.4" stroke-linejoin="round"/></svg>',
  _StickerGlyph.check:
      '<svg viewBox="0 0 24 24" fill="none"><path d="M6.5 12.4L10.3 16.2L17.8 8.4" stroke="#000000" stroke-width="2.7" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  _StickerGlyph.clearX:
      '<svg viewBox="0 0 20 20" fill="none"><circle cx="10" cy="10" r="8" fill="#000000" opacity="0.16"/><path d="M7.2 7.2L12.8 12.8M12.8 7.2L7.2 12.8" stroke="#000000" stroke-width="1.9" stroke-linecap="round"/></svg>',
};
