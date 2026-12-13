import CoreLocation
import Foundation
import Supabase

/// `PublicStore` backed by the Supabase project (see supabase/migrations/0001_public_map.sql).
///
/// Server rules this follows:
/// - `profiles.banned` is not readable: profile reads name their columns, writes return nothing.
/// - `reports` is not readable: inserts return nothing.
/// - Storage paths are exactly `<owner_id>/<sighting_id>/sticker.png|photo.jpg`, with explicit content types.
struct SupabasePublicStore: PublicStore {
    private static let bucket = "cat-images"

    private let backend: PublicBackend
    private let client: SupabaseClient

    @MainActor
    init(backend: PublicBackend) {
        self.backend = backend
        self.client = backend.client
    }

    /// The store for this build, or nil when the public map is not configured.
    @MainActor
    static var shared: SupabasePublicStore? {
        PublicBackend.shared.map(SupabasePublicStore.init(backend:))
    }

    // MARK: - Profile

    @discardableResult
    func upsertProfile(displayName: String) async throws -> UUID {
        let owner = try await ownerID()
        do {
            try await client.from("profiles")
                .upsert(ProfileWrite(id: owner, displayName: displayName), onConflict: "id", returning: .minimal)
                .execute()
        } catch let error as PostgrestError where error.code == "23505" {
            throw PublicStoreError.displayNameTaken
        }
        return owner
    }

    func displayNameAvailable(_ displayName: String) async throws -> Bool {
        let owner = try await ownerID()
        // `ilike` treats `_` as a wildcard, so it can over-match; the exact check is done here.
        let rows: [ProfileRead] = try await client.from("profiles")
            .select("id,display_name")
            .ilike("display_name", pattern: displayName)
            .limit(50)
            .execute()
            .value
        let wanted = displayName.lowercased()
        return !rows.contains { $0.id != owner && $0.displayName.lowercased() == wanted }
    }

    // MARK: - Own cats

    func upsertCat(_ cat: LocalPublicCat) async throws {
        let owner = try await ownerID()
        let trimmed = cat.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let row = CatWrite(
            ownerID: owner, id: cat.id, name: trimmed.isEmpty ? nil : trimmed,
            coverSightingID: cat.coverSightingID
        )
        try await client.from("public_cats")
            .upsert(row, onConflict: "owner_id,id", returning: .minimal)
            .execute()
    }

    func uploadSighting(
        _ sighting: LocalPublicSighting, blurred: CLLocationCoordinate2D?, areaName: String?,
        photo: Data, sticker: Data
    ) async throws {
        let owner = try await ownerID()
        let paths = Self.paths(owner: owner, sighting: sighting.id)
        let files = client.storage.from(Self.bucket)
        try await files.upload(
            paths.sticker, data: sticker, options: FileOptions(contentType: "image/png", upsert: true)
        )
        try await files.upload(
            paths.photo, data: photo, options: FileOptions(contentType: "image/jpeg", upsert: true)
        )
        let row = SightingWrite(
            ownerID: owner, id: sighting.id, catID: sighting.catID, capturedAt: sighting.capturedAt,
            location: blurred.map(Self.ewkt), areaName: areaName,
            stickerPath: paths.sticker, photoPath: paths.photo
        )
        try await client.from("public_sightings")
            .upsert(row, onConflict: "owner_id,id", returning: .minimal)
            .execute()
    }

    func deleteSighting(id: UUID, catID: UUID) async throws {
        let owner = try await ownerID()
        // Only if it is still under `catID`: a sighting moved to another public cat was already
        // re-uploaded under the same id and its files are in use.
        let existing: [IDRow] = try await client.from("public_sightings")
            .select("id")
            .eq("owner_id", value: owner)
            .eq("id", value: id)
            .eq("cat_id", value: catID)
            .execute()
            .value
        guard !existing.isEmpty else { return }
        // Files first: if removing them fails, the row stays and the next sync retries both.
        try await removeFiles(owner: owner, sightings: [id])
        try await client.from("public_sightings")
            .delete(returning: .minimal)
            .eq("owner_id", value: owner)
            .eq("id", value: id)
            .eq("cat_id", value: catID)
            .execute()
    }

    func deleteCat(id: UUID) async throws {
        let owner = try await ownerID()
        let sightings: [IDRow] = try await client.from("public_sightings")
            .select("id")
            .eq("owner_id", value: owner)
            .eq("cat_id", value: id)
            .execute()
            .value
        try await removeFiles(owner: owner, sightings: sightings.map(\.id))
        // Sightings go with the cat (foreign key cascade).
        try await client.from("public_cats")
            .delete(returning: .minimal)
            .eq("owner_id", value: owner)
            .eq("id", value: id)
            .execute()
    }

    // MARK: - Other people's cats

    func fetchInRect(_ rect: GeoRect) async throws -> [PublicSightingRow] {
        _ = try await ownerID()
        let parts: [GeoRect]
        if rect.crossesAntimeridian {
            parts = [
                GeoRect(minLatitude: rect.minLatitude, minLongitude: rect.minLongitude,
                        maxLatitude: rect.maxLatitude, maxLongitude: 180),
                GeoRect(minLatitude: rect.minLatitude, minLongitude: -180,
                        maxLatitude: rect.maxLatitude, maxLongitude: rect.maxLongitude),
            ]
        } else {
            parts = [rect]
        }
        var rows: [UUID: PublicSightingRow] = [:]
        for part in parts {
            let params = RectParams(
                minLat: part.minLatitude, minLon: part.minLongitude,
                maxLat: part.maxLatitude, maxLon: part.maxLongitude, maxCount: 300
            )
            let result: [RectRow] = try await client.rpc("public_sightings_in_rect", params: params)
                .execute()
                .value
            for row in result {
                rows[row.sightingID] = PublicSightingRow(
                    sightingID: row.sightingID, catID: row.catID, ownerID: row.ownerID,
                    coordinate: CLLocationCoordinate2D(latitude: row.lat, longitude: row.lon),
                    capturedAt: row.capturedAt, areaName: row.areaName,
                    stickerURL: publicURL(row.stickerPath), catName: row.catName,
                    displayName: row.displayName
                )
            }
        }
        return rows.values.sorted { $0.capturedAt > $1.capturedAt }
    }

    func fetchCat(ownerID catOwner: UUID, catID: UUID) async throws -> PublicCatDetail? {
        _ = try await ownerID()
        let cats: [CatRead] = try await client.from("public_cats")
            .select("id,owner_id,name,cover_sighting_id")
            .eq("owner_id", value: catOwner)
            .eq("id", value: catID)
            .limit(1)
            .execute()
            .value
        guard let cat = cats.first else { return nil }
        let sightings: [SightingRead] = try await client.from("public_sightings")
            .select("id,captured_at,area_name,sticker_path,photo_path")
            .eq("owner_id", value: catOwner)
            .eq("cat_id", value: catID)
            .order("captured_at", ascending: false)
            .execute()
            .value
        let profiles: [ProfileRead] = try await client.from("profiles")
            .select("id,display_name")
            .eq("id", value: catOwner)
            .limit(1)
            .execute()
            .value
        return PublicCatDetail(
            catID: cat.id, ownerID: cat.ownerID, name: cat.name, displayName: profiles.first?.displayName,
            coverSightingID: cat.coverSightingID,
            sightings: sightings.map {
                PublicSightingDetail(
                    id: $0.id, capturedAt: $0.capturedAt, areaName: $0.areaName,
                    stickerURL: publicURL($0.stickerPath), photoURL: publicURL($0.photoPath)
                )
            }
        )
    }

    func report(ownerID catOwner: UUID, catID: UUID, reason: ReportReason) async throws {
        _ = try await ownerID()
        do {
            try await client.from("reports")
                .insert(ReportWrite(ownerID: catOwner, catID: catID, reason: reason.rawValue), returning: .minimal)
                .execute()
        } catch let error as PostgrestError where error.code == "23505" {
            // Already reported by this person.
        }
    }

    func block(userID: UUID) async throws {
        let owner = try await ownerID()
        try await client.from("blocks")
            .upsert(
                BlockWrite(blockerID: owner, blockedID: userID), onConflict: "blocker_id,blocked_id",
                returning: .minimal, ignoreDuplicates: true
            )
            .execute()
    }

    func unblock(userID: UUID) async throws {
        let owner = try await ownerID()
        try await client.from("blocks")
            .delete(returning: .minimal)
            .eq("blocker_id", value: owner)
            .eq("blocked_id", value: userID)
            .execute()
    }

    func blockedUsers() async throws -> [BlockedUser] {
        let owner = try await ownerID()
        let blocks: [BlockRead] = try await client.from("blocks")
            .select("blocked_id")
            .eq("blocker_id", value: owner)
            .execute()
            .value
        guard !blocks.isEmpty else { return [] }
        let profiles: [ProfileRead] = try await client.from("profiles")
            .select("id,display_name")
            .in("id", values: blocks.map { $0.blockedID.uuidString.lowercased() })
            .execute()
            .value
        let names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        return blocks
            .map { BlockedUser(userID: $0.blockedID, displayName: names[$0.blockedID]) }
            .sorted { ($0.displayName ?? "").localizedCaseInsensitiveCompare($1.displayName ?? "") == .orderedAscending }
    }

    // MARK: - Delete my data

    func deleteMyData() async throws {
        guard await backend.currentUserID != nil else { return }
        let owner = try await ownerID()
        try await removeAllFiles(owner: owner)
        try await client.rpc("delete_my_data").execute()
        try? await client.auth.signOut()
    }

    // MARK: - Helpers

    private func ownerID() async throws -> UUID {
        try await backend.ensureSession()
    }

    /// Storage folder name for a user: `auth.uid()::text`, which is the lowercased UUID.
    private static func folder(_ owner: UUID) -> String {
        owner.uuidString.lowercased()
    }

    private static func paths(owner: UUID, sighting: UUID) -> (sticker: String, photo: String) {
        let base = "\(folder(owner))/\(sighting.uuidString.lowercased())"
        return ("\(base)/sticker.png", "\(base)/photo.jpg")
    }

    /// `SRID=4326;POINT(lon lat)` with the longitude wrapped into [-180, 180] (the blur can step past ±180).
    private static func ewkt(_ c: CLLocationCoordinate2D) -> String {
        let lat = min(max(c.latitude, -90), 90)
        let lon = GeoRect.wrapped(c.longitude)
        return String(format: "SRID=4326;POINT(%.7f %.7f)", lon, lat)
    }

    private func publicURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return try? client.storage.from(Self.bucket).getPublicURL(path: path)
    }

    private func removeFiles(owner: UUID, sightings: [UUID]) async throws {
        let paths = sightings.flatMap { id -> [String] in
            let p = Self.paths(owner: owner, sighting: id)
            return [p.sticker, p.photo]
        }
        let files = client.storage.from(Self.bucket)
        for start in stride(from: 0, to: paths.count, by: 100) {
            try await files.remove(paths: Array(paths[start..<min(start + 100, paths.count)]))
        }
    }

    /// Removes everything under `<owner_id>/`: one folder per sighting.
    private func removeAllFiles(owner: UUID) async throws {
        let files = client.storage.from(Self.bucket)
        let folder = Self.folder(owner)
        let pageSize = 100
        var entries: [FileObject] = []
        var offset = 0
        while true {
            let page = try await files.list(path: folder, options: SearchOptions(limit: pageSize, offset: offset))
            entries += page
            if page.count < pageSize { break }
            offset += pageSize
        }
        let paths = entries.flatMap { entry -> [String] in
            // Folders (one per sighting) have no id; plain files directly under the folder do.
            entry.id == nil
                ? ["\(folder)/\(entry.name)/sticker.png", "\(folder)/\(entry.name)/photo.jpg"]
                : ["\(folder)/\(entry.name)"]
        }
        for start in stride(from: 0, to: paths.count, by: 100) {
            try await files.remove(paths: Array(paths[start..<min(start + 100, paths.count)]))
        }
    }
}

// MARK: - Wire types

private struct ProfileWrite: Encodable {
    let id: UUID
    let displayName: String
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

private struct ProfileRead: Decodable {
    let id: UUID
    let displayName: String
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

private struct CatWrite: Encodable {
    let ownerID: UUID
    let id: UUID
    // Encoded even when nil, so clearing a name or cover clears it on the server.
    let name: String?
    let coverSightingID: UUID?
    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case id, name
        case coverSightingID = "cover_sighting_id"
    }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ownerID, forKey: .ownerID)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(coverSightingID, forKey: .coverSightingID)
    }
}

private struct CatRead: Decodable {
    let id: UUID
    let ownerID: UUID
    let name: String?
    let coverSightingID: UUID?
    enum CodingKeys: String, CodingKey {
        case id, name
        case ownerID = "owner_id"
        case coverSightingID = "cover_sighting_id"
    }
}

private struct SightingWrite: Encodable {
    let ownerID: UUID
    let id: UUID
    let catID: UUID
    let capturedAt: Date
    let location: String?
    let areaName: String?
    let stickerPath: String
    let photoPath: String
    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case id
        case catID = "cat_id"
        case capturedAt = "captured_at"
        case location
        case areaName = "area_name"
        case stickerPath = "sticker_path"
        case photoPath = "photo_path"
    }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ownerID, forKey: .ownerID)
        try c.encode(id, forKey: .id)
        try c.encode(catID, forKey: .catID)
        try c.encode(capturedAt, forKey: .capturedAt)
        try c.encode(location, forKey: .location)
        try c.encode(areaName, forKey: .areaName)
        try c.encode(stickerPath, forKey: .stickerPath)
        try c.encode(photoPath, forKey: .photoPath)
    }
}

private struct SightingRead: Decodable {
    let id: UUID
    let capturedAt: Date
    let areaName: String?
    let stickerPath: String?
    let photoPath: String?
    enum CodingKeys: String, CodingKey {
        case id
        case capturedAt = "captured_at"
        case areaName = "area_name"
        case stickerPath = "sticker_path"
        case photoPath = "photo_path"
    }
}

private struct IDRow: Decodable {
    let id: UUID
}

private struct RectParams: Encodable {
    let minLat: Double
    let minLon: Double
    let maxLat: Double
    let maxLon: Double
    let maxCount: Int
    enum CodingKeys: String, CodingKey {
        case minLat = "min_lat"
        case minLon = "min_lon"
        case maxLat = "max_lat"
        case maxLon = "max_lon"
        case maxCount = "max_count"
    }
}

private struct RectRow: Decodable {
    let sightingID: UUID
    let catID: UUID
    let ownerID: UUID
    let lat: Double
    let lon: Double
    let capturedAt: Date
    let areaName: String?
    let stickerPath: String?
    let catName: String?
    let displayName: String?
    enum CodingKeys: String, CodingKey {
        case sightingID = "sighting_id"
        case catID = "cat_id"
        case ownerID = "owner_id"
        case lat, lon
        case capturedAt = "captured_at"
        case areaName = "area_name"
        case stickerPath = "sticker_path"
        case catName = "cat_name"
        case displayName = "display_name"
    }
}

private struct ReportWrite: Encodable {
    let ownerID: UUID
    let catID: UUID
    let reason: String
    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case catID = "cat_id"
        case reason
    }
}

private struct BlockWrite: Encodable {
    let blockerID: UUID
    let blockedID: UUID
    enum CodingKeys: String, CodingKey {
        case blockerID = "blocker_id"
        case blockedID = "blocked_id"
    }
}

private struct BlockRead: Decodable {
    let blockedID: UUID
    enum CodingKeys: String, CodingKey {
        case blockedID = "blocked_id"
    }
}
