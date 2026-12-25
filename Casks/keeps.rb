cask "keeps" do
  version "1.0.0"
  sha256 "ddea4513b527861b5966f289fcfcf2594e79045b180b47adc77f4b7802dff418"

  url "https://github.com/nicolasgross/Keeps/releases/download/v#{version}/Keeps-#{version}.dmg"
  name "Keeps"
  desc "Pick the best photos from an SD card and import them into Apple Photos"
  homepage "https://github.com/nicolasgross/Keeps"

  depends_on macos: :tahoe

  app "Keeps.app"

  zap trash: [
    "~/Library/Application Support/Keeps",
    "~/Library/Caches/de.nicolasgross.Keeps",
    "~/Library/Preferences/de.nicolasgross.Keeps.plist",
  ]
end
