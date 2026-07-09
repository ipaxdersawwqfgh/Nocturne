import AppKit
import Combine

/// Comportamiento de Nocturne para una app concreta.
struct AppProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var bundleID: String
    var name: String
    /// Limpieza a usar cuando dictas EN esa app («off» = verbatim, texto literal).
    var cleanup: SettingsStore.CleanupMode
}

/// Perfiles por app: al dictar, se busca la app en primer plano por bundle ID y,
/// si tiene perfil, su modo de limpieza manda sobre el ajuste global. Típico:
/// verbatim en editores de código/terminal, limpieza IA en email y chat.
@MainActor
final class AppProfileStore: ObservableObject {
    static let shared = AppProfileStore()

    @Published var profiles: [AppProfile] {
        didSet { persist() }
    }

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Nocturne/app_profiles.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AppProfile].self, from: data) {
            profiles = decoded
        } else {
            profiles = []
        }
    }

    func profile(forBundleID bundleID: String?) -> AppProfile? {
        guard let bundleID else { return nil }
        return profiles.first { $0.bundleID == bundleID }
    }

    /// Añade (o enfoca) una app elegida en /Applications.
    func add(appAt url: URL) {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
        guard !profiles.contains(where: { $0.bundleID == bundleID }) else { return }
        let name = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle.infoDictionary?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        profiles.append(AppProfile(bundleID: bundleID, name: name, cleanup: .off))
    }

    func delete(_ profile: AppProfile) {
        profiles.removeAll { $0.id == profile.id }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(profiles)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Los perfiles no deben tumbar nada; fallo silencioso.
        }
    }
}
