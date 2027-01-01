export {}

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

interface Space {
  ready: Promise<{preview: boolean, dark: boolean, canOpenSidebar: boolean, api?: number}>
  load(): Promise<unknown>
  save(value: unknown): Promise<void>
  setNavigation(mode: 'custom' | 'default'): Promise<boolean>
  exit(): Promise<boolean>
  back(): Promise<boolean>
  openSidebar(): Promise<boolean>
  readonly roles: {
    /** 列出角色名称、分组和回复模式 */
    list(args?: { before?: string, limit?: number }): Promise<Roles>
    /** 读取角色分组 */
    groups(args?: {  }): Promise<Array<string>>
    /** 新建分组 */
    createGroup(args: { requestId: string, name: string }): Promise<boolean>
    /** 重命名分组并更新所属角色 */
    renameGroup(args: { requestId: string, group: string, name: string }): Promise<boolean>
    /** 移动分组到目标分组原来的位置 */
    moveGroup(args: { requestId: string, group: string, target: string }): Promise<boolean>
    /** 取消所属角色的分组，保留角色 */
    deleteGroup(args: { requestId: string, group: string }): Promise<boolean>
    /** 读取人设与开场白原稿 */
    get(args: { roleId: string }): Promise<Profile>
    /** 按需读取头像或封面，没有图片时返回空对象 */
    image(args: { roleId: string, kind: 'avatar' | 'cover' }): Promise<Picture>
    /** 新建角色，不切换当前聊天 */
    create(args: { requestId: string, name: string, description?: string, opening?: string, category?: string }): Promise<Role>
    /** 只提交要改的资料字段，至少一项 */
    update(args: { requestId: string, roleId: string, name?: string, description?: string, opening?: string, category?: string }): Promise<Role>
    /** 设置助手或拟人回复模式 */
    setMode(args: { requestId: string, roleId: string, mode: 'assistant' | 'companion' }): Promise<Role>
    /** 删除自建角色及关联聊天、记忆与表情包 */
    delete(args: { requestId: string, roleId: string }): Promise<boolean>
  }
  readonly chats: {
    /** 列出该角色的普通聊天，排除创造工作区 */
    list(args: { roleId: string, before?: string, limit?: number }): Promise<Chats>
    /** 查看会话标题和置顶状态 */
    get(args: { chatId: string }): Promise<Chat>
    /** 单独创建普通会话，不切换主聊天 */
    create(args: { requestId: string, roleId: string, title?: string }): Promise<Chat>
    /** 修改会话标题 */
    rename(args: { requestId: string, chatId: string, title: string }): Promise<Chat>
    /** 设置会话置顶状态 */
    pin(args: { requestId: string, chatId: string, pinned: boolean }): Promise<Chat>
    /** 删除指定聊天及其记录 */
    delete(args: { requestId: string, chatId: string }): Promise<boolean>
  }
  readonly media: {
    /** 打开系统选择器。取消返回空对象，成功返回本页临时句柄 */
    pick(args: { requestId: string, source: 'photos' | 'camera' | 'files' | 'audio' | 'video' }): Promise<Picked>
    /** 暂存空间生成的 Blob，返回可发送的临时句柄 */
    upload(args: { name: string, blob: Blob }): Promise<Picked>
    /** 读取本页已选附件 */
    preview(args: { handle: string }): Promise<Blob>
    /** 按历史消息和附件序号读取原件，返回 Blob */
    read(args: { chatId: string, messageId: string, index: number }): Promise<Blob>
    /** 通过系统对话框保存原件，取消返回 false */
    save(args: { requestId: string, chatId: string, messageId: string, index: number }): Promise<boolean>
    /** 丢弃未发送的临时附件或关闭读取 */
    release(args: { handle: string }): Promise<boolean>
  }
  readonly chat: {
    /** 读取一页可见消息，按时间正序返回。附带原件索引，按需加载 */
    history(args: { chatId: string, before?: string, limit?: number }): Promise<History>
    /** 查询连接和生成状态 */
    status(args: { chatId: string }): Promise<Status>
    /** 订阅该会话，第二个参数为回调，await 后得到取消函数 */
    watch(args: { chatId: string, cursor?: string }, receive: (event: Change) => void): Promise<() => Promise<void>>
    /** 发送文字或临时附件句柄，可同时发送，成功后句柄失效 */
    send(args: { requestId: string, chatId: string, text?: string, attachments?: Array<string> }): Promise<Sent>
    /** 用发送时的 requestId 停止本页发起的生成 */
    stop(args: { chatId: string, requestId: string }): Promise<boolean>
    /** 从指定用户消息重生成，移除后续消息 */
    retry(args: { requestId: string, chatId: string, messageId: string }): Promise<Sent>
    /** 修改输入再生成。省略附件保留原附件，空数组移除，传句柄则替换 */
    editInput(args: { requestId: string, chatId: string, messageId: string, text: string, attachments?: Array<string> }): Promise<Sent>
    /** 修改指定文字回复 */
    editReply(args: { requestId: string, chatId: string, messageId: string, text: string }): Promise<boolean>
    /** 删除指定回复 */
    deleteReply(args: { requestId: string, chatId: string, messageId: string }): Promise<boolean>
    /** 在指定回复处创建独立会话 */
    branch(args: { requestId: string, chatId: string, messageId: string }): Promise<Chat>
  }
}
declare global { const space: Space; interface Window { readonly space: Space } }
