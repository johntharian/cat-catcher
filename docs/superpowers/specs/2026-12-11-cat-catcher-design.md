# Cat Catcher — Design

Date: 2026-12-11
Status: Draft, pending approval

## Intent

A personal iPhone app for collecting the cats you meet. You photograph a cat, the app lifts the cat out of the photo into a sticker, and the sticker joins your collection. A map shows where you have seen each cat. Cats you see again are recorded as new sightings of the same cat, so each cat builds up a small history.

Success: it's fun to use and keeps being used. The "pop" of the sticker cutout is the heart of the experience, and the collection is never lost.

## Goals

- Take a photo of a cat with the in-app camera and turn it into a sticker (cat cut out from the background, with a white border).
- Keep a collection of cats; each cat has many sightings.
- Show every sighting on a map, with the cat's sticker as the pin.
- Work fully on-device and offline. No account needed.

## Non-goals (for v1)

- Accounts, sign-in, cloud sync, backup to a server. (Planned later via Supabase email auth; see "Later".)
- Sharing collections with other users, social features.
- Automatic recognition of which cat is which.
- Android, iPad-specific layouts, web.
- App Store release.

## Anti-goals

- Losing the collection (data must persist reliably on device).
- Uploading photos anywhere in v1.
- A fiddly capture flow: catching a cat should take a few taps.

## Approaches considered

1. **Native iPhone app (Swift/SwiftUI). Chosen.** Uses Apple's on-device subject lifting (Vision) for the cutout: free, offline, high quality. MapKit and SwiftData are built in. The official Supabase Swift SDK covers the later account work. Cost: requires installing Xcode; distribution needs either a free 7-day personal provisioning (reinstall weekly) or a $99/yr Apple Developer account for TestFlight.
2. **React Native / Expo.** Reuses the existing Node setup, but Apple's subject lifting isn't available out of the box. You'd need a paid cloud background-removal API (photos leave the phone, per-image cost) or a custom native module (which brings back Xcode).
3. **Web app on the home screen (PWA).** No Apple fees, but the in-browser cutout is rougher, and Safari may evict site storage, putting the collection at risk. That would force a backend from day one.

Chosen because the sticker effect is the core of the app, and native does it best and free.

## The experience (as agreed)

### Navigation
Three tabs: **Cats** (collection, default), **Catch** (big centre camera button), **Map**.

### Catching
1. Tap the camera button; the in-app camera opens; the user takes a photo. The current location is captured at that moment.
2. The cat is lifted out of the photo and shown as a sticker (white outline), with a small "pop" animation.
3. If the cutout is wrong or no subject is found: **Retake**, or **Use whole photo** (keep the uncut photo as the sticker image).
4. The user chooses:
   - **New cat**: optional name (blank = "Unnamed") and optional note, then Save.
   - **Seen before**: a row of existing cats' cover stickers, sorted by how close their sightings are to the current location (nearest first). Tap one to add this as a sighting of that cat.
5. Return to the collection, with the new or updated cat at the top.

### Collection (Cats tab)
- A grid of cats, each showing its cover sticker and name, sorted by most recent sighting.

### Cat profile
- Cover sticker (defaults to the first sighting's sticker; the user can choose a different sighting's sticker as the cover).
- Name and notes (editable).
- "Seen N times · last seen X ago".
- A mini map with pins for this cat's sightings.
- A list of sightings (thumbnail, date, place name if available).
- Delete cat (with confirmation; deletes its sightings).

### Sighting detail
- Large sticker, plus the original photo, date and time, and a small map.
- Actions: share or copy the sticker (transparent PNG), move to another cat, delete.

### Map tab
- One pin per sighting, each drawn as that cat's sticker (of that sighting).
- Nearby pins cluster with a count.
- Tap a pin to open the sighting / cat.
- Filter to show a single cat.

## Data model

Designed to map one-to-one onto two Supabase tables later.

**Cat**
- id (UUID)
- name (optional string)
- notes (optional string)
- coverSightingId (optional; falls back to the earliest sighting)
- createdAt

**Sighting**
- id (UUID)
- catId → Cat
- capturedAt (timestamp)
- latitude, longitude (optional, if location was unavailable or denied)
- placeName (optional, from reverse geocoding when online)
- photo (original image file reference)
- sticker (transparent PNG file reference)
- isCutout (bool; false if "use whole photo" was chosen)

UUIDs are used as identifiers from day one so records can be uploaded later without re-keying.

## Technical decisions

- **Platform:** iOS, Swift, SwiftUI. Minimum iOS 17 (needed for Vision's foreground instance mask). Target device: iPhone 16 (ships with iOS 18), so iOS 17+ APIs, including SwiftUI `Map` with custom annotations, are safe to use.
- **Cutout:** Vision `VNGenerateForegroundInstanceMaskRequest`, on-device. White sticker outline drawn around the mask.
- **Persistence:** SwiftData for metadata; images saved as files in the app's Application Support directory (not in the database), referenced by filename. Both are included in the phone's normal iCloud/device backup (not excluded from backup).
- **Location:** CoreLocation "when in use" permission, captured at the moment the shutter is pressed. Reverse geocoding (CLGeocoder) when available; failures are ignored.
- **Map:** MapKit (SwiftUI `Map`) with custom sticker annotations and clustering.
- **Camera:** in-app camera only (no importing from the photo library in v1).
- **Distribution:** install from Xcode to the phone. Free provisioning works but expires after 7 days; the $99/yr Developer account + TestFlight is recommended for ongoing use. Owner's decision, not blocking the build.

## Permissions and edge cases

- Camera denied: the Catch tab explains why and links to Settings.
- Location denied or unavailable: the sighting saves without coordinates; it doesn't appear on the map; "Seen before" falls back to sorting by most recent.
- No subject found by Vision: offer Retake or Use whole photo.
- A cat's last sighting is deleted or moved away (builder's call): a confirmation warns "This is Mochi's only sighting; this will remove Mochi." On confirm, the cat is deleted. A cat always has at least one sighting.
- Multiple subjects found: use all foreground instances combined in v1 (builder may refine).

## Later (not v1)

- Supabase email sign-in (magic link) and upload of Cats, Sightings and images to Supabase tables + Storage, giving backup and cross-device access.
- iMessage sticker pack extension.
- Import from the photo library.

## Left to the builder

- Visual style, colours, typography, app icon, and the exact sticker outline and pop animation.
- Project structure, module layout, testing approach.
- Image compression sizes for stored photos and stickers.
- Exact clustering behaviour on the map.
