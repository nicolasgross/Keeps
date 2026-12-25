cask "keeps" do
  version "1.0.2"
  sha256 "840c6476f7c830576430e8af25e19a6e013e62302a725932e0dc7bd45827c622"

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
