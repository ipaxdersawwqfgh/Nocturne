import AppKit

// Nocturne — dictado por voz 100% local.
// Modo app (por defecto): app de barra de menús.
// Modo CLI:  `Nocturne --cli [segundos]` graba y transcribe a consola (smoke test M1).

@MainActor
func runApp() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // sin icono en el Dock
    app.run()
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--cli" {
    CLITest.run(arguments: Array(arguments.dropFirst()))
} else if arguments.first == "--ai" {
    CLITest.runAI(arguments: Array(arguments.dropFirst()), task: .answer)
} else if arguments.first == "--prompt" {
    CLITest.runAI(arguments: Array(arguments.dropFirst()), task: .improvePrompt)
} else if arguments.first == "--clean" {
    CLITest.runClean(arguments: Array(arguments.dropFirst()))
} else {
    // El código top-level ya corre en el hilo principal; solo hay que afirmarlo.
    MainActor.assumeIsolated { runApp() }
}
