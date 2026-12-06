#!/bin/sh
# Install corne-display-follow on Ubuntu/GNOME and bind it to F18.
# Usage: host/linux/install.sh [BINDING] [MODEL=INPUT ...]
#   BINDING defaults to F18 (use XF86Launch9 if F18 does not trigger it).
#   Rules default to S2421HGF=18 (this PC on the S2421HGF's HDMI2).
set -eu

BINDING="${1:-F18}"
[ $# -gt 0 ] && shift
RULES="${*:-S2421HGF=18}"

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="$HOME/.local/bin/corne-display-follow.sh"
KEY_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/corne-display-follow/"
SCHEMA="org.gnome.settings-daemon.plugins.media-keys"

command -v ddcutil >/dev/null 2>&1 || echo "warning: ddcutil not installed (sudo apt install ddcutil)" >&2

install -Dm755 "$SRC_DIR/corne-display-follow.sh" "$BIN"

# Add our path to the custom-keybindings list without touching existing entries.
current=$(gsettings get "$SCHEMA" custom-keybindings)
updated=$(python3 - "$current" "$KEY_PATH" <<'EOF'
import ast, sys
raw, path = sys.argv[1], sys.argv[2]
raw = raw.removeprefix("@as ")
paths = ast.literal_eval(raw) if raw.strip() else []
if path not in paths:
    paths.append(path)
print(str(paths))
EOF
)
gsettings set "$SCHEMA" custom-keybindings "$updated"
gsettings set "$SCHEMA.custom-keybinding:$KEY_PATH" name "Corne display follow"
gsettings set "$SCHEMA.custom-keybinding:$KEY_PATH" command "$BIN $RULES"
gsettings set "$SCHEMA.custom-keybinding:$KEY_PATH" binding "$BINDING"

echo "installed $BIN; GNOME shortcut '$BINDING' -> '$BIN $RULES'"
echo "log: \${XDG_STATE_HOME:-~/.local/state}/corne-display-follow.log"
