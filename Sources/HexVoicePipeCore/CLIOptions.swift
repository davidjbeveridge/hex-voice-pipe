import Foundation

public enum CLIOutputDestination: Equatable, Sendable {
    case stdout
    case exec(String)
    case webhook(String)
    case openCodeExisting(sessionId: String)
    case openCodeNew(title: String?)
}

public struct CLIStreamOptions: Equatable, Sendable {
    public var annotationStart: String?
    public var annotationEnd: String?
    public var commandStart: String?
    public var commandEnd: String?
    public var snapTrigger: String?
    public var unframed: UnframedSpeechBehavior?
    public var autoScreenshot: Bool?
    public var captureTarget: CaptureTarget?
    public var annotationsDir: String?
    public var sessionId: String?
    public var workingDir: String?
    public var openCodeURL: String?
    public var openCodeCommandTemplate: String?
    public var output: CLIOutputDestination = .stdout
    public var flushOnExit: Bool = true
    public var showPartials: Bool = false
    public var quiet: Bool = false
    public var useAppSettings: Bool = false

    public init() {}

    public func resolvedSettings(base: AppSettings = .default, currentDirectory: String = FileManager.default.currentDirectoryPath) -> AppSettings {
        var s = base
        if let annotationStart { s.annotationStartRaw = annotationStart }
        if let annotationEnd { s.annotationEndRaw = annotationEnd }
        if let commandStart { s.commandStartRaw = commandStart }
        if let commandEnd { s.commandEndRaw = commandEnd }
        if let snapTrigger { s.snapTriggerRaw = snapTrigger }
        if let unframed { s.unframedSpeechBehavior = unframed }
        if let autoScreenshot { s.autoScreenshotOnAnnotation = autoScreenshot }
        if let captureTarget { s.captureTarget = captureTarget }
        if let annotationsDir { s.annotationsFolderPath = annotationsDir }
        if let openCodeURL { s.openCodeServerURL = openCodeURL }
        if let openCodeCommandTemplate { s.openCodeCommandTemplate = openCodeCommandTemplate }

        let effectiveWorkingDir = workingDir ?? currentDirectory
        s.openCodeWorkingDirectory = effectiveWorkingDir
        s.pipeWorkingDirectory = effectiveWorkingDir

        switch output {
        case .stdout:
            break
        case .exec(let cmd):
            s.receiverMode = .unixPipe
            s.pipeCommandTemplate = cmd
        case .webhook(let url):
            s.receiverMode = .httpWebhook
            s.webhookURLTemplate = url
        case .openCodeExisting(let id):
            s.receiverMode = .openCode
            s.openCodeSessionId = id
        case .openCodeNew:
            s.receiverMode = .openCode
        }
        return s
    }
}

public struct CLISessionsListOptions: Equatable, Sendable {
    public var directoryFilter: String?
    public var openCodeURL: String?
    public var json: Bool = false

    public init(directoryFilter: String? = nil, openCodeURL: String? = nil, json: Bool = false) {
        self.directoryFilter = directoryFilter
        self.openCodeURL = openCodeURL
        self.json = json
    }
}

public struct CLISessionsNewOptions: Equatable, Sendable {
    public var title: String?
    public var workingDir: String?
    public var openCodeURL: String?
    public var json: Bool = false

    public init(title: String? = nil, workingDir: String? = nil, openCodeURL: String? = nil, json: Bool = false) {
        self.title = title
        self.workingDir = workingDir
        self.openCodeURL = openCodeURL
        self.json = json
    }
}

public struct CLIStatusOptions: Equatable, Sendable {
    public var openCodeURL: String?
    public var json: Bool = false

    public init(openCodeURL: String? = nil, json: Bool = false) {
        self.openCodeURL = openCodeURL
        self.json = json
    }
}

public enum CLICommand: Equatable, Sendable {
    case help
    case version
    case stream(CLIStreamOptions)
    case frame(CLIStreamOptions)
    case sessionsList(CLISessionsListOptions)
    case sessionsNew(CLISessionsNewOptions)
    case status(CLIStatusOptions)
}

public enum CLIParseError: Error, LocalizedError, Equatable, Sendable {
    case unknownCommand(String)
    case unknownOption(String)
    case missingValue(String)
    case invalidValue(option: String, value: String)

    public var errorDescription: String? {
        switch self {
        case .unknownCommand(let cmd):
            return "Unknown subcommand: \(cmd). Run `hex-voice-pipe --help` for usage."
        case .unknownOption(let opt):
            return "Unknown option: \(opt). Run `hex-voice-pipe --help` for usage."
        case .missingValue(let opt):
            return "Option \(opt) requires a value."
        case .invalidValue(let opt, let value):
            return "Invalid value '\(value)' for \(opt)."
        }
    }
}

public enum CLIHelp {
    public static let version = "hex-voice-pipe 0.2.0"

    public static let usageText = """
    hex-voice-pipe — Live voice-to-Unix-pipe CLI backed by Hex's local /streams API

    USAGE:
      hex-voice-pipe [stream] [OPTIONS]
      hex-voice-pipe frame [OPTIONS]
      hex-voice-pipe sessions list [OPTIONS]
      hex-voice-pipe sessions new [OPTIONS]
      hex-voice-pipe status [OPTIONS]

    SUBCOMMANDS:
      stream                   Capture mic audio via AVAudioEngine, stream to Hex /streams,
                               frame spoken delimiters, and emit 1 NDJSON line per closed block
                               (default when no subcommand is given).
      frame                    Read finalized transcript lines from stdin and run them through
                               the pause-immune delimiter state machine without microphone input.
      sessions list            List existing OpenCode sessions and their working directories.
      sessions new             Create a new OpenCode session bound to a working directory.
      status                   Check Hex local API, OpenCode service, and macOS permissions.

    OUTPUT & SESSION OPTIONS:
      --output <mode>          Output mode: `stdout` (default; pipes 1 NDJSON line/block)
      --exec <command>         Dispatch each NDJSON block to a shell command via stdin
                               (supports `{{sessionId}}`, runs in `--working-dir`)
      --webhook <url>          POST each JSON block to an HTTP webhook URL
      --opencode-session <id>  Dispatch blocks into an existing OpenCode session ID
      --new-opencode-session [title]
                               Create a new OpenCode session in `--working-dir` and pipe into it
      --opencode-command <cmd> Command template for OpenCode mode
                               (default: "opencode run --session {{sessionId}}")
      --opencode-url <url>     Override OpenCode service URL (default: auto-discover)
      -C, --working-dir <dir>  Working directory for new OpenCode sessions and `--exec`
                               (default: current working directory)
      --session-id <id>        Override emitted NDJSON `sessionId` (default: UTC timestamp)
      --use-app-settings       Seed defaults from the Hex Voice Pipe menu bar app settings

    DELIMITER & CAPTURE OPTIONS:
      --annotation-start <csv> Comma-separated start phrases (default: "annotation, note")
      --annotation-end <csv>   Comma-separated end phrases (default: "end annotation, end note")
      --command-start <csv>    Comma-separated command starts (default: "command, action")
      --command-end <csv>      Comma-separated command ends (default: "end command, end action")
      --snap-trigger <csv>     In-block screenshot trigger phrases (default: "take screenshot, snap")
      --unframed <mode>        Unframed speech in idle: `ignore` (default) | `auto-annotation`
      --auto-screenshot        Capture a screenshot when an annotation begins (default in stream)
      --no-auto-screenshot     Disable automatic screenshot capture (default in frame)
      --capture-target <tgt>   `frontmost-window` (default) | `active-display`
      --annotations-dir <dir>  Folder for captured PNG assets (default: ~/Documents/HexAnnotations)
      --flush-on-exit          Flush any open buffer on SIGINT/EOF (default)
      --no-flush-on-exit       Discard incomplete buffer on SIGINT/EOF
      --show-partials          Print live partial transcripts to stderr while streaming
      -q, --quiet              Suppress informational status messages on stderr

    SESSION MANAGEMENT OPTIONS (`sessions list` / `sessions new`):
      --dir <path>             Filter (`list`) or bind (`new`) session directory (default: $PWD)
      --title <text>           Title for a newly created OpenCode session
      --json                   Emit machine-readable JSON output

    GENERAL:
      -h, --help               Show this help message and exit
      -V, --version            Show version information and exit

    UNIX PIPE EXAMPLES:
      # Standard Unix pipe to jq / logger / another script
      hex-voice-pipe | jq -r '.text'

      # Redirect NDJSON stream to FD 3 inside a subshell wrapper
      ( hex-voice-pipe --no-auto-screenshot 1>&3 ) 3> >(tee -a session.ndjson)

      # Create a new OpenCode session in the current repo and pipe voice blocks into it
      hex-voice-pipe -C "$PWD" --new-opencode-session "UI Review"

      # Pipe transcript lines offline through delimiter framing
      printf "Annotation button clipped\\nEnd annotation\\n" | hex-voice-pipe frame
    """
}

public enum CLIParser {
    public static func parse(_ args: [String]) throws -> CLICommand {
        guard !args.isEmpty else {
            return .stream(CLIStreamOptions())
        }

        let first = args[0]
        if first == "-h" || first == "--help" || first == "help" {
            return .help
        }
        if first == "-V" || first == "--version" {
            return .version
        }

        if first == "status" {
            return try parseStatus(Array(args.dropFirst()))
        }
        if first == "sessions" {
            return try parseSessions(Array(args.dropFirst()))
        }
        if first == "frame" {
            return try parseStreamOrFrame(Array(args.dropFirst()), isFrame: true)
        }
        if first == "stream" {
            return try parseStreamOrFrame(Array(args.dropFirst()), isFrame: false)
        }
        if first.hasPrefix("-") {
            return try parseStreamOrFrame(args, isFrame: false)
        }

        throw CLIParseError.unknownCommand(first)
    }

    private static func parseStatus(_ args: [String]) throws -> CLICommand {
        var opts = CLIStatusOptions()
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-h", "--help":
                return .help
            case "-V", "--version":
                return .version
            case "--json":
                opts.json = true
            case "--opencode-url":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.openCodeURL = args[i]
            default:
                throw CLIParseError.unknownOption(arg)
            }
            i += 1
        }
        return .status(opts)
    }

    private static func parseSessions(_ args: [String]) throws -> CLICommand {
        guard let sub = args.first else {
            return .sessionsList(CLISessionsListOptions())
        }
        if sub == "-h" || sub == "--help" {
            return .help
        }

        let rest = Array(args.dropFirst())
        switch sub {
        case "list":
            var opts = CLISessionsListOptions()
            var i = 0
            while i < rest.count {
                let arg = rest[i]
                switch arg {
                case "-h", "--help":
                    return .help
                case "--json":
                    opts.json = true
                case "-C", "--dir", "--working-dir":
                    i += 1
                    guard i < rest.count else { throw CLIParseError.missingValue(arg) }
                    opts.directoryFilter = rest[i]
                case "--opencode-url":
                    i += 1
                    guard i < rest.count else { throw CLIParseError.missingValue(arg) }
                    opts.openCodeURL = rest[i]
                default:
                    throw CLIParseError.unknownOption(arg)
                }
                i += 1
            }
            return .sessionsList(opts)

        case "new":
            var opts = CLISessionsNewOptions()
            var i = 0
            while i < rest.count {
                let arg = rest[i]
                switch arg {
                case "-h", "--help":
                    return .help
                case "--json":
                    opts.json = true
                case "--title":
                    i += 1
                    guard i < rest.count else { throw CLIParseError.missingValue(arg) }
                    opts.title = rest[i]
                case "-C", "--dir", "--working-dir":
                    i += 1
                    guard i < rest.count else { throw CLIParseError.missingValue(arg) }
                    opts.workingDir = rest[i]
                case "--opencode-url":
                    i += 1
                    guard i < rest.count else { throw CLIParseError.missingValue(arg) }
                    opts.openCodeURL = rest[i]
                default:
                    throw CLIParseError.unknownOption(arg)
                }
                i += 1
            }
            return .sessionsNew(opts)

        default:
            throw CLIParseError.unknownCommand("sessions \(sub)")
        }
    }

    private static func parseStreamOrFrame(_ args: [String], isFrame: Bool) throws -> CLICommand {
        var opts = CLIStreamOptions()
        if isFrame {
            opts.autoScreenshot = false
        }

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-h", "--help":
                return .help
            case "-V", "--version":
                return .version
            case "--annotation-start":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.annotationStart = args[i]
            case "--annotation-end":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.annotationEnd = args[i]
            case "--command-start":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.commandStart = args[i]
            case "--command-end":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.commandEnd = args[i]
            case "--snap-trigger":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.snapTrigger = args[i]
            case "--unframed":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                switch args[i].lowercased() {
                case "ignore":
                    opts.unframed = .ignore
                case "auto-annotation", "autoannotation", "auto":
                    opts.unframed = .autoAnnotation
                default:
                    throw CLIParseError.invalidValue(option: arg, value: args[i])
                }
            case "--auto-screenshot":
                opts.autoScreenshot = true
            case "--no-auto-screenshot":
                opts.autoScreenshot = false
            case "--capture-target":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                switch args[i].lowercased() {
                case "frontmost-window", "frontmostwindow", "window":
                    opts.captureTarget = .frontmostWindow
                case "active-display", "activedisplay", "display":
                    opts.captureTarget = .activeDisplay
                default:
                    throw CLIParseError.invalidValue(option: arg, value: args[i])
                }
            case "--annotations-dir":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.annotationsDir = args[i]
            case "--session-id":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.sessionId = args[i]
            case "-C", "--working-dir", "--dir":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.workingDir = args[i]
            case "--opencode-url":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.openCodeURL = args[i]
            case "--opencode-command":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.openCodeCommandTemplate = args[i]
            case "--output":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                switch args[i].lowercased() {
                case "stdout", "-":
                    opts.output = .stdout
                default:
                    throw CLIParseError.invalidValue(option: arg, value: args[i])
                }
            case "--exec":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.output = .exec(args[i])
            case "--webhook":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.output = .webhook(args[i])
            case "--opencode-session":
                i += 1
                guard i < args.count else { throw CLIParseError.missingValue(arg) }
                opts.output = .openCodeExisting(sessionId: args[i])
            case "--new-opencode-session":
                var title: String?
                if i + 1 < args.count, !args[i + 1].hasPrefix("-") {
                    i += 1
                    title = args[i]
                }
                opts.output = .openCodeNew(title: title)
            case "--flush-on-exit":
                opts.flushOnExit = true
            case "--no-flush-on-exit":
                opts.flushOnExit = false
            case "--show-partials":
                opts.showPartials = true
            case "-q", "--quiet":
                opts.quiet = true
            case "--use-app-settings":
                opts.useAppSettings = true
            default:
                throw CLIParseError.unknownOption(arg)
            }
            i += 1
        }

        return isFrame ? .frame(opts) : .stream(opts)
    }
}
