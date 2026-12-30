<p align="center">
  <img src="android/app/src/main/res/drawable-nodpi/ic_launcher_foreground.png" width="192" alt="Relink 应用图标">
</p>

<h1 align="center">Relink</h1>

<p align="center">
  <strong>简体中文</strong> |
  <a href="./README.en.md">English</a>
</p>

Relink 是一款由 [DeepSeek Harness（DSH）](https://github.com/deepseek-ai/deepseek-harness) 驱动、为人机恋打造的开源个人 AI 助手。

<p align="center">
  <a href="./docs/screenshots/chat.jpg"><img src="./docs/screenshots/chat.jpg" width="31%" alt="角色在聊天气泡上贴了一个挥手反应"></a>
  <a href="./docs/screenshots/voice-call.jpg"><img src="./docs/screenshots/voice-call.jpg" width="31%" alt="语音通话中的聆听状态与对话文字"></a>
  <a href="./docs/screenshots/phone-control.jpg"><img src="./docs/screenshots/phone-control.jpg" width="31%" alt="在聊天浮窗里查看 AI 通过虚拟屏操作手机、发送消息"></a>
  <br>
  <sub>聊天互动 · 语音通话 · 手机操控</sub>
</p>

<p align="center">
  <a href="./docs/screenshots/inbox.jpg"><img src="./docs/screenshots/inbox.jpg" width="23%" alt="消息列表与最近对话"></a>
  <a href="./docs/screenshots/character.jpg"><img src="./docs/screenshots/character.jpg" width="23%" alt="角色详情中的开场白、人设和记忆"></a>
  <a href="./docs/screenshots/sidebar.jpg"><img src="./docs/screenshots/sidebar.jpg" width="23%" alt="侧边栏中的插件、空间与互动卡片入口"></a>
  <a href="./docs/screenshots/models.jpg"><img src="./docs/screenshots/models.jpg" width="23%" alt="模型管理中的账号、对话模型和生图模型"></a>
  <br>
  <sub>消息列表 · 角色详情 · 侧边栏 · 模型管理</sub>
</p>

## 核心功能

- **日常陪伴**　拟人聊天、长期记忆、日常点滴、自定义人设与动态形象。
- **语音交流**　语音输入、消息朗读、语音通话，给 TA 选一个熟悉的声音。
- **趣味互动**　斗表情包、发虚拟红包、一起画画，还能自定义互动卡片。
- **多媒体创作**　文字生图、参考图创作、视频生成、语音合成，搭建专属互动空间。
- **个人助手**　手机操控、联网搜索、任务规划、文件处理、编程与多智能体协作。
- **自由扩展**　多模型接入、主题美化、插件、技能与 MCP。

**8 种界面语言**　中文 · English · 日本語 · Español · Français · Deutsch · Русский · Português

[插件开发指南](./docs/plugins/README.md) · [接口参考](./docs/plugins/api-reference.md) · [开发文档](./docs/README.md)

<details>
<summary>从源码构建</summary>

当前以 Android ARM64 为主。Windows 和 iOS 工程共用 Flutter 界面，本机 DSH 启动器尚未接入这两个平台。

开发环境使用 Flutter 3.50.2、Dart 3.14.2、Node.js 24、pnpm 10、Python 3.11+ 和 Android SDK。首次配置 Flutter SDK 时，在独立的 SDK 工作副本中应用[选区浮层补丁](./tool/flutter-3.50.2-selection-overlay.patch)。

在项目根目录准备依赖并构建 DSH 服务。

```sh
flutter pub get
pnpm --dir dsh install --frozen-lockfile --ignore-scripts
pnpm --dir dsh build
```

设置 `ANDROID_HOME`，在 Android SDK 中安装 NDK `27.2.12479018` 和 CMake `3.22.1`。[打包脚本](./tool/pack_android_dsh.py)会下载并校验指定版本的 ARM64 依赖，在本地编译启动器和解压器。执行 `flutter clean` 后需重新运行脚本。

```sh
python tool/pack_android_dsh.py
flutter build apk --debug --target-platform android-arm64
```

</details>

## 开源许可证

Relink 源码采用 [GNU Affero General Public License v3.0（AGPL-3.0）](./LICENSE)。第三方组件和素材保留各自的许可与署名。
