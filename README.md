# Hex Voice Pipe

A lightweight, native macOS 14+ menu bar app (`LSUIElement = true`, SwiftUI `MenuBarExtra`) that bridges live microphone speech from **[Hex](https://anoma.ly/hex)**'s local `/streams` API into structured NDJSON blocks piped to **OpenCode** or any Unix command / HTTP webhook — complete with **pause-immune spoken delimiters** and automatic **`ScreenCaptureKit`** screenshots.

<p align="center">
  <img src="docs/assets/popover-screenshot.webp" alt="Hex Voice Pipe macOS menu bar popover" width="380" />
</p>

---

## Why Hex Voice Pipe?

Standard dictation tools flush whenever you pause to think or inspect code. **Hex Voice Pipe** is built for thoughtful, stop-and-start narration during design reviews, bug bashes, and AI-assisted coding sessions:

- **Pause-Immune Framing:** Think silently for 15 seconds or 2 minutes mid-sentence. Buffers never split on silence timers — they stay open until you speak an explicit closing phrase (e.g. `"end annotation"`, `"end command"`) or click **Flush Buffer**.
- **Automatic Visual Context (`ScreenCaptureKit`):** Saying `"annotation"` immediately captures the frontmost window (or active display) using macOS 14+'s `SCScreenshotManager`, excluding Hex Voice Pipe's own menu bar popover. Say `"take screenshot"` or `"snap"` anytime inside a block to attach extra images.
- **Native 16 kHz PCM Streaming:** Captures microphone input via `AVAudioEngine` (`16,000 Hz`, mono, `s16le`), pushes `~150 ms` frames with explicit `Content-Length` to Hex's `/streams/{id}/audio`, and subscribes to live Server-Sent Events (`partial`, `segment`, `final`, `paused`, `resumed`).
- **OpenCode Session & Working Directory Binding:** Auto-discovers `~/.local/state/opencode/service.json` (with HTTP Basic auth), lets you pick any existing OpenCode session or start a new session bound to a chosen working directory (`location.directory`), and switches cleanly between **OpenCode**, **Unix Pipe**, and **Webhook** right inside the menu bar popover.
- **Standalone Unix-First CLI (`hex-voice-pipe`):** Installed to `~/.local/bin/hex-voice-pipe` alongside `/Applications/HexVoicePipe.app`. Emits NDJSON blocks to `stdout` by default so you can compose standard Unix pipes, subshells, and file-descriptor redirects (`hex-voice-pipe | jq ...`, `hex-voice-pipe 1>&3`), or dispatch directly to OpenCode / webhooks with full CLI option overrides and `--help`.
- **Strict Menu Bar Citizen:** `LSUIElement = true` (no Dock icon, no standalone window chrome) with in-popover switching between the **Live Stream View** and **Settings View**, plus a customizable global shortcut (`⌥⇧A` by default) via [`sindresorhus/KeyboardShortcuts`](https://github.com/sindresorhus/KeyboardShortcuts).

---

## Architecture

```mermaid
flowchart LR
    Mic["AVAudioEngine<br/>16 kHz Mono s16le"] -->|"150ms PCM frames<br/>Content-Length"| Hex["Hex Local API<br/>POST /streams/{id}/audio"]
    Hex -->|"SSE partial & segment"| SM["Pause-Immune<br/>DelimiterStateMachine"]
    SC["ScreenCaptureKit<br/>Frontmost Window / Display"] -->|"PNGs -> assets/&lt;sessionId&gt;/"| SM
    SM -->|"1 NDJSON line per block"| Pipe["actor PipeDispatcher"]
    Pipe -->|"stdin"| OC["OpenCode CLI / Unix Pipe"]
    Pipe -->|"HTTP POST"| Hook["OpenCode HTTP / Webhook"]
```

---

## Related Hex Project & Streaming Voice Links

Hex Voice Pipe builds directly on top of **Hex**, the local-first voice dictation engine from Anomaly:

- **Hex Product Page:** [anoma.ly/hex](https://anoma.ly/hex)
- **Hex GitHub Repository:** [anomalyco/hex](https://github.com/anomalyco/hex)
- **Hex `/streams` API Specification:** [`docs/streams.md`](https://github.com/anomalyco/hex/blob/main/docs/streams.md)
- **Install Hex on macOS:** `brew install --cask anomalyco/tap/hex`

### Related Hex Streaming Voice Issues & PRs

- [#3181 — Read transcription in real time](https://github.com/anomalyco/hex/issues/3181)
- [#3261 — TypeScript SDK (`@kitlangton/hex`): expose `/streams` and `/dictations/{id}/partials`](https://github.com/anomalyco/hex/issues/3261) & [PR #3272](https://github.com/anomalyco/hex/pull/3272)
- [#3318 — Stream live meeting transcripts with source app/URL context over the local API](https://github.com/anomalyco/hex/issues/3318)
- [#3893 — Labs: Spoken "Stop & Send" phrase to finish hands-free dictation and press Return](https://github.com/anomalyco/hex/issues/3893)
- [#2677 — Transcribe while speaking](https://github.com/anomalyco/hex/issues/2677)
- [#2961 — Stop phrase for non-streaming models (Whisper): check the last few seconds on a pause](https://github.com/anomalyco/hex/issues/2961)
- [#3170 — Android + desktop: dictate on the phone with my computer's Hex over LAN/tailnet, live text streamed back](https://github.com/anomalyco/hex/issues/3170)
- [#3570 — feat(macos): opt-in Labs Apple Speech live streaming via SpeechAnalyzer](https://github.com/anomalyco/hex/issues/3570)
- [PR #3274 — `fix(local-api)`: run long-lived streams off the HTTP worker pool](https://github.com/anomalyco/hex/pull/3274)
- [PR #3657 — `perf(dictation)`: lower pause-chunk floor to 5 s and keep live streams at key-up](https://github.com/anomalyco/hex/pull/3657)

---

## Requirements

- **macOS 14.0 (Sonoma)** or later (tested on Apple Silicon)
- **Xcode / Swift 6+** toolchain (`swift build` / `swift test`)
- **[Hex](https://anoma.ly/hex)** running locally with a loaded GGUF dictation model (`~/Library/Application Support/hex/local-api.json`)
- Optional: **[OpenCode](https://opencode.ai)** CLI (`opencode`) or local server (`opencode serve --port 4096`)

---

## Quick Start

### 1. Install Hex

```bash
brew install --cask anomalyco/tap/hex
```

Open **Hex** and ensure a local dictation model is downloaded and active.

### 2. Clone, Test, and Bundle Hex Voice Pipe

```bash
git clone https://github.com/davidjbeveridge/hex-voice-pipe.git
cd hex-voice-pipe

# Run unit tests
swift test

# Build, ad-hoc sign, and install /Applications/HexVoicePipe.app + ~/.local/bin/hex-voice-pipe
./scripts/bundle-app.sh --install --restart
```

> **Note:** Running as an `.app` bundle (`./scripts/bundle-app.sh --run`) ensures macOS registers `Info.plist` (`LSUIElement = true`, Microphone & Screen Recording usage strings) cleanly.

### 3. Grant macOS Permissions

On first use, grant:
1. **Microphone** (`System Settings → Privacy & Security → Microphone`)
2. **Screen Recording** (`System Settings → Privacy & Security → Screen & System Audio Recording`)
3. Optional **Accessibility** if your global shortcut needs elevated event monitoring.

You can check status and jump directly to each System Settings pane inside **Popover → Gear (Settings) → macOS Permissions**.

---

## Usage & Spoken Delimiter Framing

1. Click the waveform icon in your macOS menu bar (or press **`⌥⇧A`**) and toggle **Start Streaming**.
2. Speak naturally using your configured start/end delimiters (case-insensitive, trailing punctuation ignored):

| Spoken Phrase | Action |
| :--- | :--- |
| **`annotation`** or **`note`** | Starts `bufferingAnnotation`, starts the elapsed block timer, and immediately captures a PNG screenshot (when Auto-Screenshot is enabled). |
| **`command`** or **`action`** | Starts `bufferingCommand` and starts the elapsed block timer. |
| **`take screenshot`** or **`snap`** | Captures an additional screenshot while buffering, attaches its relative path, and strips the trigger phrase from the text. |
| **`end annotation`** or **`end note`** | Closes the active annotation buffer, emits one NDJSON line, and returns to `idle`. |
| **`end command`** or **`end action`** | Closes the active command buffer, emits one NDJSON line, and returns to `idle`. |

### Example Session

> *"Annotation — the sidebar spacing feels cramped at 1280px width..."*  
> *(12-second pause while checking DevTools)*  
> *"...and the primary CTA wraps onto two lines. Take screenshot. End annotation."*

Hex Voice Pipe merges all segments spoken during that block, strips `"Annotation"`, `"Take screenshot"`, and `"End annotation"`, attaches both PNGs (`ann-001-1.png` captured on start + `ann-001-2.png` captured on `"Take screenshot"`), and emits one NDJSON line.

### Manual Controls & Unframed Speech

- **Flush Buffer:** Immediately closes and emits the active buffer without waiting for an end delimiter.
- **Snap Screenshot:** Captures the underlying frontmost window (never Hex Voice Pipe's own popover) and attaches it to the active buffer, or saves it to `assets/<sessionId>/` if idle.
- **Unframed Speech (`Settings → Delimiters & Framing`):**
  - **Ignore** *(default)*: Speech outside delimiters appears in the live transcript ticker without emitting records.
  - **Auto-Annotation**: Each finalized segment spoken while `idle` captures a screenshot and emits an `annotation` NDJSON record automatically.

---

## NDJSON Output Schema

Each completed block emits a single newline-delimited JSON object (`schemaVersion: "1.0"`):

```json
{
  "schemaVersion": "1.0",
  "type": "annotation",
  "sessionId": "2026-12-14T09-32-00Z",
  "sequence": 2,
  "startedAt": "2026-12-14T09:33:10.120Z",
  "completedAt": "2026-12-14T09:33:24.890Z",
  "text": "The sidebar spacing feels cramped at 1280px width, and the primary CTA wraps onto two lines.",
  "screenshots": [
    "assets/2026-12-14T09-32-00Z/ann-002-1.png"
  ],
  "activeContext": {
    "appName": "Arc",
    "bundleId": "company.thebrowser.Browser",
    "windowTitle": "Settings — Local App"
  }
}
```

Screenshots are saved under `<AnnotationsFolder>/assets/<sessionId>/ann-<sequence>-<index>.png` (default `~/Documents/HexAnnotations/`), and subprocess pipe commands run with `cwd` set to `<AnnotationsFolder>` so relative paths resolve out of the box.

### Pipe Recipes (Menu Bar App)

Switch between **OpenCode**, **Unix Pipe**, and **Webhook** directly in the popover or Settings:

- **OpenCode Session (`OpenCode` mode):**
  - Pick an existing OpenCode session from the dropdown or click **`+ New`** to pick a working directory (`NSOpenPanel`) and create a new session bound to that directory.
  - Runs `opencode run --session {{sessionId}}` with `cwd` set to the session's bound working directory and `HEX_ANNOTATIONS_DIR` set to your annotations folder.
- **Append to a session NDJSON log (`Unix Pipe` mode):**
  ```sh
  cat >> annotations.ndjson
  ```
- **Format as Markdown with embedded images (`Unix Pipe` mode):**
  ```sh
  jq -r '"### [\(.type)] #\(.sequence) (\(.activeContext.appName // "Desktop"))\n\(.text)\n" + (.screenshots | map("![Screenshot](./\(.) )") | join("\n")) + "\n"' >> review.md
  ```
- **OpenCode HTTP Webhook (`Webhook` mode):**
  ```text
  http://127.0.0.1:4096/session/{{sessionId}}/message
  ```

---

## Standalone CLI (`hex-voice-pipe`)

`./scripts/bundle-app.sh --install` installs `/Applications/HexVoicePipe.app` and links `~/.local/bin/hex-voice-pipe`.

```bash
# View full CLI help dialogue and options
hex-voice-pipe --help

# Check Hex, OpenCode service, and macOS permission status
hex-voice-pipe status

# List OpenCode sessions (with bound directories) or create a new one in $PWD
hex-voice-pipe sessions list
hex-voice-pipe sessions new --dir "$PWD" --title "UI Review"

# Stream live mic -> Hex -> NDJSON on stdout (standard Unix pipe)
hex-voice-pipe | jq -r '.text'

# Wrap in a subshell redirecting NDJSON to file descriptor 3 while keeping stderr logs separate
( hex-voice-pipe --no-auto-screenshot 1>&3 ) 3> >(tee -a session.ndjson)

# Stream directly into a newly created OpenCode session bound to the current directory
hex-voice-pipe -C "$PWD" --new-opencode-session "Design Pass"

# Stream into an arbitrary Unix command or HTTP webhook
hex-voice-pipe --exec 'jq -c . >> blocks.ndjson' -C "$PWD"
hex-voice-pipe --webhook http://127.0.0.1:8080/hook

# Frame transcript lines offline from stdin without a microphone
printf "Annotation sidebar cramped\nEnd annotation\n" | hex-voice-pipe frame
```

---

## Hex `/streams` Protocol Notes

Hex Voice Pipe implements Hex's local HTTP + SSE streaming contract:

1. Reads `port` and `token` from `~/Library/Application Support/hex/local-api.json`.
2. Creates a stream via `POST /streams` with `{"sampleFormat":"s16le","sampleRate":16000,"channels":1}` and `Authorization: Bearer <token>`.
3. Pushes 150 ms PCM frames (`4,800` bytes) to `POST /streams/{id}/audio` using `X-Hex-Stream-Token` and an explicit `Content-Length` header (never chunked transfer encoding).
4. Keeps the 10 s lease alive with `POST /streams/{id}/heartbeat` when idle and handles `429 stream-backlog-full` / SSE `paused` / `resumed` events gracefully if Hex dictation preempts the engine.

---

## Development

```bash
# Build library + app
swift build

# Run unit test suite (DelimiterStateMachine, SSEParser, HexAPIClient, PipeDispatcher, PCMChunkAccumulator)
swift test

# Build release .app bundle into ./dist/HexVoicePipe.app
./scripts/bundle-app.sh
```

> **CommandLineTools-only Macs (without Xcode.app):** `./scripts/bundle-app.sh` automatically selects `/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk` when available. To run `swift build` / `swift test` directly with CommandLineTools, pass:
> ```bash
> SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift build
> SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test \
>   -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
> ```

## License

[MIT](LICENSE)
