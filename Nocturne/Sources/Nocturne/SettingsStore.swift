import Foundation
import Combine
import ServiceManagement

/// Ajustes persistidos en UserDefaults, observables desde SwiftUI (dashboard) y el menú.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private let defaults = UserDefaults.standard

    enum CleanupMode: String, CaseIterable, Codable {
        case off, rules, ai

        var label: String {
            switch self {
            case .off: return L.string("No Cleanup")
            case .rules: return L.string("Rules (filler words)")
            case .ai: return L.string("Local AI")
            }
        }
    }

    enum InsertionMethod: String, CaseIterable {
        case paste  // pasteboard + ⌘V simulado (más fiable)
        case ax     // API de Accesibilidad, con fallback a paste

        var label: String {
            switch self {
            case .paste: return L.string("Paste (simulated ⌘V)")
            case .ax: return L.string("Accessibility (with fallback)")
            }
        }
    }

    /// Motor para el modo IA generativo («asistente…»). La limpieza de dictado sigue
    /// siempre en Apple Intelligence (rápida y suficiente para corregir).
    enum AIEngine: String, CaseIterable, Codable {
        case rules
        case appleIntelligence
        case ollama

        var label: String {
            switch self {
            case .rules: return L.string("Rules (filler words only)")
            case .appleIntelligence: return L.string("Apple Intelligence (Native)")
            case .ollama: return L.string("Local LLM (Ollama)")
            }
        }
    }

    /// Tecla disparadora del dictado (personalizable).
    @Published var triggerKey: TriggerKey {
        didSet { defaults.set(triggerKey.rawValue, forKey: "triggerKey") }
    }
    @Published var cleanupMode: CleanupMode {
        didSet {
            defaults.set(cleanupMode.rawValue, forKey: "cleanupMode")
            switch cleanupMode {
            case .off:
                break
            case .rules:
                if aiEngine != .rules { aiEngine = .rules }
            case .ai:
                if aiEngine == .rules { aiEngine = .appleIntelligence }
            }
        }
    }
    @Published var insertionMethod: InsertionMethod {
        didSet { defaults.set(insertionMethod.rawValue, forKey: "insertionMethod") }
    }
    @Published var aiEngine: AIEngine {
        didSet {
            defaults.set(aiEngine.rawValue, forKey: "aiEngine")
            switch aiEngine {
            case .rules:
                if cleanupMode != .rules { cleanupMode = .rules }
            case .appleIntelligence, .ollama:
                if cleanupMode != .ai { cleanupMode = .ai }
            }
            if aiEngine == .ollama {
                OllamaModelManager.shared.launchOllama()
            }
        }
    }
    /// Nombre del modelo de Ollama (cambiable sin tocar código: qwen3:4b, qwen3.5:4b…).
    @Published var ollamaModel: String {
        didSet { defaults.set(ollamaModel, forKey: "ollamaModel") }
    }
    @Published var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: "playSounds") }
    }
    @Published var showHUD: Bool {
        didSet { defaults.set(showHUD, forKey: "showHUD") }
    }
    /// Empezar el dictado con «asistente…» / «oye IA…» lo manda al modo IA.
    @Published var voiceTrigger: Bool {
        didSet { defaults.set(voiceTrigger, forKey: "voiceTrigger") }
    }
    /// «punto y aparte», «nueva línea», «dos puntos»… se convierten en signos.
    @Published var voiceCommands: Bool {
        didSet { defaults.set(voiceCommands, forKey: "voiceCommands") }
    }
    @Published var saveHistory: Bool {
        didSet { defaults.set(saveHistory, forKey: "saveHistory") }
    }
    @Published var appLanguage: AppLanguage {
        didSet { defaults.set(appLanguage.rawValue, forKey: "appLanguage") }
    }
    /// Arranque al iniciar sesión (SMAppService). Si falla, revierte el toggle.
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                launchAtLogin = oldValue
            }
        }
    }

    private init() {
        triggerKey = TriggerKey(rawValue: defaults.string(forKey: "triggerKey") ?? "") ?? .fn
        // Por defecto, limpieza con IA si Apple Intelligence está disponible:
        // corrige muletillas, palabras mal dichas y falsos comienzos, no solo rellenos.
        let defaultCleanup: CleanupMode = .ai
        cleanupMode = CleanupMode(rawValue: defaults.string(forKey: "cleanupMode") ?? "") ?? defaultCleanup
        insertionMethod = InsertionMethod(rawValue: defaults.string(forKey: "insertionMethod") ?? "") ?? .paste
        let defaultEngine: AIEngine = FoundationModelsCleaner.isAvailable ? .appleIntelligence : .ollama
        aiEngine = AIEngine(rawValue: defaults.string(forKey: "aiEngine") ?? "") ?? defaultEngine
        // qwen3.5:4b (marzo 2026): el modelo pequeño más reciente de Ollama; con
        // think:false responde directo. Cambiable desde el panel sin tocar código.
        ollamaModel = defaults.string(forKey: "ollamaModel") ?? "qwen3.5:4b"
        playSounds = defaults.object(forKey: "playSounds") as? Bool ?? true
        showHUD = defaults.object(forKey: "showHUD") as? Bool ?? true
        voiceTrigger = defaults.object(forKey: "voiceTrigger") as? Bool ?? true
        voiceCommands = defaults.object(forKey: "voiceCommands") as? Bool ?? true
        saveHistory = defaults.object(forKey: "saveHistory") as? Bool ?? true
        let defaultLang: AppLanguage
        if let firstLang = Locale.preferredLanguages.first, firstLang.hasPrefix("es") {
            defaultLang = .es
        } else {
            defaultLang = .en
        }
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? defaultLang
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func makeProcessor() -> TextPostProcessor {
        Self.makeProcessor(for: cleanupMode)
    }

    static func makeProcessor(for mode: CleanupMode) -> TextPostProcessor {
        switch mode {
        case .off: return PassthroughCleaner()
        case .rules: return RulesCleaner()
        case .ai: return FoundationModelsCleaner()
        }
    }

    func makeGenerator() -> AIGenerator {
        switch aiEngine {
        case .rules: return RulesOnlyGenerator()
        case .appleIntelligence: return FoundationModelsGenerator()
        case .ollama: return OllamaGenerator()
        }
    }
}

struct RulesOnlyGenerator: AIGenerator {
    func run(_ instruction: String, task: AITask, contextApp: String?) async throws -> String {
        throw AIGeneratorError.unavailable
    }
}
