cask "keeps" do
  version "1.0.1"
  sha256 "470053313e0d98ff7bb9522133ad16709bb8f5bce606dc77e6e7f646b867abac"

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
