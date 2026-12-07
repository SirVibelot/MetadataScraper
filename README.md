<p align="center">
  <img src="docs/icon.png" width="128" alt="Metadata Scraper icon">
</p>

<h1 align="center">Metadata Scraper</h1>

<p align="center">
  See the hidden metadata in your photos and videos, then save a clean copy.<br>
  For iPhone, iPad and Mac. Everything runs on your device.
</p>

---

Every photo and video you take carries extra information: where it was taken, when, on which camera and lens, and with what settings. That's useful in your own library, but you may not want to share it. Metadata Scraper shows you everything a file contains and lets you save a copy with the parts you choose removed.

## Features

- **Read everything**: EXIF, GPS location, camera and lens (TIFF), IPTC, Apple maker notes and more for images; duration, codecs, tracks and embedded tags for videos.
- **See location at a glance**: files with GPS data get a "Contains location" badge, with the coordinates listed first.
- **Save a copy three ways**:
  - **Keep all metadata**: an exact copy.
  - **Remove location only**: drops GPS and keeps everything else.
  - **Remove all metadata**: drops EXIF, GPS, camera details and other embedded tags. Orientation is kept so the picture isn't shown sideways.
- **Check the result**: after removing metadata, the app re-reads the saved file to confirm it's really gone. JPEG copies aren't recompressed.
- **Export as JSON**: save all of a file's metadata to a `.json` file.
- **Copy any value**: select a value, or right-click / long-press it to copy.

### On iPhone and iPad
- Open files from your photo library or the Files app.
- Save the copy straight back to your photo library, or share it / save it to Files.

### On Mac
- Open from Photos or Finder, or **drag a file onto the window**.
- Save with a standard Save dialog, or **drag the thumbnail into Finder** to drop a copy there.

## Private by design

**Metadata Scraper runs entirely on your device.** It has no network code, no analytics, no accounts and no servers. Your files are never uploaded anywhere.

- Files are read and written with Apple's built-in ImageIO and AVFoundation frameworks.
- On iOS the app only asks for **add-only** photo library access, so it can save copies but can't browse your library. It only sees the photos you pick.
- On macOS the app is sandboxed and can only open files you choose or drop on it.

## Supported formats

| Images | Videos |
| --- | --- |
| JPEG, HEIC/HEIF, PNG, TIFF, and other formats ImageIO can read | MOV, MP4, M4V |

## Requirements

- iOS / iPadOS 18 or later
- macOS 15 or later
- Xcode 26 or later to build (Swift 6.2)

## Building

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). The generated project is committed, so you can open it directly:

```bash
open MetadataScraper.xcodeproj
```

Select the **MetadataScraper** scheme, pick a Mac or iPhone destination and run. To run on a real iPhone, set your development team under *Signing & Capabilities*.

If you add or remove files, regenerate the project:

```bash
brew install xcodegen
xcodegen generate
```

### Tests

The tests create sample JPEG, HEIC, PNG and MOV files with location and camera tags, then check that reading, location removal and full removal all work:

```bash
xcodebuild test -scheme MetadataScraper -destination 'platform=macOS'
```

## Project layout

```
Shared/
  ContentView.swift     App entry point, open menu, drag and drop
  MetadataView.swift    Metadata list and save options
  AppModel.swift        Opening, saving, sharing, drag-out
  MetadataReader.swift  Reads image and video metadata
  MediaExporter.swift   Writes copies with metadata kept or removed
  Models.swift          Shared types
Tests/
  MetadataTests.swift   Swift Testing suite
```

## Contributing

Contributions are welcome. The `main` branch is protected, so all changes go through a pull request and need the maintainer's approval before they're merged.

1. **Fork** this repository and create a branch for your change, for example `feature/batch-export` or `fix/heic-orientation`.
2. **Make your change.** Keep it focused on one feature or fix, and make sure the project builds and the tests pass:
   ```bash
   xcodebuild test -scheme MetadataScraper -destination 'platform=macOS'
   ```
   If you add or remove files, run `xcodegen generate` and commit the updated project.
3. **Open a pull request** against `main` with a description that covers:
   - **For a feature:** what it does, why it's useful, and how to try it.
   - **For a bug fix:** what was wrong, how to reproduce it, and how your change fixes it.
   - Screenshots or a short recording for any UI change, and which platforms you tested on (iPhone, iPad, Mac).
4. **Respond to review.** Pushing new commits after approval resets it, and all review comments need to be resolved before merging.

Please keep the app fully on-device: pull requests that add network access, analytics or tracking won't be accepted.

Found a bug but don't want to fix it yourself? [Open an issue](https://github.com/SirVibelot/MetadataScraper/issues) describing what happened and how to reproduce it.

## License

[MIT](LICENSE)
