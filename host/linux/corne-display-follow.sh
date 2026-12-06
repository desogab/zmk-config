#!/bin/sh
# corne-display-follow (Linux): run by a desktop keyboard shortcut bound to F18.
# The Corne's host_linux macro (raise+C) selects this PC's BT profile and then
# sends F18. This script switches each monitor to the input this PC is plugged
# into, over DDC/CI, using ddcutil.
#
# Usage: corne-display-follow.sh [MODEL=INPUT ...]     (default: S2421HGF=18)
#   MODEL is matched case-insensitively against the monitor model reported by
#   `ddcutil detect`. Inputs are MCCS VCP 0x60 values: DP 15, HDMI1 17, HDMI2 18.
#   Monitors that match no rule are left alone.
#
# Log: ${XDG_STATE_HOME:-~/.local/state}/corne-display-follow.log

set -u
[ $# -gt 0 ] || set -- S2421HGF=18

LOG="${XDG_STATE_HOME:-$HOME/.local/state}/corne-display-follow.log"
mkdir -p "$(dirname "$LOG")"
log() { echo "$(date -Iseconds) $*" >> "$LOG"; }

# One run at a time: a held or repeated F18 must not stack switches.
LOCK="${XDG_RUNTIME_DIR:-/tmp}/corne-display-follow.lock"
if command -v flock >/dev/null 2>&1; then
    exec 9>"$LOCK"
    flock -n 9 || exit 0
fi

command -v ddcutil >/dev/null 2>&1 || { log "ddcutil not installed"; exit 1; }

# Prints "<display-number>\t<model>" for each DDC-capable display.
displays() {
    ddcutil detect --brief 2>/dev/null | awk '
        /^Display [0-9]+/ { n = $2 }
        /^Invalid display/ { n = "" }
        /Monitor:/ && n != "" { sub(/.*Monitor:[ \t]*/, ""); print n "\t" $0; n = "" }'
}

# Low byte of VCP 0x60 (ddcutil --brief prints e.g. "VCP 60 SNC x12").
current_input() {
    v=$(ddcutil --display "$1" --brief getvcp 60 2>/dev/null | awk '{print $NF}')
    case "$v" in x*) printf '%d\n' "0x${v#x}" ;; *) echo -1 ;; esac
}

target_for() {
    model=$1; shift
    for rule in "$@"; do
        match=${rule%%=*}; input=${rule#*=}
        if printf '%s' "$model" | grep -qi -- "$match"; then echo "$input"; return; fi
    done
    echo ""
}

pull() {
    num=$1 model=$2 input=$3
    if [ "$(current_input "$num")" = "$input" ]; then
        log "F18 [$model]: already on input $input"; return
    fi
    # The video link retrains right after a switch and DDC can briefly fail.
    for attempt in 1 2 3 4 5; do
        ddcutil --display "$num" setvcp 60 "$input" >/dev/null 2>&1
        sleep 1.5
        if [ "$(current_input "$num")" = "$input" ]; then
            log "F18 [$model]: switched to input $input (attempt $attempt)"; return
        fi
        log "F18 [$model]: attempt $attempt not confirmed"
    done
    log "F18 [$model]: giving up after 5 attempts"
}

found=$(displays)
[ -n "$found" ] || { log "F18: no DDC displays found (i2c permissions? DDC/CI on in the monitor menu?)"; exit 1; }

echo "$found" | while IFS="$(printf '\t')" read -r num model; do
    input=$(target_for "$model" "$@")
    if [ -z "$input" ]; then log "F18 [$model]: no rule, left alone"; continue; fi
    pull "$num" "$model" "$input" &
done
wait
