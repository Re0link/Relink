import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart' show RpIcon;

enum LibraryGlyph {
  sticker,
  cards,
  plugin,
  connector,
  phoneControl,
  voice,
  translate,
  mcp,
  plusBox,
  back,
  search,
  refresh,
  close,
  chev,
  spark,
  importIcon,
  morePill,
  edit,
  rename,
  trash,
  lock,
  unlock,
  notebook,
  heart,
  share,
  code,
  palette,
  brush,
  highlighter,
  eraser,
  undo,
  workEdit,
  workCover,
  workRename,
  workExport,
  workDelete,
}

class LibraryIcon extends StatelessWidget {
  const LibraryIcon(this.glyph, {super.key, this.size = 24, this.color});
  final LibraryGlyph glyph;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    if (glyph == LibraryGlyph.plugin) {
      return RpIcon(
        'dock_plugins',
        size: size,
        color: color ?? Theme.of(context).colorScheme.onSurface,
      );
    }
    return SvgPicture.string(
      _svg[glyph]!,
      width: size,
      height: size,
      excludeFromSemantics: true,
      colorFilter: glyph == LibraryGlyph.phoneControl
          ? null
          : ColorFilter.mode(
              color ?? Theme.of(context).colorScheme.onSurface,
              BlendMode.srcIn,
            ),
    );
  }
}

const _svg = {
  LibraryGlyph.lock:
      '<svg viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="2.05" stroke-linecap="round"><rect x="5" y="10.5" width="14" height="9.5" rx="2.5"/><path d="M8.5 10.5V7.8a3.5 3.5 0 0 1 7 0v2.7"/></svg>',
  LibraryGlyph.unlock:
      '<svg viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="2.05" stroke-linecap="round"><rect x="5" y="10.5" width="14" height="9.5" rx="2.5"/><path d="M8.5 10.5V7a3.5 3.5 0 0 1 7 0"/></svg>',
  LibraryGlyph.notebook:
      '<svg viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="2.05" stroke-linejoin="round"><path d="M6 19V6a2 2 0 0 1 2-2h10v14H8a2 2 0 0 0-2 2h12"/></svg>',
  LibraryGlyph.phoneControl:
      '<svg viewBox="0 0 28 28" fill="none"><defs><linearGradient id="g" x1="4" y1="4" x2="23" y2="24" gradientUnits="userSpaceOnUse"><stop stop-color="#27E5DF"/><stop offset="1" stop-color="#6B60FF"/></linearGradient></defs><path d="M9 8.8Q8.5 7.4 10 8L24 14Q25.5 14.8 23.8 15.6L17 17.7L14.7 24Q14 25.4 13.3 23.8Z" fill="url(#g)"/><path d="M4 4L6 6M10 2V4.5M15.8 4.5L14 6.3M2 10H4.5M4.5 15.5L6.3 13.7" stroke="#37CBDD" stroke-width="2.3" stroke-linecap="round"/></svg>',
  LibraryGlyph.sticker:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M9.6 4.6H18.4C21.3 4.6 23.4 6.7 23.4 9.6V15.1C23.4 16.2 22.95 17.25 22.15 18.05L18.05 22.15C17.25 22.95 16.2 23.4 15.1 23.4H9.6C6.7 23.4 4.6 21.3 4.6 18.4V9.6C4.6 6.7 6.7 4.6 9.6 4.6Z" stroke="#000000" stroke-width="2.4" stroke-linejoin="round"/><path d="M16.2 23.1V18.7C16.2 17.2 17.2 16.2 18.7 16.2H23.1" stroke="#000000" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round"/><circle cx="10.6" cy="12.2" r="1.45" fill="#000000"/><path d="M15.4 12.6C16.1 11.45 17.5 11.45 18.2 12.6" stroke="#000000" stroke-width="2.2" stroke-linecap="round"/></svg>',
  LibraryGlyph.cards:
      '<svg viewBox="0 0 28 28" fill="none"><rect x="3.6" y="6.6" width="20.8" height="14.8" rx="5.4" stroke="#000000" stroke-width="2.4"/><path d="M10.4 16.9C8.75 15.75 7.45 14.55 7.45 13.1C7.45 12.1 8.22 11.35 9.15 11.35C9.72 11.35 10.16 11.65 10.4 12.08C10.64 11.65 11.08 11.35 11.65 11.35C12.58 11.35 13.35 12.1 13.35 13.1C13.35 14.55 12.05 15.75 10.4 16.9Z" fill="#000000"/><path d="M15.8 12.2H20.2M15.8 15.8H18.6" stroke="#000000" stroke-width="2.35" stroke-linecap="round"/></svg>',
  LibraryGlyph.connector:
      '<svg viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 2v5m8-5v5M5 7h14v5a5 5 0 0 1-5 5h-4a5 5 0 0 1-5-5zM12 17v5"/></svg>',
  LibraryGlyph.voice:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6.8 12V16M11.6 8.6V19.4M16.4 10.8V17.2M21.2 12.6V15.4" stroke="#000000" stroke-width="2.5" stroke-linecap="round"/></svg>',
  LibraryGlyph.translate:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6 9H15.5M10.8 6.2V9C10.8 13.2 8.4 16.4 5.5 18.2M8.4 12.6C9.7 14.4 11.7 15.8 14.2 16.7" stroke="#000000" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"/><path d="M15.8 21.2L19 12.4L22.2 21.2M16.8 18.6H21.2" stroke="#000000" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.mcp:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M9.8 18.2L18.2 9.8" stroke="#000000" stroke-width="2.4" stroke-linecap="round"/><path d="M12.2 8.6L14 6.8C15.6 5.2 18.2 5.2 19.8 6.8L21.2 8.2C22.8 9.8 22.8 12.4 21.2 14L19.4 15.8" stroke="#000000" stroke-width="2.35" stroke-linecap="round"/><path d="M15.8 19.4L14 21.2C12.4 22.8 9.8 22.8 8.2 21.2L6.8 19.8C5.2 18.2 5.2 15.6 6.8 14L8.6 12.2" stroke="#000000" stroke-width="2.35" stroke-linecap="round"/></svg>',
  LibraryGlyph.plusBox:
      '<svg viewBox="0 0 28 28" fill="none"><rect x="4.6" y="4.6" width="18.8" height="18.8" rx="6.6" stroke="#000000" stroke-width="2.55"/><path d="M14 10.1V17.9M10.1 14H17.9" stroke="#000000" stroke-width="2.55" stroke-linecap="round"/></svg>',
  LibraryGlyph.back:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M16.8 6.8L9.8 14L16.8 21.2" stroke="#000000" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.search:
      '<svg viewBox="0 0 28 28" fill="none"><circle cx="13.1" cy="13.1" r="7.5" stroke="#000000" stroke-width="2.7"/><path d="M9.8 10.7C10.5 9.8 11.5 9.25 12.7 9.15" stroke="#000000" stroke-width="2.05" stroke-linecap="round" opacity="0.72"/><path d="M18.8 18.8L22.2 22.2" stroke="#000000" stroke-width="2.8" stroke-linecap="round"/></svg>',
  LibraryGlyph.refresh:
      '<svg viewBox="0 0 28 28" fill="none" stroke="#000000" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M21.9 14.2A7.9 7.9 0 1 1 19.5 8.4L21.9 10.6"/><path d="M21.9 6.2V10.6H17.5"/></svg>',
  LibraryGlyph.close:
      '<svg viewBox="0 0 24 24" fill="none"><path d="M6.5 6.5L17.5 17.5M17.5 6.5L6.5 17.5" stroke="#000000" stroke-width="2.3" stroke-linecap="round"/></svg>',
  LibraryGlyph.chev:
      '<svg viewBox="0 0 24 24" fill="none"><path d="M9.5 6.5L15 12L9.5 17.5" stroke="#000000" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.spark:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M12.6 5.2C13.5 9.2 15.8 11.5 19.8 12.4C15.8 13.3 13.5 15.6 12.6 19.6C11.7 15.6 9.4 13.3 5.4 12.4C9.4 11.5 11.7 9.2 12.6 5.2Z" fill="#000000"/><circle cx="20.4" cy="19.6" r="2.1" fill="#000000" opacity="0.82"/></svg>',
  LibraryGlyph.importIcon:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M9.4 12.2H8.2C6.3 12.2 5 13.5 5 15.4V19.6C5 21.7 6.5 23.2 8.6 23.2H19.4C21.5 23.2 23 21.7 23 19.6V15.4C23 13.5 21.7 12.2 19.8 12.2H18.6" stroke="#000000" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/><path d="M14 5.4V16.4M10.1 12.9L14 16.8L17.9 12.9" stroke="#000000" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.morePill:
      '<svg viewBox="0 0 28 28" fill="#000000"><rect x="4.2" y="11.8" width="4.6" height="4.4" rx="2.2"/><rect x="11.7" y="11.8" width="4.6" height="4.4" rx="2.2"/><rect x="19.2" y="11.8" width="4.6" height="4.4" rx="2.2"/></svg>',
  LibraryGlyph.workEdit:
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round"><path d="M15.5 4.5l4 4L8 20H4v-4L15.5 4.5Z"/></svg>',
  LibraryGlyph.workCover:
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round"><rect x="3.5" y="5" width="17" height="14" rx="3.2"/><circle cx="8.8" cy="9.8" r="1.3" fill="#000000" stroke="none"/><path d="M5 16.5l4.2-4 2.8 2.6 2.1-2 4.8 3.4"/></svg>',
  LibraryGlyph.workRename:
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round"><path d="M4 17V7h6a3 3 0 0 1 0 6H4m10 4l4-10 4 10m-6.8-3h5.6"/></svg>',
  LibraryGlyph.workExport:
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round"><path d="M12 15V4M7.5 8.5L12 4l4.5 4.5"/><path d="M4.5 15.5v2.2A2.3 2.3 0 0 0 6.8 20h10.4a2.3 2.3 0 0 0 2.3-2.3v-2.2"/></svg>',
  LibraryGlyph.workDelete:
      '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#000000" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round"><path d="M4.5 7h15M9.5 7V5a1.5 1.5 0 0 1 1.5-1.5h2A1.5 1.5 0 0 1 14.5 5v2M7 7l.8 11.5A2 2 0 0 0 9.8 20.5h4.4a2 2 0 0 0 2-2L17 7"/></svg>',
  LibraryGlyph.edit:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6.4 21.6H11.2L20.4 12.4C21.5 11.3 21.5 9.5 20.4 8.4L19.6 7.6C18.5 6.5 16.7 6.5 15.6 7.6L6.4 16.8V21.6Z" stroke="#000000" stroke-width="2.4" stroke-linejoin="round"/></svg>',
  LibraryGlyph.rename:
      '<svg viewBox="0 0 28 28" fill="none" stroke="#000000" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"><path d="M11 5.5H17M14 5.5V22.5M11 22.5H17M10.5 8.5H7C5.9 8.5 5 9.4 5 10.5V17.5C5 18.6 5.9 19.5 7 19.5H10.5M17.5 8.5H21C22.1 8.5 23 9.4 23 10.5V17.5C23 18.6 22.1 19.5 21 19.5H17.5"/></svg>',
  LibraryGlyph.trash:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M6.2 8.4H21.8" stroke="#000000" stroke-width="2.45" stroke-linecap="round"/><path d="M10.8 8.4V6.4C10.8 5.5 11.5 4.8 12.4 4.8H15.6C16.5 4.8 17.2 5.5 17.2 6.4V8.4" stroke="#000000" stroke-width="2.35"/><path d="M8 8.4L8.9 19.8C9.05 21.4 10.35 22.6 11.95 22.6H16.05C17.65 22.6 18.95 21.4 19.1 19.8L20 8.4" stroke="#000000" stroke-width="2.4" stroke-linejoin="round"/></svg>',
  LibraryGlyph.heart:
      '<svg viewBox="0 0 24 24" fill="#000000"><path d="M12 20.6C8.1 17.8 4.6 14.9 4.6 10.8C4.6 8.3 6.5 6.4 8.8 6.4C10.2 6.4 11.3 7.1 12 8.2C12.7 7.1 13.8 6.4 15.2 6.4C17.5 6.4 19.4 8.3 19.4 10.8C19.4 14.9 15.9 17.8 12 20.6Z"/></svg>',
  LibraryGlyph.share:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M9.4 11.4H8.2C6.3 11.4 5 12.7 5 14.6V19.6C5 21.7 6.5 23.2 8.6 23.2H19.4C21.5 23.2 23 21.7 23 19.6V14.6C23 12.7 21.7 11.4 19.8 11.4H18.6" stroke="#000000" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/><path d="M14 16.4V5.2M10.1 8.8L14 4.9L17.9 8.8" stroke="#000000" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.code:
      '<svg viewBox="0 0 28 28" fill="none"><path d="M10.4 9.2L5.6 14L10.4 18.8M17.6 9.2L22.4 14L17.6 18.8" stroke="#000000" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  LibraryGlyph.palette:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" d="M12.1 2.8C6.9 2.8 2.8 6.8 2.8 11.9C2.8 16.9 6.8 20.8 11.4 20.8C12.8 20.8 13.8 19.9 13.8 18.7C13.8 18.1 13.6 17.6 13.2 17.2C12.9 16.9 12.7 16.5 12.7 16.1C12.7 15.2 13.4 14.6 14.4 14.6H16.5C19.3 14.6 21.2 12.6 21.2 9.9C21.2 5.8 17.2 2.8 12.1 2.8ZM7.6 11.6A1.55 1.55 0 1 0 7.6 8.5A1.55 1.55 0 0 0 7.6 11.6ZM10.9 8.1A1.55 1.55 0 1 0 10.9 5A1.55 1.55 0 0 0 10.9 8.1ZM15.4 8.7A1.55 1.55 0 1 0 15.4 5.6A1.55 1.55 0 0 0 15.4 8.7ZM17.6 12.1A1.55 1.55 0 1 0 17.6 9A1.55 1.55 0 0 0 17.6 12.1Z"/></svg>',
  LibraryGlyph.brush:
      '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M18.2 3.8a2.3 2.3 0 0 1 3.2 3.2L11.5 16.9l-4.4 1.1 1.1-4.4L18.2 3.8ZM5.2 19.8c1.1 0 2-.5 2.4-1.3"/></svg>',
  LibraryGlyph.highlighter:
      '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m14.8 4.6 4.6 4.6-8.7 8.7H6.1v-4.6l8.7-8.7ZM4.5 20.2h15"/></svg>',
  LibraryGlyph.eraser:
      '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m7.2 19.2-3.4-3.4a2.2 2.2 0 0 1 0-3.1L12.6 4a2.2 2.2 0 0 1 3.1 0l4.5 4.5a2.2 2.2 0 0 1 0 3.1l-7.6 7.6H7.2ZM11 19.2h9"/></svg>',
  LibraryGlyph.undo:
      '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M8.5 7.5 4.5 11.5l4 4M5 11.5h9.5a5 5 0 0 1 0 10H12"/></svg>',
};
