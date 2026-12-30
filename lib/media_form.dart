import 'app_language.dart';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'credential_input.dart';
import 'controls.dart';
import 'model_form_ui.dart';
import 'model_service_picker.dart';

class MediaCatalog {
  factory MediaCatalog.pluginVoice(String model) => MediaCatalog._({
    'models': {model: const []},
    'remote': true,
  });
  MediaCatalog._(Map entry)
    : models = entry['models'] as Map,
      purposes = entry['purposes'] as Map? ?? const {},
      controls = entry['controls'] as Map? ?? const {},
      voices = (entry['voices'] as List? ?? const []).cast<String>(),
      remote = entry['remote'] == true;

  final Map models, controls, purposes;
  final List<String> voices;
  final bool remote;

  // Model changes only look up a row. Typing, slider movement and IME frames never parse the catalog.
  static final _all = rootBundle
      .loadString('dsh/media-catalog.json')
      .then((data) => _cached = jsonDecode(data) as Map);
  static Map? _cached;

  static Future<MediaCatalog> load(String kind, String provider) async {
    final catalog = _cached ?? await _all;
    final entry = catalog[kind][provider] as Map?;
    return MediaCatalog._(entry ?? const {'models': {}});
  }
}

class MediaModelDraft extends ValueNotifier<String> {
  MediaModelDraft(String model, Map? saved)
    : _drafts = {model: Map<String, Object>.from(saved ?? const {})},
      super(model);
  final Map<String, Map<String, Object>> _drafts;
  Map<String, Object> get options => _drafts.putIfAbsent(value, () => {});
}

class MediaForm extends StatelessWidget {
  const MediaForm({super.key, required this.children, this.error});
  final List<Widget> children;
  final String? error;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 528),
        child: Column(
          spacing: 18,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Text(uiLabel(context, error!), style: TextStyle(color: context.modelDanger)),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class MediaConnection extends StatefulWidget {
  const MediaConnection({
    super.key,
    required this.icon,
    required this.name,
    required this.endpoint,
    required this.apiKey,
    required this.saved,
    required this.editEndpoint,
    required this.keyId,
    required this.revealEndpoint,
  });
  final TextEditingController name, endpoint;
  final CredentialController apiKey;
  final String icon, keyId;
  final bool saved, editEndpoint, revealEndpoint;
  @override
  State<MediaConnection> createState() => _MediaConnectionState();
}

class _MediaConnectionState extends State<MediaConnection> {
  bool get _visible => !widget.apiKey.masked;
  late bool _expanded = widget.revealEndpoint;
  @override
  Widget build(BuildContext context) => ModelFormBlocks([
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        spacing: 13,
        children: [
          ServiceIcon(widget.icon, 29),
          Expanded(
            child: TextField(
              key: const ValueKey('media-label'),
              controller: widget.name,
              maxLength: 64,
              style: TextStyle(
                color: context.modelText,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration.collapsed(
                hintText: uiLabel(context, '服务名称'),
              ).copyWith(counterText: ''),
              textInputAction: TextInputAction.next,
            ),
          ),
        ],
      ),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Text(
            uiLabel(context, 'API Key（密钥）'),
            style: TextStyle(fontSize: 13, color: context.modelMuted),
          ),
          CredentialInput(
            key: ValueKey(widget.keyId),
            controller: widget.apiKey,
            style: TextStyle(fontSize: 15, color: context.modelText),
            decoration: modelInputDecoration(
              context,
              hint: uiLabel(context, widget.saved ? '已保存，留空不修改' : '粘贴 API Key'),
              suffix: IconButton(
                tooltip: uiLabel(context, _visible ? '隐藏密钥' : '显示密钥'),
                onPressed: () => setState(() => widget.apiKey.masked = !widget.apiKey.masked),
                icon: Icon(
                  _visible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 19,
                  color: context.modelMuted,
                ),
              ),
            ),
          ),
          if (widget.editEndpoint) ...[
            Text(
              uiLabel(context, '资源地址'),
              style: TextStyle(fontSize: 13, color: context.modelMuted),
            ),
            TextField(
              controller: widget.endpoint,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: modelInputDecoration(
                context,
                hint: uiLabel(context, 'https://资源名.openai.azure.com/openai/v1'),
              ),
            ),
          ],
        ],
      ),
    ),
    if (!widget.editEndpoint)
      InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(
                spacing: 10,
                children: [
                  Text(
                    uiLabel(context, '接口地址'),
                    style: TextStyle(fontSize: 13, color: context.modelMuted),
                  ),
                  Expanded(
                    child: Text(
                      Uri.tryParse(widget.endpoint.text)?.host ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 13, color: context.modelMuted),
                    ),
                  ),
                  RotatedBox(
                    quarterTurns: _expanded ? 3 : 1,
                    child: RpIcon(
                      'chevron',
                      size: 13,
                      color: context.modelMuted,
                    ),
                  ),
                ],
              ),
              if (_expanded)
                SelectableText(
                  widget.endpoint.text,
                  style: TextStyle(fontSize: 13, color: context.modelText),
                ),
            ],
          ),
        ),
      ),
  ]);
}

class MediaOptionRow extends StatelessWidget {
  const MediaOptionRow(
    this.label,
    this.value,
    this.onTap, {
    super.key,
    this.trailing,
  });
  final String label, value;
  final VoidCallback onTap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      child: Row(
        spacing: 10,
        children: [
          Text(
            uiLabel(context, label),
            style: TextStyle(
              fontSize: 15,
              color: context.modelText,
              fontWeight: FontWeight.w500,
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: context.modelMuted),
            ),
          ),
          ?trailing,
          RpIcon('chevron', size: 15, color: context.modelSubtle),
        ],
      ),
    ),
  );
}

class MediaModelRow extends StatelessWidget {
  const MediaModelRow(
    this.catalog,
    this.selected,
    this.onChanged, {
    super.key,
    required this.defaultId,
  });
  final MediaCatalog? catalog;
  final String selected, defaultId;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => MediaOptionRow(
    '默认模型',
    selected == 'default' ? '平台默认' : selected,
    () async {
      final models = <String>{
        defaultId,
        selected,
        ...?catalog?.models.keys.cast<String>(),
      }.toList();
      final picked = await showModelOverlay<String>(
        context,
        (_) => _ModelChoices(models, selected, catalog?.purposes ?? const {}),
        sheetHeight: .72,
      );
      if (context.mounted && picked != null && picked != selected)
        onChanged(picked);
    },
  );
}

class _ModelChoices extends StatefulWidget {
  const _ModelChoices(this.models, this.selected, this.purposes);
  final Map purposes;
  final List<String> models;
  final String selected;
  @override
  State<_ModelChoices> createState() => _ModelChoicesState();
}

class _ModelChoicesState extends State<_ModelChoices> {
  late final _rows = [
    for (final m in widget.models)
      (m, "$m ${widget.purposes[m] ?? ''}".toLowerCase()),
  ];
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final term = _query.toLowerCase();
    final models = [
      for (final (id, name) in _rows)
        if (name.contains(term)) id,
    ];
    final custom =
        !widget.models.contains(_query) &&
        RegExp(r'^[\w./:-]{1,140}$').hasMatch(_query) &&
        !_query.split('/').any((p) => p.isEmpty || p == '.' || p == '..');
    return ModelSheet(
      '选择模型',
      ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
        itemCount: models.length + (custom ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == models.length)
            return ModelSheetRow(
              title: '使用「$_query」',
              onTap: () => Navigator.pop(context, _query),
            );
          final id = models[i];
          final purpose = widget.purposes[id] as String?;
          return ModelSheetRow(
            title: id == 'default' ? '平台默认' : id,
            subtitle: purpose == null ? null : '$purpose · 不适用于配音',
            selected: widget.selected == id,
            onTap: purpose == null ? () => Navigator.pop(context, id) : null,
          );
        },
      ),
      searchHint: uiLabel(context, '搜索或输入模型 ID'),
      onSearch: (v) {
        if (_query != v.trim()) setState(() => _query = v.trim());
      },
    );
  }
}

class MediaChoice extends StatelessWidget {
  const MediaChoice(
    this.field,
    this.values,
    this.current,
    this.change, {
    super.key,
  });
  final String field;
  final List values;
  final Object? current;
  final ValueChanged<Object?> change;
  static const _labels = {
    'size': '图片尺寸',
    'quality': '画质',
    'outputFormat': '图片格式',
    'aspectRatio': '画面比例',
    'area': '分辨率',
    'imageSize': '分辨率',
    'reasoningStrength': '细化程度',
    'duration': '视频时长',
    'resolution': '分辨率',
  };
  String _text(Object? value) => switch (value) {
    null => '自动',
    'low' => '低',
    'medium' => '中',
    'high' => '高',
    _ when field == 'duration' => '$value 秒',
    _ when field == 'outputFormat' => value.toString().toUpperCase(),
    _ => value.toString().replaceAll('x', ' × '),
  };
  @override
  Widget build(BuildContext context) {
    final label = _labels[field]!;
    return MediaOptionRow(label, _text(current), () async {
      final choice = await chooseModelOption<int>(context, label, [
        (-1, _text(null)),
        for (final (i, v) in values.indexed) (i, _text(v)),
      ], values.indexOf(current));
      if (context.mounted && choice != null)
        change(choice < 0 ? null : values[choice] as Object);
    });
  }
}
