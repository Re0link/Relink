import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

class ModelIdentityIcon extends StatelessWidget {
  const ModelIdentityIcon(
    this.provider, {
    super.key,
    this.providerName = '',
    this.model = '',
    this.modelName = '',
    this.size = 24,
  });

  final String provider, providerName, model, modelName;
  final double size;

  static final _brands = {
    for (final (asset, aliases) in const [
      ('deepseek', 'deepseek|深度求索'),
      ('zai', r'z[._ -]?ai'),
      ('zhipu', 'zhipu(?:ai)?|bigmodel|glm|chatglm|codegeex|智谱'),
      ('kimi', 'kimi|月之暗面'),
      ('moonshot', r'moonshot(?:ai)?'),
      ('claude', 'claude|anthropic'),
      ('vertexai', r'google[ -]vertex|vertex[ -]?ai'),
      ('gemini', 'gemini|gemma|google'),
      ('githubcopilot', r'github[ -]?copilot'),
      ('grok', 'grok|xai'),
      ('openai', r'openai|chatgpt|codex|gpt|o[134]|dall[ -]?e'),
      ('novelai', 'novelai|nai'),
      ('minimax', 'minimax|abab|海螺文本|稀宇'),
      ('hunyuan', 'hunyuan|混元'),
      ('muse', r'muse|spark[ -]?muse'),
      ('meta', 'llama|meta'),
      ('qwen', 'qwen|qwq|qvq|通义千问'),
      ('doubao', 'doubao|seed|豆包'),
      ('stepfun', r'stepfun|step[ -]?|阶跃星辰'),
      ('baichuan', 'baichuan|百川'),
      ('yi', 'yi|零一万物|01[.]ai'),
      ('ling', 'ling|inclusionai|灵'),
      ('longcat', 'longcat|美团'),
      ('wenxin', 'ernie|wenxin|文心|百度|baidu'),
      (
        'mistral',
        'mistral|mixtral|codestral|pixtral|ministral|devstral|magistral|voxtral',
      ),
      ('cohere', 'cohere|command[ -]?r|command[ -]?a|aya'),
      ('perplexity', 'perplexity|sonar'),
      ('openrouter', 'openrouter'),
      ('ollama', 'ollama'),
      ('radius', 'radius'),
      ('together', r'together(?:[ ._-]?ai)?'),
      ('vercel', 'vercel'),
      ('baseten', 'baseten'),
      ('typesafeai', r'typesafe(?:[ ._-]?ai)?'),
      ('groq', 'groq'),
      ('cerebras', 'cerebras'),
      ('fireworks', r'fireworks(?:[ ._-]?ai)?'),
      ('nvidia', 'nvidia|nemotron'),
      ('azure', 'azure'),
      ('huggingface', r'hugging[ -]?face'),
      ('xiaomimimo', r'xiaomi(?:mimo)?|mi[ -]?mo|小米'),
      ('ai21', 'ai21|jamba'),
      ('liquid', r'liquid(?:[ ._-]?ai)?|lfm'),
      ('tencent', 'tencent|腾讯'),
      ('volcengine', r'volcengine|volces|ark|火山引擎'),
      ('alibabacloud', r'alibaba(?:[ -]?cloud)?|dashscope|百炼|阿里云'),
      ('novita', 'novita'),
      ('jina', 'jina'),
      ('rwkv', 'rwkv'),
      ('internlm', 'internlm|书生'),
      ('reka', 'reka'),
      ('antgroup', 'antgroup|蚂蚁集团'),
      ('stability', r'stability(?:[ -]?ai)?|stable[ -]?diffusion|sdxl'),
      ('midjourney', 'midjourney'),
      ('flux', r'flux|black[ -]?forest[ -]?labs'),
      ('ideogram', 'ideogram'),
      ('pika', 'pika'),
      ('runway', 'runway'),
      ('luma', 'luma'),
      ('kling', 'kling|可灵'),
      ('vidu', 'vidu'),
      ('bytedance', 'bytedance|字节跳动'),
      ('jimeng', 'jimeng|即梦'),
      ('hailuo', 'hailuo|海螺'),
      ('sambanova', 'sambanova'),
      ('deepinfra', 'deepinfra'),
      ('cloudflare', 'cloudflare'),
      ('chutes', 'chutes'),
      ('inception', 'inception|mercury'),
      ('siliconcloud', r'silicon[ -]?(?:flow|cloud)|硅基流动'),
      ('bedrock', 'bedrock'),
      ('opencode', 'opencode'),
    ])
      asset: RegExp(
        '(?:^|[^a-z0-9])(?:$aliases)(?=[^a-z]|\$)',
        caseSensitive: false,
      ),
  };

  static String? assetFor(
    String provider, {
    String providerName = '',
    String model = '',
    String modelName = '',
  }) {
    final id = provider.trim().toLowerCase();
    if (const {'zai', 'z-ai', 'z_ai', 'zai_coding_cn'}.contains(id))
      return 'zai';
    final names = [model, modelName, provider, providerName];
    for (final name in names) {
      if (name.isEmpty) continue;
      final firstSegment = name.lastIndexOf('/');
      final label = firstSegment < 0 ? name : name.substring(firstSegment + 1);
      for (final brand in _brands.entries) {
        if (brand.key == label || brand.value.hasMatch(label)) return brand.key;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final icon = assetFor(
      provider,
      providerName: providerName,
      model: model,
      modelName: modelName,
    );
    final color = Theme.of(context).colorScheme.onSurface;
    if (icon != null) {
      return SvgPicture.asset(
        'assets/model-icons/$icon.svg',
        width: size,
        height: size,
        excludeFromSemantics: true,
        theme: SvgTheme(currentColor: color),
        colorFilter:
            const {
              'zai',
              'moonshot',
              'novelai',
              'openai',
              'grok',
            }.contains(icon)
            ? ColorFilter.mode(color, BlendMode.srcIn)
            : null,
      );
    }
    final label = [
      modelName,
      model,
      providerName,
      provider,
    ].where((value) => value.isNotEmpty).firstOrNull;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: Text(
            label?.characters.firstOrNull?.toUpperCase() ?? 'AI',
            style: TextStyle(
              color: color,
              fontSize: size * .64,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
