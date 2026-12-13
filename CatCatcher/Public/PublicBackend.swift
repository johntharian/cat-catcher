import Foundation
import Supabase

/// The connection to the public map server (Supabase).
///
/// `shared` is nil when the build has no Supabase URL or anon key (for example a fresh
/// clone without `Config/Supabase.xcconfig`). Public features check `isConfigured` and
/// hide themselves; nothing local depends on this.
@MainActor
final class PublicBackend {
    static let shared: PublicBackend? = PublicBackend(bundle: .main)
    static var isConfigured: Bool { shared != nil }

    let client: SupabaseClient

    init?(bundle: Bundle) {
        guard
            let urlString = bundle.object(forInfoDictionaryKey: "SupabaseURL") as? String,
            let key = bundle.object(forInfoDictionaryKey: "SupabaseAnonKey") as? String,
            !key.trimmingCharacters(in: .whitespaces).isEmpty,
            let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)),
            url.scheme == "https", url.host() != nil
        else { return nil }
        client = SupabaseClient(supabaseURL: url, supabaseKey: key)
    }

    /// The signed-in user's id, if the SDK has a stored session (kept in the Keychain).
    var currentUserID: UUID? { client.auth.currentUser?.id }

    /// Returns the user id, signing in anonymously first if there is no stored session.
    /// An existing session is refreshed if needed; a refresh failure is thrown, not
    /// replaced by a new anonymous user, so a network blip never changes who the person is.
    func ensureSession() async throws -> UUID {
        if client.auth.currentSession != nil {
            return try await client.auth.session.user.id
        }
        return try await client.auth.signInAnonymously().user.id
    }
}
