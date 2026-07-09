import AppKit
import AVFoundation
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, DictationUIDelegate {
    private var statusItem: NSStatusItem!
    private let controller = DictationController()
    private let hotkeys = HotkeyManager()
    private let hud = HUDPanel()
    private let settings = SettingsStore.shared
    private var permissionRetryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    /// true mientras esperamos el permiso de Accesibilidad (el hotkey no funciona aún).
    private var awaitingAccessibility = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Instancia única: si ya hay otro Nocturne corriendo, activarlo y salir
        // (dos instancias = dos event taps = texto insertado por duplicado).
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let other = others.first {
                other.activate()
                NSApp.terminate(nil)
                return
            }
        }

        // Auto-launch Ollama on startup if active
        if SettingsStore.shared.aiEngine == .ollama {
            OllamaModelManager.shared.launchOllama()
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        controller.ui = self
        setIcon(named: "AppIcon")
        buildMainMenu()
        rebuildMenu()

        Permissions.requestMicrophone()
        ensureFnDoesNothing()
        controller.warmUp()
        startHotkeys()

        // Cambios de la tecla disparadora desde el panel: aplicar en caliente.
        settings.$triggerKey
            .removeDuplicates()
            .sink { [weak self] key in
                self?.hotkeys.triggerKey = key
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        // Cambios de idioma desde el panel: aplicar en caliente.
        settings.$appLanguage
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        // Abierta a mano (doble clic) → mostrar el panel, como una app normal.
        // Arrancada al iniciar sesión → silenciosa en segundo plano.
        if !settings.launchAtLogin {
            DashboardWindowController.shared.show()
        }
    }

    /// Si la tecla de dictado es fn, macOS no debe abrir el visor de emojis (ni cambiar
    /// de teclado, ni lanzar su dictado) al pulsarla. Auto-corrige el ajuste del sistema
    /// (AppleFnUsageType = 0, «No hacer nada») por si macOS lo resetea.
    private func ensureFnDoesNothing() {
        guard settings.triggerKey == .fn else { return }
        let domain = "com.apple.HIToolbox" as CFString
        let key = "AppleFnUsageType" as CFString
        let current = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Int
        if current != 0 {
            CFPreferencesSetValue(key, 0 as CFNumber, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }

    /// Menú principal mínimo: hace funcionar ⌘C/⌘V/⌘X/⌘A y ⌘W dentro del panel
    /// cuando la app está en primer plano.
    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Cerrar ventana", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Salir de Nocturne", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edición")
        editMenu.addItem(NSMenuItem(title: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Rehacer", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    /// Reabrir la app (doble clic en Finder / `open`) muestra el panel de control.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        DashboardWindowController.shared.show()
        return false
    }

    /// Cerrar la ventana del panel nunca cierra la app (vive en la barra de menús).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeys.stop()
    }

    // MARK: - Hotkeys

    private func startHotkeys() {
        hotkeys.onAction = { [weak self] action in
            self?.controller.handle(action)
        }
        guard !hotkeys.start() else { return }

        // Sin permiso de Accesibilidad: pedirlo y reintentar hasta que lo concedan.
        awaitingAccessibility = true
        rebuildMenu()
        Permissions.ensureAccessibility(prompt: true)
        permissionRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            DispatchQueue.main.async {
                if self.hotkeys.start() {
                    timer.invalidate()
                    self.permissionRetryTimer = nil
                    self.awaitingAccessibility = false
                    self.rebuildMenu()
                }
            }
        }
    }

    // MARK: - DictationUIDelegate

    func dictationStateChanged(_ state: DictationController.State) {
        switch state {
        case .idle:
            setIcon(named: "AppIcon")
            hud.hide()
        case .recording(let locked):
            setIcon(systemSymbol: "mic.fill")
            if settings.showHUD {
                // Barritas que reaccionan al sonido en vivo (estilo Wispr Flow).
                hud.showBars(
                    indeterminate: false,
                    locked: locked,
                    levelProvider: { [weak controller] in controller?.inputLevel ?? 0 },
                    onFinish: { [weak self] in self?.controller.handle(.finishAndTranscribe) },
                    onCancel: { [weak self] in self?.controller.handle(.cancelRecording) }
                )
            }
        case .transcribing(let ai):
            setIcon(systemSymbol: ai == nil ? "chart.bar.fill" : "sparkles")
            if settings.showHUD {
                // Onda viajera mientras piensa/transcribe (sin audio en vivo).
                hud.showBars(indeterminate: true)
            }
        }
        rebuildMenu()
    }

    func dictationFailed(_ message: String) {
        hud.show("⚠️ \(message)", autoHide: 3)
    }

    func dictationNotice(_ message: String) {
        // Aviso informativo breve (no error).
        if settings.showHUD { hud.show(message, autoHide: 1.5) }
    }

    // MARK: - Menú

    private func setIcon(systemSymbol: String? = nil, named: String? = nil) {
        var image: NSImage?
        if let named = named {
            image = NSImage(named: named)
            image?.size = NSSize(width: 20, height: 20)
        } else if let systemSymbol = systemSymbol {
            image = NSImage(systemSymbolName: systemSymbol, accessibilityDescription: "Nocturne")
        }
        image?.isTemplate = (named == nil) // Only template if it's a system symbol
        statusItem.button?.image = image
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let key = settings.triggerKey.short
        let stateTitle: String
        switch controller.state {
        case .idle:
            if awaitingAccessibility {
                stateTitle = "⚠️ Falta permiso de Accesibilidad"
            } else {
                stateTitle = String(format: L.string("Ready"), key)
            }
        case .recording(let locked):
            stateTitle = locked ? L.string("Recording locked") : L.string("Recording")
        case .transcribing(let ai):
            switch ai {
            case .improvePrompt: stateTitle = L.string("Improving")
            case .answer: stateTitle = L.string("Answering")
            case nil: stateTitle = L.string("Transcribing")
            }
        }
        menu.addItem(disabledItem(stateTitle))
        menu.addItem(disabledItem("\(key): dictar · \(key)+espacio: fijar · di «asistente…» para IA"))
        menu.addItem(.separator())

        if awaitingAccessibility {
            menu.addItem(actionItem("Conceder permiso de Accesibilidad…", action: #selector(openAccessibility)))
            menu.addItem(.separator())
        }

        let isRecording: Bool
        if case .recording = controller.state { isRecording = true } else { isRecording = false }
        menu.addItem(actionItem(
            isRecording ? L.string("Stop dictation") : L.string("Start dictation"),
            action: #selector(toggleDictation),
            key: "d"
        ))
        let reinsert = actionItem(L.string("Reinsert last"), action: #selector(reinsertLast), key: "r")
        reinsert.isEnabled = controller.canReinsert
        menu.addItem(reinsert)
        menu.addItem(.separator())
        
        menu.addItem(actionItem(L.string("Dashboard"), action: #selector(showDashboard), key: ","))

        let cleanupRoot = NSMenuItem(title: L.string("Cleanup"), action: nil, keyEquivalent: "")
        let cleanupMenu = NSMenu()
        cleanupMenu.autoenablesItems = false
        for mode in SettingsStore.CleanupMode.allCases {
            var title = mode.label
            let aiUnavailable = (mode == .ai && !FoundationModelsCleaner.isAvailable)
            if aiUnavailable { title += " — Apple Intelligence no disponible" }
            
            let item = NSMenuItem(title: title, action: #selector(selectCleanup(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = settings.cleanupMode == mode ? .on : .off
            item.isEnabled = !aiUnavailable
            cleanupMenu.addItem(item)
        }
        cleanupRoot.submenu = cleanupMenu
        cleanupRoot.isEnabled = true
        menu.addItem(cleanupRoot)
        
        menu.addItem(.separator())
        menu.addItem(actionItem(L.string("Permissions"), action: #selector(showPermissions)))
        menu.addItem(.separator())
        menu.addItem(actionItem(L.string("Quit"), action: #selector(quit), key: "q"))

        statusItem.menu = menu
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        return item
    }

    // MARK: - Acciones del menú

    @objc private func toggleDictation() {
        controller.toggleFromMenu()
    }

    @objc private func reinsertLast() {
        controller.reinsertLast()
    }

    @objc private func showDashboard() {
        DashboardWindowController.shared.show()
    }

    @objc private func selectCleanup(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = SettingsStore.CleanupMode(rawValue: raw) else { return }
        settings.cleanupMode = mode
        rebuildMenu()
    }

    @objc private func showPermissions() {
        Permissions.showStatusAlert()
    }

    @objc private func openAccessibility() {
        Permissions.ensureAccessibility(prompt: true)
        Permissions.openAccessibilitySettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
