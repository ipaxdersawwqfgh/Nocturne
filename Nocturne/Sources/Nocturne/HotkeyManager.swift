import Cocoa

/// Teclas disponibles como disparador del dictado (personalizable en el panel).
enum TriggerKey: String, CaseIterable {
    case fn
    case rightOption
    case rightCommand
    case rightControl
    case f13, f14, f15, f16, f17, f18, f19

    var label: String {
        switch self {
        case .fn: return "fn (🌐)"
        case .rightOption: return "⌥ derecha"
        case .rightCommand: return "⌘ derecha"
        case .rightControl: return "⌃ derecha"
        case .f13: return "F13"
        case .f14: return "F14"
        case .f15: return "F15"
        case .f16: return "F16"
        case .f17: return "F17"
        case .f18: return "F18"
        case .f19: return "F19"
        }
    }

    /// Nombre corto para los textos del HUD y el menú.
    var short: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "⌥"
        case .rightCommand: return "⌘"
        case .rightControl: return "⌃"
        default: return rawValue.uppercased()
        }
    }

    var keyCode: Int64 {
        switch self {
        case .fn: return 63             // kVK_Function
        case .rightOption: return 61    // kVK_RightOption
        case .rightCommand: return 54   // kVK_RightCommand
        case .rightControl: return 62   // kVK_RightControl
        case .f13: return 105
        case .f14: return 107
        case .f15: return 113
        case .f16: return 106
        case .f17: return 64
        case .f18: return 79
        case .f19: return 80
        }
    }

    /// Las teclas modificadoras llegan por flagsChanged; las F por keyDown/keyUp.
    var isModifier: Bool {
        switch self {
        case .fn, .rightOption, .rightCommand, .rightControl: return true
        default: return false
        }
    }

    var flagMask: CGEventFlags {
        switch self {
        case .fn: return .maskSecondaryFn
        case .rightOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .rightControl: return .maskControl
        default: return []
        }
    }
}

/// Eventos semánticos que emite la máquina de estados de la tecla disparadora.
enum HotkeyAction {
    case beginRecording       // tecla presionada estando en reposo
    case finishAndTranscribe  // tecla soltada tras mantenerla, o pulsada en modo fijado
    case lockRecording        // tecla+espacio: sigue grabando en manos libres
    case markVerbatim         // ⇧ durante la grabación: este dictado se inserta literal
    case cancelRecording      // un tap rápido: descartar (fue un roce)
    case executeTransform(Int) // ⌥+1, ⌥+2, etc. (Text Transforms)
}

/// Escucha la tecla disparadora (y espacio mientras esté presionada) en todo el
/// sistema con un CGEventTap.
///
/// Gestos (con `T` = tecla configurada, fn por defecto):
///  - Mantener T   → push-to-talk (graba mientras esté presionada)
///  - T + espacio  → fija la grabación (manos libres); otra pulsación de T la termina
///  - Un tap suelto → cancela (roce accidental)
///
/// No hay ningún gesto de IA: el modo asistente se activa SOLO diciendo «asistente…»
/// al empezar a dictar. El espacio pulsado con T presionada se CONSUME (no llega a la
/// app en primer plano), igual que las teclas F usadas como disparador.
/// Requiere permiso de Accesibilidad.
final class HotkeyManager {
    var onAction: ((HotkeyAction) -> Void)?

    /// Tecla disparadora actual. Se puede cambiar en caliente (leída por el hilo del tap).
    /// Al cambiarla se resetea el estado: si la tecla vieja quedaba presionada, su keyUp
    /// ya no coincidiría y `triggerIsDown` se quedaría pegado en true (comiéndose todos
    /// los espacios del sistema y dejando la grabación colgada).
    var triggerKey: TriggerKey = .fn {
        didSet {
            guard triggerKey != oldValue else { return }
            let wasActive = triggerIsDown
            triggerIsDown = false
            state = .idle
            if wasActive { onAction?(.cancelRecording) }
        }
    }

    private enum State {
        case idle
        case pressed(Date)   // tecla abajo, aún no sabemos si tap (roce) u hold
        case pressedLocked   // tecla abajo pero ya fijado con espacio; esperar el up
        case locked          // grabación fijada
        case drainingPress   // pulsación que terminó una grabación fijada; esperar el up
    }

    private var state: State = .idle
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var triggerIsDown = false

    private let tapMaxDuration: TimeInterval = 0.3 // presión más corta = roce accidental

    private static let spaceKeyCode: Int64 = 49       // kVK_Space
    private static let leftShiftKeyCode: Int64 = 56   // kVK_Shift
    private static let rightShiftKeyCode: Int64 = 60  // kVK_RightShift

    /// Devuelve false si no se pudo crear el event tap (falta permiso de Accesibilidad).
    @discardableResult
    func start() -> Bool {
        guard eventTap == nil else { return true }

        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
            return manager.handleTapEvent(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        triggerIsDown = false
        state = .idle
    }

    // MARK: - Event tap (hilo del tap)

    /// Devuelve el evento para dejarlo pasar, o nil para consumirlo.
    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS desactiva taps lentos; reactivar siempre.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        let trigger = triggerKey
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        // Espacio con la tecla disparadora presionada: consumir y fijar la grabación.
        if keyCode == Self.spaceKeyCode, triggerIsDown, type == .keyDown || type == .keyUp {
            if type == .keyDown {
                DispatchQueue.main.async { [weak self] in self?.spaceWhileTriggerDown() }
            }
            return nil // no llega a la app en primer plano
        }

        // ⇧ durante una grabación: marcar este dictado como literal (se deja pasar,
        // shift solo no escribe nada). La comprobación de estado se hace en main.
        if type == .flagsChanged,
           keyCode == Self.leftShiftKeyCode || keyCode == Self.rightShiftKeyCode,
           event.flags.contains(.maskShift) {
            DispatchQueue.main.async { [weak self] in self?.shiftPressed() }
        }

        // Transform shortcuts: ⌥+1 y ⌥+2
        if type == .keyDown, event.flags.contains(.maskAlternate) {
            if keyCode == 18 { // kVK_ANSI_1
                DispatchQueue.main.async { [weak self] in self?.onAction?(.executeTransform(1)) }
                return nil
            }
            if keyCode == 19 { // kVK_ANSI_2
                DispatchQueue.main.async { [weak self] in self?.onAction?(.executeTransform(2)) }
                return nil
            }
        }

        if keyCode == trigger.keyCode {
            if trigger.isModifier, type == .flagsChanged {
                let down = event.flags.contains(trigger.flagMask)
                if down != triggerIsDown {
                    triggerIsDown = down
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        down ? self.triggerDown() : self.triggerUp()
                    }
                }
                return Unmanaged.passUnretained(event)
            }

            if !trigger.isModifier, type == .keyDown || type == .keyUp {
                let down = (type == .keyDown)
                if down != triggerIsDown { // ignora autorepeat
                    triggerIsDown = down
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        down ? self.triggerDown() : self.triggerUp()
                    }
                }
                return nil // la tecla F configurada nunca llega a las apps
            }
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - Máquina de estados (hilo principal)

    private func spaceWhileTriggerDown() {
        switch state {
        case .pressed:
            state = .pressedLocked
            onAction?(.lockRecording)
        default:
            break
        }
    }

    private func shiftPressed() {
        switch state {
        case .pressed, .pressedLocked, .locked:
            onAction?(.markVerbatim)
        default:
            break
        }
    }

    private func triggerDown() {
        switch state {
        case .idle:
            state = .pressed(Date())
            onAction?(.beginRecording)
        case .locked:
            state = .drainingPress
            onAction?(.finishAndTranscribe)
        default:
            break
        }
    }

    private func triggerUp() {
        switch state {
        case .pressed(let downAt):
            state = .idle
            if Date().timeIntervalSince(downAt) < tapMaxDuration {
                onAction?(.cancelRecording) // roce accidental
            } else {
                onAction?(.finishAndTranscribe)
            }
        case .pressedLocked:
            state = .locked
        case .drainingPress:
            state = .idle
        default:
            break
        }
    }
}
