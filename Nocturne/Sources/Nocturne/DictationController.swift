import AppKit
import AVFoundation

@MainActor
protocol DictationUIDelegate: AnyObject {
    func dictationStateChanged(_ state: DictationController.State)
    func dictationFailed(_ message: String)
    /// Aviso breve informativo (no un error): «Cancelado», «No se detectó voz»…
    func dictationNotice(_ message: String)
}

/// Orquesta el flujo completo: hotkey → grabación → ASR → (limpieza | IA) → inserción.
@MainActor
final class DictationController {
    enum State: Equatable {
        case idle
        case recording(locked: Bool)
        case transcribing(ai: AITask?)
    }

    private(set) var state: State = .idle {
        didSet {
            ui?.dictationStateChanged(state)
            updateActivity()
        }
    }
    private(set) var engineReady = false
    private(set) var recordingStartedAt: Date?

    /// Nivel de entrada del micrófono (0…1) para el medidor del HUD.
    var inputLevel: Float { recorder.level }

    /// Aserción de actividad mientras hay dictado en curso: evita que App Nap o el
    /// timer-coalescing retrasen el audio o la inserción. Se libera al volver a idle.
    private var activity: NSObjectProtocol?

    private func updateActivity() {
        if case .idle = state {
            if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical],
                reason: "Dictado en curso"
            )
        }
    }

    weak var ui: DictationUIDelegate?

    private let recorder = AudioRecorder()
    private let engine: TranscriptionEngine = ParakeetEngine()
    private let inserter = TextInserter()
    private let settings = SettingsStore.shared

    /// Auto-finaliza una grabación fijada olvidada (evita RAM y micrófono corriendo sin fin).
    private var autoFinishTimer: Timer?
    private static let lockedTimeout: TimeInterval = 5 * 60

    /// Frases que, al inicio del dictado normal, lo convierten en pregunta para la IA.
    /// Incluye variantes que el ASR confunde a menudo («asistenta», «assistant»).
    private static let answerTriggers = [
        "oye asistente", "asistente", "asistenta", "assistant",
        "oye ia", "oye, ia", "hey ia"
    ]

    init() {
        recorder.onInterruption = { [weak self] in
            guard let self, case .recording = self.state else { return }
            _ = self.recorder.stop()
            self.cancelAutoFinish()
            self.state = .idle
            self.ui?.dictationFailed("Micrófono desconectado — dictado cancelado")
        }
    }

    /// Carga los modelos al arrancar para que el primer dictado no espere.
    func warmUp() {
        Task { await loadEngine() }
        // Pre-calentar la sesión del LIMPIADOR (el camino por defecto), en baja
        // prioridad para no competir con la carga del ASR ni con el arranque de la UI.
        Task.detached(priority: .utility) {
            await CleanerSession.shared.prewarm()
        }
    }

    /// Carga el ASR con reintento y backoff (si la 1ª descarga falla por red, no deja
    /// la app inservible hasta reiniciar).
    private func loadEngine(attempt: Int = 1) async {
        do {
            try await engine.prepare()
            engineReady = true
            ui?.dictationStateChanged(state)
        } catch {
            engineReady = false
            if attempt < 6 {
                let seconds = min(30, attempt * attempt)
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                await loadEngine(attempt: attempt + 1)
            } else {
                ui?.dictationFailed("\(L.string("Failed to load model:")) \(error.localizedDescription)")
            }
        }
    }

    /// Marcado con ⇧ durante la grabación: insertar literal (sin limpieza, comandos ni IA).
    private var verbatimRequested = false

    func handle(_ action: HotkeyAction) {
        switch action {
        case .beginRecording:
            begin(locked: false)
        case .lockRecording:
            lock()
        case .markVerbatim:
            guard case .recording = state, !verbatimRequested else { return }
            verbatimRequested = true
            ui?.dictationNotice("Modo literal: se insertará tal cual")
        case .cancelRecording:
            cancel()
        case .finishAndTranscribe:
            finish()
        case .executeTransform(let index):
            executeTransform(index)
        }
    }
    
    private func executeTransform(_ index: Int) {
        guard state == .idle else { return }
        
        let instructions: String
        switch index {
        case 1: instructions = "Fix grammar, improve flow, and elevate vocabulary without altering the original intent. Return ONLY the improved text, without quotes or additional comments."
        case 2: instructions = "Restructure rough ideas into highly specific, directive prompts optimized for LLM consumption. Return ONLY the improved prompt, without quotes or additional comments."
        default: return
        }
        
        let targetRunningApp = NSWorkspace.shared.frontmostApplication
        let targetApp = targetRunningApp?.localizedName
        
        state = .transcribing(ai: .answer)
        ui?.dictationNotice(L.string("Transforming..."))
        
        Task {
            let clock = ContinuousClock.now
            guard let selectedText = await inserter.getSelectedText(), !selectedText.isEmpty else {
                state = .idle
                ui?.dictationNotice(L.string("No text selected"))
                return
            }
            
            let generator = settings.makeGenerator()
            let prompt = "\(instructions)\n\nOriginal Text:\n\(selectedText)"
            
            do {
                let final = try await generator.run(prompt, task: .answer, contextApp: targetApp)
                insertAndRecord(final, raw: selectedText, mode: .answer, clock: clock, app: targetApp, runningApp: targetRunningApp, method: settings.insertionMethod, durationSeconds: 0)
                state = .idle
            } catch {
                state = .idle
                ui?.dictationFailed("\(L.string("Transform failed: "))\(error.localizedDescription)")
            }
        }
    }

    /// Arranque/parada desde el menú de la barra (siempre en modo fijado).
    func toggleFromMenu() {
        switch state {
        case .idle: begin(locked: true)
        case .recording: finish()
        case .transcribing: break
        }
    }

    private func begin(locked: Bool) {
        guard state == .idle else { return }
        guard engineReady else {
            ui?.dictationFailed(L.string("Loading model, try again in a second."))
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .denied else {
            ui?.dictationFailed(L.string("Microphone denied — enable it in System Settings."))
            return
        }
        do {
            try recorder.start()
            recordingStartedAt = Date()
            verbatimRequested = false
            state = .recording(locked: locked)
            if settings.playSounds { NSSound(named: "Pop")?.play() }
            if locked { scheduleAutoFinish() }
        } catch {
            ui?.dictationFailed("\(L.string("Could not start microphone:")) \(error.localizedDescription)")
        }
    }

    private func lock() {
        guard case .recording = state else { return }
        state = .recording(locked: true)
        scheduleAutoFinish()
    }

    private func cancel() {
        guard case .recording = state else { return }
        // Se descarta la grabación actual por completo, esté o no fijada.
        _ = recorder.stop()
        cancelAutoFinish()
        state = .idle
        ui?.dictationNotice(L.string("Canceled"))
    }

    private func scheduleAutoFinish() {
        cancelAutoFinish()
        autoFinishTimer = Timer.scheduledTimer(withTimeInterval: Self.lockedTimeout, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, case .recording = self.state else { return }
                self.ui?.dictationNotice(L.string("Auto-finished"))
                self.finish()
            }
        }
    }

    private func cancelAutoFinish() {
        autoFinishTimer?.invalidate()
        autoFinishTimer = nil
    }

    private func finish() {
        guard case .recording = state else { return }
        cancelAutoFinish()
        let samples = recorder.stop()
        if settings.playSounds { NSSound(named: "Bottle")?.play() }

        // Menos de 0.2 s de audio: seguramente un roce de la tecla. Descartar con aviso.
        guard samples.count > 3_200 else {
            state = .idle
            ui?.dictationNotice(L.string("Too short"))
            return
        }

        let durationSeconds = Double(samples.count) / 16000.0
        state = .transcribing(ai: nil)
        // Capturar la app en la que dictas AHORA: si al terminar (dictado largo o IA)
        // has cambiado de ventana, la reactivamos para pegar donde tocaba.
        let targetRunningApp = NSWorkspace.shared.frontmostApplication
        let targetApp = targetRunningApp?.localizedName

        // Prioridad de limpieza: gesto verbatim (⇧) > perfil de la app frontal > ajuste global.
        // Passthrough (por gesto o por perfil «off») = literal: sin comandos de voz ni IA.
        let verbatim = verbatimRequested
        verbatimRequested = false
        let profileCleanup = AppProfileStore.shared
            .profile(forBundleID: targetRunningApp?.bundleIdentifier)?.cleanup
        let effectiveCleanup: SettingsStore.CleanupMode =
            verbatim ? .off : (profileCleanup ?? settings.cleanupMode)
        let processor = SettingsStore.makeProcessor(for: effectiveCleanup)
        let literal = (effectiveCleanup == .off)

        let generator = settings.makeGenerator()
        let method = settings.insertionMethod
        let voiceTriggerEnabled = settings.voiceTrigger && !literal
        let voiceCommandsEnabled = settings.voiceCommands && !literal

        Task {
            let clock = ContinuousClock.now
            do {
                let raw = try await engine.transcribe(samples)
                guard !raw.isEmpty else {
                    state = .idle
                    ui?.dictationNotice(
                        Permissions.microphoneGranted
                            ? L.string("No voice")
                            : L.string("Microphone denied — enable it in System Settings.")
                    )
                    return
                }

                // La IA se activa ÚNICA Y EXCLUSIVAMENTE diciendo «asistente…» al inicio
                // del dictado. Sin palabra mágica, siempre es transcripción normal.
                var task: AITask? = nil
                var instruction = raw
                if voiceTriggerEnabled, let stripped = Self.instructionFromVoiceTrigger(raw) {
                    // «…mejora este prompt…» → quiere el PROMPT; si no, responde la pregunta.
                    task = Self.looksLikePromptRequest(stripped) ? .improvePrompt : .answer
                    instruction = stripped
                    state = .transcribing(ai: task)
                }

                let final: String
                var mode: DictationRecord.Mode
                if let task {
                    mode = (task == .improvePrompt) ? .prompt : .answer
                    do {
                        final = try await generator.run(instruction, task: task, contextApp: targetApp)
                    } catch {
                        // La generación falló: degradar a dictado limpio para no perder lo dicho.
                        ui?.dictationFailed("IA no disponible; inserto el dictado limpio")
                        mode = .dictation
                        let cleaned = await processor.process(raw)
                        insertAndRecord(cleaned, raw: raw, mode: mode, clock: clock, app: targetApp, runningApp: targetRunningApp, method: method, durationSeconds: durationSeconds)
                        state = .idle
                        return
                    }
                } else {
                    mode = .dictation
                    // Comandos de voz («punto y aparte», «nueva línea»…) antes de limpiar,
                    // para que el limpiador vea ya la puntuación estructural.
                    let commandApplied = voiceCommandsEnabled ? VoiceCommands.apply(raw) : raw
                    final = await processor.process(commandApplied)
                }

                insertAndRecord(final, raw: raw, mode: mode, clock: clock, app: targetApp, runningApp: targetRunningApp, method: method, durationSeconds: durationSeconds)
                state = .idle
            } catch {
                state = .idle
                ui?.dictationFailed("\(L.string("Transcription failed:")) \(error.localizedDescription)")
            }
        }
    }

    private func insertAndRecord(
        _ rawFinal: String,
        raw: String,
        mode: DictationRecord.Mode,
        clock: ContinuousClock.Instant,
        app: String?,
        runningApp: NSRunningApplication?,
        method: SettingsStore.InsertionMethod,
        durationSeconds: Double
    ) {
        // Vocabulario personalizado y Snippets: sustituciones deterministas sobre el texto a insertar.
        var text = VocabularyStore.shared.apply(rawFinal)
        text = SnippetStore.shared.apply(text)
        
        guard !text.isEmpty else { return }
        lastInserted = (text, method)
        inserter.insert(text, method: method, target: runningApp) { [weak self] outcome in
            // Si no se pudo pegar, el texto quedó en el portapapeles: avisar para no perderlo.
            if outcome == .leftInClipboard {
                self?.ui?.dictationFailed("No pude pegar aquí — texto copiado, pégalo con ⌘V")
            }
        }
        let elapsed = clock.duration(to: .now)
        let latencyMs = Int(Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) * 1e-15)
        HistoryStore.shared.add(mode: mode, raw: raw, final: text, latencyMs: latencyMs, app: app, durationSeconds: durationSeconds)
    }

    /// Último texto insertado (para «reinsertar»), con su método.
    private var lastInserted: (text: String, method: SettingsStore.InsertionMethod)?

    var canReinsert: Bool { lastInserted != nil || HistoryStore.shared.records.first != nil }

    /// Re-inserta el último dictado donde esté el cursor AHORA (no reactiva la app anterior).
    func reinsertLast() {
        let text = lastInserted?.text ?? HistoryStore.shared.records.first?.final
        guard let text, !text.isEmpty else {
            ui?.dictationNotice("No hay nada que reinsertar")
            return
        }
        let method = lastInserted?.method ?? settings.insertionMethod
        inserter.insert(text, method: method) { [weak self] outcome in
            if outcome == .leftInClipboard {
                self?.ui?.dictationFailed("No pude pegar aquí — texto copiado, pégalo con ⌘V")
            }
        }
    }

    /// Inserta un texto concreto del historial donde esté el cursor (acción del panel).
    func insertText(_ text: String) {
        guard !text.isEmpty else { return }
        inserter.insert(text, method: settings.insertionMethod) { [weak self] outcome in
            if outcome == .leftInClipboard {
                self?.ui?.dictationFailed("No pude pegar aquí — texto copiado, pégalo con ⌘V")
            }
        }
    }

    static func looksLikePromptRequest(_ text: String) -> Bool {
        let t = " " + text.lowercased() + " "
        let mentionsPrompt = t.contains(" prompt") || t.contains(" prompts")
            || t.contains(" prom ") || t.contains(" proms ")
            || t.contains("instrucciones para")
            || t.contains("mejora este") || t.contains("optimiza este")
        guard mentionsPrompt else { return false }
        let verbs = [
            "mejora", "mejores", "mejórame", "mejorame", "crea", "crear", "hazme", "haz",
            "dame", "genera", "genérame", "escribe", "escríbeme", "redacta", "prepara", "quiero",
            "optimiza", "optimices", "reescribe"
        ]
        return verbs.contains { t.contains(" \($0)") || t.contains("\($0) ") }
    }

    /// Si el texto empieza por una frase disparadora («asistente…»), devuelve la pregunta sin ella.
    static func instructionFromVoiceTrigger(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for trigger in answerTriggers {
            if let range = trimmed.range(
                of: trigger,
                options: [.caseInsensitive, .diacriticInsensitive, .anchored]
            ) {
                var rest = String(trimmed[range.upperBound...])
                rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;").union(.whitespaces))
                return rest.isEmpty ? nil : rest
            }
        }
        return nil
    }
}
