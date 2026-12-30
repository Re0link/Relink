import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

enum ComposerPlusIcon {
  plus,
  plusCircle,
  command,
  photo,
  camera,
  file,
  call,
  toolbox,
  redpacket,
  draw,
  gift,
  note,
}

class ComposerPlusGlyph extends StatelessWidget {
  const ComposerPlusGlyph(this.icon, this.color, {super.key, this.size = 26});

  final ComposerPlusIcon icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    _paths[icon]!,
    width: size,
    height: size,
    excludeFromSemantics: true,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

const _paths = {
  ComposerPlusIcon.plus:
      '<svg viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2.15" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>',
  ComposerPlusIcon.plusCircle:
      '<svg viewBox="0 0 28 28" fill="none" stroke="#000" stroke-width="1.95" stroke-linecap="round"><circle cx="14" cy="14" r="10.8"/><path d="M14 9.2v9.6M9.2 14h9.6"/></svg>',
  ComposerPlusIcon.command:
      '<svg viewBox="-3 -3 30 30" fill="#000"><path fill-rule="evenodd" d="M5 2.7h14a4 4 0 0 1 4 4v10.6a4 4 0 0 1-4 4H5a4 4 0 0 1-4-4V6.7a4 4 0 0 1 4-4ZM5.293 8.707a1 1 0 0 1 1.414-1.414l4 4a1 1 0 0 1 0 1.414l-4 4a1 1 0 0 1-1.414-1.414L8.586 12ZM12 15h5a1 1 0 0 1 0 2h-5a1 1 0 0 1 0-2Z"/></svg>',
  ComposerPlusIcon.photo:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M6.4 4.2h11.2A3.2 3.2 0 0 1 20.8 7.4v9.2a3.2 3.2 0 0 1-3.2 3.2H6.4a3.2 3.2 0 0 1-3.2-3.2V7.4a3.2 3.2 0 0 1 3.2-3.2Zm2.3 5.5a1.55 1.55 0 1 0 0-3.1 1.55 1.55 0 0 0 0 3.1Zm-3.1 7.6h12.8l-3.6-4.7a1 1 0 0 0-1.58-.02l-1.92 2.42-1.45-1.7a1 1 0 0 0-1.55.04L5.6 17.3Z"/></svg>',
  ComposerPlusIcon.camera:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M8.8 4.6h6.4c.62 0 1.18.35 1.46.9l.56 1.1h1.18A2.8 2.8 0 0 1 21.2 9.4v7.6a2.8 2.8 0 0 1-2.8 2.8H5.6a2.8 2.8 0 0 1-2.8-2.8V9.4a2.8 2.8 0 0 1 2.8-2.8h1.18l.56-1.1c.28-.55.84-.9 1.46-.9Zm3.2 12.1a3.7 3.7 0 1 0 0-7.4 3.7 3.7 0 0 0 0 7.4Zm0-1.95a1.75 1.75 0 1 1 0-3.5 1.75 1.75 0 0 1 0 3.5Z"/></svg>',
  ComposerPlusIcon.file:
      '<svg viewBox="0 0 24 24" fill="#000"><path d="M5.6 4.8h4.2c.68 0 1.32.33 1.71.88l.89 1.27h6a2.6 2.6 0 0 1 2.6 2.6v7.45a2.6 2.6 0 0 1-2.6 2.6H5.6A2.6 2.6 0 0 1 3 17V7.4a2.6 2.6 0 0 1 2.6-2.6Z"/></svg>',
  ComposerPlusIcon.call:
      '<svg viewBox="0 0 24 24" fill="#000"><path d="M6.8 3.9c.72-.35 1.58-.14 2.04.5l1.82 2.55c.42.59.35 1.4-.16 1.91l-1.14 1.14a11.3 11.3 0 0 0 4.64 4.64l1.14-1.14c.51-.51 1.32-.58 1.91-.16l2.55 1.82c.64.46.85 1.32.5 2.04l-.9 1.84a2.6 2.6 0 0 1-2.82 1.41C10.1 19.3 4.7 13.9 3.55 7.62A2.6 2.6 0 0 1 4.96 4.8l1.84-.9Z"/></svg>',
  ComposerPlusIcon.toolbox:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M10.2 4.2h3.6A2.6 2.6 0 0 1 16.4 6.8v.8h1.8A2.8 2.8 0 0 1 21 10.4v6.8a2.8 2.8 0 0 1-2.8 2.8H5.8A2.8 2.8 0 0 1 3 17.2v-6.8a2.8 2.8 0 0 1 2.8-2.8h1.8v-.8a2.6 2.6 0 0 1 2.6-2.6Zm4.4 3.4v-.8a.8.8 0 0 0-.8-.8h-3.6a.8.8 0 0 0-.8.8v.8h5.2Zm-9.8 5.2v1.5h5.6v.9a1.6 1.6 0 0 0 3.2 0v-.9h5.6v-1.5H4.8Z"/></svg>',
  ComposerPlusIcon.redpacket:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M6.8 3.4h10.4A2.6 2.6 0 0 1 19.8 6v12a2.6 2.6 0 0 1-2.6 2.6H6.8A2.6 2.6 0 0 1 4.2 18V6a2.6 2.6 0 0 1 2.6-2.6Zm-1.2 5.4v1.45c1.85 1.05 4 1.6 6.4 1.6s4.55-.55 6.4-1.6V8.8c-1.85 1.05-4 1.6-6.4 1.6s-4.55-.55-6.4-1.6ZM12 13.55a1.85 1.85 0 1 0 0-3.7 1.85 1.85 0 0 0 0 3.7Z"/></svg>',
  ComposerPlusIcon.draw:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M12.1 2.8C6.9 2.8 2.8 6.8 2.8 11.9C2.8 16.9 6.8 20.8 11.4 20.8C12.8 20.8 13.8 19.9 13.8 18.7C13.8 18.1 13.6 17.6 13.2 17.2C12.9 16.9 12.7 16.5 12.7 16.1C12.7 15.2 13.4 14.6 14.4 14.6H16.5C19.3 14.6 21.2 12.6 21.2 9.9C21.2 5.8 17.2 2.8 12.1 2.8ZM7.6 11.6C8.45 11.6 9.15 10.9 9.15 10.05C9.15 9.2 8.45 8.5 7.6 8.5C6.75 8.5 6.05 9.2 6.05 10.05C6.05 10.9 6.75 11.6 7.6 11.6ZM10.9 8.1C11.75 8.1 12.45 7.4 12.45 6.55C12.45 5.7 11.75 5.0 10.9 5.0C10.05 5.0 9.35 5.7 9.35 6.55C9.35 7.4 10.05 8.1 10.9 8.1ZM15.4 8.7C16.25 8.7 16.95 8.0 16.95 7.15C16.95 6.3 16.25 5.6 15.4 5.6C14.55 5.6 13.85 6.3 13.85 7.15C13.85 8.0 14.55 8.7 15.4 8.7ZM17.6 12.1C18.35 12.1 18.95 11.5 18.95 10.75C18.95 10.0 18.35 9.4 17.6 9.4C16.85 9.4 16.25 10.0 16.25 10.75C16.25 11.5 16.85 12.1 17.6 12.1Z"/></svg>',
  ComposerPlusIcon.gift:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M8.6 3.8a2.5 2.5 0 0 0-.6 4.92H5.6A2.2 2.2 0 0 0 3.4 10.9v1.5c0 .7.5 1.25 1.15 1.38V18a2.6 2.6 0 0 0 2.6 2.6h9.7a2.6 2.6 0 0 0 2.6-2.6v-4.22c.65-.13 1.15-.68 1.15-1.38v-1.5a2.2 2.2 0 0 0-2.2-2.18H16a2.5 2.5 0 1 0-4-3 2.5 2.5 0 0 0-3.4-1.92Zm.2 1.85a.8.8 0 0 1 .76.55c.26.72.64 1.62.88 2.15H8.8a1.35 1.35 0 1 1 0-2.7Zm6.4 0a1.35 1.35 0 1 1 0 2.7h-1.64c.24-.53.62-1.43.88-2.15a.8.8 0 0 1 .76-.55ZM11.1 10.6h1.8v8.4h-1.8v-8.4Zm-5.1 2.2h12v1.6H6v-1.6Z"/></svg>',
  ComposerPlusIcon.note:
      '<svg viewBox="0 0 24 24" fill="#000"><path fill-rule="evenodd" clip-rule="evenodd" d="M6.4 3.8h11.2A2.4 2.4 0 0 1 20 6.2v8.2l-5.6 5.8H6.4A2.4 2.4 0 0 1 4 17.8V6.2a2.4 2.4 0 0 1 2.4-2.4Zm1.8 4.8a.9.9 0 1 0 0 1.8h7.6a.9.9 0 1 0 0-1.8H8.2Zm0 3.6a.9.9 0 1 0 0 1.8h4.6a.9.9 0 1 0 0-1.8H8.2Z"/></svg>',
};
