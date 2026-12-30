import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'co_draw_data.dart';
import 'dsh_remote.dart';
import 'rich_message.dart';

const richCardWidth = 278;
const defaultRedPacketWidth = 242;
const maxRichHtmlBytes = 256 * 1024;
const _openedPrefix = 'rich.card.opened.';
const _receivedPrefix = 'rich.card.received.';
const richHtmlViewType = 'app.rp.preview/rich_html';
typedef RichCardStyle = ({String html});

double richCardStyleWidth(RichCardStyle? style) =>
    style?.html == defaultRedPacketStyle.html
    ? defaultRedPacketWidth.toDouble()
    : richCardWidth.toDouble();

const defaultGiftStyle = (html: defaultGiftHtml);

const defaultGiftHtml = '''
<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8">
<style>
* { box-sizing: border-box }
body { margin: 0; font: 14px -apple-system, system-ui, sans-serif; color: #3c2833 }
.gift { border-radius: 22px; padding: 17px 19px;
  position: relative; overflow: hidden; isolation: isolate;
  border: 1px solid #efcdd9; background: linear-gradient(125deg, #fff7ef, #f8deea); }
.gift::after { content: ""; position: absolute; z-index: -1; top: -45px; right: -30px;
  width: 155px; height: 155px; border-radius: 100%; background: #ffffff60; }
.eyebrow { color: #825066; font-size: 12px; font-weight: 650; letter-spacing: .11em; }
h1 { margin: 5px 0 3px; padding-right: 53px; font-size: 21px;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
p { margin: 0; min-height: 37px; padding-right: 45px; line-height: 18px;
  overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; }
.box { position: absolute; top: 24px; right: 27px; width: 44px; height: 32px;
  border-radius: 5px 5px 7px 7px; background: #bd6281; transform: rotate(9deg); transition: transform .35s cubic-bezier(.25,.8,.25,1); }
.box::before { content: ""; position: absolute; inset: 0 18px; background: #ffe1af; }
.box::after { content: ""; position: absolute; left: -3px; right: -3px; top: -5px; height: 8px;
  border-radius: 4px; background: linear-gradient(90deg,#d57e9a 42%,#ffe1af 42% 58%,#d57e9a 58%); }
.action { display: inline-block; margin-top: 9px; background: #713950; color: #fff5fa;
  padding: 7px 13px; border-radius: 99px; font-weight: 650; text-decoration: none; }
[data-state="opened"] .box { transform: translateY(-7px) rotate(-12deg) scale(1.15); }
@media (prefers-reduced-motion: reduce) { .box { transition: none; } }
[data-state="opened"] .action { background: #fff7f5; color: #713950; }
</style></head>
<body>
<article class="gift" data-state="{{state}}">
  <div class="box" aria-hidden="true"></div>
  <div class="eyebrow">礼物</div>
  <h1>{{title}}</h1>
  <p>{{note}}</p>
  <a class="action" href="relink-card://open" data-relink-status>{{status}}</a>
</article>
</body></html>''';

bool get richHtmlSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool _richHtmlPreparing = false;

void prepareNextRichHtmlView() {
  if (!_richHtmlPreparing || !richHtmlSupported) return;
  unawaited(
    const MethodChannel('app.rp.preview/platform')
        .invokeMethod<void>('prepareNextRichHtmlView')
        .onError<Exception>((_, _) {}),
  );
}

void prepareRichHtmlRenderer(BuildContext context) {
  if (_richHtmlPreparing || !richHtmlSupported) return;
  _richHtmlPreparing = true;
  final route = ModalRoute.of(context);
  final entrance = route?.animation;

  void request() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (route?.isCurrent == false) {
        _richHtmlPreparing = false;
        return;
      }
      unawaited(
        const MethodChannel(
          'app.rp.preview/platform',
        ).invokeMethod<void>('prepareRichHtml').onError<Exception>((_, _) {}),
      );
    });
  }

  if (entrance == null || entrance.isCompleted) {
    request();
    return;
  }
  // The timeline index can run during the entrance, and WebView still has UI-thread startup tasks.
  void onEntrance(AnimationStatus status) {
    if (status == AnimationStatus.forward) return;
    entrance.removeStatusListener(onEntrance);
    if (status.isCompleted) {
      request();
    } else {
      _richHtmlPreparing = false;
    }
  }

  entrance.addStatusListener(onEntrance);
}

final _doctype = RegExp(r'^\s*<!doctype\b[^>]*>', caseSensitive: false);

String richCardDocument(
  RichCardStyle style,
  RichMessage message, {
  required bool opened,
  bool openAgain = false,
  bool dark = false,
  CoDrawBoard? drawing,
}) {
  final action = message.action;
  final data =
      jsonEncode({
            'title': message.title,
            'note': message.note,
            'name': message.name,
            if (drawing ?? message.drawing case final board?)
              'drawing': board.toJson(),
            'amount': opened ? message.amount ?? '' : '',
            'openAgain': openAgain,
            'closedLabel': switch ((action, message.templateId)) {
              (RichCardAction.redPacket, _) || (_, 'redpacket') => '领取红包',
              (RichCardAction.coDraw, _) => '加入',
              (_, 'gift') => '拆礼物',
              _ => '打开',
            },
            'openedLabel': switch ((action, message.templateId)) {
              (RichCardAction.redPacket, _) || (_, 'redpacket') => '已领取',
              (RichCardAction.coDraw, _) => '继续画',
              (_, 'gift') => '已拆开',
              _ => '已打开',
            },
            'opened': opened,
          })
          .replaceAll('<', r'\u003c')
          .replaceAll('>', r'\u003e')
          .replaceAll('&', r'\u0026');
  final source = style.html.replaceFirst(_doctype, '');
  return """<!doctype html><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; base-uri 'none'; form-action 'none'">
<script>const relinkCardData = $data;document.documentElement.dataset.relinkTheme = '${dark ? 'dark' : 'light'}';</script>
<style>:where(body){margin:0;display:flow-root}</style>
$_cardRuntime
$source""";
}

const _cardRuntime = r'''<script>
(() => {
  const data = relinkCardData;
  let opened = data.opened;
  let labels = [];
  let states = [];
  let amount = data.amount;
  let amounts = [];
  const state = () => opened ? 'opened' : 'closed';
  const status = () => opened ? data.openedLabel : data.closedLabel;
  const tokens = /\{\{(title|note|name|status|state)\}\}/g;
  const fields = (source) => source.replace(tokens, (_, key) => ({
    state: state(), status: status(), ...data,
  })[key]);
  function update() {
    for (const element of states) element.dataset.state = state();
    for (const element of labels) {
      element.textContent = status();
      if (opened && !data.openAgain && element.getAttribute('href') === 'relink-card://open') {
        element.removeAttribute('href');
        element.setAttribute('aria-disabled', 'true');
      }
    }
    for (const element of amounts) {
      element.hidden = !opened || !amount;
      element.textContent = opened && amount ? '¥' + amount : '';
    }
  }
  Object.defineProperty(window, 'relinkCard', {
    value: Object.freeze({ title: data.title, note: data.note, name: data.name, drawing: data.drawing,
      get amount() { return opened ? amount : ''; },
      get opened() { return opened; } }),
  });
  document.addEventListener('DOMContentLoaded', () => {
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: node => node.parentElement?.closest('script,style,textarea')
        ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
    });
    while (walker.nextNode()) {
      const node = walker.currentNode;
      if (node.data.includes('{{')) node.data = fields(node.data);
    }
    states = Array.from(document.querySelectorAll('[data-state="{{state}}"]'));
    labels = document.querySelectorAll('[data-relink-status]');
    amounts = document.querySelectorAll('[data-relink-amount]');
    update();
    window.dispatchEvent(new Event('relink:ready'));
    // Observe the content, never the viewport: a taller host must also be
    // able to shrink. Scrolling or a second paint must not send new sizes.
    const body = document.body;
    let previous = 0;
    const measure = () => {
      const box = body.getBoundingClientRect();
      const margin = parseFloat(getComputedStyle(body).marginBottom) || 0;
      // Keep oversized imports scrollable instead of requesting an unbounded
      // Android texture. Normal cards report their own height in CSS pixels.
      const extent = box.top + window.scrollY + Math.max(box.height, body.scrollHeight) + margin;
      const height = Math.min(4096, Math.max(1, Math.ceil(extent)));
      if (height === previous) return;
      previous = height;
      window.relinkSize?.postMessage(String(height));
    };
    new ResizeObserver(measure).observe(body, {box: 'border-box'});
  }, {once:true});
  window.addEventListener('relink:host-opened', (event) => {
    if (opened) return;
    amount = event.detail?.amount ?? amount;
    opened = true;
    update();
    window.dispatchEvent(new Event('relink:opened'));
  });
  window.addEventListener('relink:host-closed', () => {
    if (!opened) return;
    opened = false;
    update();
    window.dispatchEvent(new Event('relink:closed'));
  });
})();
</script>''';

class RichTemplate {
  const RichTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.style,
    required this.action,
    this.example = '',
    this.customized = false,
    this.active = true,
    this.pendingStatus = '',
  });
  final String id, name, description;
  final RichCardStyle? style;
  final RichCardAction action;
  bool get reveal => action != RichCardAction.none;
  final bool customized;
  final bool active;
  final String example;
  final String pendingStatus;

  static RichTemplate? read(Object? value, {bool source = false}) {
    if (value case {
      'id': final String id,
      'name': final String name,
      'description': final String description,
      'action': final String action,
    }) {
      final parsedAction = RichCardAction.read(action);
      if (parsedAction == null) return null;
      final html = (value as Map)['html'];
      return RichTemplate(
        id: id,
        name: name,
        description: description,
        example: (value['example'] as String?) ?? '',
        customized: html is String || value['customized'] == true,
        style: !source
            ? null
            : html is String
            ? (html: html)
            : switch (id) {
                'gift' => defaultGiftStyle,
                'redpacket' => defaultRedPacketStyle,
                'draw' => defaultDrawStyle,
                _ => null,
              },
        action: parsedAction,
        active: value['active'] != false,
        pendingStatus: value['pendingStatus'] as String? ?? '',
      );
    }
    return null;
  }

  RichTemplate withActive(bool value) => RichTemplate(
    id: id,
    name: name,
    description: description,
    style: style,
    action: action,
    example: example,
    customized: customized,
    active: value,
    pendingStatus: pendingStatus,
  );
}

class RichTemplateLibrary {
  RichTemplateLibrary._(this.remote);
  static final _libraries = Expando<RichTemplateLibrary>();
  static RichTemplateLibrary of(DshRemote remote) =>
      _libraries[remote] ??= RichTemplateLibrary._(remote);

  final DshRemote remote;
  final _styles = <String, ValueNotifier<RichTemplate?>>{};
  final _pending = <String, Future<RichTemplate?>>{};

  RichCardStyle? cachedStyle(String id) => _styles[id]?.value?.style;

  ValueNotifier<RichTemplate?> watch(String id) =>
      _styles.putIfAbsent(id, () => ValueNotifier(null));

  Future<RichTemplate?> load(String id) {
    final style = watch(id);
    if (style.value case final current?) return SynchronousFuture(current);
    return _pending.putIfAbsent(id, () async {
      try {
        final result = RichTemplate.read(
          await remote.richCardTemplate(id),
          source: true,
        );
        return style.value ??= result;
      } on Exception {
        return style.value;
      } finally {
        _pending.remove(id);
      }
    });
  }

  Future<RichTemplate> save(Map<String, Object?> draft) async {
    final template = RichTemplate.read(
      await remote.saveRichCardTemplate(draft),
      source: true,
    );
    if (template == null) throw const FormatException('未收到保存后的卡片模板');
    watch(template.id).value = template;
    return template;
  }
}

class RichCardActions {
  static final _preferences = SharedPreferencesAsync();
  static Future<bool> opened(String id) async =>
      await _preferences.getBool('$_openedPrefix$id') == true;
  static Future<void> open(String id) =>
      _preferences.setBool('$_openedPrefix$id', true);

  static Future<DateTime?> receivedAt(String id) async {
    final milliseconds = await _preferences.getInt('$_receivedPrefix$id');
    return milliseconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }

  static Future<void> claim(String id, DateTime at) =>
      _preferences.setInt('$_receivedPrefix$id', at.millisecondsSinceEpoch);
}

const defaultRedPacketStyle = (
  html: '''
<style>
* { box-sizing: border-box; }
body { margin: 0; font: 15px -apple-system, system-ui, sans-serif; }
article {
  width: 100%; background: #fa9d3b; color: white; border-radius: 10px; overflow: hidden;
}
article[data-state="opened"] { background: #f6cfa1; }
a { display: block; color: inherit; text-decoration: none; }
.packet-top { display: flex; align-items: center; padding: 13px 14px 12px; gap: 11px; }
.packet-copy { flex: 1; min-width: 0; }
.packet-envelope {
  display: block; flex: none; width: 38px; height: 44px; border-radius: 5px;
  background: #e24e3e; position: relative; overflow: hidden;
  box-shadow: 0 2px 6px rgba(168, 42, 26, .24);
}
[data-state="opened"] .packet-envelope { background: #d97e73; opacity: .85; }
.packet-envelope::before {
  content: ""; position: absolute; left: -8px; right: -8px; top: -12px; height: 27px;
  border-radius: 0 0 50% 50%; background: #ef5e4e; border-bottom: 1.2px solid #f7d488;
}
.packet-envelope::after {
  content: ""; position: absolute; left: 50%; top: 12px; transform: translateX(-50%);
  width: 11px; height: 11px; border-radius: 50%; background: #f6d27b;
}
b {
  display: block; font-weight: 550; line-height: 1.3; overflow: hidden;
  text-overflow: ellipsis; white-space: nowrap;
}
small { display: block; margin-top: 3px; font-size: 11.5px; color: rgba(255, 255, 255, .84); }
.packet-footer {
  height: 24px; padding: 0 14px; background: #fff;
  color: #8e8e96; font-size: 11px; display: flex; align-items: center; justify-content: space-between;
}
[data-relink-theme="dark"] article[data-state="opened"] { background: #8b6947; }
</style>
<article data-state="{{state}}">
  <a href="relink-card://open">
    <span class="packet-top">
      <i class="packet-envelope"></i>
      <span class="packet-copy"><b>{{title}}</b><small data-relink-status>{{status}}</small></span>
    </span>
    <span class="packet-footer"><span>{{name}}</span><span data-relink-amount hidden></span></span>
  </a>
</article>''',
);

const defaultDrawStyle = (
  html: '''
<style>
*{box-sizing:border-box}body{margin:0;font:13px system-ui,sans-serif;color:#141418}
article{background:white;border:1px solid #ecebf0;border-radius:18px;overflow:hidden}
header{padding:11px 13px 9px;color:#e66b54;font-size:12px;font-weight:650}
canvas{display:block;width:calc(100% - 22px);height:152px;margin:0 11px;border:1px solid #e9e2d9;border-radius:13px;
background:#fffdf8 radial-gradient(#82725c29 1px,transparent 1px) 0 0 / 12px 12px}
p{padding:9px 13px;margin:0;line-height:18px;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}
footer{border-top:1px solid #eee;padding:8px 13px 10px;display:flex;align-items:center;justify-content:space-between;color:#848692;font-size:11px}
a{background:#e66b54;color:white;border-radius:99px;text-decoration:none;padding:5px 11px;font-weight:600}
[data-state=opened] a{background:#e66b541c;color:#e66b54}
[data-relink-theme=dark] body{color:#f3f3f7}
[data-relink-theme=dark] article{background:#18181d;border-color:#303038}
[data-relink-theme=dark] canvas{background-color:#1f1e22;border-color:#303038}
</style>
<article data-state="{{state}}"><header>一起画画</header><canvas width="480" height="304"></canvas><p>{{note}}</p>
<footer><span>和 TA 共用画板</span><a href="relink-card://open" data-relink-status>{{status}}</a></footer></article>
<script>
window.addEventListener('relink:ready', () => {
  const canvas = document.querySelector('canvas');
  const board = window.relinkCard.drawing;
  if (!board) return;
  document.querySelector('p').textContent = board.note;
  const ink = canvas.getContext('2d');
  ink.lineJoin = ink.lineCap = 'round';
  for (const {tool,color,width,points} of board.strokes) {
    ink.globalAlpha = tool === 'highlight' ? .34 : 1;
    ink.globalCompositeOperation = tool === 'eraser' ? 'destination-out' : 'source-over';
    ink.strokeStyle = '#' + color.toString(16).padStart(6,'0');
    ink.lineWidth = width * (tool === 'eraser' ? 2.4 : tool === 'highlight' ? 1.6 : 1);
    ink.beginPath();
    const [x,y] = points[0];
    ink.moveTo(x * canvas.width, y * canvas.height);
    if (points.length === 1) ink.lineTo(x * canvas.width + .1, y * canvas.height);
    else for (const [px,py] of points) ink.lineTo(px * canvas.width, py * canvas.height);
    ink.stroke();
  }
});
</script>
''',
);
