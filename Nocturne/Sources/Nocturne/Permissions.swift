import AppKit
import ApplicationServices
import AVFoundation

/// Estado y solicitud de los dos permisos que necesita la app:
///  - Micrófono (grabar)
///  - Accesibilidad (event tap de fn + inserción con ⌘V simulado)
enum Permissions {
    static var microphoneGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    static func openMicrophoneSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        NSWorkspace.shared.open(url)
    }

    /// Alerta-resumen con el estado de cada permiso y accesos directos a Ajustes.
    @MainActor
    static func showStatusAlert() {
        let mic = microphoneGranted ? "✅" : "❌"
        let ax = ensureAccessibility(prompt: false) ? "✅" : "❌"

        let alert = NSAlert()
        alert.messageText = L.string("Nocturne Permissions")
        alert.informativeText = """
        \(mic) \(L.string("Microphone — to record your voice"))
        \(ax) \(L.string("Accessibility — to detect shortcut keys and insert text"))

        \(L.string("Everything is processed locally on your Mac; nothing is sent to the internet."))
        """
        alert.addButton(withTitle: L.string("Open Accessibility"))
        alert.addButton(withTitle: L.string("Open Microphone"))
        alert.addButton(withTitle: L.string("Close"))

        switch alert.runModal() {
        case .alertFirstButtonReturn: openAccessibilitySettings()
        case .alertSecondButtonReturn: openMicrophoneSettings()
        default: break
        }
    }
}
