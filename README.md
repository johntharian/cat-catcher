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

> **Don't lose your cats.** Every cat lives inside the app on the phone. If the app
> won't open (free provisioning expires every 7 days), **never delete it**: plug the
> phone in and press **Run** in Xcode again. Always use the **same bundle id**
> (`dev.catcatcher.app`) and the **same signing Team**. A different team or bundle id
> installs a *new, empty* app beside the old one.

1. Set your Team once in `project.yml` (`DEVELOPMENT_TEAM`, your 10-character Team ID),
   so `xcodegen generate` keeps it. Setting it only in Xcode is lost on the next generate.
2. Keep the bundle id `dev.catcatcher.app`. Only if Xcode refuses it on the very first
   install (before any cats exist) pick another one, and then never change it again.
3. Pick your iPhone and press Run. Free provisioning profiles last 7 days; press Run again to renew.

See `docs/device-checklist.md` for the on-device test list.
