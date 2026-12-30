import 'app_language.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'companion_chrome.dart';

const folderActionBlue = Color(0xff0064e0);

class FolderAction extends StatelessWidget {
  const FolderAction({
    super.key,
    required this.hint,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.media = false,
  });
  final String? hint;
  final String icon, label;
  final VoidCallback onPressed;
  final bool media;

  @override
  Widget build(BuildContext context) {
    final c = CompanionColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.string(
            _pictures[(media, c.dark)]!,
            width: 156,
            height: 96,
            excludeFromSemantics: true,
          ),
          if (hint case final text?) ...[
            const SizedBox(height: 12),
            Text(
              uiLabel(context, text),
              style: TextStyle(fontSize: 15, color: c.muted),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onPressed,
            icon: companionIcon(icon, 20, Colors.white),
            label: Text(uiLabel(context, label)),
            style: FilledButton.styleFrom(
              backgroundColor: folderActionBlue,
              foregroundColor: Colors.white,
              minimumSize: const Size(144, 44),
              shape: const StadiumBorder(),
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w500,
                fontSize: 15,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static final _pictures = {
    for (final media in [false, true])
      for (final dark in [false, true])
        (media, dark): _folder(media ? _media : _notes)
            .replaceAll('paper', dark ? '#19191f' : '#ffffff')
            .replaceAll('lineTone', dark ? '#484852' : '#d7d7df')
            .replaceAll('softTone', dark ? '#2c2c34' : '#f1f1f4')
            .replaceAll('inkTone', dark ? '#686875' : '#bfc0cc'),
  };
}

const _media = '''
    <g transform="rotate(-9 62 37)">
      <rect x="39" y="14" width="54" height="46" rx="6" fill="paper"/>
      <circle cx="53" cy="25" r="4" fill="softTone" stroke="none"/>
      <path d="M42 42L56 32Q58 30 60 32L65 36L75 26Q77 24 79 26L90 38V49H42Z" fill="softTone" stroke="none"/>
    </g>
    <g transform="rotate(10 99 35)">
      <rect x="80" y="19" width="40" height="38" rx="6" fill="paper"/>
      <path d="M96 27Q96 25 98 26L107 31Q109 32 107 33L98 38Q96 39 96 37Z" fill="lineTone" stroke="none"/>
    </g>
''';

const _notes = '''
    <g transform="rotate(-8 70 44)">
      <rect x="47" y="18" width="56" height="51" rx="7" fill="paper"/>
      <path d="M58 30H83M58 39H92" stroke="softTone" stroke-width="5"/>
    </g>
    <g transform="rotate(34 105 33)">
      <path d="M100 52V12Q100 8 104 8H106Q110 8 110 12V52L105 61Z" fill="paper"/>
      <path d="M100 16H110M100 52H110"/>
      <path d="M105 20V48" stroke="softTone" stroke-width="3"/>
    </g>
''';

String _folder(String contents) =>
    '''
<svg xmlns="http://www.w3.org/2000/svg" width="156" height="96" viewBox="0 0 156 96" stroke-linecap="round" stroke-linejoin="round" fill="none">
  <ellipse cx="78" cy="86" rx="54" ry="3" fill="softTone"/>
  <g stroke="lineTone" stroke-width="1.6">
    <path d="M34 75L29 34Q28 25 37 25L57 24Q61 24 64 27L70 32L113 30Q121 30 121 38L119 73Q119 81 111 81L43 83Q35 83 34 75Z" fill="softTone"/>
    $contents
    <path d="M34 75L38 48Q39 41 47 41L119 43Q128 43 126 52L121 77Q120 84 112 84L42 83Q33 83 34 75Z" fill="paper"/>
    <path d="M70 64Q79 63 80 54Q81 63 90 64Q81 65 80 74Q79 65 70 64Z" fill="softTone"/>
    <path d="M91 51Q91 55 95 55Q91 55 91 59Q91 55 87 55Q91 55 91 51Z" stroke="none" fill="inkTone"/>
    <path d="M18 43l5 3M23 35l3 4M130 30l4-4M134 36l6-1" stroke="inkTone" stroke-width="2"/>
  </g>
</svg>
''';
