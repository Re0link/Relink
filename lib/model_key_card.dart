import 'app_language.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'credential_input.dart';
import 'controls.dart';
import 'design_widgets.dart' show designNotice;
import 'dsh_models.dart';
import 'dsh_remote.dart';
import 'media_form.dart';
import 'message_frame.dart' show SelectableMessage;
import 'model_identity.dart';
import 'model_providers.dart';
import 'rich_message.dart';
import 'voice_account.dart';
import 'voice_output.dart';

class ModelKeyCard extends StatefulWidget {
  const ModelKeyCard({
    super.key,
    required this.message,
    required this.remote,
    required this.output,
    required this.style,
  });
  final RichMessage message;
  final DshRemote? remote;
  final VoiceOutput? output;
  final TextStyle style;

  @override
  State<ModelKeyCard> createState() => _ModelKeyCardState();
}

class _ModelKeyCardState extends State<ModelKeyCard> {
  bool _opening = false;
  bool _added = false;

  Future<void> _open() async {
    if (_opening || _added) return;
    final remote = widget.remote;
    if (remote == null) {
      designNotice(context, '连接恢复后再添加密钥');
      return;
    }
    _opening = true;
    final message = widget.message;
    final draft = message.modelKey!;
    final output = widget.output;
    try {
      ModelJson? item;
      if (draft.installed) {
        // Resolve only when tapped. Never send a key to a changed plugin address.
        final catalog = await remote.mediaCatalog();
        final platforms = (catalog['platforms'] as List? ?? const [])
            .cast<ModelJson>();
        item = platforms
            .where(
              (p) =>
                  p['provider'] == draft.provider &&
                  p['kind'] == draft.kind &&
                  p['baseURL'] == draft.baseURL &&
                  p['label'] == message.title &&
                  p['model'] == draft.model,
            )
            .firstOrNull;
        if (item == null) {
          if (mounted) designNotice(context, '平台已变更，请重新获取密钥卡');
          return;
        }
        final saved = (catalog['${draft.kind}Profiles'] as List? ?? const [])
            .cast<ModelJson>();
        if (saved.any(
          (p) =>
              p['provider'] == draft.provider &&
              p['baseURL'] == draft.baseURL &&
              p['model'] == draft.model &&
              p['pending'] != true,
        )) {
          if (mounted) setState(() => _added = true);
          return;
        }
      } else if (draft.profileId != null) {
        final catalog = await remote.mediaCatalog();
        final list = catalog['${draft.kind}Profiles'] as List? ?? const [];
        item = list
            .cast<ModelJson>()
            .where((p) => p['id'] == draft.profileId)
            .firstOrNull;
        if (item == null ||
            item['pending'] != true ||
            item['revision'] != draft.revision ||
            item['provider'] != draft.provider ||
            item['label'] != message.title) {
          if (mounted) designNotice(context, '配置已变更，请在模型服务中查看');
          return;
        }
      }
      if (!mounted || remote != widget.remote) return;
      final address = draft.baseURL ?? item?['baseURL'] as String? ?? '';
      if ((!draft.compatibleMedia || address.isNotEmpty) &&
          !ModelKeyDraft.validAddress(address)) {
        throw const FormatException();
      }
      final container = ProviderScope.containerOf(context, listen: false);
      final added = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        builder: (_) => _KeySheet(
          title: message.title,
          address: address,
          save: (key, endpoint) async {
            if (!mounted || remote != widget.remote)
              throw StateError('offline');
            if (draft.kind == 'image' || draft.kind == 'video') {
              final profile = <String, Object?>{
                if (draft.directMedia) ...{
                  'direct': true,
                  if (!draft.compatibleMedia) ...{
                    'size': ?draft.size,
                    'steps': ?draft.steps,
                    'model': draft.model,
                  },
                  'provider': draft.provider,
                  'label': message.title,
                  'baseURL': endpoint,
                } else
                  ...item!,
                'apiKey': key,
              };
              if (draft.kind == 'image') {
                await remote.saveImageProfile(profile);
              } else {
                await remote.saveVideoProfile(profile);
              }
              container.invalidate(mediaCatalogProvider(remote));
            } else if (draft.kind == 'chat') {
              await _addChat(remote, draft, message.title, key);
              refreshModelSettings(container, remote);
            } else {
              if (output == null) throw StateError('voice unavailable');
              await _addVoice(remote, output, draft, message.title, key);
            }
          },
        ),
      );
      if (mounted && added == true) setState(() => _added = true);
    } catch (_) {
      if (mounted) designNotice(context, '无法打开配置，请检查连接后重试');
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.dark ? const Color(0xff393b40) : Colors.white;
    return SizedBox(
      width: 135,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(5, 1, 4, 12),
            child: Row(
              children: [
                Container(
                  width: 39,
                  height: 39,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: surface.withValues(alpha: .84),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: ModelIdentityIcon(widget.message.title, size: 25),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: SelectableMessage(
                    child: Text(
                      widget.message.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: widget.style.copyWith(
                        fontSize: 16.5,
                        height: 1.25,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Material(
            color: surface,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _added ? null : _open,
              child: Container(
                alignment: Alignment.center,
                constraints: const BoxConstraints(minHeight: 38),
                child: Text(
                  uiLabel(context, _added ? '已添加' : '填写密钥'),
                  style: widget.style.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfigError implements Exception {
  const _ConfigError(this.text);
  final String text;
}

Future<void> _addChat(
  DshRemote remote,
  ModelKeyDraft draft,
  String title,
  String key,
) async {
  final models = await DshModels.load(
    remote,
    catalog: remote.modelCatalog(),
    settings: remote.describeSettings(),
  );
  if (draft.provider.startsWith('relink-')) {
    final platform = models.providers
        .where(
          (p) =>
              p.namespace == DshModels.pluginNamespace &&
              p.id == draft.provider &&
              p.defaultUrl == draft.baseURL,
        )
        .firstOrNull;
    if (!models.writable || platform == null || platform.configured) {
      throw const _ConfigError('平台已变更或已添加，请在模型服务中查看');
    }
    await models.saveProvider(
      provider: platform,
      revision: models.namespaces[platform.namespace]!['revision'] as int,
      changes: {'displayName': title, 'baseURL': draft.baseURL},
      key: key,
      commitRevision: (_) {},
    );
    return;
  }
  if (!models.writable || !models.protocols.contains(draft.provider)) {
    throw const _ConfigError('当前服务不支持此聊天协议');
  }
  final model = draft.model!;
  for (final p in models.providers) {
    if (!p.configured ||
        p.settings?['api'] != draft.provider ||
        p.settings?['baseURL'] != draft.baseURL)
      continue;
    if (models.catalogFor(p.id).any((row) => row['id'] == model)) {
      throw const _ConfigError('已存在相同模型，请在模型服务中查看');
    }
  }
  final provider = models.newCustomProvider();
  final revision =
      models.namespaces[DshModels.customNamespace]!['revision'] as int;
  await remote.putCredential(provider.keyRef, key);
  try {
    await models.saveProvider(
      provider: provider,
      revision: revision,
      changes: {
        'displayName': title,
        'api': draft.provider,
        'baseURL': draft.baseURL,
        'apiKeyEnv': provider.keyRef,
        'models': [
          {'id': model, 'name': model},
        ],
      },
      key: '',
      commitRevision: (_) {},
    );
  } catch (_) {
    await remote.removeCredential(provider.keyRef);
    rethrow;
  }
}

Future<void> _addVoice(
  DshRemote remote,
  VoiceOutput output,
  ModelKeyDraft draft,
  String title,
  String key,
) async {
  final VoicePlatform? protocol = draft.installed
      ? PluginVoicePlatform(draft.provider, title, draft.baseURL!, draft.model!)
      : VoiceProtocol.values.where((p) => p.code == draft.provider).firstOrNull;
  if (protocol == null) throw const _ConfigError('当前服务不支持此语音协议');
  final voice = draft.voice ?? protocol.defaultVoice;
  if (voice.isEmpty &&
      (protocol == VoiceProtocol.mistral ||
          protocol == VoiceProtocol.assemblyai)) {
    throw const _ConfigError('请让助手补充音色 ID');
  }
  var profile = VoiceOutputProfile(
    name: title,
    protocol: protocol,
    base: draft.baseURL!,
    model: draft.model!,
    voice: voice,
    createdAt: DateTime.now().millisecondsSinceEpoch,
  );
  if (output.settings.value.profiles.any(
    (p) =>
        p.protocol.code == protocol.code &&
        p.base == profile.base &&
        p.model == profile.model &&
        (voice.isEmpty || p.voice == voice),
  )) {
    throw const _ConfigError('已存在相同语音配置，请在模型服务中查看');
  }
  final catalog = protocol is PluginVoicePlatform
      ? MediaCatalog.pluginVoice(profile.model)
      : await MediaCatalog.load('voice', protocol.code);
  if (catalog.remote) {
    final page = VoiceCatalogPage(
      await remote.draftVoices(profile.request, key),
    );
    if (voice.isEmpty) {
      final first = page.voices.firstOrNull;
      if (first == null) throw const _ConfigError('这个账号没有可用的音色');
      profile = profile.withVoice(
        RoleVoiceSelection(
          profile.id,
          first.id,
          first.name,
          settings: first.settings,
        ),
      );
    }
  }
  await remote.putCredential(profile.credential, key);
  try {
    final current = output.settings.value;
    await output.configure(
      VoiceOutputSettings([...current.profiles, profile], current.defaultId),
    );
  } catch (_) {
    await remote.removeCredential(profile.credential);
    rethrow;
  }
}

class _KeySheet extends StatefulWidget {
  const _KeySheet({
    required this.title,
    required this.address,
    required this.save,
  });
  final String title, address;
  final Future<void> Function(String key, String endpoint) save;
  @override
  State<_KeySheet> createState() => _KeySheetState();
}

class _KeySheetState extends State<_KeySheet> {
  final _key = CredentialController();
  late final _address = widget.address.isEmpty ? TextEditingController() : null;
  String get _base => _address?.text.trim() ?? widget.address;
  // 输入和选区变化不应触发目录读取或重建卡片。只有空值状态改变才更新添加按钮。
  final _canAdd = ValueNotifier(false);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _address?.dispose();
    _key.dispose();
    _canAdd.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_canAdd.value) return;
    if (!ModelKeyDraft.validAddress(_base)) {
      setState(() => _error = '请输入有效的 HTTPS 接口地址');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_key.text.trim(), _base);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = switch (error) {
            _ConfigError() => error.text,
            DshRemoteError(code: 'duplicate-profile') => '该服务已保存密钥，请在模型服务中查看',
            _ => '添加失败，请检查密钥和连接后重试',
          };
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    final ink = dark ? Colors.white : const Color(0xff16181c);
    final muted = dark ? const Color(0xffb7b9bf) : const Color(0xff63666c);
    final field = dark ? const Color(0xff303136) : Colors.white;
    final text = TextStyle(color: ink, fontSize: 16, height: 1.4);
    final note = TextStyle(color: muted, fontSize: 13, height: 1.35);
    final title = widget.title;
    const inset = EdgeInsets.symmetric(horizontal: 23);
    InputDecoration input(String hint) => InputDecoration(
      hintText: uiLabel(context, hint),
      hintStyle: text.copyWith(color: muted),
      filled: true,
      fillColor: field,
      contentPadding: const EdgeInsets.symmetric(horizontal: 21, vertical: 15),
      border: const OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(30)),
      ),
    );
    final form = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 44),
          Container(
            width: 51,
            height: 51,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: field,
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x13000000),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: RpIcon('settings_shield', size: 36, color: ink),
          ),
          const SizedBox(height: 10),
          Text(
            uiLabel(context, '安全凭证存储库'),
            style: text.copyWith(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: inset,
            child: Text(
              uiLabel(context, '添加 {0} 密钥', [title]),
              textAlign: TextAlign.center,
              style: text.copyWith(fontSize: 15, color: muted),
            ),
          ),
          const SizedBox(height: 27),
          Padding(
            padding: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  uiLabel(
                    context,
                    '请确认下方地址属于你信任的服务。添加密钥后，Relink 可以使用你的 {0} 账号完成任务，调用服务可能产生费用。',
                    [title],
                  ),
                  style: text.copyWith(
                    color: muted,
                    fontSize: 15.5,
                    height: 1.48,
                  ),
                ),
                const SizedBox(height: 29),
                if (_address != null)
                  TextField(
                    controller: _address,
                    readOnly: _saving,
                    style: text,
                    textDirection: TextDirection.ltr,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: input('接口地址'),
                  )
                else
                  Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 21,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: field,
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: Text(
                      Uri.parse(widget.address).authority,
                      textDirection: TextDirection.ltr,
                      style: text,
                    ),
                  ),
                const SizedBox(height: 16),
                CredentialInput(
                  controller: _key,
                  readOnly: _saving,
                  style: text,
                  onChanged: (value) => _canAdd.value = value.trim().isNotEmpty,
                  onSubmitted: (_) => _save(),
                  decoration: input('API 密钥'),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      uiLabel(context, _error!),
                      style: note.copyWith(color: Colors.red),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 25),
          Divider(height: 1, color: muted.withValues(alpha: .1)),
          Padding(
            padding: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 16),
                Text(
                  uiLabel(
                    context,
                    'Relink 会代你向上方地址发送请求。你的 API 密钥不会写入聊天记录，也不会作为消息内容发给对话模型。',
                  ),
                  style: note,
                ),
                const SizedBox(height: 17),
                Text(
                  uiLabel(
                    context,
                    '你可以随时在「模型服务」中更换或删除密钥。删除后，Relink 将无法再用它访问 {0}。',
                    [title],
                  ),
                  style: note,
                ),
                const SizedBox(height: 28),
                ValueListenableBuilder(
                  valueListenable: _canAdd,
                  builder: (context, ready, _) => FilledButton(
                    onPressed: ready && !_saving ? _save : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(51),
                      shape: const StadiumBorder(),
                      backgroundColor: const Color(0xff2878f5),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xffa8caf2),
                      disabledForegroundColor: const Color(0xffdceafb),
                    ),
                    child: Text(
                      uiLabel(context, _saving ? '添加中…' : '添加'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: Text(
                    uiLabel(context, '取消'),
                    style: text.copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                const SizedBox(height: 9),
              ],
            ),
          ),
        ],
      ),
    );
    // Only the scroll viewport follows IME frames. The handle stays on the
    // sheet and the text field keeps its controller, focus and selection.
    return PopScope(
      canPop: !_saving,
      child: Material(
        color: dark ? const Color(0xff202125) : const Color(0xfff1f3f5),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(37)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 740 + MediaQuery.viewPaddingOf(context).bottom,
          child: Column(
            children: [
              const SizedBox(height: 9),
              Container(
                height: 6,
                width: 40,
                decoration: BoxDecoration(
                  color: const Color(0xffaaadb2),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (context) => Padding(
                    padding: EdgeInsets.only(
                      bottom:
                          MediaQuery.viewInsetsOf(context).bottom +
                          MediaQuery.paddingOf(context).bottom,
                    ),
                    child: form,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
