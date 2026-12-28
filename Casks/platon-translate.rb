cask "platon-translate" do
  version "1.2.0"
  sha256 "56e550892209ee609609c40e8065ffaae78b7d756be35c5da3c74b6d7a893f1a"

  url "https://github.com/philippbev/Platon-Translate/releases/download/v#{version}/Platon-Translate-#{version}.dmg"
  name "Platon Translate"
  desc "Menu bar translator that runs locally with Gemma 4 or Apple's translation"
  homepage "https://github.com/philippbev/Platon-Translate"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Platon Translate.app"

  uninstall quit: "com.philippbev.SwiftTranslate"

  zap trash: [
    "~/Library/Application Scripts/com.philippbev.SwiftTranslate",
    "~/Library/Containers/com.philippbev.SwiftTranslate",
  ]
end
