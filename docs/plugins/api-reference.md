# Relink Plugin API · 插件接口

[中文入门](./README.md) · [English guide](./README.en.md) · DSH `0.4.0-rc.2`

## 注册服务 · Registration

在 `inject` 中声明服务名。在 `apply(ctx)` 中用 `ctx.effect(() => ctx.serviceName.register(options))` 注册，把 `serviceName` 换成下表的服务名。返回清理函数，停用时释放服务。下表列出接口接收的字段，包含可选项。

Declare each service in `inject`. In `apply(ctx)`, register it with `ctx.effect(() => ctx.serviceName.register(options))` using the actual service name below. Return the disposer so the host can release it. The field list includes optional parameters.

| 服务 / Service | 注册字段 / Fields | 实现 / Source |
| --- | --- | --- |
| `relinkCreator` | `id`, `name`, `operations` | [creator-tools.mjs](../../dsh/creator-tools.mjs) |
| `relinkMedia` | `id`, `label`, `capabilities`, `generate`, `available`, `modelMode`, `videoInput` | [media-services.mjs](../../dsh/media-services.mjs) |
| `relinkMediaPlatforms` | `providerId`, `kind`, `label`, `baseURL`, `model`, `generate`, `apiKeyHeader`, `settingsHtml`, `voices` | [media-platforms.mjs](../../dsh/media-platforms.mjs) |
| `relinkChatPlatforms` | `providerId`, `label`, `baseURL`, `models`, `stream`, `apiKeyHeader` | [chat-platforms.mjs](../../dsh/chat-platforms.mjs) |

### relinkCreator

每个操作包含 `id`、`description`、`write`、`parameters`、`output` 和 `execute(args, options)`。输入与输出均使用对象类型的 JSON Schema。写操作需要用户确认。只读操作可使用 `options.signal`，写操作执行期间还可以使用 `options.request`。停用时停止在途任务。

Each operation declares `id`, `description`, `write`, `parameters`, `output`, and `execute(args, options)`. Use object JSON schemas for input and output. Writes require confirmation. Observe `options.signal` for cancellation. Only writes receive `options.request`, which expires when execution finishes.

### relinkMedia

`generate({ kind, input, signal })` 返回 `{ bytes, ext }`。扩展名不带点，文件内容须匹配。媒体大小上限如下。

Return `{ bytes, ext }` from `generate({ kind, input, signal })`. Use the actual file format without a leading dot. The host enforces these limits.

`image` 32 MiB · `video` 128 MiB · `speech` 16 MiB

<a id="providers"></a>

### relinkMediaPlatforms / relinkChatPlatforms

媒体平台支持 `image, video, voice`。语音平台应提供 `voices` 并返回 `{ voices: [{ id, name }], cursor }`。对话平台用 `models` 声明模型，通过异步生成器 `stream` 发送 DSH 事件。使用 HTTPS 根地址和宿主的 `request`，传入相对路径。密钥交由宿主管理。

Media platform kinds are `image, video, voice`. Voice platforms supply `voices` and return `{ voices: [{ id, name }], cursor }`. Chat platforms declare `models` and yield DSH events from the async generator `stream`. Pass relative paths to the host’s `request` under an HTTPS base URL. Let the host manage credentials.

<a id="settings"></a>

## 设置网页 · Settings page

用 `encodeURIComponent(packageName)` 得到 `key`。组件行标识为 `relink-settings-<key>`，后端注册 `relinkPluginSettings/<key>`。启用插件后，在详情页点「打开设置」。[宿主请求封装](../../dsh/host-rpc.mjs)接收 `{ operation, data }`，成功返回 `{ ok: true, value }`。

Set `key` to `encodeURIComponent(packageName)`. Use `relink-settings-<key>` for the component row and register `relinkPluginSettings/<key>` on the host. Enable the plugin and select **Open settings**. The [host handler](../../dsh/host-rpc.mjs) receives `{ operation, data }` and returns `{ ok: true, value }` on success.

| 操作 / Operation | 输入 / Data | 返回 / Value |
| --- | --- | --- |
| `page` | `{ locale, dark }` | `{ html }` · UTF-8 ≤ 512 KiB |
| `load` | `{}` | 当前设置 / Current settings |
| `save` | `{ value }` | 校验后保存的设置 / Validated, saved settings |

[网页接口](../../assets/plugin-details/bridge.js)单条请求最多 262144 个 UTF-16 代码单元。脚本和样式内联，服务端单独校验数据，只保存本插件的配置。

The [page bridge](../../assets/plugin-details/bridge.js) accepts serialized requests up to 262144 UTF-16 code units. Inline scripts and styles. Validate inputs on the host and write only to your plugin’s settings.

```html
<label>Name <input id="name"></label>
<button id="save" disabled>Save</button>
<output id="status"></output>
<script>
const field = document.querySelector('#name')
const save = document.querySelector('#save')
const statusLine = document.querySelector('#status')
async function init() {
  const { locale, dark } = await pluginSettings.ready
  document.documentElement.lang = locale
  document.documentElement.style.colorScheme = dark ? 'dark' : 'light'
  field.value = (await pluginSettings.load()).name ?? ''
  save.disabled = false
}
init().catch(() => { statusLine.textContent = 'Load failed' })
save.onclick = async () => {
  save.disabled = true
  try {
    await pluginSettings.save({ name: field.value })
    statusLine.textContent = 'Saved'
  } catch {
    statusLine.textContent = 'Save failed'
  } finally {
    save.disabled = false
  }
}
</script>
```

## Regenerate

在仓库根目录运行。第一条更新文档，第二条只检查差异。请修改[生成器](../../tool/plugin_docs.py)或示例，生成文件中的手动编辑会被覆盖。

Run from the repository root. The first command updates the guides and reference. The second checks for stale pages without writing. Edit the [generator](../../tool/plugin_docs.py) or the example to make lasting changes.

```sh
python tool/plugin_docs.py
python tool/plugin_docs.py --check
```
