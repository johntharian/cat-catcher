# Cat Catcher: device checklist (iPhone 16)

Tick each box as you go. Note anything odd next to the item.

## Installing on an iPhone

1. On your Mac, run `xcodegen generate`, then open `CatCatcher.xcodeproj` in Xcode.
2. Click the CatCatcher project, then the CatCatcher target, then **Signing & Capabilities**. Choose your **Team** (your Apple ID).
3. Plug in the iPhone. On it, turn on **Settings > Privacy & Security > Developer Mode** (it restarts the phone).
4. Pick the iPhone at the top of Xcode and press **Run**.

Note: with a free Apple ID the app stops opening after 7 days; run it from Xcode again to renew. The $99/year Apple Developer Program plus TestFlight avoids this.

## First launch

- [ ] App opens with the Cat Catcher orange cat icon on the home screen.
- [ ] Tab bar highlights in orange (not blue).
- [ ] Camera prompt appears: tap **Allow**.
- [ ] Location prompt appears: tap **Allow While Using App**.

## Catching a cat

- [ ] Catch tab opens the real camera (not a sample image).
- [ ] Photograph a real cat. The cutout looks right: the cat is cleanly outlined.
- [ ] The cutout colours look natural (not washed out or oversaturated; Display P3 check).
- [ ] The pop animation plays when the sticker appears.
- [ ] Save as a new cat, give it a name. It shows in Cats.
- [ ] A catch where the cutout fails (no cat, or a very messy photo): tap **Use whole photo** and it still saves.

## Seen before and the map

- [ ] Catch a second time near the first cat: the "Seen before" list shows nearest cats first.
- [ ] The cat's profile shows a pin / mini map at the right spot.
- [ ] The place name makes sense. (iOS 26 may show a business name instead of a street; that is OK.)
- [ ] Catch the same cat several times in one spot: the map bubble shows a number, and tapping it opens a chooser.
- [ ] Tapping a single pin opens the sighting.

## Sharing

- [ ] Share a sticker into Messages: it arrives as a cat with a transparent background.
- [ ] Copy a sticker and paste it into Messages or Notes.

## Permissions denied

- [ ] Settings > Cat Catcher > Location > Never. Catch a cat: it still saves (it just is not on the map).
- [ ] Settings > Cat Catcher > Camera off. Catch tab shows the screen with a button that opens Settings.
- [ ] Turn both permissions back on afterwards.

## Persistence

- [ ] Force-quit the app and reopen it: all cats and sightings are still there.
