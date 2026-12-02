#!/usr/bin/env bash
set -euo pipefail

# Usage and flags: see README.md.

CG_FOV=""
FOV_GIVEN=0
CG_FOVSCALE=""
FOV_SCALE_GIVEN=0
FOV_AUTO=""
COM_MAXFPS=""
FPS_GIVEN=0
LOD_BIAS=""
LOD_BIAS_MODEL=""
DOF_VALUE=""
FOG_VALUE=""
ENABLE_CONSOLE=0
TRUST_ADDRESSES=0
ADDRESS_FILE_OVERRIDE=""
DEBUG=0
OPT_SHIFT=0
OPT_ERROR=""
OPTION_ERRORS=()
GAME_CMD=()
GAME_EXES=(
    iw3sp.exe iw3mp.exe
    CoDWaW.exe CoDWaWmp.exe
    iw4sp.exe iw4mp.exe
    BlackOps.exe BlackOpsMP.exe
    iw5sp.exe iw5mp.exe
    t6sp.exe t6mp.exe t6zm.exe
    iw6sp64_ship.exe iw6mp64_ship.exe
    s1_sp64_ship.exe s1_mp64_ship.exe
    BlackOps3.exe
)

SETTINGS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/cod-qol/settings.conf"
SETTING_KEYS=(fov fov-scale fov-auto fps lodbias lodbias-model dof fog console)
ADDRESS_FILE=""

DEBUG_LOG=""
DEBUG_TERM_PID=""
GAME_PID=""
PID=""
GAME_EXE=""
STARTED_DAEMON=0
PIKA_PID=""
PIKA_LOG=""

FROZEN_ADDRS=()
RESTORE_ADDRS=()
RESTORE_DTYPES=()
RESTORE_VALUES=()
CONSOLE_PATCHES=()

BO3_HOOK=""
BO3_STUB=""
BO3_ADS_DOF_PATCH=""
BO3_INTEGRITY_ADDRS=()
BO3_INTEGRITY_FOREIGN=0
BO3_FOV_TARGET=""
BO3_FOV_HIP_ADDR=""
BO3_FOV_SCALE_ADDR=""
BO3_FOV_LAST_HIP=""
BO3_FOV_SCALE_PATCHED=0
BO3_DVAR_FLAGS_ADDRS=()
BO3_DVAR_FLAGS_ORIG=()

# Lookup data for the dvars of the engines before Black Ops III: value type, reset
# value (- when none is reliable) and the plausible range of the current value.
# A bool is the low byte of a 32-bit slot whose other bytes hold leftover data.
declare -A DVAR_SPEC=(
    [cg_fov]="f32 65 1 180"
    [cg_fovScale]="f32 1 0.2 2"
    [com_maxfps]="i32 - 0 1000"
    [r_dof_enable]="bool - 0 1"
    [r_fog]="bool - 0 1"
    [r_lodBiasRigid]="f32 0 -1000 0"
    [r_lodBiasSkinned]="f32 0 -1000 0"
    [data_validation_allow_drop]="bool - 0 1"
)
# Keys of the dvars whose addresses are kept in the address file.
declare -A CACHE_KEY=(
    [cg_fov]=CG_FOV_VALUE
    [cg_fovScale]=CG_FOVSCALE_VALUE
    [com_maxfps]=COM_MAXFPS_VALUE
)
declare -A CACHED_ADDR=()
declare -A DVAR_ADDR=()
declare -A DVAR_VALUE=()
PENDING=()
TRACK_FOV=0
AW_DROP_CLEARED=0
MODULE_START=""
MODULE_END=""
PTR_SIZE=""
FOV_FIELD=""
VALUE_OFFSET=""

# Dvars can be unregistered until the game is past its main menu (singleplayer
# creates cg_fov's dvar_t only once a level is loaded), so lookups are retried.
LOOKUP_INTERVAL=3
LOOKUP_TIMEOUT=120

# Writes to stderr because several functions return data on stdout.
log() {
    echo "[cod-qol] $*" >&2
}

debug() {
    [[ "$DEBUG" -eq 1 ]] || return 0
    echo "[cod-qol:debug] $*" >&2
}

pika() {
    if [[ "$DEBUG" -eq 1 ]]; then
        command pika -v "$@"
    else
        command pika "$@"
    fi
}

# Prints the value at an address as the given pika dtype.
read_value() {
    local len=4 dtype=$2 val
    [[ "$dtype" != ?64 ]] || len=8
    [[ "$dtype" != bool ]] || dtype=u32
    val=$(pika read "$PID" "$(printf '0x%x' $(( $1 )))" -l "$len" --json 2>/dev/null |
        jq -er ".interpretations.$dtype // empty") || return 1
    if [[ "$2" == bool ]]; then echo $(( val & 0xff )); else echo "$val"; fi
}

# Succeeds when the number lies between the two bounds, inclusive.
in_range() {
    awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN { exit !(v >= lo && v <= hi) }'
}

# Parses one option from the arguments and sets OPT_SHIFT to the number of
# arguments it consumed, or 0 if the first argument is not an option. Returns 1
# with the reason in OPT_ERROR when the value is invalid.
parse_option() {
    case "$1" in
        --fov)
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! in_range "$2" 1 180; then
                OPT_ERROR="requires a decimal number from 1 to 180"
                return 1
            fi
            CG_FOV="$2"
            FOV_GIVEN=1
            OPT_SHIFT=2
            ;;
        --fovscale|--fov-scale)
            if [[ "${2:-}" == auto ]]; then
                OPT_ERROR="no longer accepts auto, use --fov-auto <target FOV> instead"
                return 1
            fi
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! in_range "$2" 0.2 2; then
                OPT_ERROR="requires a decimal number from 0.2 to 2"
                return 1
            fi
            CG_FOVSCALE="$2"
            FOV_SCALE_GIVEN=1
            OPT_SHIFT=2
            ;;
        --fov-auto)
            if [[ ! "${2:-}" =~ ^[0-9]+([.][0-9]*)?$ ]] ||
                ! in_range "$2" 60 120; then
                OPT_ERROR="requires a 16:9 horizontal FOV from 60 to 120"
                return 1
            fi
            FOV_AUTO="$2"
            OPT_SHIFT=2
            ;;
        --fps)
            if [[ ! "${2:-}" =~ ^[0-9]+$ ]] || (( 10#$2 > 1000 )); then
                OPT_ERROR="requires an integer from 0 to 1000"
                return 1
            fi
            COM_MAXFPS="$2"
            FPS_GIVEN=1
            OPT_SHIFT=2
            ;;
        --lodbias)
            if [[ ! "${2:-}" =~ ^-?([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! in_range "$2" -1000 0; then
                OPT_ERROR="requires a decimal number from -1000 to 0"
                return 1
            fi
            LOD_BIAS="$2"
            OPT_SHIFT=2
            ;;
        --lodbias-model)
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! in_range "$2" 0 10; then
                OPT_ERROR="requires a decimal number from 0 to 10"
                return 1
            fi
            LOD_BIAS_MODEL="$2"
            OPT_SHIFT=2
            ;;
        --console)
            ENABLE_CONSOLE=1
            OPT_SHIFT=1
            ;;
        --dof)
            if [[ "${2:-}" != 0 && "${2:-}" != 1 ]]; then
                OPT_ERROR="requires 0 or 1"
                return 1
            fi
            DOF_VALUE="$2"
            OPT_SHIFT=2
            ;;
        --fog)
            if [[ "${2:-}" != 0 && "${2:-}" != 1 ]]; then
                OPT_ERROR="requires 0 or 1"
                return 1
            fi
            FOG_VALUE="$2"
            OPT_SHIFT=2
            ;;
        --trust-addresses)
            TRUST_ADDRESSES=1
            OPT_SHIFT=1
            ;;
        --address-file)
            if [[ -z "${2:-}" ]]; then
                OPT_ERROR="requires a path"
                return 1
            fi
            ADDRESS_FILE_OVERRIDE="$2"
            OPT_SHIFT=2
            ;;
        --debug)
            DEBUG=1
            OPT_SHIFT=1
            ;;
        *)
            OPT_SHIFT=0
            ;;
    esac
}

# Parses the options and keeps the remaining arguments as the game command. An unknown
# option or invalid value is skipped and queued in OPTION_ERRORS. A rejected value is
# consumed unless it starts with --, and an unknown option consumes a following number.
parse_args() {
    while [[ $# -gt 0 ]]; do
        if ! parse_option "$@"; then
            if [[ $# -ge 2 && "$2" != --* ]]; then
                OPTION_ERRORS+=("Error: $1 $OPT_ERROR (got '$2'); skipping it.")
                shift 2
            else
                OPTION_ERRORS+=("Error: $1 $OPT_ERROR; skipping it.")
                shift
            fi
        elif (( OPT_SHIFT )); then
            shift "$OPT_SHIFT"
        elif [[ "$1" == -- ]]; then
            shift
            break
        elif [[ "$1" == --* ]]; then
            if [[ "${2:-}" =~ ^-?[0-9.]+$ ]]; then
                OPTION_ERRORS+=("Error: unknown option $1 $2; skipping it.")
                shift 2
            else
                OPTION_ERRORS+=("Error: unknown option $1; skipping it.")
                shift
            fi
        else
            break
        fi
    done
    GAME_CMD=("$@")

    if [[ -n "$FOV_AUTO" ]] && (( FOV_SCALE_GIVEN )); then
        OPTION_ERRORS+=("Error: --fov-auto cannot be combined with --fov-scale; skipping --fov-auto.")
        FOV_AUTO=""
    fi
}

# Computes the cg_fovScale that renders the 16:9 target at the given base cg_fov.
# The legacy engines render a 4:3 horizontal angle of cg_fov * cg_fovScale.
auto_fov_scale() {
    LC_ALL=C awk -v target="$1" -v base="$2" 'BEGIN {
        if (base <= 0) exit 1
        pi = atan2(0, -1)
        half = target * pi / 360
        # 0.75 is the ratio of the 4:3 and 16:9 reference widths
        legacy_fov = atan2(0.75 * sin(half), cos(half)) * 360 / pi
        scale = legacy_fov / base
        if (scale < 0.2 || scale > 2) exit 1
        printf "%.6f", scale
    }'
}

# Starts a pika daemon unless one is already reachable.
start_pika() {
    if pika sessions >/dev/null 2>&1; then
        return 0
    fi
    PIKA_LOG=$(mktemp)

    # Keep the daemon alive when the launcher signals the script's process group
    if [[ "$DEBUG" -eq 1 ]]; then
        ( exec setsid pika -v serve > >(tee -a "$PIKA_LOG" >>"$DEBUG_LOG") 2>&1 ) &
    else
        ( exec setsid pika serve >"$PIKA_LOG" 2>&1 ) &
    fi
    PIKA_PID=$!
    STARTED_DAEMON=1

    local _
    for _ in {1..50}; do
        if pika sessions >/dev/null 2>&1; then
            return 0
        fi
        if ! kill -0 "$PIKA_PID" 2>/dev/null; then
            log "pika serve exited unexpectedly:"
            cat "$PIKA_LOG"
            exit 1
        fi
        sleep 0.1
    done

    log "Pika daemon did not become ready."
    cat "$PIKA_LOG"
    exit 1
}

# Queues a value to be written back when the script exits
remember_original() {
    if [[ -n "$3" ]]; then
        RESTORE_ADDRS+=("$1")
        RESTORE_DTYPES+=("$2")
        RESTORE_VALUES+=("$3")
    else
        log "Could not read the original value at $1, so it will not be restored."
    fi
}

# Freezes a value, logs the result and queues the previous value for restoration on exit.
freeze_value() {
    local addr="$1" dtype="$2" value="$3" name="$4" original word="$3"
    if [[ "$dtype" == bool ]]; then
        dtype=u32
        if ! original=$(read_value "$addr" u32); then
            log "Could not read $name at $addr."
            return 1
        fi
        word=$(( (original & ~0xff) | value ))
    else
        original=$(read_value "$addr" "$dtype") || original=""
    fi
    if ! pika freeze --dtype "$dtype" --interval 250 "$PID" "$addr" -- "$word" >/dev/null; then
        log "Could not set $name at $addr."
        return 1
    fi
    FROZEN_ADDRS+=("$addr")
    remember_original "$addr" "$dtype" "$original"
    log "Set $name = $value at $addr."
}

cleanup() {
    local addr i
    if (( ${#CONSOLE_PATCHES[@]} )) && is_game_running; then
        restore_console || true
    fi
    if [[ -n "$BO3_STUB" ]] && is_game_running; then
        restore_bo3_fov || true
    fi
    if [[ -n "$BO3_ADS_DOF_PATCH" ]] && is_game_running; then
        restore_bo3_ads_dof || true
    fi
    if (( ${#BO3_INTEGRITY_ADDRS[@]} )) && is_game_running; then
        if bo3_t7patch_present; then
            log 'Leaving the Black Ops III integrity bypass installed because T7 Patch depends on it.'
        else
            restore_bo3_integrity || true
        fi
    fi

    for addr in "${FROZEN_ADDRS[@]}"; do
        pika unfreeze "$addr" >/dev/null 2>&1 || true
    done

    if is_game_running; then
        for i in "${!RESTORE_ADDRS[@]}"; do
            if ! pika write --dtype "${RESTORE_DTYPES[i]}" "$PID" "${RESTORE_ADDRS[i]}" -- "${RESTORE_VALUES[i]}" >/dev/null 2>&1; then
                log "Could not restore the original value at ${RESTORE_ADDRS[i]}."
            fi
        done
    fi

    if (( ${#BO3_DVAR_FLAGS_ADDRS[@]} )) && is_game_running; then
        restore_bo3_flags
    fi

    if [[ "$STARTED_DAEMON" -eq 1 && -n "$PIKA_PID" ]]; then
        kill "$PIKA_PID" 2>/dev/null || true
        wait "$PIKA_PID" 2>/dev/null || true
    fi

    if [[ -n "$PIKA_LOG" ]]; then
        rm -f "$PIKA_LOG"
    fi
}

find_game() {
    pika ps | awk -v exes="${GAME_EXES[*]}" '
        BEGIN {
            n = split(exes, names, " ")
            for (i = 1; i <= n; i++) canonical[tolower(names[i])] = names[i]
        }
        tolower($2) in canonical { print $1, canonical[tolower($2)]; exit }
    '
}

is_game_running() {
    pika ps 2>/dev/null | awk -v pid="$PID" -v exe="$GAME_EXE" '
        $1 == pid && tolower($2) == tolower(exe) { found=1 }
        END { exit !found }
    '
}

# Sets PID and GAME_EXE from the running game. In wrapper mode it waits for the
# launched command to start a recognized executable.
attach_game() {
    local match
    if [[ -z "$GAME_PID" ]]; then
        match=$(find_game)
        PID="${match%% *}"
        GAME_EXE="${match#* }"
        if [[ -z "$PID" ]]; then
            log "No recognized Call of Duty executable is running."
            exit 1
        fi
        log "Found $GAME_EXE with PID $PID"
        return 0
    fi

    while :; do
        match=$(find_game 2>/dev/null) || true
        PID="${match%% *}"
        GAME_EXE="${match#* }"
        if [[ -n "$PID" ]]; then
            break
        fi
        if ! kill -0 "$GAME_PID" 2>/dev/null; then
            log "Game process exited before a recognized Call of Duty executable was detected."
            wait "$GAME_PID" 2>/dev/null
            exit $?
        fi
        sleep 1
    done
    log "Found $GAME_EXE with PID $PID"
    sleep 5
}

# Takes the per-game lock, which the kernel releases when the script exits.
lock_instance() {
    if ! { exec {INSTANCE_LOCK_FD}<>"${XDG_RUNTIME_DIR:-/tmp}/cod-qol-$GAME_EXE.lock" && flock -n "$INSTANCE_LOCK_FD"; }; then
        log "Error: another cod-qol instance is already attached to $GAME_EXE."
        exit 1
    fi
}

# Prints "key<TAB>value" for each entry of one section of the settings file.
settings_section() {
    awk -v sec="$1" '
        /^[[:space:]]*(#|$)/ { next }
        /^\[/ { in_sec = ($0 == "[" sec "]"); next }
        in_sec {
            i = index($0, "=")
            key = i ? substr($0, 1, i - 1) : $0
            val = i ? substr($0, i + 1) : ""
            sub(/[ \t]*#.*$/, "", val)
            gsub(/^[ \t]+|[ \t]+$/, "", key)
            gsub(/^[ \t]+|[ \t]+$/, "", val)
            print key "\t" val
        }
    ' "$SETTINGS_FILE"
}

# True when the command line already set the option for a settings key.
setting_overridden() {
    case "$1" in
        fov) (( FOV_GIVEN )) ;;
        fov-scale) (( FOV_SCALE_GIVEN )) || [[ -n "$FOV_AUTO" ]] ;;
        fov-auto) [[ -n "$FOV_AUTO" ]] || (( FOV_SCALE_GIVEN )) ;;
        fps) (( FPS_GIVEN )) ;;
        lodbias) [[ -n "$LOD_BIAS" ]] ;;
        lodbias-model) [[ -n "$LOD_BIAS_MODEL" ]] ;;
        dof) [[ -n "$DOF_VALUE" ]] ;;
        fog) [[ -n "$FOG_VALUE" ]] ;;
        console) (( ENABLE_CONSOLE )) ;;
    esac
}

# Writes a settings file in which every setting is commented out.
create_settings_template() {
    if ! { mkdir -p "$(dirname "$SETTINGS_FILE")" && cat > "$SETTINGS_FILE" <<'TEMPLATE'
# cod-qol settings
#
# Settings are grouped in a section named after the game executable, such as
# [BlackOps3.exe] or [iw5mp.exe]. Each setting is applied only when it is set,
# and only for that game. A command-line option overrides the same setting
# here. Lines starting with # are comments, and a # after a value starts a
# comment. Remove the leading # from a line to enable it.
#
# A section cannot set both fov-auto and fov-scale.

# [BlackOps3.exe]
# fov = 90                # base cg_fov (hip-fire FOV); Black Ops III: 60 to 120
# fov-auto = 103          # target horizontal FOV at 16:9, 60 to 120
# fov-scale = 1.0         # cg_fovScale; Black Ops III: projection multiplier, 0.2 to 2
# fps = 250               # com_maxfps, 0 to 1000
# lodbias = -1000         # r_lodBiasRigid and r_lodBiasSkinned, -1000 to 0
# lodbias-model = 10      # r_modelLodBias detail level, 0 to 10 (Black Ops III)
# dof = 0                 # r_dof_enable, 0 or 1
# fog = 0                 # r_fog, 0 or 1
# console = 1             # console patch, 0 or 1
TEMPLATE
    }; then
        log "Warning: could not create the settings file $SETTINGS_FILE."
        return 0
    fi
    log "Created the settings file $SETTINGS_FILE with every setting commented out."
}

# Applies the [$GAME_EXE] section of the settings file to every option the
# command line left unset. Values go through parse_option, so they are
# validated like the flags.
apply_saved_settings() {
    if [[ ! -f "$SETTINGS_FILE" ]]; then
        create_settings_template
        return 0
    fi
    local -A saved=()
    local key value applied=()
    while IFS=$'\t' read -r key value; do
        if [[ " ${SETTING_KEYS[*]} " != *" $key "* ]]; then
            log "Ignoring unknown setting '$key' in [$GAME_EXE] of $SETTINGS_FILE."
            continue
        fi
        saved[$key]=$value
    done < <(settings_section "$GAME_EXE")
    if [[ -v saved[fov-auto] && -v saved[fov-scale] ]]; then
        log "Error: [$GAME_EXE] in $SETTINGS_FILE sets both fov-auto and fov-scale; skipping fov-auto."
        unset 'saved[fov-auto]'
    fi
    for key in "${SETTING_KEYS[@]}"; do
        [[ -v saved[$key] ]] || continue
        if setting_overridden "$key"; then continue; fi
        value=${saved[$key]}
        if [[ "$key" == console ]]; then
            if [[ "$value" != 0 && "$value" != 1 ]]; then
                log "Error: $key in [$GAME_EXE] of $SETTINGS_FILE requires 0 or 1 (got '$value'); skipping it."
                continue
            fi
            if [[ "$value" == 1 ]]; then
                ENABLE_CONSOLE=1
                applied+=("--console")
            fi
            continue
        fi
        if ! parse_option "--$key" "$value"; then
            log "Error: $key in [$GAME_EXE] of $SETTINGS_FILE $OPT_ERROR (got '$value'); skipping it."
            continue
        fi
        applied+=("--$key $value")
    done
    if (( ${#applied[@]} )); then
        log "Applied saved settings from $SETTINGS_FILE: ${applied[*]}"
    fi
}

# Config sections are keyed by process name (e.g. "[iw4mp.exe]") so one
# file can hold addresses for multiple binaries/games without collision.
config_section() {
    awk -v exe="$GAME_EXE" '
        $0 == "[" exe "]" { found=1; next }
        /^\[/ { found=0 }
        found { print }
    ' "$ADDRESS_FILE"
}

# Reads the saved addresses of the game's section into CACHED_ADDR.
load_cache() {
    [[ -f "$ADDRESS_FILE" ]] || return 0
    local key value name
    while IFS='=' read -r key value; do
        [[ "$value" =~ ^0x[0-9a-fA-F]+$ ]] || continue
        for name in "${!CACHE_KEY[@]}"; do
            if [[ "${CACHE_KEY[$name]}" == "$key" ]]; then
                CACHED_ADDR[$name]=$value
            fi
        done
    done < <(config_section)
}

# Records a discovered address and rewrites the game's section of the address file.
save_address() {
    local name tmp
    CACHED_ADDR[$1]=$2
    mkdir -p "$(dirname "$ADDRESS_FILE")"
    tmp=$(mktemp)

    if [[ -f "$ADDRESS_FILE" ]]; then
        awk -v exe="$GAME_EXE" '
            $0 == "[" exe "]" { skip=1; next }
            /^\[/ { skip=0 }
            !skip { print }
        ' "$ADDRESS_FILE" > "$tmp"
    fi

    {
        echo "[$GAME_EXE]"
        for name in cg_fov cg_fovScale com_maxfps; do
            if [[ -v CACHED_ADDR[$name] ]]; then
                echo "${CACHE_KEY[$name]}=${CACHED_ADDR[$name]}"
            fi
        done
    } >> "$tmp"

    mv "$tmp" "$ADDRESS_FILE"
    log "Saved the $1 address to $ADDRESS_FILE (section [$GAME_EXE])."
}

# Prints the hex pattern of a name string and its null terminator.
name_to_hex() {
    local name="$1" out="" i
    for ((i = 0; i < ${#name}; i++)); do
        printf -v byte '%02x' "'${name:$i:1}"
        out+="$byte "
    done
    echo "${out}00"
}

addr_to_le_hex() {
    local addr_dec=$(( $1 )) i byte out=""
    for ((i = 0; i < PTR_SIZE; i++)); do
        byte=$(( (addr_dec >> (i * 8)) & 0xFF ))
        printf -v hex '%02x' "$byte"
        out+="$hex "
    done
    echo "${out% }"
}

# Succeeds when the f32 at the address equals the expected value.
holds_f32() {
    local val
    val=$(read_value "$1" f32) || return 1
    in_range "$val" "$2" "$2"
}

# Sets PTR_SIZE from the PE header's Machine field and MODULE_END from its
# SizeOfImage. Wine can map just the header page from the exe file (seen for
# BlackOpsMP.exe), so pika maps alone can understate the image's extent.
read_pe_header() {
    local pe_offset machine image_size
    pe_offset=$(read_value $(( MODULE_START + 0x3c )) i32) || return 1
    machine=$(read_value $(( MODULE_START + pe_offset + 4 )) i32) || return 1
    image_size=$(read_value $(( MODULE_START + pe_offset + 0x50 )) i32) || return 1

    case $(( machine & 0xffff )) in
        $(( 0x14c )))  PTR_SIZE=4 ;;
        $(( 0x8664 ))) PTR_SIZE=8 ;;
        *)             return 1 ;;
    esac

    MODULE_END=$(( MODULE_START + image_size ))
}

aob_addresses() {
    local hits
    hits=$(pika aob "$PID" "$1" "${@:2}" --json 2>/dev/null) || return 1
    jq -r '.addresses[]' <<<"$hits" 2>/dev/null
}

# Prints the image base: the lowest mapped region backed by the game's own
# exe file. Scans are bounded from there so they can exclude a duplicate
# string/pointer in a different module.
game_module_start() {
    pika maps "$PID" --json 2>/dev/null | jq -r --arg exe "$GAME_EXE" '
        [.[] | select((.pathname | ascii_downcase) | endswith($exe | ascii_downcase))]
        | select(length > 0)
        | map(.start) | min
    '
}

read_hex() {
    pika read "$PID" "$1" -l "$2" --json | jq -er '.hex'
}

# Prints a value as four little-endian hex bytes.
le32_hex() {
    local v=$(( $1 & 0xffffffff ))
    printf '%02x %02x %02x %02x' $(( v & 255 )) $(( v >> 8 & 255 )) $(( v >> 16 & 255 )) $(( v >> 24 & 255 ))
}

# Reads "address hex" lines and fails unless the memory at each address holds those bytes.
check_signatures() {
    local addr expected actual
    while read -r addr expected; do
        if ! actual=$(read_hex "$addr" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: $1 signature mismatch or unreadable memory at $addr."
            return 1
        fi
    done
}

# Restores the code patches at the given addresses in reverse order and fails if any
# restore failed.
restore_patches() {
    local i failed=0
    for (( i = $#; i >= 1; i-- )); do
        if ! pika restore "$PID" "${!i}" >/dev/null; then
            log "Could not restore the code at ${!i} in $GAME_EXE."
            failed=1
        fi
    done
    return "$failed"
}

build_bo3_stub() (
    local work
    work=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$work"' EXIT
    {
        cat -- "$(dirname "${BASH_SOURCE[0]}")/bo3-fov.s" || exit 1
        printf '\n.float %s\n' "$1"
    } >"$work/fov.s" || exit 1
    as --64 -o "$work/fov.o" "$work/fov.s" || exit 1
    objcopy -O binary -j .text "$work/fov.o" "$work/fov.bin" || exit 1
    od -An -v -tx1 "$work/fov.bin" | tr '\n' ' '
)

# Encode a float as little-endian IEEE-754 single-precision hex bytes (gawk).
bo3_f32_hex() {
    LC_ALL=C awk -v x="$1" 'BEGIN {
        if (x == 0) { print "00 00 00 00"; exit }
        s = (x < 0) ? 1 : 0; if (x < 0) x = -x; e = 127
        while (x >= 2) { x /= 2; e++ }
        while (x < 1) { x *= 2; e-- }
        m = int((x - 1) * 8388608 + 0.5); if (m >= 8388608) { m = 0; e++ }
        b0 = and(m, 255); b1 = and(rshift(m, 8), 255)
        b2 = or(and(rshift(m, 16), 127), and(e, 1) * 128)
        b3 = or(rshift(e, 1), s * 128)
        printf "%02x %02x %02x %02x\n", b0, b1, b2, b3
    }'
}

# Space-separate a compact hex string ("8b0c" -> "8b 0c") for pika.
bo3_spaced_hex() {
    sed -E 's/(..)/\1 /g; s/ +$//' <<<"$1"
}

# Prints each `pattern` hit that lies wholly inside the game image's executable ranges.
bo3_code_hits() {
    local pattern="$1" len hit addr range start end
    local -a exec_ranges=()
    len=$(( (${#pattern} + 1) / 3 ))
    mapfile -t exec_ranges < <(pika maps "$PID" --json 2>/dev/null \
        | jq -r '.[] | select(.permissions | contains("x")) | "\(.start) \(.end)"')

    while read -r hit; do
        addr=$(( hit ))
        (( addr >= MODULE_START && addr + len <= MODULE_END )) || continue
        for range in "${exec_ranges[@]}"; do
            read -r start end <<<"$range"
            if (( addr >= start && addr + len <= end )); then
                echo "$hit"
                break
            fi
        done
    done < <(aob_addresses "$pattern" --include-readonly)
}

bo3_count_in_code() {
    local out
    local -a hits=()
    out=$(bo3_code_hits "$1") || return 1
    [[ -z "$out" ]] || mapfile -t hits <<<"$out"
    echo "${#hits[@]}"
}

# T7 Patch replaces the same checksum comparisons and counts a complete bypass
# from another module as its own, so whoever patches first must also restore.
# These are its expected site counts for the supported build.
bo3_foreign_bypass_present() {
    local crc1 crc2 crc3
    crc1=$(bo3_count_in_code '48 31 c9 90 90 90') || return 1
    crc2=$(bo3_count_in_code '48 31 c9 90 90 90 90 90') || return 1
    crc3=$(bo3_count_in_code '48 31 c0 48 31 d2') || return 1
    (( crc1 >= 518 && crc2 >= 259 && crc3 >= 847 ))
}

bo3_t7patch_present() {
    pika maps "$PID" --json 2>/dev/null \
        | jq -e 'any(.[]; (.pathname // "") | ascii_downcase | contains("t7patch"))' >/dev/null
}

# Succeeds when the installed pika provides atomic batch patching.
pika_has_batch_patch() {
    local cmd help
    for cmd in patch-batch restore-batch; do
        help=$(command pika "$cmd" --help 2>/dev/null) || return 1
        [[ $help == *--suspend* ]] || return 1
    done
}

# Scans the game image for Arxan's checksum-comparison idioms and forces every
# comparison to "equal" in one pika patch-batch call. Prints
# {patched, by_variant, addresses} JSON; on any site failure it rolls back
# the sites that succeeded and returns non-zero.
bo3_integrity_patch() {
    # The three checksum-comparison idioms and their always-equal replacements,
    # from BOIII's patch_checksum_comparisons_new (src/client/component/arxan.cpp).
    local -a variants=(
        "8b0c8b330c82:4831c9909090"
        "8b0c8bf7d9030c82:4831c99090909090"
        "8b04828b148b3bc2:4831c04831d2"
    )
    local -a counts=() sites=() hits=()
    local v sig patch pattern out hit count
    for v in "${variants[@]}"; do
        sig=${v%%:*}
        patch=${v##*:}
        pattern=$(bo3_spaced_hex "$sig")
        out=$(bo3_code_hits "$pattern") || return 1
        hits=()
        [[ -z "$out" ]] || mapfile -t hits <<<"$out"
        count=0
        for hit in "${hits[@]}"; do
            sites+=("$(jq -cn --arg a "$hit" --arg b "$(bo3_spaced_hex "$patch")" \
                --arg e "$pattern" '{address:$a, bytes:$b, expected:$e}')")
            count=$(( count + 1 ))
        done
        counts+=("$count")
    done

    local counts_json
    counts_json=$(printf '%s\n' "${counts[@]}" | jq -R 'tonumber' | jq -s '.')
    if (( ${#sites[@]} == 0 )); then
        jq -cn --argjson c "$counts_json" '{patched:0, by_variant:$c, addresses:[]}'
        return 0
    fi

    if ! pika_has_batch_patch; then
        jq -cn '{error:"this pika build lacks patch-batch and restore-batch with --suspend, which applying the integrity bypass needs. Install the fork at https://github.com/reqlay/pika."}'
        return 1
    fi

    local result applied failed
    if ! result=$(printf '%s\n' "${sites[@]}" | jq -s '.' | pika patch-batch "$PID" --suspend --json); then
        jq -cn '{error:"pika patch-batch failed"}'
        return 1
    fi
    applied=$(jq -r '.applied' <<<"$result")
    failed=$(jq -r '.failed' <<<"$result")

    local -a ok_addrs=()
    mapfile -t ok_addrs < <(jq -r '.results[] | select(.ok) | .address' <<<"$result")

    if (( failed > 0 )); then
        if (( ${#ok_addrs[@]} )); then
            printf '%s\n' "${ok_addrs[@]}" | jq -R . | jq -s '.' \
                | pika restore-batch "$PID" --suspend --json >/dev/null 2>&1 || true
        fi
        local first_err
        first_err=$(jq -r '[.results[] | select(.ok | not)][0] | "\(.address): \(.error)"' <<<"$result")
        jq -cn --arg e "integrity patch failed at $failed site(s); rolled back $applied. First failure: $first_err" \
            '{error:$e}'
        return 1
    fi
    local addrs_json
    addrs_json=$(printf '%s\n' "${ok_addrs[@]}" | jq -R . | jq -s '.')
    jq -cn --argjson n "$applied" --argjson c "$counts_json" --argjson a "$addrs_json" \
        '{patched:$n, by_variant:$c, addresses:$a}'
}

# Restores the given integrity-check addresses in one pika restore-batch call.
bo3_integrity_restore() {
    local result failed
    if ! result=$(printf '%s\n' "$@" | jq -R . | jq -s '.' | pika restore-batch "$PID" --suspend --json); then
        return 1
    fi
    failed=$(jq -r '.failed' <<<"$result")
    (( failed == 0 )) || return 1
    printf '%s\n' "$result"
}

# Arxan weaves each checksum comparison into control flow, so a mismatch
# surfaces later as an unrelated crash. Forcing every comparison to "equal"
# is how BOIII keeps the stock client stable with code patches applied.
#
# T7 Patch installs the same bypass from DllMain and re-applies it once when the
# game signals readiness, which is roughly when this script attaches. A scan
# that lands between those two writes fails its expected-bytes check, so a
# failed or empty attempt is retried instead of ending the run; if the bypass
# turns out to be complete, the other module owns it and this one steps aside.
neutralize_bo3_integrity() {
    if (( BO3_INTEGRITY_FOREIGN )) || (( ${#BO3_INTEGRITY_ADDRS[@]} )); then
        return 0
    fi
    local attempt result err='no integrity check sites found in the game image.'
    for (( attempt = 0; attempt < 6; attempt++ )); do
        if (( attempt > 0 )); then sleep 1; fi
        if result=$(bo3_integrity_patch); then
            mapfile -t BO3_INTEGRITY_ADDRS < <(jq -r '.addresses[]' <<<"$result")
            if (( ${#BO3_INTEGRITY_ADDRS[@]} )); then
                log "Neutralized $(jq -r '.patched' <<<"$result") Black Ops III integrity check sites (variants $(jq -r '.by_variant | join("/")' <<<"$result"))."
                return 0
            fi
        else
            err=$(jq -r '.error // empty' <<<"$result" 2>/dev/null)
            [[ -n "$err" ]] || err='could not neutralize Black Ops III integrity checks.'
        fi
        if bo3_foreign_bypass_present; then
            BO3_INTEGRITY_FOREIGN=1
            BO3_INTEGRITY_ADDRS=()
            if bo3_t7patch_present; then
                log 'Reusing the Arxan bypass installed by T7 Patch.'
            else
                log 'Reusing an Arxan bypass installed by another module.'
            fi
            return 0
        fi
        if (( attempt == 0 )); then
            log 'Integrity check bytes changed while scanning; retrying.'
        fi
    done
    log "Error: $err"
    return 1
}

restore_bo3_integrity() {
    local result
    if ! result=$(bo3_integrity_restore "${BO3_INTEGRITY_ADDRS[@]}"); then
        log 'Could not restore Black Ops III integrity check code.'
        return 1
    fi
    log "Restored $(jq -r '.restored' <<<"$result") Black Ops III integrity check sites."
}

prepare_bo3() {
    local base
    local -a unsupported=()

    if (( TRUST_ADDRESSES )); then unsupported+=(--trust-addresses); fi
    if (( FPS_GIVEN )); then unsupported+=(--fps); fi
    if (( ${#unsupported[@]} )); then
        log "Black Ops III is ignoring unsupported options ${unsupported[*]}."
    fi

    base=$(game_module_start) || return 1
    if [[ -z "$base" ]] || (( base != 0x140000000 )); then
        log 'Error: Black Ops III image base differs from the supported Steam build.'
        return 1
    fi
    if [[ "$(read_hex 0x140000168 12)" != 5045000064860b0055637b6a ]]; then
        log 'Error: Black Ops III PE header differs from the supported Steam build.'
        return 1
    fi
    MODULE_START=$base
    read_pe_header || return 1
    if bo3_t7patch_present; then
        log 'T7 Patch is loaded in the Black Ops III process.'
    fi
}

enable_bo3_console() {
    local addr expected i
    local -a addrs=(0x141344e64 0x14133d31e) patches=('eb e8' 'eb')
    local signatures='0x141344e4e 488d1597e1fd03eb5d803d8ee1fd03000f8481010000488d15c51bbf01
0x14133d31a d80084c0751383259dc80104fe83250ed90104fe4883c428c38335'

    check_signatures "Black Ops III console" <<< "$signatures" || return 1

    neutralize_bo3_integrity || return 1

    for i in "${!addrs[@]}"; do
        addr="${addrs[i]}"
        expected="${patches[i]// /}"
        log "Applying Black Ops III console patch at $addr."
        if ! pika patch "$PID" "$addr" "${patches[i]}" >/dev/null; then
            log "Error: could not apply the Black Ops III console patch at $addr."
            return 1
        fi
        CONSOLE_PATCHES+=("$addr")
        if [[ "$(read_hex "$addr" "$(( ${#expected} / 2 ))")" != "$expected" ]]; then
            log "Error: could not verify the Black Ops III console patch at $addr."
            return 1
        fi
    done
    log 'Enabled the Black Ops III console. Press the console key (backtick/tilde on US keyboards).'
}

enable_bo3_fov() {
    local site=0x1404dadd0 cave=0x142efd600 hip_ptr hip_addr hip scale target
    local stub expected actual attempt jump='e9 2b 28 a2 02 90 90 90'
    local signatures='0x1404dada7 e884b4fffff30f104528f30f1183681d1300f30f104d20f30f118b6c1d1300f30f104520f30f104d18f30f1183701d1300f30f118b741d1300'

    check_signatures "Black Ops III FOV" <<< "$signatures" || return 1

    for (( attempt = 0; attempt < 30; attempt++ )); do
        hip_ptr=$(read_value 0x1449b2a78 u64) || return 1
        if (( hip_ptr != 0 )); then
            break
        fi
        if (( attempt == 0 )); then
            log 'Waiting for Black Ops III to initialize its FOV slider.'
        fi
        is_game_running || return 1
        sleep 1
    done
    if (( hip_ptr == 0 )) || [[ "$(read_hex "$(printf '0x%x' "$hip_ptr")" 4)" != 57741964 ]]; then
        log 'Error: Black Ops III did not expose the expected cg_fov dvar.'
        return 1
    fi
    printf -v hip_addr '0x%x' "$(( hip_ptr + 0x28 ))"
    hip=$(read_value "$hip_addr" f32) || return 1
    if (( FOV_GIVEN )); then
        if [[ ! "$CG_FOV" =~ ^[0-9]+([.][0-9]*)?$ ]] ||
            ! in_range "$CG_FOV" 60 120; then
            log 'Error: Black Ops III requires --fov from 60 to 120.'
            return 1
        fi
        freeze_value "$hip_addr" f32 "$CG_FOV" 'the Black Ops III FOV slider' || return 1
        hip="$CG_FOV"
    fi
    scale="${CG_FOVSCALE:-1}"
    target="$hip"
    if [[ -n "$FOV_AUTO" ]]; then
        scale=1
        target="$FOV_AUTO"
    fi
    if [[ ! "$target" =~ ^[0-9]+([.][0-9]*)?$ || ! "$scale" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
        ! scale=$(LC_ALL=C awk -v hip="$hip" -v target="$target" -v scale="$scale" 'BEGIN {
            if (hip < 60 || hip > 120 || target < 60 || target > 120 || scale < 0.2 || scale > 2) exit 1
            to_half_rad = atan2(0, -1) / 360
            base = hip * to_half_rad
            requested = target * to_half_rad
            printf "%.9f", scale * (sin(requested) / cos(requested)) / (sin(base) / cos(base))
        }'); then
        log 'Error: Black Ops III requires FOV from 60 to 120 and a scale from 0.2 to 2.'
        return 1
    fi

    if [[ "$scale" == 1.000000000 ]] && [[ -z "$FOV_AUTO" ]]; then
        log "Black Ops III projection scale is 1.0 with the slider at $hip degrees."
        return 0
    fi
    if ! stub=$(build_bo3_stub "$scale") || [[ -z "$stub" ]]; then
        log 'Error: could not assemble the Black Ops III FOV hook. Check that GNU binutils are installed.'
        return 1
    fi
    expected="${stub//[[:space:]]/}"
    actual=$(read_hex "$cave" "$(( ${#expected} / 2 ))") || return 1
    if [[ "$actual" != "${expected//?/0}" ]]; then
        log "Error: Black Ops III FOV padding differs from the supported build at $cave."
        return 1
    fi
    neutralize_bo3_integrity || return 1
    pika patch "$PID" "$cave" "$stub" >/dev/null || return 1
    BO3_STUB="$cave"
    [[ "$(read_hex "$cave" "$(( ${#expected} / 2 ))")" == "$expected" ]] || return 1
    pika patch "$PID" "$site" "$jump" >/dev/null || return 1
    BO3_HOOK="$site"
    [[ "$(read_hex "$site" 8)" == "${jump// /}" ]] || return 1
    if [[ -n "$FOV_AUTO" ]]; then
        BO3_FOV_TARGET="$target"
        BO3_FOV_HIP_ADDR="$hip_addr"
        printf -v BO3_FOV_SCALE_ADDR '0x%x' "$(( cave + ${#expected} / 2 - 4 ))"
        BO3_FOV_LAST_HIP="$hip"
    fi
    log "Black Ops III projection scale $scale with the slider at $hip degrees."
}

# Keeps the rendered FOV at the target while the in-game slider moves: the
# projection scale is tan(target/2)/tan(slider/2), so it must be recomputed
# whenever the slider changes. The scale is the last float of the stub.
track_bo3_fov_step() {
    local hip scale
    hip=$(read_value "$BO3_FOV_HIP_ADDR" f32) || return 0
    awk -v h="$hip" -v last="$BO3_FOV_LAST_HIP" 'BEGIN { exit !(h >= 60 && h <= 120 && h != last) }' || return 0
    scale=$(LC_ALL=C awk -v hip="$hip" -v target="$BO3_FOV_TARGET" 'BEGIN {
        r = atan2(0, -1) / 360
        printf "%.9f", (sin(target * r) / cos(target * r)) / (sin(hip * r) / cos(hip * r))
    }')
    if pika patch "$PID" "$BO3_FOV_SCALE_ADDR" "$(bo3_f32_hex "$scale")" >/dev/null 2>&1; then
        BO3_FOV_SCALE_PATCHED=1
    fi
    BO3_FOV_LAST_HIP="$hip"
}

restore_bo3_fov() {
    if [[ -n "$BO3_HOOK" ]]; then
        if ! pika restore "$PID" "$BO3_HOOK" >/dev/null; then
            log "Could not restore the Black Ops III FOV hook at $BO3_HOOK."
            return 1
        fi
        sleep 0.25
    fi
    # Drops pika's record of the scale patch; the stub restore rewrites those bytes anyway
    if (( BO3_FOV_SCALE_PATCHED )); then
        pika restore "$PID" "$BO3_FOV_SCALE_ADDR" >/dev/null 2>&1 || true
    fi
    if ! pika restore "$PID" "$BO3_STUB" >/dev/null; then
        log "Could not restore the Black Ops III FOV padding at $BO3_STUB."
        return 1
    fi
}

# Retail BO3 updates ADS depth of field without consulting r_dof_enable, so
# freezing the dvar at 0 still leaves the aim-down-sights blur. BOIII gates
# this site on the dvar; forcing the skip branch removes ADS DOF entirely.
# TODO: find the site by scanning for the signature (as bo3_count_in_code does for the
# Arxan sites) if a game update moves it and this patch starts failing the signature check
patch_bo3_ads_dof() {
    local site=0x141116edb patch='e9 0b 00 00 00 90 90'
    local expected=488d93b41e13008bcee8f70fffffeb7e4489b3581d1300
    if [[ "$(read_hex "$site" 23)" != "$expected" ]]; then
        log 'Error: Black Ops III ADS DOF signature mismatch.'
        return 1
    fi
    neutralize_bo3_integrity || return 1
    if ! pika patch "$PID" "$site" "$patch" >/dev/null; then
        log 'Error: could not apply the Black Ops III ADS DOF patch.'
        return 1
    fi
    BO3_ADS_DOF_PATCH="$site"
    if [[ "$(read_hex "$site" 7)" != "${patch// /}" ]]; then
        log 'Error: could not verify the Black Ops III ADS DOF patch.'
        return 1
    fi
    log 'Disabled Black Ops III ADS depth of field.'
}

restore_bo3_ads_dof() {
    if ! pika restore "$PID" "$BO3_ADS_DOF_PATCH" >/dev/null; then
        log "Could not restore the Black Ops III ADS DOF code at $BO3_ADS_DOF_PATCH."
    fi
}

# Finds a dvar_t by its FNV-1a name hash (offset 0x4B9ACE2F, over the lowercased name and
# its terminator) and 4 zero pad bytes, then clears CHEAT and ROM and freezes the value.
# The pattern stops at the pad because _debugName (+0x08) is set only in a match.
bo3_unlock_dvar() {
    local hash_bytes="$1" want_type="$2" value="$3" label="$4"
    local dtype=i32 addr ty flags flags_addr
    local -a candidates=() matches=()
    if (( want_type == 2 )); then dtype=f32; fi
    mapfile -t candidates < <(aob_addresses "$hash_bytes 00 00 00 00")
    for addr in "${candidates[@]}"; do
        ty=$(read_value $(( addr + 0x1c )) u32) || continue
        if [[ "$ty" == "$want_type" ]]; then matches+=("$addr"); fi
    done
    if (( ${#matches[@]} != 1 )); then
        log "Error: expected one $label dvar, found ${#matches[@]}."
        return 1
    fi
    addr=${matches[0]}
    printf -v flags_addr '0x%x' $(( addr + 0x18 ))
    flags=$(read_value "$flags_addr" u32) || return 1
    BO3_DVAR_FLAGS_ADDRS+=("$flags_addr")
    BO3_DVAR_FLAGS_ORIG+=("$flags")
    # Clear CHEAT (0x100) and ROM (0x20) so the game cannot write-protect the value.
    if ! pika write --dtype u32 "$PID" "$flags_addr" "$(( flags & ~0x120 ))" >/dev/null; then
        log "Error: could not unlock $label."
        return 1
    fi
    freeze_value "$(printf '0x%x' $(( addr + 0x28 )))" "$dtype" "$value" "$label"
}

# Writes back the flags that bo3_unlock_dvar cleared.
restore_bo3_flags() {
    local i
    for i in "${!BO3_DVAR_FLAGS_ADDRS[@]}"; do
        pika write --dtype u32 "$PID" "${BO3_DVAR_FLAGS_ADDRS[i]}" -- "${BO3_DVAR_FLAGS_ORIG[i]}" >/dev/null 2>&1 ||
            log "Could not restore the original flags at ${BO3_DVAR_FLAGS_ADDRS[i]}."
    done
}

# Console support is per title, not per engine: Black Ops III patches its own
# console check and Black Ops patches the stock toggle. Every other supported
# title has no console to patch.
enable_console() {
    case "$GAME_EXE" in
        BlackOps3.exe)               enable_bo3_console ;;
        BlackOps.exe|BlackOpsMP.exe) enable_bo1_console ;;
        CoDWaWmp.exe)                enable_waw_mp_console ;;
        iw5mp.exe)                   enable_mw3_mp_console ;;
        *) log "Skipping --console because $GAME_EXE has no console patch." ;;
    esac
}

enable_bo1_console() {
    local base addr toggle padding signatures i
    local -a addrs patches

    base=$(game_module_start) || return 1
    if [[ -z "$base" ]] || (( base != 0x400000 )); then
        log "Error: the console patch requires the supported $GAME_EXE image at 0x400000."
        return 1
    fi

    if [[ "$GAME_EXE" == BlackOpsMP.exe ]]; then
        addrs=(0x422c9e)
        patches=('84 c0 75 35 90')
        signatures='0x400138 504500004c01070043e8b14e
0x422c8e 3c5c0f84a70000003c2f0f849f000000e84d21030084c07437
0x422cd7 6850e8da00eb64'
    else
        # Use padding at the end of the last executable page of .text
        # Reset the stock input field, cancel autocomplete, and toggle console focus
        toggle='9c 60 68 80 22 c7 00 e8 44 b1 b6 ff 83 c4 04
            83 3d 48 8a c4 00 00 7c 1a 80 3d 08 8a c4 00 00 74 11
            c7 05 48 8a c4 00 ff ff ff ff c6 05 08 8a c4 00 00
            c7 05 8c 22 c7 00 6c 02 00 00 c7 05 90 22 c7 00 00 00 80 41
            c7 05 94 22 c7 00 01 00 00 00 c6 05 4c 92 c6 00 00
            83 35 60 01 91 02 01 61 9d c3'
        padding="${toggle//[[:space:]]/}"
        padding="${padding//?/0}"

        addrs=(0x9a2a10 0x587633 0x587dc8 0x58761c 0x5121ee)
        patches=("$toggle" 'e8 d8 b3 41 00' 'e8 43 ac 41 00' 'eb' '84 c0 75 35 90')
        signatures="0x400138 504500004c0107001110604e
0x50db60 568b74240868000100008d4618
0x9a2a10 $padding
0x587633 e8f8a30c00
0x587dc8 e8639c0c00
0x58761c 753a
0x5121ee e8fd95efff84c07437"
    fi

    check_signatures "$GAME_EXE console" <<< "$signatures" || return 1

    for i in "${!addrs[@]}"; do
        addr="${addrs[i]}"
        if ! pika patch "$PID" "$addr" "${patches[i]}" >/dev/null; then
            log "Error: could not enable the Black Ops console at $addr."
            return 1
        fi
        CONSOLE_PATCHES+=("$addr")
    done
    log 'Enabled slashless Black Ops console input. Press the console key (backtick/tilde on US keyboards).'
}

restore_bo1_console() {
    local focus
    # Every call into the toggle stub at index 0 must be gone before the stub is restored
    restore_patches "${CONSOLE_PATCHES[@]:1}" || return 0

    if (( ${#CONSOLE_PATCHES[@]} > 1 )); then
        if ! focus=$(read_value 0x2910160 i32) || [[ ! "$focus" =~ ^-?[0-9]+$ ]]; then
            log "Could not read Black Ops console focus."
        elif (( focus & 1 )) && ! pika write --dtype i32 "$PID" 0x2910160 -- "$(( focus & ~1 ))"; then
            log "Could not clear Black Ops console focus."
        fi
    fi
    restore_patches "${CONSOLE_PATCHES[0]}"
}

enable_waw_mp_console() {
    local addr=0x493d6f

    check_signatures "$GAME_EXE console" <<'SIGNATURES' || return 1
0x400108 504500004c010600421fea4a
0x493d5f 3c5c0f84940000003c2f0f848c000000e8ec18000084c07439
SIGNATURES

    # Jumps over the connected-to-a-server check so typed text always runs as a command
    if ! pika patch "$PID" "$addr" 'e9 36 00 00 00' >/dev/null; then
        log "Error: could not enable the World at War console at $addr."
        return 1
    fi
    CONSOLE_PATCHES+=("$addr")
    log 'Enabled slashless World at War console input.'
}

enable_mw3_mp_console() {
    local addr expected new char stub stub_len
    local stub_addr=0x140446320 drop_addr=0x1400b47ee resume_addr=0x1400b4761

    # Temporary fix: the filter drops a fixed list of characters that the console key types
    # on non-US layouts (grave, tilde, section, half, not, degree, superscripts, ordinals)
    # TODO: drop the one character event that follows the toggle keypress instead
    stub=
    for char in 0x7e 0xa7 0xbd 0xac 0xb0 0xb2 0xb3 0xba 0xaa; do
        stub+="81 fa $(le32_hex "$char") 0f 84 $(le32_hex "$(( drop_addr - (stub_addr + (${#stub} + 1) / 3 + 12) ))") "
    done
    stub+="e9 $(le32_hex "$(( resume_addr - (stub_addr + (${#stub} + 1) / 3 + 5) ))")"
    stub_len=$(( (${#stub} + 1) / 3 ))

    check_signatures "$GAME_EXE console" <<'SIGNATURES' || return 1
0x140000138 50450000648607005e3a746a
0x1400b4758 83fa7e0f848d000000
0x1400b4d2b 488b054e791603807810000f841afdffff488b0545ca5201807810000f8409fdffff
0x1400b5164 0f84fb0000008bcee87fca1b00
SIGNATURES
    printf -v expected '%0*d' $(( stub_len * 2 )) 0
    check_signatures "$GAME_EXE console" <<<"$stub_addr $expected" || return 1

    # The key handler drops the toggle unless the server allows client consoles and
    # cl_enableRCon is set. Enter wraps the line in a whitelisted rcon command, so the
    # call is retargeted at Cbuf_AddText.
    while read -r addr new; do
        if ! pika patch "$PID" "$addr" "$new" >/dev/null; then
            log "Error: could not enable the Modern Warfare 3 console at $addr."
            restore_patches "${CONSOLE_PATCHES[@]}" || true
            CONSOLE_PATCHES=()
            return 1
        fi
        CONSOLE_PATCHES+=("$addr")
    done <<PATCHES
$stub_addr $stub
0x1400b4758 e9 $(le32_hex "$(( stub_addr - 0x1400b475d ))") 90 90 90 90
0x1400b4d36 90 90 90 90 90 90
0x1400b4d47 90 90 90 90 90 90
0x1400b516d $(le32_hex "$(( 0x140262850 - 0x1400b5171 ))")
PATCHES
    log 'Enabled the Modern Warfare 3 console. Press the console key (tilde on US keyboards).'
}

# Unwinds the console patches of whichever title enable_console patched.
restore_console() {
    case "$GAME_EXE" in
        BlackOps.exe|BlackOpsMP.exe) restore_bo1_console ;;
        *)                           restore_patches "${CONSOLE_PATCHES[@]}" ;;
    esac
}

# Succeeds when the value at the address lies in the dvar's range from DVAR_SPEC. A stale
# or edited address can still read successfully, and freezing a wrong one can crash the game.
is_plausible_value() {
    local dtype reset lo hi val
    read -r dtype reset lo hi <<<"${DVAR_SPEC[$1]}"
    val=$(read_value "$2" "$dtype") || return 1
    in_range "$val" "$lo" "$hi"
}

# Name string constants live in read-only memory (.rdata/.rodata),
# which pika's aob scan excludes unless told otherwise. Filtered to
# MODULE_START/MODULE_END (see read_pe_header) to exclude the same
# string appearing in a different module.
find_name_string_candidates() {
    local addr
    while read -r addr; do
        (( addr >= MODULE_START && addr < MODULE_END )) && echo "$addr"
    done < <(aob_addresses "$(name_to_hex "$1")" --include-readonly)
}

# Unaligned hits are byte coincidences, not dvar_t fields.
find_field_pointers_for() {
    local addr
    while read -r addr; do
        (( addr >= MODULE_START && addr < MODULE_END && addr % 4 == 0 )) && echo "$addr"
    done < <(aob_addresses "$(addr_to_le_hex "$1")")
}

# Pools field-pointer candidates across every name-string match for $1,
# tolerating a dvar's name string having an unrelated second copy
# elsewhere in the module (observed for cg_fov and cg_fovScale).
pool_field_candidates() {
    local name="$1"
    local -a name_hits ptr_hits all_hits=()
    local addr

    mapfile -t name_hits < <(find_name_string_candidates "$name")
    debug "'$name' name string: ${#name_hits[@]} match(es) (${name_hits[*]:-none})"

    if [[ "${#name_hits[@]}" -eq 0 ]]; then
        debug "Discovery: no '$name' name string found."
        return 1
    fi

    for addr in "${name_hits[@]}"; do
        mapfile -t ptr_hits < <(find_field_pointers_for "$addr")
        debug "'$name' field pointer for $addr: ${#ptr_hits[@]} candidate(s) (${ptr_hits[*]:-none})"
        all_hits+=("${ptr_hits[@]}")
    done

    if [[ "${#all_hits[@]}" -eq 0 ]]; then
        debug "Discovery: no field pointer found for '$name'."
        return 1
    fi

    printf '%s\n' "${all_hits[@]}"
}

# A dvar_t starts with its name pointer, a second pointer that lands within 0x1000
# of one copy of the name (e.g. r_blur holds name-0x20), and a small type field.
# Black Ops points the name at a heap copy and the second pointer near the module
# copy, so every copy in $2 onward counts. Other structures can hold the name
# pointer by coincidence, which is what leaves several candidates behind.
dvar_header_plausible() {
    local field=$1 name2 type copy
    name2=$(read_value "$(( field + 4 ))" i32) || return 1
    type=$(read_value "$(( field + 0x10 ))" i32) || return 1
    (( name2 > 0x10000 && type >= 0 && type <= 15 )) || return 1
    for copy in "${@:2}"; do
        (( name2 > copy - 0x1000 && name2 < copy + 0x1000 )) && return 0
    done
    return 1
}

# Picks the one pooled field candidate for the dvar whose reset slot (0x20 past the
# current value) holds its reset value from DVAR_SPEC. A dvar without a reset value
# matches on a plausible current value instead.
resolve_dvar_field() {
    local name="$1" dtype reset lo hi field out
    local -a candidates matches=() structured=() copies
    read -r dtype reset lo hi <<<"${DVAR_SPEC[$name]}"

    out=$(pool_field_candidates "$name") || return 1
    mapfile -t candidates <<<"$out"

    for field in "${candidates[@]}"; do
        if [[ "$reset" != - ]]; then
            if holds_f32 $(( field + VALUE_OFFSET + 0x20 )) "$reset"; then matches+=("$field"); fi
        elif is_plausible_value "$name" $(( field + VALUE_OFFSET )); then
            matches+=("$field")
        fi
    done

    if [[ "${#matches[@]}" -gt 1 ]]; then
        mapfile -t copies < <(find_name_string_candidates "$name")
        for field in "${matches[@]}"; do
            if dvar_header_plausible "$field" "${copies[@]}"; then structured+=("$field"); fi
        done
        matches=("${structured[@]}")
    fi

    if [[ "${#matches[@]}" -ne 1 ]]; then
        debug "Discovery: '$name' has ${#candidates[@]} field candidate(s), ${#matches[@]} matching; expected exactly 1."
        return 1
    fi

    echo "${matches[0]}"
}

# Prints "<field_addr> <value_offset>" for whichever candidate matches.
# Scans high to low so the reset value (0x20 past the current value) wins
# over an earlier slot that also holds cg_fov's reset value.
calibrate_value_offset() {
    local field off reset
    read -r _ reset _ <<<"${DVAR_SPEC[cg_fov]}"

    for field in "$@"; do
        for (( off = 0x34 + PTR_SIZE; off >= 0x28; off -= 4 )); do
            if holds_f32 $(( field + off )) "$reset"; then
                debug "calibration: field $(printf '0x%x + 0x%x' "$field" "$off") = 65.0, value_offset=$(( off - 0x20 ))"
                echo "$field $(( off - 0x20 ))"
                return 0
            fi
        done
    done

    return 1
}

discover_fov_layout() {
    local -a fov_candidates

    MODULE_START=$(game_module_start)
    [[ -n "$MODULE_START" ]] || {
        debug "Discovery: couldn't find $GAME_EXE's own module in memory."
        return 1
    }

    read_pe_header || {
        debug "Discovery: couldn't read $GAME_EXE's PE header."
        return 1
    }
    debug "$GAME_EXE image range: $(printf '0x%x-0x%x' "$MODULE_START" "$MODULE_END"), pointer size: $PTR_SIZE bytes"

    mapfile -t fov_candidates < <(pool_field_candidates "cg_fov")
    [[ "${#fov_candidates[@]}" -gt 0 ]] || return 1

    read -r FOV_FIELD VALUE_OFFSET < <(calibrate_value_offset "${fov_candidates[@]}") || {
        debug "Discovery: couldn't calibrate cg_fov's value offset (no candidate held 65.0 in the expected window)."
        return 1
    }
}

# Prints the address of the dvar's current value in the layout calibrated from cg_fov.
search_dvar() {
    local field addr
    if [[ "$1" == cg_fov ]]; then
        field=$FOV_FIELD
    else
        field=$(resolve_dvar_field "$1") || return 1
    fi
    printf -v addr '0x%x' $(( field + VALUE_OFFSET ))
    is_plausible_value "$1" "$addr" || return 1
    echo "$addr"
}

# Succeeds when another dvar already uses the address.
addr_taken() {
    local addr
    for addr in "${DVAR_ADDR[@]}"; do
        if (( addr == $1 )); then return 0; fi
    done
    return 1
}

prepare_aw_drop() {
    local addr word
    [[ -n "$VALUE_OFFSET" ]] || discover_fov_layout || return 1
    addr=$(search_dvar data_validation_allow_drop) || return 1
    word=$(read_value "$addr" u32) || return 1
    pika write --dtype u32 "$PID" "$addr" "$(( word & ~0xff ))" >/dev/null
}

# Queues a dvar for lookup with the value it is frozen at. An empty value marks a dvar
# that --fov-auto tracking reads or rewrites instead.
want_dvar() {
    if (( TRUST_ADDRESSES )) && [[ -v CACHE_KEY[$1] && ! -v CACHED_ADDR[$1] ]]; then
        log "Skipping $1 because --trust-addresses found no saved address for it in $ADDRESS_FILE."
        return 0
    fi
    PENDING+=("$1")
    DVAR_VALUE[$1]=$2
}

# Queues the dvars that the settings need.
plan_dvars() {
    if [[ -n "$FOV_AUTO" ]]; then
        if (( ! FOV_GIVEN )); then
            TRACK_FOV=1
            log "Auto FOV $FOV_AUTO (16:9) for $GAME_EXE tracks the live cg_fov."
        elif CG_FOVSCALE=$(auto_fov_scale "$FOV_AUTO" "$CG_FOV"); then
            log "Auto FOV $FOV_AUTO (16:9) for $GAME_EXE uses cg_fov=$CG_FOV."
        else
            log "Skipping --fov-auto $FOV_AUTO: with --fov $CG_FOV it needs a cg_fovScale outside 0.2 to 2."
        fi
    fi

    if (( FOV_GIVEN )); then
        want_dvar cg_fov "$CG_FOV"
    elif (( TRACK_FOV )); then
        want_dvar cg_fov ""
    fi
    if [[ -n "$CG_FOVSCALE" ]]; then
        want_dvar cg_fovScale "$CG_FOVSCALE"
    elif (( TRACK_FOV )); then
        want_dvar cg_fovScale ""
    fi
    if (( FPS_GIVEN )); then want_dvar com_maxfps "$COM_MAXFPS"; fi
    if [[ -n "$DOF_VALUE" ]]; then want_dvar r_dof_enable "$DOF_VALUE"; fi
    if [[ -n "$FOG_VALUE" ]]; then want_dvar r_fog "$FOG_VALUE"; fi
    if [[ -n "$LOD_BIAS" ]]; then
        case "$GAME_EXE" in
            iw6sp64_ship.exe|iw6mp64_ship.exe)
                log "Skipping --lodbias because $GAME_EXE does not support it." ;;
            *)
                want_dvar r_lodBiasRigid "$LOD_BIAS"
                want_dvar r_lodBiasSkinned "$LOD_BIAS" ;;
        esac
    fi
    if [[ -n "$LOD_BIAS_MODEL" ]]; then
        log "Skipping --lodbias-model because only Black Ops III supports it."
    fi
}

# Records the dvar's address and freezes the dvar at its queued value. Without a value,
# --fov-auto tracking owns the dvar, so only cg_fovScale's original value is queued.
apply_dvar() {
    local name="$1" addr="$2" dtype
    DVAR_ADDR[$name]=$addr
    read -r dtype _ <<<"${DVAR_SPEC[$name]}"
    if [[ -n "${DVAR_VALUE[$name]}" ]]; then
        freeze_value "$addr" "$dtype" "${DVAR_VALUE[$name]}" "$name" || true
    elif [[ "$name" == cg_fovScale ]]; then
        remember_original "$addr" f32 "$(read_value "$addr" f32 || true)"
    fi
    if (( TRACK_FOV )) && [[ "$name" == cg_fov || "$name" == cg_fovScale ]] &&
        [[ -v DVAR_ADDR[cg_fov] && -v DVAR_ADDR[cg_fovScale] ]]; then
        log "Tracking cg_fov at ${DVAR_ADDR[cg_fov]} to hold the rendered FOV at $FOV_AUTO (16:9)."
    fi
}

# Succeeds if the dvar_t holding the value at $1 is named $2. Black Ops moves its
# dvars between launches, so a saved slot can hold another dvar with a plausible value.
# Before calibration every value offset that calibrate_value_offset accepts is tried.
dvar_named() {
    local addr=$(( $1 )) want off ptr ptype=u32
    want=$(name_to_hex "$2")
    want=${want// /}
    (( PTR_SIZE != 8 )) || ptype=u64
    for (( off = 0x14 + PTR_SIZE; off >= 0x8; off -= 4 )); do
        [[ -z "$VALUE_OFFSET" ]] || (( off == VALUE_OFFSET )) || continue
        ptr=$(read_value $(( addr - off )) "$ptype") || continue
        (( ptr > 0x10000 )) || continue
        [[ "$(read_hex "$(printf '0x%x' "$ptr")" $(( ${#2} + 1 )) 2>/dev/null)" == "$want" ]] && return 0
    done
    return 1
}

# Locates each pending dvar once, preferring a saved address that still belongs to
# the dvar and holds a plausible value, and applies it. A dvar that is not found
# stays pending.
lookup_round() {
    local name addr
    local -a search=() still=()

    # Advanced Warfare multiplayer drops the player a few seconds after a protected dvar
    # changes unless this is cleared before the first write. It is left cleared on exit
    # because restoring it freezes the game.
    if [[ "$GAME_EXE" == s1_mp64_ship.exe ]] && (( ! AW_DROP_CLEARED )); then
        prepare_aw_drop || return 0
        AW_DROP_CLEARED=1
    fi

    for name in "${PENDING[@]}"; do
        if [[ -v CACHED_ADDR[$name] ]] &&
            { (( TRUST_ADDRESSES )) || { dvar_named "${CACHED_ADDR[$name]}" "$name" &&
                is_plausible_value "$name" "${CACHED_ADDR[$name]}"; }; }; then
            log "Using the saved $name address from $ADDRESS_FILE."
            apply_dvar "$name" "${CACHED_ADDR[$name]}"
        else
            search+=("$name")
        fi
    done

    if (( ${#search[@]} )) && { [[ -n "$VALUE_OFFSET" ]] || discover_fov_layout; }; then
        for name in "${search[@]}"; do
            if addr=$(search_dvar "$name") && ! addr_taken "$addr"; then
                apply_dvar "$name" "$addr"
                if [[ -v CACHE_KEY[$name] ]]; then save_address "$name" "$addr"; fi
            else
                still+=("$name")
            fi
        done
    else
        still=("${search[@]}")
    fi
    PENDING=("${still[@]}")
}

# Skips the dvars still pending after LOOKUP_TIMEOUT, and exits when nothing was applied.
give_up_lookups() {
    local name
    if [[ "$GAME_EXE" == s1_mp64_ship.exe ]] && (( ! AW_DROP_CLEARED )); then
        log "Error: could not clear data_validation_allow_drop, so no dvar was changed."
        exit 1
    fi
    for name in "${PENDING[@]}"; do
        log "Skipping $name because discovery found no unique plausible match within ${LOOKUP_TIMEOUT}s (see --debug)."
    done
    PENDING=()
    if (( ! ${#DVAR_ADDR[@]} && ! ${#CONSOLE_PATCHES[@]} )); then
        log "Error: no setting could be applied."
        exit 1
    fi
}

# Rewrites cg_fovScale when the live cg_fov no longer renders FOV_AUTO, so slider and
# console edits change the base without losing the target. Neither dvar is frozen.
track_fov_step() {
    local base scale live
    base=$(read_value "${DVAR_ADDR[cg_fov]}" f32) &&
        in_range "$base" 1 180 &&
        scale=$(auto_fov_scale "$FOV_AUTO" "$base") &&
        live=$(read_value "${DVAR_ADDR[cg_fovScale]}" f32) || return 0
    # f32 values read back widened to f64, so compare with a tolerance
    if awk -v a="$live" -v b="$scale" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(d > 0.001) }'; then
        pika write --dtype f32 "$PID" "${DVAR_ADDR[cg_fovScale]}" "$scale" >/dev/null 2>&1 || true
    fi
}

# Succeeds while a dvar is pending or the Advanced Warfare drop guard has not run.
lookups_left() {
    (( ${#PENDING[@]} )) || { [[ "$GAME_EXE" == s1_mp64_ship.exe ]] && (( ! AW_DROP_CLEARED )); }
}

# Retries the pending lookups every LOOKUP_INTERVAL seconds until LOOKUP_TIMEOUT, keeps
# the FOV tracked and returns when the game exits.
run_until_exit() {
    local deadline=$(( SECONDS + LOOKUP_TIMEOUT )) next=0 waiting=0
    while is_game_running; do
        if lookups_left && (( SECONDS >= next )); then
            lookup_round
            next=$(( SECONDS + LOOKUP_INTERVAL ))
            if lookups_left && (( SECONDS >= deadline )); then
                give_up_lookups
            elif lookups_left && (( ! waiting )); then
                waiting=1
                log "Waiting for ${PENDING[*]:-data_validation_allow_drop}; retrying for up to ${LOOKUP_TIMEOUT}s (load a level or match if this persists)."
            fi
        fi

        if [[ -n "$BO3_FOV_TARGET" ]]; then
            track_bo3_fov_step
        elif (( TRACK_FOV )) && [[ -v DVAR_ADDR[cg_fov] && -v DVAR_ADDR[cg_fovScale] ]]; then
            track_fov_step
        fi

        if lookups_left || (( TRACK_FOV )) || [[ -n "$BO3_FOV_TARGET" ]]; then
            sleep 0.25
        else
            sleep 1
        fi
    done
}

apply_bo3_settings() {
    prepare_bo3 || exit 1
    if (( ENABLE_CONSOLE )); then
        enable_console || true
    fi
    if (( FOV_GIVEN || FOV_SCALE_GIVEN )) || [[ -n "$FOV_AUTO" ]]; then
        enable_bo3_fov || true
    fi
    if [[ -n "$DOF_VALUE" ]]; then
        bo3_unlock_dvar '27 33 81 0d' 1 "$DOF_VALUE" r_dof_enable || true
        if [[ "$DOF_VALUE" == 0 ]]; then patch_bo3_ads_dof || true; fi
    fi
    if [[ -n "$FOG_VALUE" ]]; then bo3_unlock_dvar '98 ad 50 84' 1 "$FOG_VALUE" r_fog || true; fi
    if [[ -n "$LOD_BIAS" ]]; then bo3_unlock_dvar 'd7 9c cb b0' 2 "$LOD_BIAS" r_lodBiasRigid || true; fi
    if [[ -n "$LOD_BIAS_MODEL" ]]; then bo3_unlock_dvar 'e7 b7 bf 6b' 2 "$LOD_BIAS_MODEL" r_modelLodBias || true; fi
}

apply_settings() {
    if (( ENABLE_CONSOLE )); then
        enable_console || true
    fi
    load_cache
    plan_dvars
}

main() {
    parse_args "$@"
    ADDRESS_FILE="${ADDRESS_FILE_OVERRIDE:-${XDG_CACHE_HOME:-$HOME/.cache}/cod-qol/addresses.conf}"

    if [[ "$DEBUG" -eq 1 ]]; then
        source "$(dirname "${BASH_SOURCE[0]}")/debug.sh"
        start_debug_output "${GAME_CMD[@]}"
    fi
    local message
    for message in "${OPTION_ERRORS[@]}"; do
        log "$message"
    done

    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP

    if (( ${#GAME_CMD[@]} )); then
        "${GAME_CMD[@]}" &
        GAME_PID=$!
        log "Launched game (PID $GAME_PID), waiting for a recognized Call of Duty executable..."
    fi

    start_pika
    attach_game
    lock_instance
    apply_saved_settings

    # Slashless input is applied without --console on the multiplayer executables.
    case "$GAME_EXE" in
        BlackOpsMP.exe|CoDWaWmp.exe|iw5mp.exe) ENABLE_CONSOLE=1 ;;
    esac

    if [[ -z "$CG_FOV$CG_FOVSCALE$FOV_AUTO$COM_MAXFPS$LOD_BIAS$LOD_BIAS_MODEL$DOF_VALUE$FOG_VALUE" ]] &&
        (( ! ENABLE_CONSOLE )); then
        log "No settings to apply. Pass options or add a settings file (see the README)."
        [[ -n "$GAME_PID" ]] || exit 1
        while is_game_running; do sleep 1; done
        wait "$GAME_PID" 2>/dev/null
        exit $?
    fi

    if [[ "$GAME_EXE" == BlackOps3.exe ]]; then
        apply_bo3_settings
    else
        apply_settings
    fi
    run_until_exit
    log "$GAME_EXE exited."

    # Not in cleanup(): that runs on every exit including errors, and a window
    # that vanishes along with the error is useless for reading it.
    if [[ "$DEBUG" -eq 1 ]]; then
        stop_debug_terminal
    fi

    if [[ -n "$GAME_PID" ]]; then
        wait "$GAME_PID" 2>/dev/null
        exit $?
    fi
}

main "$@"
