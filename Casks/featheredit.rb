cask "featheredit" do
  version "1.4.0"
  # Re-generate for every release with scripts/release.sh (it prints the sha256)
  sha256 "cef6cf5284bde013af9ef58d5c48c5489861e7b1290e351dc7283c8750ae678d"

  url "https://github.com/kdekorte/FeatherEdit/releases/download/v#{version}/FeatherEdit-#{version}.zip"
  name "FeatherEdit"
  desc "Lightweight native macOS text editor"
  homepage "https://github.com/kdekorte/FeatherEdit"

  app "FeatherEdit.app"

  zap trash: [
    "~/Library/Preferences/com.featheredit.app.plist",
  ]
end
