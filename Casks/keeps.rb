cask "keeps" do
  version "1.0"
  sha256 "28da847ac8778e0ed37db0954842c0fc7a36f23d186657fc807dbf983d309da1"

  url "https://github.com/nicolasgross/Keeps/releases/download/v#{version}/Keeps-#{version}.dmg"
  name "Keeps"
  desc "Pick the best photos from an SD card and import them into Apple Photos"
  homepage "https://github.com/nicolasgross/Keeps"

  depends_on macos: :sequoia

  app "Keeps.app"

  zap trash: [
    "~/Library/Application Support/Keeps",
    "~/Library/Caches/de.nicolasgross.Keeps",
    "~/Library/Preferences/de.nicolasgross.Keeps.plist",
  ]
end
