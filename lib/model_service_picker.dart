import 'app_language.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'dsh_models.dart';
import 'model_form_ui.dart';
import 'model_identity.dart';
import 'voice_output.dart';

enum ModelService {
  chat('通用模型'),
  voice('语音模型'),
  image('绘图模型'),
  video('视频模型');

  const ModelService(this.title);
  final String title;
}

typedef ModelServiceChoice = ({ModelService service, String? preset});
typedef ModelServicePlatform = ({
  String id,
  String name,
  String description,
  String icon,
});
typedef _ServiceCatalog = ({
  List<ModelServicePlatform> popular,
  List<ModelServicePlatform> more,
});

const _featuredChat = [
  (
    ids: ['deepseek-official', 'deepseek'],
    name: 'DeepSeek',
    description: '高性价比中文对话',
    icon: 'deepseek',
  ),
  (ids: ['anthropic'], name: 'Claude', description: '细腻角色扮演', icon: 'claude'),
  (ids: ['openai'], name: 'OpenAI', description: 'GPT 系列模型', icon: 'openai'),
  (ids: ['google'], name: 'Gemini', description: '长上下文多模态', icon: 'gemini'),
  (
    ids: ['moonshot', 'kimi', 'moonshotai', 'moonshotai-cn'],
    name: 'Kimi',
    description: '月之暗面官方',
    icon: 'kimi',
  ),
  (
    ids: ['siliconflow', 'siliconcloud'],
    name: '硅基流动',
    description: '国内聚合直连',
    icon: 'siliconcloud',
  ),
];

const _catalogLabels = {
  'openrouter': (name: 'OpenRouter', description: '海外多模型聚合'),
  'xai': (name: 'xAI (Grok)', description: 'Grok 官方接口'),
  'ollama': (name: 'Ollama 本地模型', description: '连接本机模型'),
};

_ServiceCatalog _chatCatalog(List<ModelProvider> providers) {
  final directory = {
    for (final provider in providers)
      if (provider.namespace != DshModels.pluginNamespace &&
          provider.hasKey &&
          provider.catalogBacked)
        provider.id: provider,
  };
  final popular = <ModelServicePlatform>[];
  for (final entry in _featuredChat) {
    for (final id in entry.ids) {
      if (directory.remove(id) == null) continue;
      popular.add((
        id: id,
        name: entry.name,
        description: entry.description,
        icon: entry.icon,
      ));
      break;
    }
  }
  return (
    popular: popular,
    more: [
      for (final provider in directory.values)
        (
          id: provider.id,
          name: _catalogLabels[provider.id]?.name ?? provider.name,
          description: _catalogLabels[provider.id]?.description ?? '',
          icon:
              ModelIdentityIcon.assetFor(
                provider.id,
                providerName: provider.name,
              ) ??
              'service-chat',
        ),
    ],
  );
}

const mediaPresets = {
  'openai': (
    name: 'OpenAI',
    icon: 'openai',
    baseURL: 'https://api.openai.com/v1',
    image: 'gpt-image-1.5',
    video: null,
  ),
  'google': (
    name: 'Google',
    icon: 'gemini',
    baseURL: 'https://generativelanguage.googleapis.com/v1beta',
    image: 'gemini-3.1-flash-image-preview',
    video: 'veo-3.1-generate-preview',
  ),
  'meta': (
    name: 'Meta Muse',
    icon: 'muse',
    baseURL: 'https://api.meta.ai/v1',
    image: 'muse-image-1.0',
    video: 'muse-video-2.0',
  ),
  'bytedance': (
    name: '火山方舟',
    icon: 'bytedance',
    baseURL: 'https://ark.cn-beijing.volces.com/api/v3',
    image: 'doubao-seedream-5-0-lite-260128',
    video: 'doubao-seedance-2-0-260128',
  ),
  'minimax': (
    name: 'MiniMax',
    icon: 'minimax',
    baseURL: 'https://api.minimax.cn/v1',
    image: 'MiniMax-H3-Image',
    video: 'MiniMax-H3',
  ),
  'klingai': (
    name: '可灵 Kling',
    icon: 'kling',
    baseURL: 'https://api-singapore.klingai.com',
    image: 'kling-image-4.0',
    video: 'kling-v2.6-t2v',
  ),
  'xai': (
    name: 'xAI',
    icon: 'grok',
    baseURL: 'https://api.x.ai/v1',
    image: 'grok-imagine-image',
    video: 'grok-imagine-video',
  ),
  'alibaba': (
    name: '阿里云百炼',
    icon: 'alibabacloud',
    baseURL: 'https://dashscope.aliyuncs.com',
    image: null,
    video: 'wan2.6-t2v',
  ),
  'fal': (
    name: 'fal.ai',
    icon: '',
    baseURL: 'https://fal.run',
    image: 'fal-ai/flux/schnell',
    video: 'minimax-video',
  ),
  'replicate': (
    name: 'Replicate',
    icon: '',
    baseURL: 'https://api.replicate.com/v1',
    image: 'black-forest-labs/flux-schnell',
    video: 'minimax/video-01',
  ),
  'bfl': (
    name: 'Black Forest Labs',
    icon: 'flux',
    baseURL: 'https://api.bfl.ai/v1',
    image: 'flux-2-pro',
    video: 'flux-3-video',
  ),
  'vertex': (
    name: 'Google Vertex AI',
    icon: 'vertexai',
    baseURL: 'https://aiplatform.googleapis.com/v1/publishers/google',
    image: 'gemini-2.5-flash-image',
    video: 'veo-3.1-generate-001',
  ),
  'azure': (
    name: 'Azure OpenAI',
    icon: 'azure',
    baseURL: '',
    image: 'gpt-image-1',
    video: null,
  ),
  'bedrock': (
    name: 'Amazon Bedrock',
    icon: '',
    baseURL: 'https://bedrock-runtime.us-east-1.amazonaws.com',
    image: 'amazon.nova-canvas-v1:0',
    video: null,
  ),
  'deepinfra': (
    name: 'DeepInfra',
    icon: 'deepinfra',
    baseURL: 'https://api.deepinfra.com/v1',
    image: 'black-forest-labs/FLUX-1-schnell',
    video: null,
  ),
  'fireworks': (
    name: 'Fireworks AI',
    icon: 'fireworks',
    baseURL: 'https://api.fireworks.ai/inference/v1',
    image: 'accounts/fireworks/models/flux-1-schnell-fp8',
    video: null,
  ),
  'togetherai': (
    name: 'Together AI',
    icon: 'together',
    baseURL: 'https://api.together.xyz/v1',
    image: 'black-forest-labs/FLUX.1-schnell',
    video: null,
  ),
  'luma': (
    name: 'Luma AI',
    icon: 'luma',
    baseURL: 'https://api.lumalabs.ai',
    image: 'photon-1',
    video: null,
  ),
  'heygen': (
    name: 'HeyGen',
    icon: '',
    baseURL: 'https://api.heygen.com',
    image: null,
    video: 'heygen-video-1',
  ),
  'prodia': (
    name: 'Prodia',
    icon: '',
    baseURL: 'https://inference.prodia.com/v2',
    image: 'inference.flux-fast.schnell.txt2img.v2',
    video: 'inference.wan2-2.lightning.txt2vid.v0',
  ),
  'quiverai': (
    name: 'QuiverAI',
    icon: '',
    baseURL: 'https://api.quiver.ai/v1',
    image: 'arrow-1.1',
    video: null,
  ),
  'tencent': (
    name: '腾讯云 TokenHub',
    icon: 'tencent',
    baseURL: 'https://tokenhub-intl.tencentcloudmaas.com/v1',
    image: null,
    video: 'kling-video-v3',
  ),
  'topaz': (
    name: 'Topaz Labs',
    icon: '',
    baseURL: 'https://api.topazlabs.com',
    image: 'wonder-3.5',
    video: 'proteus',
  ),
  'gateway': (
    name: 'Vercel AI Gateway',
    icon: 'vercel',
    baseURL: 'https://ai-gateway.vercel.sh/v1/ai',
    image: 'openai/gpt-image-1.5',
    video: 'xai/grok-imagine-video',
  ),
};

final _voiceCatalog = [
  for (final p in VoiceProtocol.values)
    (id: p.name, name: p.label, description: p.model, icon: p.icon),
];

Future<ModelService?> showModelServicePicker(
  BuildContext context, {
  required bool customChat,
  required List<ModelProvider> chatProviders,
  required Future<bool?> Function(BuildContext, ModelServiceChoice) openEditor,
}) => showModelOverlay<ModelService>(
  context,
  (_) => _ServicePicker(customChat, chatProviders, openEditor),
  sheetHeight: .82,
  sheetRadius: 38,
  serviceSheet: true,
);

class ServiceIcon extends StatelessWidget {
  const ServiceIcon(this.icon, this.size, {super.key});
  final String icon;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/model-icons/$icon.svg',
    width: size,
    height: size,
    excludeFromSemantics: true,
    theme: SvgTheme(currentColor: context.modelText),
    colorFilter: icon.startsWith('service-')
        ? ColorFilter.mode(
            context.dark ? const Color(0xfff5f5f7) : const Color(0xff141416),
            BlendMode.srcIn,
          )
        : null,
  );
}

Color serviceMuted(BuildContext context) =>
    context.dark ? const Color(0xff82828e) : const Color(0xff868690);
Color serviceSoft(BuildContext context) =>
    context.dark ? const Color(0xffbcbcc6) : const Color(0xff484852);

class _ServicePicker extends StatefulWidget {
  const _ServicePicker(this.customChat, this.chatProviders, this.openEditor);
  final bool customChat;
  final List<ModelProvider> chatProviders;
  final Future<bool?> Function(BuildContext, ModelServiceChoice) openEditor;

  @override
  State<_ServicePicker> createState() => _ServicePickerState();
}

class _ServicePickerState extends State<_ServicePicker> {
  ModelService? _service;
  final _query = ValueNotifier('');
  final _searchField = TextEditingController();
  late final Map<ModelService, _ServiceCatalog> _catalog = {
    ModelService.chat: _chatCatalog(widget.chatProviders),
    ModelService.voice: (popular: _voiceCatalog, more: const []),
    for (final service in [ModelService.image, ModelService.video])
      service: (
        popular: [
          for (final MapEntry(key: id, value: preset) in mediaPresets.entries)
            if ((service == ModelService.image ? preset.image : preset.video)
                case final model?)
              (
                id: id,
                name: preset.name,
                icon: preset.icon.isEmpty
                    ? 'service-type-${service.name}'
                    : preset.icon,
                description: model,
              ),
        ],
        more: const [],
      ),
  };
  late final _search = {
    for (final MapEntry(:key, :value) in _catalog.entries)
      key: [
        for (final item in value.popular.followedBy(value.more))
          (
            item: item,
            query: '${item.id} ${item.name} ${item.description}'.toLowerCase(),
          ),
      ],
  };
  bool _expanded = false;
  bool _opening = false;

  @override
  void dispose() {
    _query.dispose();
    _searchField.dispose();
    super.dispose();
  }

  void _show(ModelService? service) {
    FocusScope.of(context).unfocus();
    _searchField.clear();
    _query.value = '';
    setState(() {
      _service = service;
      _expanded = false;
    });
  }

  Future<void> _choose(ModelService service, String? preset) async {
    if (_opening) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      final saved = await widget.openEditor(context, (
        service: service,
        preset: preset,
      ));
      if (mounted && saved == true) {
        final picker = ModalRoute.of<ModelService>(context)!;
        if (!picker.isActive) return;
        // Navigator can retain the picker until the editor finishes sliding
        // out. Hide its content and scrim before removing this specific route.
        picker.offstage = true;
        Navigator.of(context).removeRoute(picker, service);
      }
    } finally {
      _opening = false;
    }
  }

  late final _typesAvailable = [
    if (widget.customChat ||
        _catalog[ModelService.chat]!.popular.isNotEmpty ||
        _catalog[ModelService.chat]!.more.isNotEmpty)
      ModelService.chat,
    ModelService.voice,
    ModelService.image,
    ModelService.video,
  ];

  @override
  Widget build(BuildContext context) {
    final service = _service;
    final root = service == null;
    return PopScope(
      canPop: root,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !root) _show(null);
      },
      child: ColoredBox(
        color: root
            ? (context.dark ? const Color(0xff17181b) : Colors.white)
            : Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  width: 38,
                  height: 5,
                  margin: const EdgeInsets.only(top: 12, bottom: 6),
                  decoration: BoxDecoration(
                    color: context.modelText.withValues(alpha: .22),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Row(
                children: [
                  if (!root)
                    ModelFormIconButton(
                      'back',
                      '上一步',
                      () => _show(null),
                      size: 32,
                      color: serviceSoft(context),
                    ),
                  Expanded(
                    child: Text(
                      uiLabel(context, root ? '添加服务' : '添加${service.title}'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!root)
                    ModelFormIconButton(
                      'close',
                      '关闭',
                      () => Navigator.pop(context),
                      size: 32,
                      color: serviceMuted(context),
                    ),
                ],
              ),
            ),
            Flexible(child: root ? _types() : _platforms(service)),
          ],
        ),
      ),
    );
  }

  Widget _types() => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 2, 20, 40),
    child: Material(
      color: context.dark ? const Color(0xff222327) : const Color(0xfff2f3f5),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, kind) in _typesAvailable.indexed) ...[
            if (index != 0)
              Divider(
                height: 0,
                thickness: 0,
                indent: 16,
                endIndent: 16,
                color: context.modelText.withValues(alpha: .09),
              ),
            InkWell(
              onTap: () => _show(kind),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  spacing: 12,
                  children: [
                    SizedBox.square(
                      dimension: 24,
                      child: Center(
                        child: ServiceIcon('service-type-${kind.name}', 20),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        uiLabel(context, kind.title),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: context.modelText,
                        ),
                      ),
                    ),
                    _arrow(),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _platforms(ModelService service) {
    final (:popular, :more) = _catalog[service]!;
    final search = SizedBox(
      height: 38,
      child: TextField(
        key: ValueKey(service),
        controller: _searchField,
        onChanged: (value) => _query.value = value.toLowerCase().trim(),
        style: TextStyle(fontSize: 13.5, color: context.modelText),
        decoration: modelInputDecoration(
          context,
          hint: uiLabel(context, '搜索平台名称...'),
          parameter: true,
          prefix: Center(
            widthFactor: 1.6,
            child: RpIcon('search', size: 15, color: serviceMuted(context)),
          ),
        ).copyWith(fillColor: context.modelCard),
      ),
    );
    return SingleChildScrollView(
      key: PageStorageKey(service),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          const SizedBox(height: 13),
          if (service == ModelService.chat && widget.customChat) ...[
            _label('自定义接入'),
            _largeRow(
              title: '连接中转站 / 自定义接口',
              subtitle: '粘贴接口地址和 API Key 即可使用',
              icon: 'service-link',
              onTap: () => _choose(service, null),
            ),
            const SizedBox(height: 12),
          ],
          ValueListenableBuilder(
            valueListenable: _query,
            builder: (_, query, _) {
              final results = query.isEmpty
                  ? popular
                  : [
                      for (final result in _search[service]!)
                        if (result.query.contains(query)) result.item,
                    ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (results.isNotEmpty || query.isNotEmpty)
                    _label(query.isEmpty ? '常用平台' : '搜索结果（${results.length}）'),
                  if (query.isNotEmpty && results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        uiLabel(context, '没找到对应平台'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: serviceMuted(context),
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  for (
                    var offset = 0;
                    offset < results.length;
                    offset += 2
                  ) ...[
                    if (offset > 0) const SizedBox(height: 8),
                    Row(
                      spacing: 8,
                      children: [
                        for (final item in results.skip(offset).take(2))
                          Expanded(child: _tile(service, item)),
                        if (offset + 1 == results.length) const Spacer(),
                      ],
                    ),
                  ],
                  if (query.isEmpty && more.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _morePlatforms(service, more),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _morePlatforms(
    ModelService service,
    List<ModelServicePlatform> more,
  ) => ModelFormBlocks([
    Semantics(
      expanded: _expanded,
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: SizedBox(
            height: 42,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    uiLabel(context, '更多内置平台'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: serviceSoft(context),
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: _expanded ? .25 : 0,
                  duration: Duration(
                    milliseconds: context.reducedMotion ? 0 : 160,
                  ),
                  child: _arrow(),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    if (_expanded)
      for (final item in more)
        InkWell(
          onTap: () => _choose(service, item.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              spacing: 10,
              children: [
                SizedBox.square(
                  dimension: 26,
                  child: Center(child: ServiceIcon(item.icon, 16)),
                ),
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (item.description.isNotEmpty)
                  Text(
                    uiLabel(context, item.description),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: serviceMuted(context),
                    ),
                  ),
              ],
            ),
          ),
        ),
  ]);

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
    child: Text(
      text,
      style: TextStyle(
        color: serviceMuted(context),
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _arrow() => RpIcon(
    'chevron',
    size: 15,
    color: context.dark ? const Color(0xff585864) : const Color(0xffb0b0ba),
  );

  Widget _tile(ModelService service, ModelServicePlatform item) =>
      ModelFormCard(
        radius: 14,
        child: InkWell(
          onTap: () => _choose(service, item.id),
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Row(
              spacing: 9,
              children: [
                SizedBox.square(
                  dimension: 30,
                  child: Center(child: ServiceIcon(item.icon, 18)),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        uiLabel(context, item.description),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: serviceMuted(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _largeRow({
    required String title,
    required String subtitle,
    required String icon,
    required VoidCallback onTap,
  }) => ModelFormCard(
    radius: 15,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          spacing: 12,
          children: [
            SizedBox.square(
              dimension: 36,
              child: Center(child: ServiceIcon(icon, 22)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    uiLabel(context, title),
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    uiLabel(context, subtitle),
                    style: TextStyle(
                      fontSize: 12,
                      color: serviceMuted(context),
                    ),
                  ),
                ],
              ),
            ),
            _arrow(),
          ],
        ),
      ),
    ),
  );
}
