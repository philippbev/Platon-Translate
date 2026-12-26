# Platon Translate

A quiet translator in the Mac menu bar. Press a shortcut, type or paste, and the translation appears next to the original while you type. Everything is translated on your Mac: with Gemma 4 as a local model if you have it, otherwise with Apple's Translation framework. No account and no cloud service.

Platon Translate is the successor of SwiftTranslate and lives in the same repository.

<img src="screenshots/translate-light.png" width="688" alt="Two columns: a German sentence on the left, its English translation on the right. The word meeting was corrected, and the app offers to remember it for Termin." />

## Features

- **Translates while you type**, original and translation side by side
- **Two engines on your Mac**: Gemma 4 E4B through [MLX](https://github.com/ml-explore/mlx-swift), or Apple Translation when no model is loaded
- **Learns your words**: change "appointment" to "meeting" once, and the app offers to remember it. It then uses your word in work-related sentences, not for a doctor's appointment. This needs Gemma
- **9 languages**, each to and from English: German, French, Spanish, Italian, Portuguese, Dutch, Japanese and Chinese
- Detects the source language, copies the result if you like, and keeps the last 50 translations
- Unloads Gemma on request to free its memory
- Global shortcut, launch at login, light and dark appearance, interface in German and English

<img src="screenshots/translate-dark.png" width="688" alt="The translator window in dark appearance" />

<img src="screenshots/settings-model.png" width="440" alt="Model settings: Gemma is ready and uses 4.75 GB of memory, all language packs are installed" />

The screenshots show the German interface with invented texts.

## Requirements

- macOS 26 or later
- For Gemma: a Mac with Apple silicon and enough free memory. The model takes about 5 GB when loaded and up to 6.7 GB was measured in use

## Download

There is no download of Platon Translate yet, so build it from source as described below. The [releases](https://github.com/philippbev/platon-translate/releases) still contain the earlier SwiftTranslate, which has neither Gemma nor the new design.

## Setting up Gemma

The app does not include or download the model.

1. Install [LM Studio](https://lmstudio.ai) and download [`lmstudio-community/gemma-4-E4B-it-MLX-4bit`](https://huggingface.co/lmstudio-community/gemma-4-E4B-it-MLX-4bit) in it.
2. Open Platon Translate and choose the model folder. LM Studio normally keeps it in `~/.lmstudio/models/lmstudio-community/`.

Without a model, Apple Translation does the work. macOS downloads its language packs once, after that it works offline.

## Usage

| Action | How |
|---|---|
| Open or close | Click the menu bar icon or press the shortcut (`⌥⇧G` in the local build below, can be changed) |
| Translate right away | `⌘↩` |
| Teach a word | Change it in the translation, then confirm **Remember** |
| Settings, load or unload Gemma, quit | Right-click the menu bar icon |

## Build from source

You need Xcode 26 or its command line tools with Swift 6.2.

```bash
git clone https://github.com/philippbev/platon-translate.git
cd platon-translate
swift test
bash .github/scripts/bundle-prototype.sh dist/local
```

The app is then in `dist/local/Platon Translate.app`, ad-hoc signed and for Apple silicon only. The script takes the matching MLX Metal library (0.32.5) from an LM Studio installation. If yours has another version, pass the path of an `mlx.metallib` 0.32.5 as the second argument.

The Swift target, the bundle identifier and the source folder are still called `SwiftTranslate`.

## How it is built

```
SwiftTranslate/
├── App/              # Entry point, AppState, menu bar panel
├── Core/
│   ├── LocalModel/   # Gemma through MLX, prompts, applying word preferences
│   ├── Persistence/  # History, setup state, word preferences
│   └── Services/     # Language detection, corrections, shortcut, launch at login
├── Features/         # Translator, history, settings, setup, theme
└── Resources/        # German and English texts, icons
```

`AppState` holds the state and picks the engine. If Gemma is not loaded or fails, Apple Translation takes over. Colors, type and components are described in [docs/design](docs/design/bausteine.md) (German). The checks for a first installation of the earlier app are in [First-run acceptance](docs/FIRST-RUN-ACCEPTANCE.md) (German).

## Credits and license

The code is under the [MIT license](LICENSE).

- The silhouette is drawn from a scan of a Plato bust by [Three D Scans](https://threedscans.com/), which publishes its scans without copyright restrictions, in the version prepared by [Keijiro Takahashi](https://github.com/keijiro/ThreeDScans).
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus (MIT) is included as a patched copy in `Packages/`.
- [mlx-swift](https://github.com/ml-explore/mlx-swift) and [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) are under the MIT license, [swift-transformers](https://github.com/huggingface/swift-transformers) under Apache 2.0.
- Gemma is a model by Google and comes with its own license terms.
