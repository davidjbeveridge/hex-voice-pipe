#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="release"
RUN_AFTER=false
INSTALL_APP=false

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
        --install)
            INSTALL_APP=true
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./scripts/bundle-app.sh [--debug|--release] [--install] [--run]

Options:
  --debug     Build debug configuration (default: release)
  --release   Build release configuration
  --install   Copy built HexVoicePipe.app to /Applications/HexVoicePipe.app
  --run       Launch the bundled app after signing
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

echo "Building HexVoicePipe ($CONFIGURATION)..."
swift build -c "$CONFIGURATION" --product HexVoicePipe

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
EXECUTABLE="$BIN_DIR/HexVoicePipe"

if [[ ! -x "$EXECUTABLE" ]]; then
    echo "Error: executable not found at $EXECUTABLE" >&2
    exit 1
fi

APP_BUNDLE="$ROOT_DIR/dist/HexVoicePipe.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/HexVoicePipe"
chmod +x "$APP_BUNDLE/Contents/MacOS/HexVoicePipe"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

echo "Signing $APP_BUNDLE (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Bundled: $APP_BUNDLE"

if [[ "$INSTALL_APP" == true ]]; then
    TARGET_APP="/Applications/HexVoicePipe.app"
    rm -rf "$TARGET_APP"
    cp -R "$APP_BUNDLE" "$TARGET_APP"
    echo "Installed: $TARGET_APP"
    if [[ "$RUN_AFTER" == true ]]; then
        open "$TARGET_APP"
    fi
elif [[ "$RUN_AFTER" == true ]]; then
    open "$APP_BUNDLE"
fi
