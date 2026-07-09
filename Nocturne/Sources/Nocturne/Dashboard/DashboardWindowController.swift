import AppKit
import SwiftUI

/// Ventana única del panel de control (historial + ajustes).
///
/// Mientras el panel está abierto, la app se muestra en el Dock y en ⌘-Tab como una
/// app normal (activationPolicy .regular); al cerrarlo vuelve a ser solo un icono de
/// la barra de menús (.accessory) y sigue dictando en segundo plano.
@MainActor
final class DashboardWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DashboardWindowController()

    private init() {
        let hosting = NSHostingController(rootView: DashboardView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "Nocturne"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 900, height: 600))
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) no soportado")
    }

    func show() {
        NSApp.setActivationPolicy(.regular) // aparecer en Dock y ⌘-Tab
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Volver a modo barra de menús; el dictado sigue funcionando en segundo plano.
        NSApp.setActivationPolicy(.accessory)
    }
}
