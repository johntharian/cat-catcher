# Cat Catcher

Personal SwiftUI iPhone app (iOS 17+) that turns cat photos into stickers, tracks cats and sightings, and maps them.

## Setup

1. Install XcodeGen: `brew install xcodegen`
2. Generate the project: `xcodegen generate` (the `.xcodeproj` is not committed)
3. Open `CatCatcher.xcodeproj` in Xcode.

## Run tests

```
xcodegen generate && xcodebuild test -project CatCatcher.xcodeproj -scheme CatCatcher -destination 'platform=iOS Simulator,name=iPhone 17' -quiet
```

## Install on a device

1. Select the `CatCatcher` target, then Signing & Capabilities, and set your Team.
2. Change the bundle id (`dev.catcatcher.app`) if it is not unique for your account.
3. Pick your iPhone and press Run. Free provisioning profiles last 7 days; re-run to renew.

See `docs/device-checklist.md` for the on-device test list.
