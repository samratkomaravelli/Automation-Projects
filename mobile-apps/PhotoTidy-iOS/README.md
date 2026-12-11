# PhotoTidy for iPhone

<img src="PhotoTidy/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="120" alt="PhotoTidy icon">

Free up space on your iPhone, right on the phone: find big videos, duplicates, blurry shots, screenshots and burst extras, then delete them in one step.

This is the standalone iPhone version of [PhotoTidy for Mac](../../utilities/PhotoTidy). It doesn't need a Mac or the internet to work.

## Features

- **Videos / Largest items**: biggest first.
- **Duplicates & similar**: exact copies and near-identical shots taken within 2 minutes of each other, grouped using Apple's Vision framework. The best shot in each group is marked **Keep**, and "Select all extras" picks the rest.
- **Blurry photos**: ranked by sharpness, with an adjustable slider.
- **Screenshots, screen recordings, burst extras.**
- **By year**: see each year's size and review or clear a whole year.
- **Never suggest favourites**: on by default.

## Deleting

Deleting uses iOS's own photo library, so any number of items goes in **one step with one confirmation**. That's much faster than deleting from a Mac over a cable. Deleted items go to **Photos › Albums › Recently Deleted** for 30 days. Delete them there to get the space back straight away.

## Install

Download **PhotoTidy-iOS-unsigned.ipa** from the [latest release](https://github.com/samratkomaravelli/Automation-Projects/releases/latest) on a computer, or build it yourself: `./build-ipa.sh` builds an **unsigned** `.ipa` into `dist/`, named with a timestamp. Tapping the file on an iPhone won't install it, because iPhones only install signed apps. Sign it with your Apple ID first:

- **Sideloadly or AltStore** (Mac or Windows): open the `.ipa`, sign in with your Apple ID, plug in the iPhone and install.
- **Xcode**: open `PhotoTidy.xcodeproj`, go to Signing & Capabilities, choose your team (add your Apple ID under Xcode › Settings › Accounts), plug in the iPhone and press Run.

With a **free Apple ID**, the app stops opening after 7 days until you install it again. A paid Apple Developer account lasts a year. If signing complains the bundle ID is taken, change `local.phototidy.ios` to something unique, such as `com.yourname.phototidy`.

On the iPhone, the first time: Settings › General › VPN & Device Management, then trust your Apple ID. On recent iOS versions you'll also need to turn on Settings › Privacy & Security › Developer Mode.

## Requirements

- iOS 17 or later
- Xcode 16 or later to build

## Project layout

| Path | What it does |
|---|---|
| `PhotoTidy/Library.swift` | Loads the library through PhotoKit, measures sizes, runs the duplicate and blur scan, deletes |
| `PhotoTidy/Analyzer.swift` | Thumbnails, sharpness score and Vision feature prints |
| `PhotoTidy/Models.swift` | Data types, categories and the cache |
| `PhotoTidy/*View*.swift`, `PhotoTidyApp.swift` | The SwiftUI interface |
| `Tools/make-icon.swift` | Draws the app icon |
| `build-ipa.sh` | Builds the unsigned `.ipa` |

## License

MIT. See [LICENSE](LICENSE).
