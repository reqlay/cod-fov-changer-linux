#!/usr/bin/env bash
# Sourced by cod-qol.sh when --debug is passed. Not meant to run standalone.

# Picks the user's default terminal from TERMINAL, xdg-terminal-exec or KDE's setting, and
# otherwise the desktop's stock terminal or the first common one installed.
pick_terminal() {
    if [[ -n "${TERMINAL:-}" ]] && command -v "$TERMINAL" >/dev/null 2>&1; then
        echo "$TERMINAL"
        return 0
    fi

    if command -v xdg-terminal-exec >/dev/null 2>&1; then
        echo "xdg-terminal-exec"
        return 0
    fi

    local t reader
    if [[ "${XDG_CURRENT_DESKTOP:-}" == *KDE* ]]; then
        for reader in kreadconfig6 kreadconfig5; do
            command -v "$reader" >/dev/null 2>&1 || continue
            read -r t _ < <("$reader" --file kdeglobals --group General --key TerminalApplication) || true
            if [[ -n "$t" ]] && command -v "$t" >/dev/null 2>&1; then
                echo "$t"
                return 0
            fi
            break
        done
    fi

    case "${XDG_CURRENT_DESKTOP:-}" in
        *KDE*)   command -v konsole >/dev/null 2>&1 && { echo konsole; return 0; } ;;
        *GNOME*) command -v gnome-terminal >/dev/null 2>&1 && { echo gnome-terminal; return 0; } ;;
        *XFCE*)  command -v xfce4-terminal >/dev/null 2>&1 && { echo xfce4-terminal; return 0; } ;;
    esac

    for t in konsole gnome-terminal xfce4-terminal alacritty kitty foot wezterm xterm; do
        command -v "$t" >/dev/null 2>&1 && { echo "$t"; return 0; }
    done

    return 1
}

DEBUG_TERM_UNIT=""

# Starts the terminal as a systemd --user service, because Steam attributes every
# descendant of the launched wrapper to the game, including its overlay and IPC handling.
open_terminal() {
    local term="$1" cmd="$2"
    local -a argv

    case "${term##*/}" in
        xdg-terminal-exec) argv=(xdg-terminal-exec bash -c "$cmd") ;;
        konsole)           argv=(konsole --separate -e bash -c "$cmd") ;;
        gnome-terminal)    argv=(gnome-terminal -- bash -c "$cmd") ;;
        xfce4-terminal)    argv=(xfce4-terminal -x bash -c "$cmd") ;;
        wezterm)           argv=(wezterm start -- bash -c "$cmd") ;;
        kitty|foot)        argv=("$term" bash -c "$cmd") ;;
        *)                 argv=("$term" -e bash -c "$cmd") ;;
    esac

    if command -v systemd-run >/dev/null 2>&1; then
        if systemd-run --user --unit="cod-qol-debug-$$" --collect --quiet -- "${argv[@]}"; then
            DEBUG_TERM_UNIT="cod-qol-debug-$$"
            return 0
        fi
        log "systemd-run failed, so the debug terminal runs as a child of this script."
    fi
    # Steam attributes this child to the game. Steam's LD_LIBRARY_PATH points at its
    # bundled runtime, which shadows a system library konsole needs to start.
    ( unset LD_LIBRARY_PATH; exec "${argv[@]}" ) &
    DEBUG_TERM_PID=$!
}

# Redirects the caller's stdout/stderr into DEBUG_LOG, and if stdout isn't a
# TTY and a game command was given (wrapper mode), spawns a terminal tailing
# that log. Sets DEBUG_LOG and DEBUG_TERM_UNIT/DEBUG_TERM_PID for the caller.
start_debug_output() {
    local term
    DEBUG_LOG="${XDG_RUNTIME_DIR:-/tmp}/cod-qol-debug-$$.log"
    {
        log "DISPLAY=${DISPLAY:-<unset>} WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-<unset>}" \
            "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-<unset>} XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-<unset>}"

        if [[ ! -t 1 && $# -gt 0 ]]; then
            term=$(pick_terminal) || term=""

            if [[ -n "$term" ]]; then
                open_terminal "$term" \
                    "tail -f '$DEBUG_LOG' | grep --line-buffered -E '^\[cod-qol|(WARN|ERROR).*pika'" >>"$DEBUG_LOG" 2>&1
            else
                log "No terminal emulator found for --debug; check $DEBUG_LOG manually."
            fi
        fi
    } >"$DEBUG_LOG" 2>&1

    exec > >(tee -a "$DEBUG_LOG") 2>&1
    log "Debug log: $DEBUG_LOG"
}

# Stops the systemd-run unit if the terminal used one, otherwise kills the
# fallback's background job.
stop_debug_terminal() {
    if [[ -n "$DEBUG_TERM_UNIT" ]]; then
        systemctl --user stop "$DEBUG_TERM_UNIT.service" >/dev/null 2>&1 || true
    elif [[ -n "$DEBUG_TERM_PID" ]]; then
        kill "$DEBUG_TERM_PID" 2>/dev/null || true
    fi
}
