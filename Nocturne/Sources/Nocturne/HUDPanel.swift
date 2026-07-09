import AppKit

import AppKit
import SwiftUI

/// Panel flotante premium (Dynamic Island style). Aparece y desaparece con
/// un fundido rápido. No roba el foco ni acepta clics.
final class HUDPanel {
    private let panel: NSPanel
    private let state = HUDState()
    private var hideTimer: Timer?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), // Fixed large container
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let hosting = NSHostingView(rootView: HUDView(state: state))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        
        positionPanel()
    }

    private func positionPanel() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        panel.setFrame(
            NSRect(x: frame.midX - 200, y: frame.minY, width: 400, height: 200),
            display: true
        )
    }

    // MARK: - Barritas animadas (grabando / transcribiendo / pensando)

    func showBars(indeterminate: Bool, locked: Bool = false, levelProvider: (() -> Float)? = nil, onFinish: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        hideTimer?.invalidate(); hideTimer = nil
        
        state.isIndeterminate = indeterminate
        state.levelProvider = levelProvider
        state.isLocked = locked
        state.onFinish = onFinish
        state.onCancel = onCancel
        state.text = ""
        state.isShowingBars = true

        appear()
    }

    // MARK: - Mensaje breve (avisos / errores)

    func show(_ text: String, autoHide: TimeInterval? = nil) {
        hideTimer?.invalidate(); hideTimer = nil
        
        state.isShowingBars = false
        state.text = text

        appear()

        if let autoHide {
            hideTimer = Timer.scheduledTimer(withTimeInterval: autoHide, repeats: false) { [weak self] _ in
                self?.hide()
            }
        }
    }

    func hide() {
        hideTimer?.invalidate(); hideTimer = nil
        guard state.isPresented else { return }
        
        state.isPresented = false
        
        // Wait for SwiftUI animation to finish before hiding the window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, !self.state.isPresented else { return }
            self.panel.orderOut(nil)
        }
    }

    // MARK: -

    private func appear() {
        positionPanel() // Ensure it stays on the correct monitor
        if !panel.isVisible {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        state.isPresented = true
    }
}
