# Cat Catcher — Public Map Design

Date: 2026-12-13
Builds on: `2026-12-11-cat-catcher-design.md` (v1, shipped)

## Intent

Today every cat lives only on the phone. This change lets people see each other's cats.
You open the map and see cats caught by anyone, not just your own. Tap a pin to see that
cat's stickers and photos. When you catch a cat, you can choose to put it on the public
map for others to see.

The app keeps working fully private and offline for anyone who never shares or goes
online. Sharing is opt-in, one cat at a time. There is no visible sign-in.

## Goals

- A public map that shows everyone's public cats together with your own.
- Tapping someone else's cat opens a read-only view of its stickers and photos, its name,
  and the username of the person who caught it.
- Any cat can be made public or private, both while catching and later from its profile.
- No sign-in screen. The phone gets an invisible anonymous identity the first time it
  talks to the server.
- Public pins never reveal an exact spot.
- Safety features Apple requires for apps where strangers post content: report, block,
  and account deletion.
- Distribution to friends through TestFlight, with the option of the App Store later
  without rework.

## Non-goals (for now)

- Shared cats, where several people add photos to one cat. Each cat belongs to the person
  who caught it, and two people catching the same cat make two separate pins.
- Likes, comments, following, notifications.
- A web or Android version. The backend choice keeps that door open.
- Cross-device sync or backup of private cats.

## Anti-goals (a failure even if it works)

- **Losing anyone's existing cats.** The v1 data on the phone must migrate untouched.
  Being offline, a failed upload, or deleting your public data never deletes local cats.
- **Leaking an exact location.** The exact coordinate of a public sighting must never
  leave the phone, whether in a database row, a file path, or image metadata.
- **Anything going public by accident.** Private is the default, and making a cat public
  always shows what will be shared first.
- **Requiring a sign-in or the network to use the app.** Catching, the collection, and the
  private map work exactly as in v1 offline.

## Decisions made with the user

- Anyone's cats can appear on the map, not just friends.
- Separate pins per person. No merging cats across people.
- Public locations are blurred, not exact. "Better to not show exact loc."
- Backend: Supabase.
- No sign-in: anonymous identity per phone (the user picked this over email codes and
  Sign in with Apple, to avoid email setup and friction). Sign in with Apple can be linked
  to the same identity later without losing anything.

## Approaches considered

1. **Supabase (chosen).** Anonymous sign-in, Postgres with PostGIS for "cats in this map
   area" queries, Storage for images, and row-level security enforcing the rules on the
   server. The free tier is enough at this scale. It keeps a future web or Android version
   possible, and anonymous sign-in needs no email setup. The cost is a
   third-party service to set up.
2. **Apple CloudKit public database.** Apple ID sign-in, free, with native location
   queries. Rejected: it only works on Apple devices, and report, block, and moderation are
   clunkier to build.
3. **Firebase.** Similar to Supabase, but its database has no proper geographic area
   query, so "cats near here" needs geohash workarounds. Nothing here is better than
   Supabase for this app.

## How it works

### Identity

- Uses Supabase **anonymous sign-in**. The app creates an anonymous session silently the
  first time it needs the server (opening the public map layer or sharing a cat) and keeps
  it in the Keychain. There are no sign-in screens, emails, or passwords.
- The first time the person shares a cat, they pick a **display name**: 3–20 characters,
  letters, digits, `_` and `.`, unique case-insensitively. Others see "Caught by
  @name".
- **Known limit, accepted by the user:** deleting the app loses the identity. Public cats
  then stay on the map and can't be edited or removed from the phone. (Deleting the app
  already wipes local cats, and the README already says never to delete it.) The
  developer can remove them from the dashboard on request.
- Server rows are keyed by (`owner_id`, local UUID), never by the local UUID alone.
  *(Builder's call.)*
- A small **Settings** screen, reached from a gear icon in the Cats tab toolbar, shows
  the display name (editable), the blocked list with unblock, and **Delete my public
  data** (Apple's account-deletion rule). That removes the profile, public cats,
  sightings, reports filed, blocks, storage files, and the anonymous user. Local cats stay
  and become private.
- Later upgrade path, not in this build: link Sign in with Apple to the anonymous user so
  public cats survive a new phone.

### What gets shared

- A public cat uploads: its name (or "Unnamed"), the cover choice, and for each sighting
  the sticker PNG, the photo downscaled to 1600 px on the long edge as JPEG with all
  metadata stripped (no EXIF or GPS), the capture time, the **blurred** location, and an
  area name.
- Notes are **never** uploaded. They are personal.
- Sightings without a location are still shared in the cat's profile, but have no pin.

### Location blurring

- This happens on the phone, before anything is uploaded.
- The world is divided into a grid of cells about 300 m across. Latitude is snapped to
  steps of 0.0027°. Longitude is snapped to steps of 0.0027° / cos(latitude of the cell's
  row). The public location is the **centre of the cell**. So every sighting in the same
  cell lands on the same public spot, and nobody can average many sightings to find the
  real spot.
- The **area name** comes from reverse-geocoding the cell centre (not the real spot):
  neighbourhood (`subLocality`), else city (`locality`), else nothing. It is shown as
  "Seen around <area>".
- Your own map and profile keep using the exact local coordinates, as in v1.

### Making a cat public

- **Default is private.** v1 cats migrate as private.
- **While catching:** the Assign step gets a "Show on public map" switch, off by default.
  When offline, the choice is remembered and the upload is queued.
- **Later:** the cat profile gets the same switch.
- **Confirmation:** turning the switch on shows a sheet before anything uploads: the
  cat's stickers, a small map with the **blurred** area that strangers will see (the cell,
  not a pin on the exact spot), and the text "Anyone using Cat Catcher can see this cat,
  its photos, and roughly where it was seen." Buttons: Share and Cancel.
- Once a cat is public, **all its sightings** are public, including new ones added later.
- Turning the switch **off** removes the cat, its sightings, and its files from the server.
- The profile shows a small status while uploading and a retry message if an upload
  failed ("Not shared yet. Will retry.").

### Keeping the server in step (sync)

- The phone stays the source of truth. The server holds a copy of public cats only.
- Every local change to a public cat is mirrored to the server: add sighting, delete
  sighting, move a sighting between cats, rename, change cover, delete cat, and toggle
  public or private.
- Moving a sighting is ownership-correct. Moving it into a private cat removes it from the
  server. Moving it into a public cat uploads it there.
- Changes made while offline or that fail are retried when the app comes to the
  foreground and after each local change. This needs a durable record of pending work, so
  a pending deletion survives an app restart even though the local record is already gone.
- Local saves never wait on the network and never fail because of it.

### The public map

- The Map tab shows your own cats (exact, local, as v1) plus other people's
  public cats, fetched for the visible map area. Your own public cats come from local data
  and are filtered out of server results, so they never show twice.
- Other people's pins use the same sticker pins and grouping as v1, with a thin **white
  ring** so they read differently from your own.
- There is one pin per public sighting at its blurred spot. Grouping (v1 clustering) takes
  care of several sightings in one cell.
- When offline or the server is unreachable, the map shows your cats only, as v1, with a
  small "Can't reach the public map right now" note.
- Results exclude cats from blocked users and cats hidden by moderation. The query is
  capped so a zoomed-out view stays fast. The builder picks the cap, about 300 pins, and
  the behaviour when zoomed far out.

### Someone else's cat

- Tapping another person's pin opens a **read-only cat view**: the cover sticker, the cat
  name, "Caught by @name", a grid of its stickers, and for each sighting its photo,
  date, and "Seen around <area>". There is no exact location and no editing.
- A "…" menu offers **Report cat** (reasons: Not a cat, Inappropriate, Shows private
  information, Other) and **Block @name** (hides all their cats for you, immediately
  and permanently, until unblocked in Settings).

### Terms

- Before the first share, a one-time **terms screen** asks the person to agree to
  community rules: only cats, nothing offensive, no private information, and
  rule-breakers get removed. Apple requires this for apps where strangers post content.
  The builder drafts short plain text. *(Builder's call.)*

### Moderation

- Reports go into a `reports` table. The owner (the developer) reviews them in the
  Supabase dashboard and can hide a cat or ban a user there.
- Automatic safety net: a cat with reports from 3 different people is hidden from
  everyone except its owner until reviewed.
- Each new report sends the developer a push notification through a database webhook
  to a free notifier such as ntfy.sh, so reports can be handled within 24 hours as Apple
  expects. This avoids any email setup. *(Builder's call.)*
- An admin web UI is out of scope. The dashboard is enough at this scale.

## Server (Supabase)

Tables (all with row-level security on):

- `profiles`: `id` (= auth user id), `display_name` (unique, case-insensitive), `created_at`,
  `banned` (bool). Every session can read. Only the owner can insert or update their
  own row, and not `banned`.
- `public_cats`: `id` (the local cat UUID), `owner_id`, `name`, `cover_sighting_id`,
  `hidden` (bool, set by moderation or the report threshold), `created_at`, `updated_at`.
  Any session reads rows that are not hidden and whose owner is not banned. The owner
  also reads their own hidden rows. Only the owner inserts, updates, and deletes.
- `public_sightings`: `id` (the local sighting UUID), `cat_id`, `owner_id`, `captured_at`,
  `location` (PostGIS `geography(Point)`, already blurred, nullable), `area_name`,
  `sticker_path`, `photo_path`. Visibility follows the parent cat. Only the owner writes.
- `reports`: `id`, `reporter_id`, `cat_id`, `reason`, `created_at`. Sessions
  insert their own. Nobody reads them through the API, only the dashboard. Unique on
  (`reporter_id`, `cat_id`).
- `blocks`: `blocker_id`, `blocked_id`. Owner-only read and write.

Storage: a public-read bucket `cat-images` with paths `<owner_id>/<sighting_id>/sticker.png`
and `.../photo.jpg`. Only the owner can write under their own `<owner_id>/` prefix. Paths
contain no location.

A query function returns the public sightings inside a map rectangle, with the cat name,
display name, and sticker path, excluding the caller's blocks, hidden cats, and banned owners.
A delete-my-data function removes all of a user's rows, files, and anonymous auth user.

Setup is done by the developer (the user) once in the Supabase dashboard, including
turning on anonymous sign-ins. Project URL: `https://tbzfnxhtlnaszynvrskd.supabase.co`. The plan must
include the SQL migration file, checked into the repo, and step-by-step setup notes. The
Supabase URL and anon key go into build settings. They are not secret, but they are kept
out of source files.

## App changes in brief

- SwiftData: `Cat` gains `isPublic` (default false) plus any sync-state fields. This
  requires a lightweight migration with defaults only, which must keep v1 data. A new
  model for pending remote work.
- Supabase Swift SDK added through Swift Package Manager in `project.yml`.
- New: anonymous session, display-name setup, Settings screen, share confirmation sheet, sync
  engine, public-map data source, read-only cat view, report and block.
- Changed: Assign step (switch), cat profile (switch and status), map (public layer,
  ringed pins, banner), `CatRepository` mutations notify sync.
- `NSLocationWhenInUseUsageDescription` updated to mention blurred public pins.

## Hosting notes

- Free tier. Free Supabase projects pause after about a week with no activity. Normal use
  keeps the project awake. If it pauses, the developer restores it from the dashboard. The
  app treats the server being unreachable like being offline: local features are
  unaffected, and the public layer shows "Can't reach the public map right now".
  *(Builder's call.)*
- App Store review needs a demo login. That is deferred until an App Store submission and
  doesn't affect TestFlight. *(Builder's call.)*

## Constraints

- iOS 17+, Swift 6 strict concurrency, SwiftUI, SwiftData, XcodeGen, as in v1.
- Testing stays light (the user's preference): build plus simulator checks. Unit tests
  only for the blurring math and the sync decisions, where a bug would leak a location or
  lose data.
- TestFlight requires the paid Apple Developer Program ($99/yr). The user must join it
  before sharing beyond their own phones. Development against the simulator and their own
  device doesn't need it.

## Left to the builder

- Sync engine internals, retry and backoff, and how pending work is modeled.
- Map fetch debouncing and the zoomed-out cap and behaviour.
- Exact screen layouts, within the v1 look (cream background, orange tint, sticker style).
- Image caching for remote stickers.
- Error copy beyond what's stated here.
