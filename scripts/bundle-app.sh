#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="release"
RUN_AFTER=false
RESTART_AFTER=false
INSTALL_APP=false
INSTALL_CLI=false

for arg in "$@"; do
    case "$arg" in
        --debug)
            CONFIGURATION="debug"
            ;;
        --release)
            CONFIGURATION="release"
            ;;
        --run)
            RUN_AFTER=true
            ;;
        --restart)
            RESTART_AFTER=true
            RUN_AFTER=true
            ;;
        --install)
            INSTALL_APP=true
            INSTALL_CLI=true
            ;;
        --install-cli)
            INSTALL_CLI=true
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./scripts/bundle-app.sh [--debug|--release] [--install] [--install-cli] [--run|--restart]

Options:
  --debug        Build debug configuration (default: release)
  --release      Build release configuration
  --install      Copy built HexVoicePipe.app to /Applications/HexVoicePipe.app and install CLI symlink
  --install-cli  Symlink hex-voice-pipe into ~/.local/bin/hex-voice-pipe
  --run          Launch the bundled app after signing
  --restart      Quit any running HexVoicePipe instance, then launch the installed/bundled app
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

if [[ -z "${SDKROOT:-}" ]] && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]]; then
    CLT_26_5_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    if [[ -d "$CLT_26_5_SDK" ]]; then
        export SDKROOT="$CLT_26_5_SDK"
        echo "Using CommandLineTools SDK: $SDKROOT"
    fi
fi

echo "Building HexVoicePipe and hex-voice-pipe ($CONFIGURATION)..."
swift build -c "$CONFIGURATION" --product HexVoicePipe
swift build -c "$CONFIGURATION" --product hex-voice-pipe

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
APP_EXECUTABLE="$BIN_DIR/HexVoicePipe"
CLI_EXECUTABLE="$BIN_DIR/hex-voice-pipe"

if [[ ! -x "$APP_EXECUTABLE" ]]; then
    echo "Error: GUI executable not found at $APP_EXECUTABLE" >&2
    exit 1
fi
if [[ ! -x "$CLI_EXECUTABLE" ]]; then
    echo "Error: CLI executable not found at $CLI_EXECUTABLE" >&2
    exit 1
fi

APP_BUNDLE="$ROOT_DIR/dist/HexVoicePipe.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$APP_EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/HexVoicePipe"
cp "$CLI_EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/hex-voice-pipe"
chmod +x "$APP_BUNDLE/Contents/MacOS/HexVoicePipe" "$APP_BUNDLE/Contents/MacOS/hex-voice-pipe"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

echo "Signing $APP_BUNDLE (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Bundled: $APP_BUNDLE"

LAUNCH_TARGET="$APP_BUNDLE"

if [[ "$INSTALL_APP" == true ]]; then
    TARGET_APP="/Applications/HexVoicePipe.app"
    if [[ "$RESTART_AFTER" == true ]]; then
        pkill -x HexVoicePipe 2>/dev/null || true
        sleep 0.4
    fi
    rm -rf "$TARGET_APP"
    cp -R "$APP_BUNDLE" "$TARGET_APP"
    touch "$TARGET_APP"
    echo "Installed: $TARGET_APP"
    LAUNCH_TARGET="$TARGET_APP"
fi

if [[ "$INSTALL_CLI" == true ]]; then
    LOCAL_BIN="$HOME/.local/bin"
    mkdir -p "$LOCAL_BIN"
    ln -sf "$LAUNCH_TARGET/Contents/MacOS/hex-voice-pipe" "$LOCAL_BIN/hex-voice-pipe"
    echo "Installed CLI: $LOCAL_BIN/hex-voice-pipe -> $LAUNCH_TARGET/Contents/MacOS/hex-voice-pipe"
fi

if [[ "$RUN_AFTER" == true ]]; then
    if [[ "$RESTART_AFTER" == true ]]; then
        pkill -x HexVoicePipe 2>/dev/null || true
        sleep 0.4
    fi
    open -n "$LAUNCH_TARGET"
    echo "Launched: $LAUNCH_TARGET"
fi
