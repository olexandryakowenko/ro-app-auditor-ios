# RO-APP Auditor for iOS

![RO Auditor app icon](ROAppAuditor/Assets.xcassets/AppIcon.appiconset/AppIcon.png)

Native SwiftUI companion for reviewing RO App finance records on iPhone and iPad. The app supports resumable finance synchronization, local CSV and ZIP imports, audit signals, analytics, and PDF export.

## Version 1.7

- Routine sync focuses on finance accounts, cashflow categories, employees, and transaction pages. Large catalogs and per-document details are fetched only by the separate full-archive action.
- Finance updates and full archive downloads keep separate checkpoints and can resume after interruption.
- JSON decoding, CSV parsing, and ZIP import run away from the UI thread. ZIP import reads only the finance register and small reference indexes.
- CSV parsing handles quoted and multiline values, comma or semicolon separators, localized number formats, and common date formats. Invalid rows are counted and skipped instead of being assigned a fabricated date.
- Internal transfers are detected from explicit flags, account IDs, or transaction text in Ukrainian, Russian, and English. They appear as transfers and do not inflate income or expense totals.
- Reports include overview charts, review signals, deleted transactions, filters, and shareable PDF output.

## Screenshots

The Xcode project contains the app icon above. Device screenshots will be added after capturing a current build; this repository does not include screenshots with real transaction data.

## Build

1. Open `ROAppAuditor.xcodeproj` in Xcode 16 or newer on macOS.
2. Select the `ROAppAuditor` target and configure your Apple Developer Team under Signing & Capabilities.
3. Select an iOS 17 or newer simulator or a connected iPhone and run. Xcode resolves ZIPFoundation from Swift Package Manager.
4. In Settings, enter an RO App Public API v2 key, or import a CSV / RO App ZIP snapshot.

This repository does not include business transaction exports or API snapshot archives. Import your own data on-device or sync it from the RO App API. API keys are stored in the iOS Keychain.

This is an Xcode source project, not a signed `.ipa`. Updates to an existing installation require signing with the same Apple Developer team. TestFlight and App Store distribution require the corresponding App Store Connect setup.

## Data handling

The app reads from RO App and does not change remote data. API credentials are stored in the device Keychain. Imported and synchronized records are saved locally in Application Support; raw API snapshots are stored in the app's Documents folder. No business dataset is checked into this repository.

## Requirements

- Xcode 16 or newer
- iOS 17 or newer
- ZIPFoundation 0.9.21 (resolved by Swift Package Manager)
