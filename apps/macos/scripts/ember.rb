cask "ember" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/ethan-ngai/ember/releases/download/v#{version}/Ember.dmg"
  name "Ember"
  desc "Dims the built-in keyboard backlight below the system minimum"
  homepage "https://github.com/ethan-ngai/ember"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Ember.app"

  uninstall quit: "com.ethanngai.ember"

  zap trash: [
    "~/Library/Caches/com.ethanngai.ember",
    "~/Library/HTTPStorages/com.ethanngai.ember",
    "~/Library/Preferences/com.ethanngai.ember.plist",
  ]
end
