import 'app_language.dart';
import 'dart:async';
import 'space_host.g.dart' show SpaceError;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

typedef PageRequest =
    Future<Object?> Function(String method, Map<String, dynamic> args);

String _pluginDocument(String html, String sdk) {
  const policy =
      "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; form-action 'none'; base-uri 'none'; frame-src 'none'; connect-src 'none'; worker-src 'none'";
  return '''<!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="$policy"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><script>$sdk</script>${html.replaceFirst(RegExp(r'<!doctype[^>]*>', caseSensitive: false), '')}''';
}

// Apply the initial insets before the first paint. Custom spaces can consume
// the CSS variables themselves. Resizing never reloads the document.
String _withSafeArea(String html, EdgeInsets safe) {
  final ownInsets = html.contains('--safe-area-inset-top');
  const padding =
      'padding:var(--safe-area-inset-top) var(--safe-area-inset-right) var(--safe-area-inset-bottom) var(--safe-area-inset-left);box-sizing:border-box;';
  return '''<style>html{
    --safe-area-inset-top:${safe.top}px;--safe-area-inset-bottom:${safe.bottom}px;
    --safe-area-inset-left:${safe.left}px;--safe-area-inset-right:${safe.right}px;
    scroll-padding-top:var(--safe-area-inset-top);
    ${ownInsets ? '' : padding}
  }</style>$html''';
}

Future<Uint8List?> spacePreview(String html) {
  const sdk = """(() => {
    let sample = null;
    window.space = Object.freeze({
      ready: Promise.resolve({dark:false, preview:true, canOpenSidebar:false}),
      back: async () => false, openSidebar: async () => false, setNavigation: async () => false,
      load: async () => sample, save: async value => {sample = value}, exit: async () => false
    });
  })();""";
  return const MethodChannel(
    'app.rp.preview/platform',
  ).invokeMethod<Uint8List>('spacePreview', _pluginDocument(html, sdk));
}

class PluginWebSurface extends StatefulWidget {
  const PluginWebSurface({
    super.key,
    required this.document,
    required this.onRequest,
    required this.onFailure,
    required this.sdkAsset,
    this.safeArea,
    this.isolatedOrigin = false,
    this.dismissMenu,
    this.events,
  });
  final Future<String> document;
  final String sdkAsset;
  final EdgeInsets? safeArea;
  final bool isolatedOrigin;
  final Listenable? dismissMenu;
  final Stream<Map<String, Object?>>? events;
  final PageRequest onRequest;
  final VoidCallback onFailure;
  @override
  State<PluginWebSurface> createState() => _PluginWebSurfaceState();
}

class _PluginWebSurfaceState extends State<PluginWebSurface> {
  MethodChannel? _channel;
  bool _ready = false;
  EdgeInsets? _appliedInsets;
  Timer? _timeout;
  StreamSubscription<Map<String, Object?>>? _events;
  void emit(Map<String, Object?> message) {
    if (!_ready || !mounted) return;
    unawaited(
      _channel!
          .invokeMethod<void>('event', jsonEncode(message))
          .catchError((Object _) => _fail()),
    );
  }

  void _fail() {
    if (!mounted) return;
    _timeout?.cancel();
    _ready = false;
    widget.onFailure();
  }

  void _dismiss() => emit({'dismissMenu': true});
  @override
  void initState() {
    super.initState();
    _events = widget.events?.listen(emit);
    widget.dismissMenu?.addListener(_dismiss);
  }

  @override
  void didUpdateWidget(PluginWebSurface old) {
    if (!identical(widget.events, old.events)) {
      _events?.cancel();
      _events = widget.events?.listen(emit);
    }
    if (widget.dismissMenu != old.dismissMenu) {
      old.dismissMenu?.removeListener(_dismiss);
      widget.dismissMenu?.addListener(_dismiss);
    }
    super.didUpdateWidget(old);
    if (widget.safeArea != old.safeArea) _syncInsets();
  }

  void _syncInsets() {
    final safe = widget.safeArea;
    if (!_ready || safe == null || safe == _appliedInsets) return;
    _appliedInsets = safe;
    emit({
      'safeArea': [safe.top, safe.right, safe.bottom, safe.left],
    });
  }

  Future<void> _init(int id) async {
    if (!mounted) return;
    final channel = _channel = MethodChannel('plugin/page/$id');
    channel.setMethodCallHandler((call) async {
      if (!mounted || channel != _channel) return;
      if (call.method == 'failed') {
        _fail();
        return;
      }
      if (call.method != 'call') return;
      int? request;
      try {
        final data =
            jsonDecode(call.arguments as String) as Map<String, dynamic>;
        final method = data['method'] as String;
        request = data['id'] as int;
        if (method == 'ready') {
          if (_ready) return;
          _ready = true;
          _timeout?.cancel();
          _syncInsets();
        } else if (!_ready)
          return;
        final result = await widget.onRequest(
          method,
          data['args'] as Map<String, dynamic>,
        );
        emit({'id': request, 'value': result});
      } on SpaceError catch (error) {
        if (request != null) emit({'id': request, 'error': error.message});
      } catch (_) {
        if (request != null) emit({'id': request, 'error': '当前操作不可用'});
      }
    });
    try {
      final html = await widget.document;
      final sdk = await rootBundle.loadString(widget.sdkAsset);
      if (!mounted || channel != _channel) return;
      _timeout = Timer(const Duration(seconds: 8), _fail);
      final safe = _appliedInsets = widget.safeArea;
      final document = safe == null ? html : _withSafeArea(html, safe);
      await channel.invokeMethod(
        widget.isolatedOrigin ? 'loadSettings' : 'load',
        _pluginDocument(document, sdk),
      );
    } catch (_) {
      _fail();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    widget.dismissMenu?.removeListener(_dismiss);
    _events?.cancel();
    _channel?.setMethodCallHandler(null);
    _ready = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return Center(child: Text(uiLabel(context, '请在 Android 上打开此页面')));
    }
    return PlatformViewLink(
      viewType: 'plugin/page',
      surfaceFactory: (_, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        gestureRecognizers: {
          Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
        },
      ),
      onCreatePlatformView: (params) {
        final controller = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: params.viewType,
          layoutDirection: TextDirection.ltr,
          onFocus: () => params.onFocusChanged(true),
        );
        controller.addOnPlatformViewCreatedListener(
          params.onPlatformViewCreated,
        );
        controller.addOnPlatformViewCreatedListener(_init);
        unawaited(controller.create());
        return controller;
      },
    );
  }
}
