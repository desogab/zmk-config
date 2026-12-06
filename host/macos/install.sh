#!/bin/sh
# Build corne-display-follow and install it as a per-user LaunchAgent.
# Usage: host/macos/install.sh [RULE...]
#   RULE = MODEL=INPUT (per monitor) or INPUT (all monitors); see corne-display-follow.swift.
#   Default: this Mac's ports, P2719H=17 (HDMI) S2421HGF=15 (DP).
set -eu

[ $# -gt 0 ] || set -- P2719H=17 S2421HGF=15
LABEL="local.corne-display-follow"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR="$HOME/.local/bin"
BIN="$BIN_DIR/corne-display-follow"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/corne-display-follow.log"
M1DDC="$(command -v m1ddc || echo /opt/homebrew/bin/m1ddc)"

[ -x "$M1DDC" ] || { echo "m1ddc not found: brew install m1ddc" >&2; exit 1; }

mkdir -p "$BIN_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
swiftc -O "$SRC_DIR/corne-display-follow.swift" -o "$BIN"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN</string>
$(for r in "$@"; do printf '        <string>%s</string>\n' "$r"; done)
    </array>
    <key>EnvironmentVariables</key>
    <dict><key>M1DDC</key><string>$M1DDC</string></dict>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Background</string>
    <key>StandardOutPath</key><string>$LOG</string>
    <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL (rules: $*); log: $LOG"
