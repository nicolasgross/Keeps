cask "keeps" do
  version "1.0"
  sha256 "75a4d5147f9637be78c431b07743cfc02ca08e92bba90801fb0fecf7b1c6e937"

  url "https://github.com/nicolasgross/Keeps/releases/download/v#{version}/Keeps-#{version}.dmg"
  name "Keeps"
  desc "Pick the best photos from an SD card and import them into Apple Photos"
  homepage "https://github.com/nicolasgross/Keeps"

  depends_on macos: :sequoia

  app "Keeps.app"

  zap trash: [
    "~/Library/Application Support/Keeps",
    "~/Library/Preferences/de.nicolasgross.Keeps.plist",
  ]
end
