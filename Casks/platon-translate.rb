cask "platon-translate" do
  version "1.1.1"
  sha256 "7d29bed690aae58a64919a351cdde939c990b5d8b8bb118ec3d65987440b57ed"

  url "https://github.com/philippbev/Platon-Translate/releases/download/v#{version}/Platon-Translate-#{version}.dmg"
  name "Platon Translate"
  desc "Menu bar translator that runs locally with Gemma 4 or Apple's translation"
  homepage "https://github.com/philippbev/Platon-Translate"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Platon Translate.app"

  uninstall quit: "com.philippbev.SwiftTranslate"

  zap trash: [
    "~/Library/Application Scripts/com.philippbev.SwiftTranslate",
    "~/Library/Containers/com.philippbev.SwiftTranslate",
  ]

  caveats <<~EOS
    Platon Translate is not notarized by Apple, so macOS blocks the first start.
    Open it once, click Done in the message, then allow it under
      System Settings > Privacy & Security > Open Anyway
    This is needed again after an update.

    To translate with Gemma, download this model in LM Studio and choose its
    folder at the first start:
      lmstudio-community/gemma-4-E4B-it-MLX-4bit
  EOS
end
