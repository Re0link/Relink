<p align="center">
  <img src="android/app/src/main/res/drawable-nodpi/ic_launcher_foreground.png" width="192" alt="Relink app icon">
</p>

<h1 align="center">Relink</h1>

<p align="center">
  <a href="./README.md">简体中文</a> |
  <strong>English</strong>
</p>

Relink is an open-source personal AI assistant and romantic companion powered by [DeepSeek Harness (DSH)](https://github.com/deepseek-ai/deepseek-harness).

<p align="center">
  <a href="./docs/screenshots/chat.jpg"><img src="./docs/screenshots/chat.jpg" width="31%" alt="A companion reacts to a chat message with a wave"></a>
  <a href="./docs/screenshots/voice-call.jpg"><img src="./docs/screenshots/voice-call.jpg" width="31%" alt="A voice call with a listening indicator and live transcript"></a>
  <a href="./docs/screenshots/phone-control.jpg"><img src="./docs/screenshots/phone-control.jpg" width="31%" alt="A floating virtual screen shows the AI sending a message in another app"></a>
  <br>
  <sub>Chat reactions · Voice calls · Phone control</sub>
</p>

<p align="center">
  <a href="./docs/screenshots/inbox.jpg"><img src="./docs/screenshots/inbox.jpg" width="23%" alt="Inbox with recent conversations"></a>
  <a href="./docs/screenshots/character.jpg"><img src="./docs/screenshots/character.jpg" width="23%" alt="Character profile with a greeting, personality, and memories"></a>
  <a href="./docs/screenshots/sidebar.jpg"><img src="./docs/screenshots/sidebar.jpg" width="23%" alt="Sidebar with plugins, spaces, and interactive cards"></a>
  <a href="./docs/screenshots/models.jpg"><img src="./docs/screenshots/models.jpg" width="23%" alt="Accounts and models for chat and image generation"></a>
  <br>
  <sub>Inbox · Character profile · Sidebar · Models</sub>
</p>

## Highlights

- **Companionship** — Natural conversation, long-term memory, a shared journal, and customizable personalities and animated avatars.
- **Voice** — Voice input, read-aloud, and calls with a voice you choose for your companion.
- **Play together** — Swap stickers, send virtual red envelopes, draw on a shared canvas, and design interactive cards.
- **Creative tools** — Generate images from text or references, make videos, synthesize speech, and build interactive spaces.
- **Personal assistant** — Control your phone, search the web, plan tasks, work with files, write code, and coordinate multiple agents.
- **Customization** — Connect model providers, personalize themes, and extend Relink with plugins, skills, and MCP.

**8 interface languages**　中文 · English · 日本語 · Español · Français · Deutsch · Русский · Português

[Plugin guide](./docs/plugins/README.en.md) · [API reference](./docs/plugins/api-reference.md) · [Documentation](./docs/README.md)

<details>
<summary>Build from source</summary>

Android ARM64 is the primary target. The Windows and iOS projects share the Flutter UI. Their local DSH launchers are still pending.

The development setup uses Flutter 3.50.2, Dart 3.14.2, Node.js 24, pnpm 10, Python 3.11+, and the Android SDK. Apply the [selection overlay patch](./tool/flutter-3.50.2-selection-overlay.patch) once to a dedicated Flutter SDK checkout.

Install dependencies and build the DSH host from the repository root.

```sh
flutter pub get
pnpm --dir dsh install --frozen-lockfile --ignore-scripts
pnpm --dir dsh build
```

Set `ANDROID_HOME` and install NDK `27.2.12479018` and CMake `3.22.1` in the Android SDK. The [packaging script](./tool/pack_android_dsh.py) downloads and verifies the pinned ARM64 dependencies, then builds the launcher and extractor locally. Rerun it after `flutter clean`.

```sh
python tool/pack_android_dsh.py
flutter build apk --debug --target-platform android-arm64
```

</details>

## License

Relink source code is licensed under the [GNU Affero General Public License v3.0 (AGPL-3.0)](./LICENSE). Third-party components and assets retain their respective licenses and attribution.
