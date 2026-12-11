# PhotoTidy

<img src="Resources/AppIcon-1024.png" width="128" alt="PhotoTidy icon">

A native macOS app that helps you free up space in your Photos library: find big videos, duplicates, blurry shots, screenshots and burst extras, then delete them, add them to an album, or save them to an external drive first.

It can also free space on an iPhone that **doesn't** use iCloud Photos: connect it with a cable, and PhotoTidy removes the photos from the phone that are already safely in the Mac's library.

## Features

- **Videos / Largest items**: sorted biggest first.
- **Duplicates & similar**: exact copies and near-identical shots taken within 2 minutes of each other, grouped using Apple's Vision framework. The best shot in each group is marked **Keep**: favourites first, then the highest resolution, then the sharpest.
- **Blurry photos**: ranked by sharpness, with an adjustable strictness slider.
- **Screenshots, screen recordings, burst extras.**
- **By year**: see how much space each year uses.
- **Add to album…**: put any selection in a new or existing album.
- **iPhone (cable)**: reads the connected iPhone over USB (ImageCaptureCore) and sorts its photos into:
  - **Safe to remove**: already in the Mac library (matched by filename and capture time), or deleted earlier with PhotoTidy.
  - **Kept by your rules**: on the Mac, but your keep rules hold them on the phone.
  - **Only on iPhone**: not on the Mac. Shown so you can decide, never suggested.
- **Keep-on-iPhone rules**: keep photos by **year taken**, by **person** (pick from face pictures of everyone you've confirmed in Photos › People, named or not), **favourites**, and the **last N days**.
- **Save to folder…**: copy the originals (and edited versions) into `Year/Month` folders, then choose whether to remove them from the library. Only items whose files were all saved can be removed.

## Safety

- The app only reads your library until you choose an action.
- Every delete is confirmed twice: once in the app, once by macOS.
- Deleted items go to **Recently Deleted** and can be recovered for 30 days.
- PhotoTidy remembers what it deletes (`deleted.json`), so those photos can be recognised and removed from the iPhone too.
- Photos deleted from the iPhone go to the iPhone's own Recently Deleted.
- Everything runs locally. Nothing is uploaded.

## Download

Get **PhotoTidy-mac.zip** from the [latest release](https://github.com/samratkomaravelli/Automation-Projects/releases/latest), unzip it and drag **PhotoTidy** into Applications.

The app isn't signed by a registered Apple developer, so macOS blocks it the first time. Right-click it and choose **Open**, or go to System Settings › Privacy & Security and click **Open Anyway**. Or build it yourself (below).

## Requirements

- macOS 14 (Sonoma) or later
- Xcode or the Xcode Command Line Tools (for `swiftc`)

## Build and run

```bash
./build.sh --open
```

This compiles `Sources/*.swift` into `build/PhotoTidy.app`, signs it ad hoc and opens it. The first time it runs, allow access to Photos and choose **Full Access**.

Each rebuild gets a new ad-hoc signature, so macOS asks for Photos access again after you rebuild.

**People rule:** PhotoKit has no public People API, so PhotoTidy reads people and their key faces from an instant read-only copy of the Photos database. On some Macs this needs **Full Disk Access** (System Settings › Privacy & Security). The app shows a button for it if needed.

## How it works

| File | What it does |
|---|---|
| `Sources/Library.swift` | Loads the library through PhotoKit, measures file sizes, runs the duplicate and blur scan, and handles delete, album and export actions |
| `Sources/Analyzer.swift` | Thumbnails, sharpness score (variance of the Laplacian) and Vision feature prints |
| `Sources/Models.swift` | Data types, categories, the on-disk cache, iPhone↔Mac matching rules and the deletion log |
| `Sources/Phone.swift` | iPhone connection over USB, keep rules, classification and deleting from the phone |
| `Sources/People.swift` | Reads named people from a copy of the Photos database |
| `Sources/*View*.swift`, `App.swift` | The SwiftUI interface |
| `Tools/make-icon.swift` | Draws the app icon into `Resources/AppIcon.icns` (run `swift Tools/make-icon.swift`) |

Scan results are cached in `~/Library/Application Support/PhotoTidy/cache.json`, so a rescan is only needed after you add a lot of new photos.

Default thresholds, tested on sample camera photos: near-duplicates have a feature-print distance of about 0.05–0.35, so the default match level is 0.30. Sharp photos score 500 or more, so the default blur cutoff is 60.

## License

MIT. See [LICENSE](LICENSE).
