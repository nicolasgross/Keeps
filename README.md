<div align="center">
  <img src="Keeps/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Keeps app icon">
  <h1>Keeps</h1>
  <p>Pick the best photos and videos from an SD card or folder and import only those into Apple Photos or copy them to another folder.</p>
  <p>
    <a href="https://github.com/nicolasgross/Keeps/actions/workflows/tests.yml"><img src="https://github.com/nicolasgross/Keeps/actions/workflows/tests.yml/badge.svg?branch=main" alt="Tests"></a>
    <a href="https://github.com/nicolasgross/Keeps/releases/latest"><img src="https://img.shields.io/github/v/release/nicolasgross/Keeps?label=version" alt="Latest version"></a>
  </p>
</div>

## How it works

### 1. Browse

Insert an SD card or add a folder, and mark the photos you want to keep with a heart. RAW and JPEG/HEIF files of the same photo appear as one. Keeps supports JPEG, HEIF and RAW photos and MOV, MP4 and M4V videos.

![Thumbnails of a folder, five photos marked with a heart](docs/1-browse.png)

### 2. Take a closer look

Open a photo to zoom in, compare its RAW and JPEG/HEIF versions and look at EXIF data. Choose to import RAW and/or JPEG/HEIF.

![An open photo with its format choices below and its EXIF data and location on the right](docs/2-viewer.png)

### 3. Import your Keeps

Your Keeps from all cards and folders come together in one place. You can import them into an album in Apple Photos or copy them to some folder.

![The Keeps screen with format checkboxes and the Import into Photos… button](docs/3-keeps.png)

Keyboard shortcuts are listed under Help > Keeps Help.

## Install

Requires macOS 26 or later.

Install it with [Homebrew](https://brew.sh):

```bash
brew tap nicolasgross/keeps https://github.com/nicolasgross/Keeps
brew install --cask nicolasgross/keeps/keeps
```

Or download the DMG from the [latest release](https://github.com/nicolasgross/Keeps/releases/latest), open it and drag Keeps to Applications.

### First launch

macOS blocks Keeps the first time, because the app is not notarized by Apple:

1. Open Keeps and click Done in the message.
2. Go to System Settings > Privacy & Security, scroll down and click Open Anyway next to the message about Keeps.

## Build

Open `Keeps.xcodeproj` in Xcode 27 or later, choose your team under Signing & Capabilities, and run.

To create a DMG, run `scripts/make-dmg.sh`.

To release a version, push a commit with the message `release` to `main`:

```bash
git commit --allow-empty -m "release"
```

Once the tests pass, GitHub picks the version, builds the DMG, publishes it as the latest release and updates the Homebrew cask. The version goes from 1.0.0 to 1.1.0 if a commit since the last release starts with `feat:`, otherwise to 1.0.1. To choose it yourself, write `release 2.0.0`.

## License

Copyright © 2026 Nicolas Gross. Licensed under the [GNU General Public License v3.0](LICENSE).
