#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="AgentMonitor"
APP_DIR="$APP_NAME.app"
BIN_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

# Headless verification must not stop the user's running GUI. The independent
# comms service is never killed or restarted by a viewer build.
if [ "${NO_LAUNCH:-0}" != "1" ]; then
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.2
fi

mkdir -p "$BIN_DIR" "$RES_DIR"

if [ "${COMMS_SKIP_BUNDLE:-0}" = "1" ]; then
    [ "${NO_LAUNCH:-0}" = "1" ] || { echo "COMMS_SKIP_BUNDLE is only allowed for headless compiler checks" >&2; exit 1; }
    rm -rf "$RES_DIR/CommsNode"
    rm -f "$RES_DIR/comms-bundle.json" "$RES_DIR/install-local-comms.sh"
    echo "→ compiler-only check: no distributable comms bundle"
else
    bash scripts/bundle-comms.sh "$RES_DIR"
fi

# Generate AppIcon.icns from assets/icon.png if present.
# Pads to square (larger dim) so non-square sources don't get distorted.
make_icon() {
    local SRC="$1" OUT="$2"
    local TMP; TMP=$(mktemp -d)
    local SQ="$TMP/square.png"

    local W H S
    W=$(sips -g pixelWidth  "$SRC" | awk '/pixelWidth/ {print $2}')
    H=$(sips -g pixelHeight "$SRC" | awk '/pixelHeight/ {print $2}')
    S=$(( W > H ? W : H ))
    sips -p $S $S "$SRC" --out "$SQ" >/dev/null

    local ICONSET="$TMP/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for spec in "16x16:16" "16x16@2x:32" "32x32:32" "32x32@2x:64" \
                "128x128:128" "128x128@2x:256" "256x256:256" "256x256@2x:512" \
                "512x512:512" "512x512@2x:1024"; do
        local name=${spec%:*} px=${spec#*:}
        sips -z $px $px "$SQ" --out "$ICONSET/icon_${name}.png" >/dev/null
    done

    iconutil -c icns "$ICONSET" -o "$OUT"
    rm -rf "$TMP"
}

if [ -f assets/icon.png ]; then
    echo "→ generating icon..."
    make_icon assets/icon.png "$RES_DIR/AppIcon.icns"
fi

# The app's typeface (DM Sans, SIL Open Font License) and its licence.
if [ -f assets/fonts/DMSans.ttf ]; then
    cp assets/fonts/DMSans.ttf assets/fonts/OFL.txt "$RES_DIR/"
fi

echo "→ compiling..."
# -O omitted for fast dev builds (~2-3s vs ~15s). Pass RELEASE=1 to opt-in.
OPT_FLAGS=""
if [ "${RELEASE:-0}" = "1" ]; then
    OPT_FLAGS="-O"
fi
swiftc Sources/*.swift \
    -o "$BIN_DIR/$APP_NAME" \
    -parse-as-library \
    -framework SwiftUI -framework AppKit -framework Carbon -framework UserNotifications \
    $OPT_FLAGS

cat > "$APP_DIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>AgentMonitor</string>
    <key>CFBundleDisplayName</key><string>Agent Monitor</string>
    <key>CFBundleIdentifier</key><string>com.local.agentmonitor</string>
    <key>CFBundleVersion</key><string>300</string>
    <key>CFBundleShortVersionString</key><string>3.0.0</string>
    <key>CFBundleExecutable</key><string>AgentMonitor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSAppleEventsUsageDescription</key><string>Focus the Ghostty terminal tab running a selected agent session.</string>
</dict>
</plist>
EOF

# Code signature. Prefer the stable self-signed identity created by install.sh
# (a dedicated keychain) so macOS notification + Automation grants persist across
# rebuilds. Fall back to ad-hoc ("-") if it isn't set up, keeping the repo
# portable for anyone who skips signing setup.
SIGN_IDENTITY="Agent Monitor Local"
SIGN_KC="$HOME/Library/Keychains/agent-monitor-signing.keychain-db"
SIGN_PW_FILE="$HOME/.config/agent-monitor/signing-keychain.pw"

sign_stable() {
    [ -f "$SIGN_KC" ] && [ -f "$SIGN_PW_FILE" ] || return 1
    security unlock-keychain -p "$(cat "$SIGN_PW_FILE")" "$SIGN_KC" 2>/dev/null || true
    # codesign finds the self-signed identity by hash only if our keychain is in
    # the search list (survives reboots/other tools resetting it).
    if ! security list-keychains -d user | grep -q "agent-monitor-signing"; then
        local EXISTING
        EXISTING="$(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
        security list-keychains -d user -s "$SIGN_KC" $EXISTING >/dev/null 2>&1
    fi
    local HASH
    HASH="$(security find-identity -p codesigning "$SIGN_KC" 2>/dev/null | awk '/'"$SIGN_IDENTITY"'/{print $2; exit}')"
    [ -n "$HASH" ] || return 1
    codesign --force --sign "$HASH" "$APP_DIR" 2>/dev/null
}

if [ "${ADHOC_SIGN:-0}" != "1" ] && sign_stable; then
    echo "→ signed with stable identity '$SIGN_IDENTITY'"
else
    echo "→ ad-hoc signing (run ./install.sh for a persistent identity)"
    codesign --force --sign - "$APP_DIR"
fi

if [ "${NO_LAUNCH:-0}" != "1" ]; then
    echo "→ launching $APP_DIR"
    open "$APP_DIR"
else
    echo "→ built $APP_DIR without launching"
fi
