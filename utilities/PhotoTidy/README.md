# PhotoTidy

A native macOS app that helps you free up space in your Photos library: find big videos, duplicates, blurry shots, screenshots and burst extras, then delete them, add them to an album, or save them to an external drive first.

If iCloud Photos is on, the Mac's library mirrors your iPhone, so deleting here frees space on the iPhone too.

## Features

- **Videos / Largest items**: sorted biggest first.
- **Duplicates & similar**: exact copies and near-identical shots taken within 2 minutes of each other, grouped using Apple's Vision framework. The best shot in each group is marked **Keep**: favourites first, then the highest resolution, then the sharpest.
- **Blurry photos**: ranked by sharpness, with an adjustable strictness slider.
- **Screenshots, screen recordings, burst extras.**
- **By year**: see how much space each year uses.
- **Add to album…**: put any selection in a new or existing album.
- **Save to folder…**: copy the originals (and edited versions) into `Year/Month` folders, then choose whether to remove them from the library. Only items whose files were all saved can be removed.

## Safety

- The app only reads your library until you choose an action.
- Every delete is confirmed twice: once in the app, once by macOS.
- Deleted items go to **Recently Deleted** and can be recovered for 30 days.
- Everything runs locally. Nothing is uploaded.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode or the Xcode Command Line Tools (for `swiftc`)

## Build and run

```bash
./build.sh --open
```

This compiles `Sources/*.swift` into `build/PhotoTidy.app`, signs it ad hoc and opens it. The first time it runs, allow access to Photos and choose **Full Access**.

Each rebuild gets a new ad-hoc signature, so macOS asks for Photos access again after you rebuild.

## How it works

| File | What it does |
|---|---|
| `Sources/Library.swift` | Loads the library through PhotoKit, measures file sizes, runs the duplicate and blur scan, and handles delete, album and export actions |
| `Sources/Analyzer.swift` | Thumbnails, sharpness score (variance of the Laplacian) and Vision feature prints |
| `Sources/Models.swift` | Data types, categories and the on-disk cache |
| `Sources/*View*.swift`, `App.swift` | The SwiftUI interface |

Scan results are cached in `~/Library/Application Support/PhotoTidy/cache.json`, so a rescan is only needed after you add a lot of new photos.

Default thresholds, tested on sample camera photos: near-duplicates have a feature-print distance of about 0.05–0.35, so the default match level is 0.30. Sharp photos score 500 or more, so the default blur cutoff is 60.

## License

MIT. See [LICENSE](LICENSE).
