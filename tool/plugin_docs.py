"""Generate the public plugin guide and API reference without running plugin code."""
import argparse
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
DEMO = 'dsh/examples/creator-demo'
OUTPUTS = ('docs/plugins/README.md', 'docs/plugins/README.en.md', 'docs/plugins/api-reference.md')


def render(read):
    def text(path):
        return read(path).decode('utf-8-sig').replace('\r\n', '\n')

    def extract(source, pattern):
        result = re.search(pattern, source)
        if not result:
            raise ValueError(f'Plugin API changed. Review the generator rule {pattern!r}')
        return result[1]

    package = json.loads(text('dsh/package.json'))
    version = package['engines']['dsh']
    manifest = json.loads(text(f'{DEMO}/package.json'))
    entry = text(f'{DEMO}/index.js')
    patch = text(f"{DEMO}/{manifest['dsh']['bundle']['patch'].removeprefix('./')}")
    bundle = manifest['name']
    if manifest['engines']['dsh'] != version or bundle not in patch:
        raise ValueError('Check the example bundle name and DSH version')
    group = extract(entry, r"relinkCreator\.register\(\{\s*id:\s*'([^']+)'")
    operation = extract(entry, r"operations:\s*\[\{\s*id:\s*'([^']+)'")
    key = f'plugin:{bundle}:{group}'
    code = extract(entry, r'(?s)(  ctx\.effect\(\(\)\s*=>\s*ctx\.relinkCreator\.register\(.*?\n  \}\)\))')
    creator = text('dsh/creator-tools.mjs')
    media = text('dsh/media-services.mjs')
    platforms = text('dsh/media-platforms.mjs')
    chat = text('dsh/chat-platforms.mjs')
    settings = text('lib/plugin_details.dart')
    bridge = text('assets/plugin-details/bridge.js')
    switch = extract(text('dsh/tool-catalog.mjs'), r"creator:\s*'([^']+)'")
    en_switch = json.loads(extract(text('lib/ui_translations.dart'),
                                   rf'(?m)^\s*"{re.escape(switch)}":\s*(\[.*\]),?$'))[0]
    discovery = [
        ('relink_list_toolsets', {}),
        ('relink_describe_toolset', {'toolset_id': key}),
        ('relink_call_capability', {'capability_id': f'{key}.{operation}', 'arguments': {}}),
    ]
    calls = []
    for tool, args in discovery:
        if f"tool('{tool}'" not in creator:
            raise ValueError(f'Check the current tool name for {tool}')
        calls.append(f"| `{tool}` | `{json.dumps(args, ensure_ascii=False)}` |")
    call_table = '\n'.join(calls)
    fields = [
        ('relinkCreator', 'creator-tools.mjs', creator, r'new CreatorService\(ctx,\(owner,\{([^}]+)'),
        ('relinkMedia', 'media-services.mjs', media, r'function register\(\{([^}]+)'),
        ('relinkMediaPlatforms', 'media-platforms.mjs', platforms, r'register\(\{([^}]+)'),
        ('relinkChatPlatforms', 'chat-platforms.mjs', chat, r'new ChatPlatforms\(ctx,entries,\(owner,\{([^}]+)'),
    ]
    table = []
    for service, file, source, pattern in fields:
        if f"'{service}'" not in (text('dsh/index.js') if service == 'relinkMedia' else source):
            raise ValueError(f'Missing service {service}')
        keys = [item.split(':')[0].split('=')[0].strip() for item in extract(source, pattern).split(',')]
        if not all(re.fullmatch(r'\w+', name) for name in keys):
            raise ValueError(f'Review {service} registration')
        params = ', '.join(f'`{name}`' for name in keys)
        table.append(f'| `{service}` | {params} | [{file}](../../dsh/{file}) |')
    registrations = '\n'.join(table)
    limits = re.findall(r'(\w+):\s*(\d+)\s*<<\s*20', extract(media, r'const limits = \{([^}]+)'))
    if not limits:
        raise ValueError('Missing media limits')
    sizes = ' · '.join(f'`{kind}` {limit} MiB' for kind, limit in limits)
    kinds = ', '.join(re.findall(r"'(\w+)'", extract(platforms, r'\[([^][]+)\]\.includes\(kind\)')))
    page_limit = extract(settings, r'utf8\.encode\(html\).length > (\d+) \* 1024')
    message_limit = extract(bridge, r'message\.length > (\d+)')
    methods = re.findall(r'(?m)^\s*(\w+)(?=[:,])', extract(
        bridge, r'(?s)window\.pluginSettings = Object.freeze\(\{(.*?)\}\)'))
    if methods != ['ready', 'load', 'save']:
        raise ValueError('Review pluginSettings methods')
    row_prefix = extract(text('lib/plugin_catalog.dart'), r"rowId'\]\s*==\s*'([^$]+)\$\{Uri.encodeComponent")
    endpoint = extract(text('lib/dsh_remote.dart'), r"pluginSettingsPage\([^;]+?_call\('([^$]+)\$\{Uri.encodeComponent")

    def guide(en):
        def tr(zh, english):
            return english if en else zh

        home = '../../README.en.md' if en else '../../README.md'
        return f"""# {tr('Relink 插件开发', 'Developing Relink plugins')}

[简体中文](./README.md) · [English](./README.en.md) · [{tr('接口速查', 'API reference')}](./api-reference.md) · [Relink]({home})

{tr('本指南从仓库示例自动生成，适用于', 'Generated from the repository example for')} DSH `{version}`{tr('。', '.')}

## {tr('运行一个离线插件', 'Run an offline plugin')}

{tr('示例插件提供一个只读操作，查询示例图片的边长。它还注册了一个本地图片服务，下面的查询不需要媒体账号。', 'The example exposes a read-only operation that reports the side length of a sample image. It also registers a local image service. The query below needs no media account.')}

{tr('在仓库根目录运行以下命令，生成', 'From the repository root, run these commands to create')} `{bundle.lstrip('@').replace('/', '-')}-{manifest['version']}.tgz`{tr('。', '.')}

```sh
cd {DEMO}
npm pack --ignore-scripts
```

1. {tr('将压缩包传到手机。在「插件」里选择「安装扩展插件」，选择本地插件包，核对包名和来源后安装并启用。', 'Copy the archive to your phone. In Plugins, choose Install extension plugins, select the local archive, review the package name and source, then install and enable it.')}
2. {tr(f'在对话中选择支持工具调用的模型，打开「＋ → 工具箱 → 更多工具」里的「{switch}」。', f'Choose a model that supports tool calls. Under + → Toolbox → More tools, turn on {en_switch}.')}
3. {tr('发送「请调用画室信息插件，查一下离线样图的边长」。在工具调用详情里确认结果包含', 'Ask “Use the studio plugin to check the side length of the offline sample image.” Check the tool result for')} `{{"pixels":1}}`{tr('。', '.')}

## {tr('读懂插件结构', 'How the bundle works')}

- [package.json](../../{DEMO}/package.json) — {tr('声明包名、模块入口、兼容版本和补丁位置。', 'Declares the package name, module entry point, compatible version, and bundle patch.')}
- [cordis.patch.yml](../../{DEMO}/cordis.patch.yml) — {tr('将组件插入宿主。复制示例时请同时修改组件 ID 和包名。', 'Adds the component to the host. Give a fork its own component ID and package name.')}
- [index.js](../../{DEMO}/index.js) — {tr('声明依赖并注册服务。停用时由宿主清理注册。', 'Declares dependencies and registers services. The host releases the registrations on disable.')}

```yaml
{patch.strip()}
```

{tr('如果只想提供查询操作，入口可以精简为下面这样。示例中的注册代码直接取自插件。', 'For a query-only plugin, use this smaller entry point. The registration below comes directly from the example.')}

```js
export const name = '{extract(entry, r"export const name = '([^']+)'")}'
export const inject = ['relinkCreator']

export function apply(ctx) {{
{code}
}}
```

## {tr('确认调用链', 'Check discovery and invocation')}

{tr('下面是模型调用的工具和参数，可以用来对照调用记录。', 'Compare the model’s tool calls against these names and arguments.')}

| {tr('工具', 'Tool')} | {tr('参数', 'Arguments')} |
| --- | --- |
{call_table}

{tr('查不到操作时，先检查插件是否启用、工具箱开关和包名。修改返回字段时同步更新 output。停用插件后再查询，原能力组应消失。', 'If the operation is missing, check the plugin status, toolbox setting, and package name. Keep output in sync with returned fields. Disable the plugin and repeat discovery to confirm its group disappears.')}

{tr('生成和检查命令见', 'For generation and checks, see')} [API](./api-reference.md#regenerate){tr('。', '.')}
"""

    reference = f"""# Relink Plugin API · 插件接口

[中文入门](./README.md) · [English guide](./README.en.md) · DSH `{version}`

## 注册服务 · Registration

在 `inject` 中声明服务名。在 `apply(ctx)` 中用 `ctx.effect(() => ctx.serviceName.register(options))` 注册，把 `serviceName` 换成下表的服务名。返回清理函数，停用时释放服务。下表列出接口接收的字段，包含可选项。

Declare each service in `inject`. In `apply(ctx)`, register it with `ctx.effect(() => ctx.serviceName.register(options))` using the actual service name below. Return the disposer so the host can release it. The field list includes optional parameters.

| 服务 / Service | 注册字段 / Fields | 实现 / Source |
| --- | --- | --- |
{registrations}

### relinkCreator

每个操作包含 `id`、`description`、`write`、`parameters`、`output` 和 `execute(args, options)`。输入与输出均使用对象类型的 JSON Schema。写操作需要用户确认。只读操作可使用 `options.signal`，写操作执行期间还可以使用 `options.request`。停用时停止在途任务。

Each operation declares `id`, `description`, `write`, `parameters`, `output`, and `execute(args, options)`. Use object JSON schemas for input and output. Writes require confirmation. Observe `options.signal` for cancellation. Only writes receive `options.request`, which expires when execution finishes.

### relinkMedia

`generate({{ kind, input, signal }})` 返回 `{{ bytes, ext }}`。扩展名不带点，文件内容须匹配。媒体大小上限如下。

Return `{{ bytes, ext }}` from `generate({{ kind, input, signal }})`. Use the actual file format without a leading dot. The host enforces these limits.

{sizes}

<a id="providers"></a>

### relinkMediaPlatforms / relinkChatPlatforms

媒体平台支持 `{kinds}`。语音平台应提供 `voices` 并返回 `{{ voices: [{{ id, name }}], cursor }}`。对话平台用 `models` 声明模型，通过异步生成器 `stream` 发送 DSH 事件。使用 HTTPS 根地址和宿主的 `request`，传入相对路径。密钥交由宿主管理。

Media platform kinds are `{kinds}`. Voice platforms supply `voices` and return `{{ voices: [{{ id, name }}], cursor }}`. Chat platforms declare `models` and yield DSH events from the async generator `stream`. Pass relative paths to the host’s `request` under an HTTPS base URL. Let the host manage credentials.

<a id="settings"></a>

## 设置网页 · Settings page

用 `encodeURIComponent(packageName)` 得到 `key`。组件行标识为 `{row_prefix}<key>`，后端注册 `{endpoint}<key>`。启用插件后，在详情页点「打开设置」。[宿主请求封装](../../dsh/host-rpc.mjs)接收 `{{ operation, data }}`，成功返回 `{{ ok: true, value }}`。

Set `key` to `encodeURIComponent(packageName)`. Use `{row_prefix}<key>` for the component row and register `{endpoint}<key>` on the host. Enable the plugin and select **Open settings**. The [host handler](../../dsh/host-rpc.mjs) receives `{{ operation, data }}` and returns `{{ ok: true, value }}` on success.

| 操作 / Operation | 输入 / Data | 返回 / Value |
| --- | --- | --- |
| `page` | `{{ locale, dark }}` | `{{ html }}` · UTF-8 ≤ {page_limit} KiB |
| `load` | `{{}}` | 当前设置 / Current settings |
| `save` | `{{ value }}` | 校验后保存的设置 / Validated, saved settings |

[网页接口](../../assets/plugin-details/bridge.js)单条请求最多 {message_limit} 个 UTF-16 代码单元。脚本和样式内联，服务端单独校验数据，只保存本插件的配置。

The [page bridge](../../assets/plugin-details/bridge.js) accepts serialized requests up to {message_limit} UTF-16 code units. Inline scripts and styles. Validate inputs on the host and write only to your plugin’s settings.

```html
<label>Name <input id="name"></label>
<button id="save" disabled>Save</button>
<output id="status"></output>
<script>
const field = document.querySelector('#name')
const save = document.querySelector('#save')
const statusLine = document.querySelector('#status')
async function init() {{
  const {{ locale, dark }} = await pluginSettings.ready
  document.documentElement.lang = locale
  document.documentElement.style.colorScheme = dark ? 'dark' : 'light'
  field.value = (await pluginSettings.load()).name ?? ''
  save.disabled = false
}}
init().catch(() => {{ statusLine.textContent = 'Load failed' }})
save.onclick = async () => {{
  save.disabled = true
  try {{
    await pluginSettings.save({{ name: field.value }})
    statusLine.textContent = 'Saved'
  }} catch {{
    statusLine.textContent = 'Save failed'
  }} finally {{
    save.disabled = false
  }}
}}
</script>
```

## Regenerate

在仓库根目录运行。第一条更新文档，第二条只检查差异。请修改[生成器](../../tool/plugin_docs.py)或示例，生成文件中的手动编辑会被覆盖。

Run from the repository root. The first command updates the guides and reference. The second checks for stale pages without writing. Edit the [generator](../../tool/plugin_docs.py) or the example to make lasting changes.

```sh
python tool/plugin_docs.py
python tool/plugin_docs.py --check
```
"""
    return {path: content.encode('utf-8') for path, content in
            zip(OUTPUTS, [guide(False), guide(True), reference])}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    pages = render(lambda path: (ROOT / path).read_bytes())
    stale = []
    for name, body in pages.items():
        path = ROOT / name
        if path.exists() and path.read_bytes().replace(b'\r\n', b'\n') == body:
            continue
        stale.append(name)
        if not args.check:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(body)
    if args.check and stale:
        raise SystemExit('Out of date: ' + ', '.join(stale))
    print(f'{len(pages)} plugin docs, {len(stale)} changes')
