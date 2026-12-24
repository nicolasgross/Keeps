cask "keeps" do
  version "1.0"
  sha256 "f735f320015ac87bdb1dbeeb97b7b536883e3596f244548e690b2bd1077e0d68"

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
