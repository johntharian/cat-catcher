# Cat Catcher: device checklist (iPhone 16)

Tick each box as you go. Note anything odd next to the item.

## Installing on an iPhone

> **Don't lose your cats.** Your cats live only inside the app. If it won't open, **never
> delete the app**: just press **Run** in Xcode again (free provisioning expires every 7
> days). Keep the **same bundle id** (`dev.catcatcher.app`) and the **same signing Team**
> every time; switching either one installs a new, empty app.

1. Put your Team ID in `project.yml` (`DEVELOPMENT_TEAM`) once, so `xcodegen generate` doesn't clear it. Then run `xcodegen generate` and open `CatCatcher.xcodeproj` in Xcode.
2. Click the CatCatcher project, then the CatCatcher target, then **Signing & Capabilities**. Check the **Team** shown is yours (your Apple ID).
3. Plug in the iPhone. On it, turn on **Settings > Privacy & Security > Developer Mode** (it restarts the phone).
4. Pick the iPhone at the top of Xcode and press **Run**.

Note: with a free Apple ID the app stops opening after 7 days; run it from Xcode again to renew (don't delete it). The $99/year Apple Developer Program plus TestFlight avoids this.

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
- [ ] Tapping a single pin opens the sighting; tapping the cat's name there opens the cat.
- [ ] Cold GPS: restart the phone, go outdoors, and catch a cat straight away. Its pin appears on the map.
- [ ] Open a cat's profile in the Cats tab, then switch to Map and delete (or move) that cat's only sighting. Back in Cats, the app returns to the grid (no blank screen).

## Sharing

- [ ] Share a sticker into Messages: it arrives as a cat with a transparent background.
- [ ] Copy a sticker and paste it into Messages or Notes.

## Permissions denied

- [ ] Settings > Cat Catcher > Location > Never. Catch a cat: it still saves (it just is not on the map).
- [ ] Settings > Cat Catcher > Camera off. Catch tab shows the screen with a button that opens Settings.
- [ ] Turn both permissions back on afterwards.

## Persistence

- [ ] Force-quit the app and reopen it: all cats and sightings are still there.

## Public map

Needs `Config/Supabase.xcconfig` filled in and the setup in `docs/supabase-setup.md` done. Use a second device (or a friend's phone) for the "see it" checks.

- [ ] Share a cat to the public map: it says it is shared and the cat shows on the public map.
- [ ] On a second device, the shared cat appears on the public map.
- [ ] The pin is blurred: it sits roughly 300 m away from where you really caught the cat (not on the exact spot).
- [ ] Airplane mode: the app still opens, your own cats are all there, and the public map shows a gentle error or empty state instead of crashing.
- [ ] Turn airplane mode off: the public map loads again.
- [ ] Settings > **Delete my public data**: confirm, then the cat disappears from the public map on the second device. Your own cats in the Cats tab are untouched.
- [ ] Without `Config/Supabase.xcconfig`, the app works as before and the public features are hidden.
