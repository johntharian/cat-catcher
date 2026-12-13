# Public Map Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let people share chosen cats on a public map (blurred locations, anonymous identity) and see everyone else's public cats.

**Architecture:** The phone stays the source of truth. A pure `SyncPlanner` compares the local public cats with a local record of what is on the server (`RemoteCatRecord` / `RemoteSightingRecord` SwiftData models). A `SyncEngine` then performs the resulting uploads and deletes against Supabase through a `PublicStore` protocol. Because the server records persist after a local delete, they act as tombstones. Other people's cats are fetched per map rectangle via an RPC and drawn as ringed pins in the existing `SightingMapView`.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, MapKit, supabase-swift 2.x (SPM through XcodeGen), Supabase (Postgres + PostGIS, Storage, anonymous Auth).

**Spec:** `docs/superpowers/specs/2026-12-13-public-map-design.md`

## Global Constraints

- iOS 17+, Swift 6 strict concurrency, XcodeGen. `project.yml` is the source of truth. The `.xcodeproj` is generated and gitignored.
- **Never lose local data.** New SwiftData properties must have default values so v1 stores migrate automatically. Network failure never fails a local save. Nothing in this plan deletes local cats or sightings, except the existing user actions.
- **No exact location leaves the phone.** Only `LocationBlur.blurred(_:)` output is uploaded. Uploaded photos have every metadata property stripped. Storage paths contain only `<owner_id>/<sighting_id>/sticker.png|photo.jpg`.
- Notes are never uploaded.
- Private is the default. `Cat.isPublic` is false for v1 cats and new cats unless the person switches it on.
- No visible sign-in: the anonymous session is created on first server need and stored by the SDK (Keychain).
- Display name: 3–20 chars, `[A-Za-z0-9_.]`, unique case-insensitively.
- Copy: "Show on public map", "Caught by @<name>", "Seen around <area>", "Can't reach the public map right now", "Not shared yet. Will retry.", "Delete my public data". Share sheet text: "Anyone using Cat Catcher can see this cat, its photos, and roughly where it was seen."
- Blur grid: cell = 0.0027° latitude. The longitude step is 0.0027° / cos(cell-centre latitude). The output is the cell centre.
- The uploaded photo has a long edge ≤ 1600 px and is JPEG quality 0.85.
- The report reasons are "Not a cat", "Inappropriate", "Shows private information", and "Other". Three distinct reporters hide a cat.
- Supabase URL `https://tbzfnxhtlnaszynvrskd.supabase.co`. The anon key comes from `Config/Supabase.xcconfig` (gitignored; `Config/Supabase.example.xcconfig` is committed) into Info.plist keys `SupabaseURL` / `SupabaseAnonKey`.
- Light testing (user preference): unit tests only where named below, plus a successful build and a simulator check for each task. Test command: `xcodegen generate && xcodebuild test -project CatCatcher.xcodeproj -scheme CatCatcher -destination 'platform=iOS Simulator,id=9B37A4EF-B50F-45B2-ABE6-2A4AF1141DA3'`.
- Look: cream background, orange tint, rounded font, `Theme` colours, as v1.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Existing v1 store opens after the update.** The person's cats are all still there and private. (Task 3: migration test opening a store written with the v1 schema.)
2. **Delete a public cat while offline, then relaunch the app.** The server copy is still removed later. (Task 3: planner test where a remote record exists and its local cat is gone, so the plan contains a delete.)
3. **Move a sighting from a public cat into a private cat.** It disappears from the server. (Task 3: planner test.)
4. **A photo taken with GPS in its EXIF.** The uploaded JPEG has no GPS or EXIF. (Task 2: test.)
5. **Two sightings metres apart, and a sighting right on a cell edge.** Both land on one deterministic public spot within about 300 m of the truth. (Task 2: tests.)

---

### Task 1: Supabase backend, SDK and client

**Files:**
- Create: `supabase/migrations/0001_public_map.sql`
- Create: `docs/supabase-setup.md`
- Create: `Config/Supabase.example.xcconfig`; gitignore `Config/Supabase.xcconfig`
- Modify: `project.yml` (supabase-swift package `https://github.com/supabase/supabase-swift` from `2.0.0`, product `Supabase`; configFiles for Debug and Release → `Config/Supabase.xcconfig`; `INFOPLIST_KEY`-style or `info` entries `SupabaseURL = $(SUPABASE_URL)`, `SupabaseAnonKey = $(SUPABASE_ANON_KEY)`; location usage string adds "Cats you share appear only roughly, never at the exact spot.")
- Create: `CatCatcher/Public/PublicBackend.swift`

**Interfaces:**
- Produces: `@MainActor final class PublicBackend` with `static let shared`, `let client: SupabaseClient`, `func ensureSession() async throws -> UUID` (signs in anonymously if there's no session, returns the user id), `var currentUserID: UUID?`. If the config keys are missing, `shared` is nil-safe: `PublicBackend.isConfigured == false` and the public features hide themselves.

**SQL must define** (with RLS on for every table):
- `profiles(id uuid pk references auth.users on delete cascade, display_name text not null, banned bool default false, created_at timestamptz default now())`, unique index on `lower(display_name)`, check matching the display-name rule. Every authenticated session reads. The owner inserts and updates their own row; `banned` can't be changed by the client (column grant or trigger).
- `public_cats(owner_id uuid references profiles on delete cascade, id uuid, name text, cover_sighting_id uuid, hidden bool default false, created_at, updated_at, primary key(owner_id, id))`. Read: not hidden and owner not banned, or owner = `auth.uid()`. The owner writes everything, but not `hidden`.
- `public_sightings(owner_id, id, cat_id, captured_at timestamptz, location geography(Point,4326) null, area_name text null, sticker_path text, photo_path text, primary key(owner_id,id), foreign key (owner_id, cat_id) references public_cats on delete cascade)`. Reads follow the parent cat. The owner writes.
- `reports(id bigserial, reporter_id uuid default auth.uid(), owner_id, cat_id, reason text check in the four reasons, created_at, unique(reporter_id, owner_id, cat_id))`. Insert only, never readable through the API. An after-insert trigger sets `public_cats.hidden = true` when distinct reporters ≥ 3.
- `blocks(blocker_id uuid default auth.uid(), blocked_id uuid, primary key both)`. Owner-only.
- `public_sightings_in_rect(min_lat, min_lon, max_lat, max_lon, max_count int default 300)`, security invoker, returning `sighting_id, cat_id, owner_id, lat, lon, captured_at, area_name, sticker_path, cat_name, display_name`. It excludes the caller's own rows, blocked owners, hidden cats, and banned owners, and orders newest first with a limit.
- `delete_my_data()` security definer: deletes the caller's rows (cascade from profiles) and the `auth.users` row. Storage files are removed by the client first (Task 6).
- Storage bucket `cat-images`, public read. Insert, update, and delete only when `(storage.foldername(name))[1] = auth.uid()::text`.

**docs/supabase-setup.md** gives the user's steps: run the SQL in the SQL editor, turn on Authentication → Anonymous sign-ins, copy the anon key into `Config/Supabase.xcconfig`, and create a Database Webhook on `reports` insert → `https://ntfy.sh/<secret-topic>` with the ntfy app subscribed. It also covers how to unhide a cat, ban a user, and that a free project pauses after a week idle and how to restore it.

- [ ] **Step 1:** Write the SQL, the setup doc, the config files, and the `project.yml` changes.
- [ ] **Step 2:** Implement `PublicBackend`.
- [ ] **Step 3:** Run the test command. Expected: build succeeds, all existing tests pass. If `Config/Supabase.xcconfig` is missing, the example's empty values must still build.
- [ ] **Step 4:** Commit `feat: supabase backend schema and client`.

### Task 2: Location blur and upload image prep

**Files:**
- Create: `CatCatcher/Public/LocationBlur.swift`, `CatCatcher/Public/UploadImages.swift`
- Test: `CatCatcherTests/LocationBlurTests.swift`, `CatCatcherTests/UploadImagesTests.swift`

**Interfaces:**
- Produces: `enum LocationBlur { static func blurred(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D }` (the grid in Global Constraints; row = floor(lat/0.0027); centre lat = (row+0.5)·0.0027; lon step uses cos(centre lat), floored at 0.01; col = floor(lon/step); centre lon = (col+0.5)·step).
- Produces: `enum UploadImages { static func photoJPEG(from fileURL: URL) throws -> Data; static func stickerPNG(from fileURL: URL) throws -> Data }`. The photo is downscaled to ≤1600 px long edge with JPEG 0.85 and no metadata. The sticker PNG is re-encoded with no metadata.
- Produces: `func publicAreaName(for blurred: CLLocationCoordinate2D) async -> String?`, which reverse-geocodes the cell centre: `subLocality`, else `locality`. Reuse `PlaceNamer`'s geocoding path.

- [ ] **Step 1: Write tests**
  - `sameCellSameSpot`: (12.97160, 77.59460) and (12.97170, 77.59470) blur to identical coordinates.
  - `withinCell`: for 5 sample points worldwide (including lat 60 and lat −33), the distance from input to output is < 300 m.
  - `deterministic`: blurring the output again returns the same output.
  - `photoHasNoMetadata`: write a JPEG with a GPS dictionary and EXIF to a temp file. In the `photoJPEG` output, `CGImageSourceCopyPropertiesAtIndex` has no `kCGImagePropertyGPSDictionary` and no `kCGImagePropertyExifDictionary`, and its long edge is ≤ 1600 when the input was 3000×2000.
- [ ] **Step 2:** Run them and confirm they fail. **Step 3:** Implement. **Step 4:** Run the test command and confirm everything passes. **Step 5:** Commit `feat: blur public locations and strip upload metadata`.

### Task 3: Public flag, server records, sync planner and engine

**Files:**
- Modify: `CatCatcher/Model/Cat.swift` (add `var isPublic: Bool = false` — default value in the declaration)
- Create: `CatCatcher/Model/RemoteRecords.swift`
- Modify: `CatCatcher/App/CatCatcherApp.swift` (container includes the new models; start `SyncEngine`)
- Create: `CatCatcher/Public/SyncPlanner.swift`, `CatCatcher/Public/SyncEngine.swift`, `CatCatcher/Public/PublicStore.swift`, `CatCatcher/Public/SupabasePublicStore.swift`
- Test: `CatCatcherTests/SyncPlannerTests.swift`, `CatCatcherTests/MigrationTests.swift`

**Interfaces:**
- Produces: `@Model final class RemoteCatRecord { @Attribute(.unique) var catID: UUID; var ownerID: UUID; var name: String; var coverSightingID: UUID? }` and `@Model final class RemoteSightingRecord { @Attribute(.unique) var sightingID: UUID; var catID: UUID; var ownerID: UUID }`. These say what is on the server right now.
- Produces: value types `LocalPublicCat { id, name: String, coverSightingID: UUID?, sightings: [LocalPublicSighting] }` and `LocalPublicSighting { id, catID, capturedAt, coordinate: CLLocationCoordinate2D?, photoFilename, stickerFilename }`. `SyncAction` is an enum: `.upsertCat(LocalPublicCat)`, `.uploadSighting(LocalPublicSighting)`, `.deleteSighting(id: UUID, catID: UUID)`, `.deleteCat(id: UUID)`.
- Produces: `enum SyncPlanner { static func plan(local: [LocalPublicCat], remoteCats: [RemoteCatSnapshot], remoteSightings: [RemoteSightingSnapshot], ownerID: UUID) -> [SyncAction] }`. Ordering: cat upserts → sighting uploads → sighting deletes → cat deletes. A sighting whose `catID` changed is a delete plus an upload. Records with a different `ownerID` are dropped, never deleted remotely.
- Produces: `protocol PublicStore: Sendable` with `upsertProfile(displayName:)`, `upsertCat`, `uploadSighting(_:blurred:areaName:photo:sticker:)`, `deleteSighting`, `deleteCat` (which also removes storage files), `fetchInRect`, `fetchCat(ownerID:catID:)`, `report`, `block`, `unblock`, `blockedUsers`, `deleteMyData`, and `displayNameAvailable`. Later tasks add calls as needed; `SupabasePublicStore` implements it.
- Produces: `@MainActor final class SyncEngine` with `static let shared`, `func kick()` (debounced 1 s; runs one plan at a time; never throws to callers), `@Published`/`@Observable var status: [UUID: CatSyncStatus]` (`.synced`, `.pending`, `.failed`), and `var isReachable: Bool`. After each successful action it updates the `Remote*Record`s. It kicks on `ModelContext.didSave`, on scene `.active`, and on public toggles.

- [ ] **Step 1: Write tests**
  - `MigrationTests.v1StoreOpens`: create a store with a v1-only schema (`Schema([V1Cat, V1Sighting])` defined in the test, or a VersionedSchema) containing one cat. Reopen it with the app schema. The cat exists and `isPublic == false`. If inline v1 schema types prove impractical, add a `VersionedSchema` + `SchemaMigrationPlan` (lightweight stage) to the app and test through it.
  - `SyncPlanner`: new public cat → upsertCat + uploadSighting for each; unchanged → []; rename → upsertCat; local cat deleted (remote record exists) → deleteCat; cat made private → deleteCat; sighting moved public→private → deleteSighting; sighting moved private→public cat → uploadSighting; record from another owner → no action.
- [ ] **Step 2:** Run them and confirm they fail. **Step 3:** Implement the models, planner, store, and engine. **Step 4:** Run the test command and confirm everything passes. **Step 5:** Commit `feat: sync public cats to supabase`.

### Task 4: Sharing UI

**Files:**
- Create: `CatCatcher/Features/Public/ShareConfirmSheet.swift`, `DisplayNameSetupView.swift`, `CommunityRulesView.swift`, `PublicToggle.swift`
- Modify: `CatCatcher/Features/Catch/AssignCatView.swift`, `CatchFlowModel.swift` (`var makePublic = false`, applied to the new or existing cat on save), `CatCatcher/Features/Cats/CatProfileView.swift`

**Interfaces:**
- Consumes: `SyncEngine.shared.kick()`, `status`, `PublicStore.upsertProfile`, `displayNameAvailable`, `LocationBlur`.
- Produces: `PublicToggle(cat:)` and its catch-flow variant. Turning it on runs this gate: rules accepted (`@AppStorage("acceptedCommunityRules")`) → display name set (`@AppStorage("publicDisplayName")` plus the server profile) → `ShareConfirmSheet`, which shows the cat's stickers, a small map with a ~300 m circle at the blurred spot of the latest located sighting, and the spec's text with Share/Cancel. Only Share sets `isPublic = true`. Turning it off asks "Remove from public map?" and then sets false. The profile shows the sync status line. The toggle is hidden entirely when `PublicBackend.isConfigured` is false.

- [ ] **Step 1:** Implement. **Step 2:** Build and run in the simulator: make the sample cat public through the whole gate, and check that the rows appear in the Supabase tables if the config is present. **Step 3:** Commit `feat: share a cat on the public map`.

### Task 5: Public layer on the map, read-only cat, report and block

**Files:**
- Create: `CatCatcher/Public/PublicMapFeed.swift`, `CatCatcher/Features/Public/PublicCatView.swift`, `RemoteStickerImage.swift`
- Modify: `CatCatcher/Features/Map/MapPins.swift` (add `isOthers: Bool` and `remoteStickerURL: URL?` to `MapPin`, defaults false/nil), `SightingMapView.swift` (report visible rect changes through `onRegionChange: (MKMapRect) -> Void`; ringed pins for `isOthers`; select callback carries the pin), `StickerAnnotationView.swift`, `MapTabView.swift`, `ClusterChooserSheet.swift`

**Interfaces:**
- Consumes: `PublicStore.fetchInRect`, `fetchCat`, `report`, `block`.
- Produces: `@MainActor @Observable final class PublicMapFeed { var pins: [MapPin]; var unreachable: Bool; func regionChanged(_ rect: MKMapRect) }`, debounced 0.5 s, cancelling in-flight fetches, and keeping the last pins on failure. Own cats always come from local `mapPins`; the feed excludes the caller server-side. The filter menu's one-cat filter hides others' pins.
- Produces: `PublicCatView(ownerID:catID:)` showing the cover sticker, name, "Caught by @name", a sticker grid, and per-sighting photo, date, and "Seen around <area>". Its "…" menu has Report (the four reasons, confirmation "Thanks — we'll take a look.") and Block @name (confirm, then pop and refresh the feed). Tapping an others' pin or a chooser row opens it.
- Remote images load through a small URL-keyed `NSCache` loader.
- [ ] **Step 1:** Implement. **Step 2:** Build. Then in the simulator, insert a test row as a second anonymous user (or by SQL in the dashboard), confirm the ringed pin, open it, report, block, and see the pin vanish. Turn off the network and see the "Can't reach the public map right now" note while own pins remain. **Step 3:** Commit `feat: see everyone's public cats on the map`.

### Task 6: Settings screen and delete my public data

**Files:**
- Create: `CatCatcher/Features/Public/SettingsView.swift`
- Modify: `CatCatcher/Features/Cats/CatGridView.swift` (gear toolbar button, shown only when `PublicBackend.isConfigured`)

**Interfaces:**
- Consumes: `PublicStore.upsertProfile`, `displayNameAvailable`, `blockedUsers`, `unblock`, `deleteMyData`.
- Produces: the Settings screen. It edits the display name (same validation), lists blocked people with Unblock, and has "Delete my public data" with a destructive confirmation. Deleting removes the storage files under `<owner_id>/`, calls `delete_my_data()`, sets every local `isPublic = false`, deletes all `Remote*Record`s, clears the display name and rules flags, and signs out the anonymous session. Local cats are untouched. The screen also has a one-line note: "Deleting the app also loses your public cats' link to this phone."
- [ ] **Step 1:** Implement. **Step 2:** In the simulator, delete data and confirm the tables are empty for that user and all local cats are still present. **Step 3:** Commit `feat: settings with delete my public data`.

### Task 7: Release check

**Files:**
- Modify: `README.md` (public map section and a pointer to `docs/supabase-setup.md`), `docs/device-checklist.md` (public map checks: share, see on a second device, blur looks ~300 m off, offline, delete my data)

- [ ] **Step 1:** Run the test command. Expected: TEST SUCCEEDED, with zero new warnings.
- [ ] **Step 2:** Do a Release build for a generic iOS device: `xcodebuild -project CatCatcher.xcodeproj -scheme CatCatcher -configuration Release -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO`. Expected: BUILD SUCCEEDED.
- [ ] **Step 3:** Commit `docs: public map setup and device checks`.
