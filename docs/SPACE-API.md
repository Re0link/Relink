# 空间接口 v1

先判断作品的运行位置。用户要自己画聊天、房间、角色面板、相册或播放器，创建空间网页，在网页里调用下面的 `window.space`。用户要给模型增加工具或服务，写 DSH 插件，按本技能的插件注册说明使用 `ctx.relinkCreator` 或 `ctx.relinkMedia`，并读取 `dsh-doc`。插件进程、卡片预览和普通浏览器没有空间桥。组合创作时分别实现插件和空间，不能假设任意插件方法会出现在网页上。

只在用户打开已安装的空间后使用。先读 `await space.ready`，预览或未提供 api 时仅展示本地示例。接口使用一个参数对象，全部异步，用户拒绝、主机离线或目标已改变时捕获错误。网页不能代替用户授权。不要在页面加载时发消息。通过原生窗口按范围授权，本页关闭或重新发布后授权失效。修改和发送逐次确认，发送会使用当前模型及该角色已启用的工具，可能计费。

先用 `roles.list` 让用户选角色。用 `chats.list` 选择已有对话，或由用户点按钮后 `chats.create`。保存 chatId 即可续聊，不要把聊天记录抄进空间存档。返回的 ID 只作引用，不能用于其他主机。列表用返回的 next 作为下次 before，每页默认 30 条，最多 50 条。历史页在末尾开始向前读取，live 是当前未完成的回复。

~~~js
async function bindChat(chatId, showPage, showPartial) {
  const page = await space.chat.history({chatId})
  showPage(page)
  const unsubscribe = await space.chat.watch({chatId, cursor: page.cursor}, e => {
    if (e.kind === 'append' || e.kind === 'replace') {
      showPartial(e.messageId, e.text, e.kind === 'append')
    } else if (e.kind !== 'removed') {
      space.chat.history({chatId}).then(showPage).catch(console.error)
    }
  })
  return unsubscribe // 关闭面板时调用
}
// 仅在用户点击发送后调用。停止时复用这次的 requestId。
const send = (chatId, text, requestId) => space.chat.send({chatId, text, requestId})
~~~

### 发送、播放和保存附件

`space.media.pick` 的 source 支持 photos、camera、audio、video、files。选择音频可发送已有语音文件。网页自己生成的图片、录音、视频和文件用 `space.media.upload({name, blob})`，文件名带正确后缀。图片最多 10 MB，其他输入最多 20 MB。单页最多暂存 12 个附件、合计 64 MB。选择、读取原件、保存和发送由用户操作触发，分别处理取消和拒绝。未发送的句柄可用 `media.preview({handle})` 预览、`media.release({handle})` 释放，发送成功后自动释放，页面关闭即失效。修改原消息可传 attachments 替换附件。普通文件是否能被模型理解取决于模型和工具。

~~~js
async function sendVideo(chatId) {
  const picked = await space.media.pick({source:'video', requestId:crypto.randomUUID()})
  if (!picked.handle) return
  return space.chat.send({chatId, attachments:[picked.handle], requestId:crypto.randomUUID()})
}
// message 来自 chat.history，item 来自 message.attachments。仅在用户打开时取原件。
async function showMedia(chatId, message, item, container) {
  const ref = {chatId, messageId:message.id, index:item.index}
  const save = () => space.media.save({...ref,requestId:crypto.randomUUID()})
  if (item.kind === 'file') return {save, close(){}}
  const blob = await space.media.read(ref)
  const url = URL.createObjectURL(blob)
  const el = document.createElement(item.kind === 'image' ? 'img' : item.kind)
  if (item.kind !== 'image') el.controls = true
  el.src = url
  container.append(el)
  return {save, close() { el.pause?.(); el.removeAttribute('src'); el.remove(); URL.revokeObjectURL(url) }}
}
~~~

根据 attachments 渲染，不能只看 text。图片、语音、视频、表情包、模型交付文件及压缩包成员均按消息取用。列表刷新时复用已打开的播放器，移除时调用 close。大文件优先直接调用 save 交给系统另存，避免同时把多个视频装入网页内存。SDK 自动分块，网页不能读取路径、密钥或任意 URL。

watch 第二个参数为回调。append 只追加新文字，replace 替换临时回复。refresh、done、stopped、failed 时重新读最新一页并清除临时文字。removed 表示会话不可用，清空界面。回复期间不要轮询。展示文字用 textContent。提交修改或发送时生成唯一 requestId（1 到 100 字符），同页重试原操作沿用同一编号，不得复用到新操作。文字上限 32000，名称上限 64。名称、正文、人设与历史仅用于用户允许的用途。

| 方法 | 参数 | 返回 | 说明 |
|---|---|---|---|
| `space.roles.list` | `{ before?: string, limit?: number }` | `Roles` | 列出角色名称、分组和回复模式 |
| `space.roles.groups` | `{  }` | `Array<string>` | 读取角色分组 |
| `space.roles.createGroup` | `{ requestId: string, name: string }` | `boolean` | 新建分组 |
| `space.roles.renameGroup` | `{ requestId: string, group: string, name: string }` | `boolean` | 重命名分组并更新所属角色 |
| `space.roles.moveGroup` | `{ requestId: string, group: string, target: string }` | `boolean` | 移动分组到目标分组原来的位置 |
| `space.roles.deleteGroup` | `{ requestId: string, group: string }` | `boolean` | 取消所属角色的分组，保留角色 |
| `space.roles.get` | `{ roleId: string }` | `Profile` | 读取人设与开场白原稿 |
| `space.roles.image` | `{ roleId: string, kind: 'avatar' \| 'cover' }` | `Picture` | 按需读取头像或封面，没有图片时返回空对象 |
| `space.roles.create` | `{ requestId: string, name: string, description?: string, opening?: string, category?: string }` | `Role` | 新建角色，不切换当前聊天 |
| `space.roles.update` | `{ requestId: string, roleId: string, name?: string, description?: string, opening?: string, category?: string }` | `Role` | 只提交要改的资料字段，至少一项 |
| `space.roles.setMode` | `{ requestId: string, roleId: string, mode: 'assistant' \| 'companion' }` | `Role` | 设置助手或拟人回复模式 |
| `space.roles.delete` | `{ requestId: string, roleId: string }` | `boolean` | 删除自建角色及关联聊天、记忆与表情包 |
| `space.chats.list` | `{ roleId: string, before?: string, limit?: number }` | `Chats` | 列出该角色的普通聊天，排除创造工作区 |
| `space.chats.get` | `{ chatId: string }` | `Chat` | 查看会话标题和置顶状态 |
| `space.chats.create` | `{ requestId: string, roleId: string, title?: string }` | `Chat` | 单独创建普通会话，不切换主聊天 |
| `space.chats.rename` | `{ requestId: string, chatId: string, title: string }` | `Chat` | 修改会话标题 |
| `space.chats.pin` | `{ requestId: string, chatId: string, pinned: boolean }` | `Chat` | 设置会话置顶状态 |
| `space.chats.delete` | `{ requestId: string, chatId: string }` | `boolean` | 删除指定聊天及其记录 |
| `space.media.pick` | `{ requestId: string, source: 'photos' \| 'camera' \| 'files' \| 'audio' \| 'video' }` | `Picked` | 打开系统选择器。取消返回空对象，成功返回本页临时句柄 |
| `space.media.upload` | `{ name: string, blob: Blob }` | `Picked` | 暂存空间生成的 Blob，返回可发送的临时句柄 |
| `space.media.preview` | `{ handle: string }` | `Blob` | 读取本页已选附件 |
| `space.media.read` | `{ chatId: string, messageId: string, index: number }` | `Blob` | 按历史消息和附件序号读取原件，返回 Blob |
| `space.media.save` | `{ requestId: string, chatId: string, messageId: string, index: number }` | `boolean` | 通过系统对话框保存原件，取消返回 false |
| `space.media.release` | `{ handle: string }` | `boolean` | 丢弃未发送的临时附件或关闭读取 |
| `space.chat.history` | `{ chatId: string, before?: string, limit?: number }` | `History` | 读取一页可见消息，按时间正序返回。附带原件索引，按需加载 |
| `space.chat.status` | `{ chatId: string }` | `Status` | 查询连接和生成状态 |
| `space.chat.watch` | `{ chatId: string, cursor?: string }` | `Change` 事件 | 订阅该会话，第二个参数为回调，await 后得到取消函数 |
| `space.chat.send` | `{ requestId: string, chatId: string, text?: string, attachments?: Array<string> }` | `Sent` | 发送文字或临时附件句柄，可同时发送，成功后句柄失效 |
| `space.chat.stop` | `{ chatId: string, requestId: string }` | `boolean` | 用发送时的 requestId 停止本页发起的生成 |
| `space.chat.retry` | `{ requestId: string, chatId: string, messageId: string }` | `Sent` | 从指定用户消息重生成，移除后续消息 |
| `space.chat.editInput` | `{ requestId: string, chatId: string, messageId: string, text: string, attachments?: Array<string> }` | `Sent` | 修改输入再生成。省略附件保留原附件，空数组移除，传句柄则替换 |
| `space.chat.editReply` | `{ requestId: string, chatId: string, messageId: string, text: string }` | `boolean` | 修改指定文字回复 |
| `space.chat.deleteReply` | `{ requestId: string, chatId: string, messageId: string }` | `boolean` | 删除指定回复 |
| `space.chat.branch` | `{ requestId: string, chatId: string, messageId: string }` | `Chat` | 在指定回复处创建独立会话 |

## 数据结构

~~~ts
type Role = { id: string, name: string, category: string, mode: 'assistant' | 'companion', builtIn: boolean }
type Profile = { role: Role, description: string, opening: string }
type Chat = { id: string, roleId: string, title: string, pinned: boolean }
type Media = { index: number, name: string, mime: string, kind: 'image' | 'audio' | 'video' | 'file', size?: number }
type Picked = { handle?: string, name?: string, mime?: string, size?: number }
type Transfer = { handle: string, mime: string }
type Chunk = { done: boolean, data?: string }
type Message = { attachments?: Array<Media>, id: string, sender: 'user' | 'assistant', text: string, kind: string, time?: string, pending: boolean }
type History = { items: Array<Message>, next?: string, cursor: string, busy: boolean, live?: string }
type Change = { kind: 'append' | 'replace' | 'refresh' | 'done' | 'stopped' | 'failed' | 'removed', chatId: string, messageId?: string, text?: string, requestId?: string }
type Sent = { requestId: string, messageId: string }
type Roles = { items: Array<Role>, next?: string }
type Chats = { items: Array<Chat>, next?: string }
type Picture = { dataUrl?: string }
type Status = { busy: boolean, online: boolean, requestId?: string }
~~~
