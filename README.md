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

## Public map

Cat Catcher can share cats you choose on a public map that other people with the app can see. It is off for every cat until you pick it. Shared sightings are blurred by about 300 m, so nobody sees the exact spot. Your notes and exact locations never leave the phone. There is no sign-in. To remove everything you shared, go to **Settings → Delete my public data**.

Deleting the app loses the link to the cats you shared (there is no account to get it back), so use **Delete my public data** first if you want them gone.

One-time setup, in the Supabase dashboard: follow `docs/supabase-setup.md`.

The app reads the Supabase anon key from `Config/Supabase.xcconfig`. That file is gitignored, so copy `Config/Supabase.example.xcconfig` to `Config/Supabase.xcconfig` and paste your key in. Without it the app works exactly as before, with the public features hidden.

See `docs/device-checklist.md` for the on-device test list.
