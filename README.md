<img src="docs/design/app-icon.png" width="112" alt="App icon: a white silhouette of Plato on black" />

# Platon Translate

If you work in English but think in another language, you know the moment: the sentence is almost done, and one word is missing. Opening a browser tab for that feels like too much.

Platon Translate sits in the Mac menu bar for exactly this. Press a shortcut, start typing, and the translation appears next to your text. Press the shortcut again and it's gone.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/nutshell-dark.png" />
  <img src="screenshots/nutshell-light.png" width="688" alt="The app in a nutshell: In einer Nussschale on the left, In a nutshell on the right" />
</picture>

Your text stays on your Mac. The translation comes from Gemma 4, a language model that runs locally, or from Apple's built-in translation if you don't want to set up a model. You don't need an account.

## It learns your words

In German, a *Termin* can be a meeting with colleagues or an appointment with the dentist. Translators often pick the wrong one.

So you can teach it. The translation on the right isn't just output, you can edit it like any other text:

1. Click into the translation and replace the word, for example "appointment" with "meeting".
2. A moment later, the app asks below the text: "Translate *Termin* as meeting from now on?" It finds the German word on its own. If it picked the wrong one, click it and type the right one.
3. Choose **Remember**, or **No** if the change was only meant for this one sentence.

<img src="screenshots/remember-word.png" width="688" alt="A German sentence on the left, its English translation on the right. The word meeting was corrected, and the app offers to remember it for Termin." />

It asks when you swap a word or a short phrase of up to three words. If you rewrite the whole sentence, it stays quiet. If the app copies results for you, the clipboard gets your corrected version too.

From then on, Platon Translate uses your word when the sentence is about work, and leaves the dentist alone. Your words are listed in the settings under **Words**, where you can change or delete them. All of this needs Gemma, because Apple's translation can't be taught.

## When a word doesn't feel right

Double-click it in the translation. Below it, Gemma lists up to five other words that could stand there. Pick one with the mouse, or with the arrow keys and Return, and "an appointment" becomes "a meeting". The rest of the sentence stays as it is, and `⌘Z` takes the change back. To keep typing instead, just type.

Not every suggestion is a good one, so the choice is always yours. It works best into English.

## What else it does

It translates between English and German, French, Spanish, Italian, Portuguese, Dutch, Japanese and Chinese, and recognizes the language you type in. If you like, the result goes straight to the clipboard. The last 50 translations are kept in a history, in case you need one again.

Gemma takes about 5 GB of memory. When you need that for something else, right-click the menu bar icon and unload it. Apple's translation takes over until you load it again.

The interface comes in English and German. The pictures show the German one.

## Try it

You need macOS 26 and a Mac with Apple silicon. With [Homebrew](https://brew.sh):

```bash
brew tap philippbev/platon-translate https://github.com/philippbev/Platon-Translate
brew install --cask philippbev/platon-translate/platon-translate
```

The app is not notarized by Apple, so macOS blocks the first start. Open it once, click **Done** in the message, then allow it under **System Settings → Privacy & Security → Open Anyway**. You have to do this again after an update.

At the first start, click **Download** to get Gemma. That is 6.9 GB, once, from [Hugging Face](https://huggingface.co/lmstudio-community/gemma-4-E4B-it-MLX-4bit). You can delete it again in the settings under **Model**. If you already have `gemma-4-E4B-it-MLX-4bit` in [LM Studio](https://lmstudio.ai), choose its folder instead, usually in `~/.lmstudio/models/lmstudio-community/`. If you'd rather use Apple's translation, choose "Later".

Then press `⌥⇧T` and type something. You can change the shortcut in the settings, which you find by right-clicking the menu bar icon.

### Build it yourself

With Xcode 26, this builds the app and packs it into a DMG in `dist/package`:

```bash
git clone https://github.com/philippbev/platon-translate.git
cd platon-translate
bash .github/scripts/package-app.sh dist/package
```

## For the curious

The app is written in Swift and SwiftUI. Gemma runs through Apple's [MLX](https://github.com/ml-explore/mlx-swift). In the code, many things are still called `SwiftTranslate`.

A good place to start reading is [`AppState.swift`](SwiftTranslate/App/AppState.swift), which decides who translates. How the local model is asked, and how it applies your words, is in [`LocalTranslationPipeline.swift`](SwiftTranslate/Core/LocalModel/LocalTranslationPipeline.swift). `swift test` runs the tests. The [design notes](docs/design/bausteine.md) explain why the app looks the way it does, in German.

## Thanks

The silhouette was drawn from a scan of a Plato bust that [Three D Scans](https://threedscans.com/) gives away freely, in a version prepared by [Keijiro Takahashi](https://github.com/keijiro/ThreeDScans). The shortcut field is [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus, included here with a small patch. [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) and [swift-transformers](https://github.com/huggingface/swift-transformers) do the heavy lifting for Gemma, which is made by Google and comes with its own license terms. Updates run on [Sparkle](https://sparkle-project.org).

## License

Platon Translate is under the [PolyForm Noncommercial License 1.0.0](LICENSE). You may use it, change it and pass it on for any noncommercial purpose. Commercial use is not allowed.

Versions up to 1.1.1 came out under the MIT license, and it still applies to them. KeyboardShortcuts in `Packages` keeps its own [MIT license](Packages/KeyboardShortcuts/license).
