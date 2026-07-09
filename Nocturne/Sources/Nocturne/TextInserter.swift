import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Resultado de un intento de inserción.
enum InsertOutcome {
    case inserted         // ⌘V posteado (o AX aplicado): el texto llegó al cursor
    case leftInClipboard  // no se pudo pegar; el texto quedó en el portapapeles para ⌘V manual
}

/// Inserta texto donde esté el cursor de la app en primer plano.
///
/// Método principal: guardar el pasteboard → poner el texto → ⌘V simulado (CGEvent)
/// → restaurar el pasteboard tras un retardo. Es el patrón más fiable entre apps
/// (los ajustes AX fallan en Electron, navegadores, Google Docs, etc.).
/// Método alternativo: API de Accesibilidad (kAXSelectedTextAttribute) con fallback a paste.
final class TextInserter {
    private let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// Portapapeles real del usuario, pendiente de restaurar tras el ⌘V.
    private var savedClipboard: [[NSPasteboard.PasteboardType: Data]]?
    /// Solo la última restauración programada debe ejecutarse (dictados encadenados).
    private var restoreToken = 0

    /// Inserta `text`. Si `target` es una app concreta distinta de la que está en primer
    /// plano (p. ej. cambiaste de ventana mientras la IA respondía), la reactiva antes de
    /// pegar para que el texto acabe donde dictabas. `onOutcome` reporta el resultado
    /// (posiblemente tras el retardo de reactivación).
    func insert(
        _ text: String,
        method: SettingsStore.InsertionMethod,
        target: NSRunningApplication? = nil,
        onOutcome: @escaping (InsertOutcome) -> Void = { _ in }
    ) {
        if let target, !target.isActive {
            target.activate()
            // No podemos esperar el foco de forma síncrona: pegamos tras un margen corto.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self else { return }
                onOutcome(self.performInsert(text, method: method))
            }
        } else {
            onOutcome(performInsert(text, method: method))
        }
    }

    private func performInsert(_ text: String, method: SettingsStore.InsertionMethod) -> InsertOutcome {
        if method == .ax, insertViaAX(text) { return .inserted }
        return paste(text)
    }

    // MARK: - Accesibilidad

    private func insertViaAX(_ text: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success, let focusedRef else { return false }

        let element = focusedRef as! AXUIElement
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXSelectedTextAttribute as CFString,
            &settable
        ) == .success, settable.boolValue else { return false }

        return AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            text as CFString
        ) == .success
    }

    // MARK: - Pasteboard + ⌘V

    /// ¿Podemos simular ⌘V ahora mismo? Requiere Accesibilidad; Secure Input (campos de
    /// contraseña, algunas terminales) bloquea el posteo de eventos de teclado.
    private func canSendKeystrokes() -> Bool {
        AXIsProcessTrusted() && !IsSecureEventInputEnabled()
    }

    @discardableResult
    private func paste(_ text: String) -> InsertOutcome {
        let pasteboard = NSPasteboard.general

        // Si lo que hay en el portapapeles es NUESTRO texto transitorio de un dictado
        // anterior (aún sin restaurar), NO lo tomamos como "contenido del usuario":
        // conservamos el snapshot original pendiente para no perderlo.
        let currentIsOurs = pasteboard.availableType(from: [transientType]) != nil
        if !currentIsOurs {
            savedClipboard = (pasteboard.pasteboardItems ?? []).map { item in
                var entry: [NSPasteboard.PasteboardType: Data] = [:]
                for type in item.types {
                    if let data = item.data(forType: type) { entry[type] = data }
                }
                return entry
            }
        }

        pasteboard.clearContents()
        let newItem = NSPasteboardItem()
        newItem.setString(text, forType: .string)
        // Marcar como transitorio para que los gestores de portapapeles lo ignoren.
        newItem.setString("", forType: transientType)
        pasteboard.writeObjects([newItem])
        let ourChangeCount = pasteboard.changeCount

        // Si no podemos simular ⌘V (Accesibilidad revocada, Secure Input, etc.), dejamos
        // el texto en el portapapeles para pegado manual y NO restauramos: restaurar
        // aquí borraría el dictado y el usuario se quedaría sin nada.
        guard canSendKeystrokes() else {
            savedClipboard = nil
            return .leftInClipboard
        }

        sendCmdV()

        // Restaurar el portapapeles real solo cuando sea seguro: margen amplio (apps
        // lentas leen el portapapeles bastante después del ⌘V), solo la ÚLTIMA
        // restauración programada, y solo si nadie más escribió entre tanto.
        restoreToken += 1
        let token = restoreToken
        let snapshot = savedClipboard
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.restoreToken == token else { return }
            defer { self.savedClipboard = nil }
            guard pasteboard.changeCount == ourChangeCount else { return }
            pasteboard.clearContents()
            guard let snapshot, !snapshot.isEmpty else { return }
            pasteboard.writeObjects(snapshot.map { entry in
                let item = NSPasteboardItem()
                for (type, data) in entry { item.setData(data, forType: type) }
                return item
            })
        }
        return .inserted
    }

    private func sendCmdV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)  // kVK_ANSI_V
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
    }

    // MARK: - Extracción de texto (Transforms)
    
    /// Obtiene el texto seleccionado actualmente copiándolo al portapapeles.
    func getSelectedText() async -> String? {
        guard canSendKeystrokes() else { return nil }
        
        let pasteboard = NSPasteboard.general
        
        // Guardar estado
        let snapshot = (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { entry[type] = data }
            }
            return entry
        }
        
        pasteboard.clearContents()
        
        // Cmd + C
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return nil }
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true)  // kVK_ANSI_C
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
        
        // Esperar a que la app escriba en el portapapeles
        try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
        
        let selectedText = pasteboard.string(forType: .string)
        
        // Restaurar
        pasteboard.clearContents()
        if !snapshot.isEmpty {
            pasteboard.writeObjects(snapshot.map { entry in
                let item = NSPasteboardItem()
                for (type, data) in entry { item.setData(data, forType: type) }
                return item
            })
        }
        
        return selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
