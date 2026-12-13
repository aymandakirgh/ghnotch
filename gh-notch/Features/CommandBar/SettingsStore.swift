import Foundation
import Observation

/// Observable, persisted settings for the AI command bar.
///
/// Endpoint config (non-secret) persists to `UserDefaults`; the API key persists
/// to the injected `SecretStoring` (Keychain in the app, in-memory in tests).
/// Call `save()` after editing to write both.
@Observable
final class SettingsStore {

    /// Shared instance used by the panel and the Settings window so both see the
    /// same configuration.
    static let shared = SettingsStore()

    var endpoint: AIEndpoint
    var apiKey: String
    /// Whether typed commands are remembered across launches (default on).
    var persistHistory: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let secrets: SecretStoring

    private static let endpointKey = "ai.endpoint"
    private static let persistHistoryKey = "ai.persistHistory"

    init(defaults: UserDefaults = .standard, secrets: SecretStoring = KeychainSecretStore()) {
        self.defaults = defaults
        self.secrets = secrets

        if let data = defaults.data(forKey: SettingsStore.endpointKey),
           let decoded = try? JSONDecoder().decode(AIEndpoint.self, from: data) {
            self.endpoint = decoded
        } else {
            self.endpoint = .empty
        }
        self.apiKey = secrets.apiKey
        self.persistHistory = defaults.object(forKey: SettingsStore.persistHistoryKey) as? Bool ?? true
    }

    /// Persist the current endpoint config and API key.
    func save() {
        if let data = try? JSONEncoder().encode(endpoint) {
            defaults.set(data, forKey: SettingsStore.endpointKey)
        }
        secrets.apiKey = apiKey
        savePersistHistory()
    }

    /// Persist only the history toggle, so flipping it never saves a half-edited endpoint.
    /// Turning it off deletes the stored history right away: the user expects their
    /// past commands gone the moment they flip the switch, not after the next query.
    func savePersistHistory() {
        defaults.set(persistHistory, forKey: SettingsStore.persistHistoryKey)
        if !persistHistory {
            defaults.removeObject(forKey: CommandHistoryStore.storageKey)
        }
    }

    /// History store bound to this store's defaults and `persistHistory`.
    func makeHistoryStore() -> CommandHistoryStore {
        CommandHistoryStore(defaults: defaults, persist: persistHistory)
    }

    /// Whether the command bar can dispatch remote queries.
    var canDispatchRemotely: Bool {
        endpoint.isConfigured
    }
}
