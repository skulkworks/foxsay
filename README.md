# FoxSay

<a href="https://discord.gg/vUShQGeUPC">
  <img src="https://img.shields.io/badge/Discord-Join-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Discord" height="40">
</a>
<a href="https://github.com/skulkworks/foxsay/releases/latest">
  <img src="https://img.shields.io/github/v/release/skulkworks/foxsay?label=Download&style=for-the-badge" alt="Download" height="40">
</a>

A macOS mac app for on-device speech-to-text dictation, built for developers and content creators. Hold a hotkey, speak, and FoxSay transcribes your voice and pastes the result directly into any app. All processing happens locally on your Mac - no cloud services, no data leaving your machine (unless you want it to by connecting external AI providers).

![FoxSay screenshot](screenshot-1.webp)

## Features

- **On-device transcription** using Parakeet, Nemotron, Whisper, GigaAM or tinyasr
- **Hold-to-talk hotkey** with configurable modifier keys and activation modes (hold, toggle, double-tap)
- **Voice modes** for context-aware dictation for Markdown
- **Three studio meters** (LED Meter, Analyzer and Waveform) for a more interactive experience when dictating
- **Vocal Corrections** to clean up spoken self-corrections and false starts with AI
- **LLM-powered text modifications** using local AI models (Qwen, Gemma, Llama, Phi, Mistral) via Apple MLX, or remote models via API (BYOK)
- **Automatic text injection** into the frontmost app via paste
- **Prompts** preset prompts provided to enhance your text, or create your own
- **Application overrides** to allow you to configure the prompt and model for specific applications
- **Transcription history** with audio playback
- **Dictionary** to create your own custom simple text transformations

## Requirements

- macOS 14.0+
- Apple Silicon Mac (for Neural Engine acceleration)
- Xcode 26+ (Swift 6.3) to build from source

## Building

Open the workspace in Xcode and build:

```bash
open FoxSay.xcworkspace
```

The workspace includes:
- `FoxSay.xcodeproj` - the app target
- `FoxSayPackage` - Swift package containing all feature code

### Debug builds are a separate app

Debug builds are `FoxSay (DEV).app` with the bundle identifier `com.skulkworks.FoxSay.dev`; Release is unchanged. macOS keys privacy permissions on bundle identifier and code signature, so a debug build sharing the released app's identifier reads as the same app with a changed signature — Microphone and Accessibility get revoked, and every rebuild prompts again. As a separate identifier it gets its own entries in System Settings, granted once and left alone, and the released copy keeps its own.

What is shared and what is not:

| | Shared with the release build |
|---|---|
| Speech and AI models | Yes — no re-download |
| History, statistics, audio | Yes — `~/Library/Application Support/FoxSay` |
| Settings | **No** — separate `UserDefaults` domain, so the dev build runs the setup wizard on first launch and keeps its own hotkeys, model choice and toggles |

Automatic update checks are off in debug builds. The dev build shares the released appcast, so left alone Sparkle would find the released version, call it an update, and install it over the build products directory. The About pane's "Check for Updates…" button still works if that flow needs testing.

## Architecture

### How Transcription Works

```
Microphone → AVAudioEngine (16kHz mono) → TranscriptionEngine → CorrectionPipeline → TextInjector → Target App
```

1. **Audio capture**: `AudioEngine` records via `AVAudioEngine` with a tap on the input node, collecting 16kHz mono float samples into a thread-safe buffer.

2. **Transcription**: The audio buffer is passed to whichever `TranscriptionEngine` implementation is selected. Parakeet uses NVIDIA's TDT (Time-Domain Transducer) model accelerated on Apple Neural Engine via CoreML. Whisper uses OpenAI's Whisper models via WhisperKit.

3. **Correction pipeline**: A multi-stage pipeline processes the raw transcript:
   - **Mode detection** - identifies voice mode triggers (e.g. saying "markdown" activates Markdown mode)
   - **Pre-processing** - converts spoken commands to symbols ("hash hash" to "##", "bold on/off" to "**", etc.)
   - **Spoken punctuation** - optionally converts spoken punctuation words to marks ("comma" to ",", "quote"/"unquote" to `"`)
   - **LLM/rule-based correction** - optionally applies Qwen2.5-Coder-1.5B for context-aware cleanup, with rule-based fallback
   - **Post-processing** - collapses consecutive symbols, trims whitespace

4. **Text injection**: `TextInjector` copies the result to the pasteboard and simulates Cmd+V via `CGEvent` to paste into the frontmost app.

### Transcription Engines

The following engines implement `TranscriptionEngine`.

| Engine | Library | Models | Size |
|--------|---------|--------|------|
| **Parakeet** | FluidAudio | TDT-CTC 110M (English), V2 (English), V3 (25 languages), Japanese | 230-620 MB |
| **Whisper** | WhisperKit | tiny, base, small, large-turbo | 39-809 MB |
| **Nemotron Streaming** | FluidAudio | Live English transcription | 590 MB |
| **GigaAM-v4 RNN-T** | ONNX Runtime | Russian and English, automatic | 254 MB |
| **GigaAM Multilingual v2** | ONNX Runtime | 21 languages, automatic | 804 MB |
| **tinyasr** | TinyASRSwift | 75 languages with dialect and script options | 30–40 MB per pack |

`ModelManager` handles engine selection, model downloads, and routing transcription requests to the active engine. Models are stored in `~/Library/Application Support/`.

### GigaAM and tinyasr

All three models return text when you finish speaking. In **Speech Models** or
the setup assistant, select a GigaAM model and click **Download**, or select
**tinyasr** and open the language picker. Search by name or code. Choosing a
language downloads its pack and, on first use, the shared Silero voice detector
(about 2 MB). Russian is the initial tinyasr language. Launching FoxSay or
opening the picker does not start a download.

The 38 tinyasr packs cover 94 options including dialects and writing systems.
German and French share one pack, for example. Switching between them works
offline after the first download. FoxSay remembers your language and reuses
compatible packs, including the original English, Russian and Ukrainian pack.

The [GigaAM](https://github.com/salute-developers/GigaAM) engines use third-party
INT8 exports of the formatted RNN-T models from
[TypeWhisper](https://huggingface.co/TypeWhisper/gigaam-v4-onnx) and
[DonYin](https://huggingface.co/DonYin/gigaam-multilingual-v2-onnx).
Accelerate computes the log-mel features and ONNX Runtime runs on the CPU.
Clips over 20 seconds split at low-energy points. [tinyasr](https://github.com/dkaraush/tinyasr)
uses the native INT4 [language packs and Silero VAD](https://huggingface.co/TelegramMessenger/TinyASR/tree/main/models).

`LocalSpeechModel.swift` and `TinyASRLanguage.swift` pin the download revisions
and SHA-256 digests. The cache is `~/Library/Application Support/FoxSay/Models/<model-id>`.
Cancelling keeps verified files. A retry restarts the interrupted file. These
engines run offline without a Python environment. Any remote AI post-processing
configured separately in FoxSay still applies to the transcript.

To exercise all three installed models using a synthetic Russian fixture, run
the package tests from the repository root with Xcode and the macOS Milena voice.

```bash
mkdir -p build
say -v Milena --data-format=LEF32@16000 -o build/ru.caf "Сегодня хорошая погода."
(cd FoxSayPackage && TEST_RUNNER_FOXSAY_ASR_TEST_AUDIO="$PWD/../build/ru.caf" \
  xcodebuild -scheme FoxSayFeature -destination 'platform=macOS,arch=arm64' test)
```

Omit `TEST_RUNNER_FOXSAY_ASR_TEST_AUDIO` for the regular suite without model files.
The speed and accuracy dots in the catalog are qualitative estimates.

### Apple Silicon Acceleration

**Parakeet (FluidAudio)**
- All inference runs on Apple Neural Engine (ANE) via CoreML
- Uses `.cpuAndNeuralEngine` compute units for maximum throughput
- Achieves real-time factor of 0.02-0.05x (20-50x faster than real-time)

**Whisper (WhisperKit)**
- Explicitly configured for Neural Engine acceleration with optimized `ModelComputeOptions`:
  - Mel spectrogram extraction: CPU + Neural Engine
  - Audio encoder: CPU + Neural Engine
  - Text decoder: CPU + Neural Engine
  - Prefill: CPU + Neural Engine
- CoreML models are compiled for ANE execution
- Large-v3-turbo achieves up to 72x real-time on M2 Ultra with GPU+ANE config

**LLM Text Modifications (MLX)**
- All AI models run on Metal GPU via Apple MLX framework
- Available models include Qwen, Gemma, Llama, Phi, and Mistral (ranging from 1B to 12B parameters)
- 4-bit quantization reduces memory footprint while maintaining quality
- Unified memory architecture enables efficient CPU-GPU data sharing

The combination of Neural Engine for speech recognition and Metal GPU for LLM inference allows FoxSay to run multiple AI models simultaneously with minimal power consumption.

### Parakeet Engine Details

Parakeet is the default and recommended engine. It uses NVIDIA's Parakeet models converted to CoreML format for on-device inference:

| Variant | Size | Notes |
|---------|------|-------|
| TDT-CTC 110M | ~230 MB | English-only, fused preprocessor+encoder, smallest and fastest |
| V2 | ~450 MB | English-only, highest recall (default) |
| V3 | ~480 MB | 25 European languages |
| Japanese | ~620 MB | Japanese-only, more accurate than V3 for Japanese |

- **FluidAudio** (`FluidInference/FluidAudio`) provides the Swift interface to the CoreML model
- Model files are downloaded on first use via `AsrModels.downloadAndLoad()`
- Audio buffers are pre-padded to minimum 240K samples (workaround for a FluidAudio bug with trailing punctuation on short audio)
- Transcription runs via `AsrManager.transcribe(_:decoderState:)`, which takes an inout `TdtDecoderState`. FoxSay creates a fresh one per utterance, sized by the variant's `decoderLayers` (1 for TDT-CTC 110M, 2 for the rest)

### LLM Correction System

When enabled, FoxSay runs a local LLM for post-transcription corrections:

- **Models**: Choose from multiple models (Qwen, Gemma, Llama, Phi, Mistral) ranging from 1B to 12B parameters
- **Framework**: Apple MLX via `mlx-swift-lm` with Metal GPU acceleration
- **Quantization**: All models use 4-bit quantization for reduced memory footprint
- **Purpose**: Context-aware corrections using mode-specific prompts (e.g. fixing code syntax in JavaScript mode)

Available AI models:
| Model | Size | Notes |
|-------|------|-------|
| LFM2 1.2B | 660 MB | Liquid AI's on-device model, extremely fast |
| Llama 3.2 1B Instruct | 710 MB | Meta's tiny model, fastest Llama |
| Gemma 3 1B Instruct | 733 MB | Google's compact model |
| Qwen 2.5 1.5B Instruct | 900 MB | Fast, general-purpose |
| Qwen 2.5 Coder 1.5B | 900 MB | Optimized for code |
| Qwen3 1.7B | 914 MB | Current Qwen generation, fast |
| Gemma 2 2B Instruct | 1.4 GB | Memory efficient |
| Qwen3.5 2B | 1.8 GB | Newest Qwen generation, 200+ languages |
| Qwen 2.5 3B Instruct | 1.8 GB | Balanced performance |
| Qwen 2.5 Coder 3B | 1.8 GB | Better code handling |
| Llama 3.2 3B Instruct | 1.9 GB | Meta's small model |
| Qwen3 4B Instruct | 2.3 GB | Updated instruct, dual-mode reasoning |
| Phi 4 Mini (3.8B) | 2.3 GB | Excellent reasoning |
| Gemma 4 E2B | 3.6 GB | Google's newest edge model |
| Mistral NeMo 12B | 7.0 GB | Highest quality |

### Voice Modes

Voice modes change how spoken text is interpreted. Activate by saying the mode name at the start of your dictation:

| Mode | Trigger | Purpose |
|------|---------|---------|
| Markdown | "markdown" / "md" | Converts voice commands to Markdown syntax |

In Markdown mode, spoken commands like "h2", "bold on/off", "bullet", "code block python", and many others are converted to their Markdown equivalents. See `FoxSayPackage/Docs/MarkdownVoiceCommands.md` for the full reference.

### Spoken Punctuation

Off by default, enabled with the **Spoken Punctuation** toggle in General settings. When on, punctuation words you speak become the marks themselves, with the spacing tidied up so "hello comma there" gives `hello, there` rather than `hello , there`.

| Say | Get |
|-----|-----|
| comma | `,` |
| period / full stop | `.` |
| question mark | `?` |
| exclamation mark / point | `!` |
| colon, semicolon | `:` `;` |
| ellipsis / dot dot dot | `...` |
| quote … unquote | `"…"` |
| open quote … close quote | `"…"` |
| apostrophe | `'` |
| open/close paren, parens, parenthesis, parentheses | `(` `)` |
| quote, parentheses, brackets, braces (on their own) | opens if the pair is closed, closes if it is open |
| open/close bracket, brackets, square bracket | `[` `]` |
| open/close brace, braces, curly brace | `{` `}` |
| hyphen | `-` (no surrounding spaces) |
| dash | ` - ` (spaced) |
| dash dash, double dash, em dash | ` — ` (spaced) |
| en dash | `–` (no spaces, for ranges) |
| new line, line break | newline |
| new paragraph | blank line |

Both speech engines punctuate from prosody on their own, so dictating "comma" produces the engine's comma for the pause *and* the literal word — "Testing comma period" arrives as `Testing, comma, period.` A spoken mark is an explicit instruction, so it replaces whatever punctuation the engine put next to it instead of stacking on top of it. The conversion runs in two passes for this reason: rules leave placeholders that swallow the surrounding whitespace and engine punctuation, then a second pass expands them and decides the spacing.

The trade-off is unavoidable and it's why the toggle is off by default: with it on, "the closing period of the quarter" becomes "the closing . of the quarter". Turn it on if you dictate punctuation deliberately, leave it off if you don't. "left" and "right" work anywhere "open" and "close" do. Sentence marks replace any punctuation the engine put in the same slot, while brackets, quotes and dashes only swallow the engine's pause comma and leave a genuine `.`, `?` or `!` alone.

Pairs track how many of each are open rather than relying on the words "open" and "close", so any combination resolves: "open parentheses … parentheses", "parentheses … close parentheses", or a bare "parentheses" at both ends. Each pair keeps its own depth, so they nest.

That matters because parentheses are the weak spot, and not for want of rules. "paren" and "parenthesis" are rare enough words that both engines mangle them — "open paren" comes back as *Perrin*, "open parenthesis" as *Princess*, "close parenthesis" as *Clothes Princess* — and the word "open" is frequently dropped altogether, leaving a bare *parentheses* at both ends. The homophones are matched after an opener or closer, and the depth counter covers the dropped opener. Square brackets transcribe the most reliably of the three pairs. The rules live in `RuleBasedCorrector.punctuationRules`.

In Markdown mode, block syntax wins at the start of a line: saying "quote" there still produces a `>` blockquote.

### Hotkey System

`HotkeyManager` uses `NSEvent.addGlobalMonitorForEvents()` to detect modifier key presses globally without requiring Accessibility permissions (Accessibility is only needed for the paste injection step).

Activation modes:
- **Hold** - record while key is held
- **Toggle** - tap to start, tap to stop
- **Double-tap** - double-tap to start/stop
- **Hold or Toggle** - auto-detects based on press duration (default 0.3s threshold)

Escape key cancels an in-progress recording.

### Project Structure

```
FoxSay/                          # App target
  FoxSayApp.swift                # @main entry point, AppDelegate, window setup
  Assets.xcassets/               # App icons, menu bar icon, colors

FoxSayPackage/                   # Swift package with all feature code
  Sources/FoxSayFeature/
    Core/
      AudioEngine.swift          # AVAudioEngine recording, 16kHz conversion
      AppDetector.swift          # Frontmost app monitoring
      HotkeyManager.swift        # Global hotkey detection
      MenuBarManager.swift       # NSStatusItem menu bar icon
      TextInjector.swift         # Pasteboard + CGEvent paste injection
      SoundEffectManager.swift   # Audio feedback for overlay open/close
      HistoryManager.swift       # Transcription history persistence
    Engines/
      TranscriptionEngine.swift  # Protocol definition
      ParakeetEngine.swift       # FluidAudio / Parakeet TDT
      WhisperKitEngine.swift     # WhisperKit / Whisper
      LocalSpeechEngine.swift    # GigaAM and tinyasr sessions
      LocalSpeechModel.swift     # Pinned assets and installation
      TinyASRLanguage.swift      # Language codes and shared tinyasr packs
      GigaAMRecognizer.swift     # Log-mel features and RNN-T decoding
      EngineManager.swift        # Model selection and routing
    Processing/
      CorrectionPipeline.swift   # Multi-stage text processing
      LLMCorrector.swift         # LLM inference for corrections
      LLMModelManager.swift      # Qwen model download and management
      RuleBasedCorrector.swift   # Regex/pattern corrections
      VoiceModeManager.swift     # Voice mode detection and prompts
    Models/
      AppState.swift             # Central app state (@MainActor singleton)
      TranscriptionResult.swift  # Transcription output model
      DevAppConfig.swift         # Developer app whitelist config
    Views/
      MainWindowView.swift       # Main window with sidebar
      ContentView.swift          # Status display
      OverlayView.swift          # Floating recording indicator
      SettingsView.swift         # Settings navigation
      HistoryView.swift          # Transcription history
      SetupWizardView.swift      # First-launch setup
      ...
    Resources/
      overlay-open.wav           # Sound effects
      overlay-close.wav
  Docs/
    MarkdownVoiceCommands.md     # Voice command reference
```

### Dependencies

| Package | Source | Purpose |
|---------|--------|---------|
| WhisperKit | `argmaxinc/WhisperKit` (v0.12.0+) | Whisper speech recognition |
| FluidAudio | `FluidInference/FluidAudio` (v0.15.5+) | Parakeet speech recognition |
| ONNX Runtime | `w20labs/onnxruntime-swift-package-manager` (1.24.2, mirror with Microsoft archive checksums) | GigaAM inference |
| TinyASRSwift | `cayde-6/TinyASRSwift` (0.3.0) | Native tinyasr runtime |
| mlx-swift-lm | `ml-explore/mlx-swift-lm` (v3.31.4+) | Local LLM inference via Apple MLX |
| swift-huggingface | `huggingface/swift-huggingface` (v0.9.0+) | Hugging Face Hub client for model downloads |
| swift-transformers | `huggingface/swift-transformers` (v1.1.6+) | Tokenizers |

`Package.resolved` is committed, so a clean checkout builds against a known-good set
rather than resolving to whatever is newest that day.

## License

Apache License 2.0. See [LICENSE](LICENSE) for details.
