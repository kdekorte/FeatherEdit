cask "featheredit" do
  version "1.3.0"
  # Re-generate for every release with scripts/release.sh (it prints the sha256)
  sha256 "5391ff4ccdf6f7adb390bea56b4456533b8f511577bbf6877b14f2c3fcaa98fd"

  url "https://github.com/kdekorte/FeatherEdit/releases/download/v#{version}/FeatherEdit-#{version}.zip"
  name "FeatherEdit"
  desc "Lightweight native macOS text editor"
  homepage "https://github.com/kdekorte/FeatherEdit"

  app "FeatherEdit.app"

  zap trash: [
    "~/Library/Preferences/com.featheredit.app.plist",
  ]
end
