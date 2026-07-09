# Nocturne 🎙️

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg)](https://apple.com)

**Nocturne** is a 100% local, private voice dictation client for macOS, inspired by Wispr Flow. Press and hold your trigger key (`Fn` by default), speak, and your cleaned transcription instantly appears wherever your active cursor is. No audio recordings or transcriptions ever leave your Mac.

---

## Key Features

- **🚀 Offline ASR:** Powered by the **Parakeet TDT 0.6B v3** model via CoreML and Apple Neural Engine (via [FluidAudio](https://github.com/FluidInference/FluidAudio)), supporting 25 languages with automatic language detection. Models are downloaded once from HuggingFace and run locally forever.
- **🤖 Embedded Local LLM (Ollama):** Nocturne automatically installs, launches, and manages its own internal Ollama instance in the background. No external Ollama app installation is required. You can download and switch between local models (e.g., `Qwen 3.5 (4B)`, `Qwen 2.5 (3B)`, `Qwen 2.5 (0.5B)`, `Qwen 2.5 (7B)`) directly from the settings panel.
- **🍏 Apple Intelligence Option:** Clean up your text using macOS native Foundation Models (zero downloads, highly optimized).
- **⚡ Smart Cleanup Modes:** Choose between:
  - **Off:** Raw, literal dictation.
  - **Rules:** Fast deterministic removal of filler words ("um", "uh", "o sea", "vale", etc.).
  - **AI (Ollama/Apple Intelligence):** Intelligent grammatical correction, polishing, and punctuation without losing your original intent.
- **✨ Custom Transforms:** Apply custom AI prompts to selected text across macOS with system-wide hotkeys (e.g., `⌥ + 1` to Polish, `⌥ + 2` to Prompt Engineer, or create your own custom transforms in the dashboard).
- **📝 Custom Snippets:** Create voice shortcuts for repetitive text (e.g., say `"my email"` to insert `"you@example.com"`).
- **📕 Personal Dictionary:** Define replacement rules (e.g., `"jon" ➔ "John"`, `"get user data" ➔ "getUserData"`) to automatically fix transcription spelling errors.
- **📊 Premium UI & Analytics:** Track your average WPM (Words Per Minute), day streaks, active application distribution, and voice profile milestones in a unified dark theme dashboard. Includes a built-in local **Scratchpad** for notes and an **AI Help Assistant** chat.
- **🌐 12 Fully Localized Languages:** Fully translated UI for English, Spanish (Español), French (Français), German (Deutsch), Italian (Italiano), Portuguese (Português), Chinese (简体中文), Japanese (日本語), Korean (한국어), Russian (Русский), Hindi (हिन्दी), and Arabic (العربية).

---

## Gestures & Controls

| Gesture | Action |
|---|---|
| **Hold `Fn`** (Trigger Key) | **Push-to-Talk:** Records while held. Releases to transcribe and insert. |
| **`Fn` + `Space`** | **Hands-Free Mode:** Starts a recording. Press `Fn` again to stop. |
| **Hold `Shift` while dictating** | **Literal Mode:** Inserts raw transcription, bypassing all AI cleanup and rules. |
| **Double Click App / Menu Bar** | Opens the **Nocturne Dashboard**. |
| **Say `"assistant..."` or `"oye ia..."`** | Triggers the **AI Assistant** to insert responses directly into your editor instead of the transcription. |

*Note: The trigger key is fully customizable in Settings (F13–F19, right Option, right Command, right Control, etc.).*

---

## Prerequisites & Setup

1. **System Requirements:** macOS 14+ and Apple Silicon (M1/M2/M3/M4) recommended for local ASR and AI performance.
2. **Keyboard Config:** Go to *System Settings ➔ Keyboard*. Under *"Press fn key to..."*, set it to **"Do Nothing"** to prevent macOS from opening the Emoji panel or triggering native dictation.
3. **Permissions:** Upon launch, Nocturne will request:
   - **Microphone:** To capture your voice.
   - **Accessibility:** To detect key events and simulate keystrokes to insert text.

---

## How to Build and Install

Clone the repository and build the release app:

```bash
# Run a quick 5-second CLI smoke test to verify ASR
make cli

# Compile and run the app bundle
make run

# Install Nocturne.app to your Applications folder
make install
```

---

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
