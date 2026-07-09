# Nocturne — directrices para asistentes de IA

Nocturne es una app personal de dictado local para macOS (Swift, SwiftPM, menu bar). El código está limpio y preparado para publicarse en GitHub. Cualquier cambio debe mantenerlo así.

## Privacidad y datos personales (crítico)

1. **Nunca hardcodear datos personales**: nada de nombres reales, emails, usuarios, URLs de referido ni rutas `/Users/...` en código, comentarios, ejemplos, placeholders de UI, README o Info.plist. Usar siempre placeholders genéricos: `you@example.com`, `https://example.com`, nombres de ejemplo como "jon"/"John".
2. **Nunca añadir secretos**: ni API keys, tokens ni contraseñas en ningún fichero del proyecto.
3. **El texto dictado es sensible** (puede contener contraseñas, datos médicos, mensajes privados): no escribirlo en logs (`print`, `os_log`, `NSLog`) ni en ficheros temporales nuevos.
4. **Todo el procesamiento es local**: transcripción con FluidAudio/Parakeet, post-procesado con Apple FoundationModels u Ollama en `http://127.0.0.1:11434`. No añadir llamadas a servicios externos que envíen texto dictado fuera de la máquina, salvo petición explícita del usuario.

## Higiene del repositorio

5. **No comitear artefactos de build**: `.build/`, `build/` y `.DS_Store` están en `.gitignore` y deben seguir ahí (los binarios compilados filtran rutas personales).
6. Los datos de runtime (historial, snippets, ajustes) viven en `~/Library/Application Support/Nocturne`, fuera del repo — no moverlos dentro del proyecto.
7. Antes de publicar cambios, hacer un grep de datos personales (`grep -riE "xavi|@gmail|@icloud|/Users/" Sources/ README.md Resources/`) y confirmar cero resultados.

## Build

8. Verificar cualquier cambio con `swift build` en la raíz del proyecto (macOS 26, toolchain Swift 6, language mode v5). Instalación: `make install`.
