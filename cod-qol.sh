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

# Writes to stderr because several functions return data on stdout.
log() {
    echo "[cod-qol] $*" >&2
}

debug() {
    [[ "$DEBUG" -eq 1 ]] || return 0
    echo "[cod-qol:debug] $*" >&2
}

# Parses one option from the arguments and sets OPT_SHIFT to the number of
# arguments it consumed, or 0 if the first argument is not an option.
parse_option() {
    case "$1" in
        --fov)
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! awk -v v="$2" 'BEGIN { exit !(v >= 1 && v <= 180) }'; then
                log "Error: $1 requires a decimal number from 1 to 180."
                exit 1
            fi
            CG_FOV="$2"
            FOV_GIVEN=1
            OPT_SHIFT=2
            ;;
        --fovscale|--fov-scale)
            if [[ "${2:-}" == auto ]]; then
                log "Error: --fov-scale auto was replaced by --fov-auto <target FOV>."
                exit 1
            fi
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! awk -v v="$2" 'BEGIN { exit !(v >= 0.2 && v <= 2) }'; then
                log "Error: $1 requires a decimal number from 0.2 to 2."
                exit 1
            fi
            CG_FOVSCALE="$2"
            FOV_SCALE_GIVEN=1
            OPT_SHIFT=2
            ;;
        --fov-auto)
            if [[ ! "${2:-}" =~ ^[0-9]+([.][0-9]*)?$ ]] ||
                ! awk -v v="$2" 'BEGIN { exit !(v >= 60 && v <= 120) }'; then
                log "Error: $1 requires a 16:9 horizontal FOV from 60 to 120."
                exit 1
            fi
            FOV_AUTO="$2"
            OPT_SHIFT=2
            ;;
        --fps)
            if [[ ! "${2:-}" =~ ^[0-9]+$ ]] || (( 10#$2 > 1000 )); then
                log "Error: $1 requires an integer from 0 to 1000."
                exit 1
            fi
            COM_MAXFPS="$2"
            FPS_GIVEN=1
            OPT_SHIFT=2
            ;;
        --lodbias)
            if [[ ! "${2:-}" =~ ^-?([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! awk -v v="$2" 'BEGIN { exit !(v >= -1000 && v <= 0) }'; then
                log "Error: $1 requires a decimal number from -1000 to 0."
                exit 1
            fi
            LOD_BIAS="$2"
            OPT_SHIFT=2
            ;;
        --lodbias-model)
            if [[ ! "${2:-}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)$ ]] ||
                ! awk -v v="$2" 'BEGIN { exit !(v >= 0 && v <= 10) }'; then
                log "Error: $1 requires a decimal number from 0 to 10."
                exit 1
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
                log "Error: $1 requires 0 or 1."
                exit 1
            fi
            DOF_VALUE="$2"
            OPT_SHIFT=2
            ;;
        --fog)
            if [[ "${2:-}" != 0 && "${2:-}" != 1 ]]; then
                log "Error: $1 requires 0 or 1."
                exit 1
            fi
            FOG_VALUE="$2"
            OPT_SHIFT=2
            ;;
        --trust-addresses)
            TRUST_ADDRESSES=1
            OPT_SHIFT=1
            ;;
        --address-file)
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

while [[ $# -gt 0 ]]; do
    parse_option "$@"
    if (( ! OPT_SHIFT )); then
        if [[ "$1" == -- ]]; then
            shift
        elif [[ "$1" == --* ]]; then
            log "Error: unknown option $1."
            exit 1
        fi
        break
    fi
    shift "$OPT_SHIFT"
done

if [[ -n "$FOV_AUTO" ]] && (( FOV_SCALE_GIVEN )); then
    log "Error: --fov-auto cannot be combined with --fov-scale."
    exit 1
fi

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

DEBUG_LOG=""
DEBUG_TERM_PID=""

if [[ "$DEBUG" -eq 1 ]]; then
    source "$(dirname "${BASH_SOURCE[0]}")/debug.sh"
    start_debug_output "$@"
fi

GAME_PID=""

if [[ $# -gt 0 ]]; then
    "$@" &
    GAME_PID=$!
    log "Launched game (PID $GAME_PID), waiting for a recognized Call of Duty executable..."
fi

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
BO3_DVAR_FLAGS_ADDRS=()
BO3_DVAR_FLAGS_ORIG=()
BO3_DVAR_VALUE_ADDRS=()
BO3_DVAR_VALUE_ORIG=()
BO3_DVAR_DTYPES=()

pika() { command pika $([[ "$DEBUG" -eq 1 ]] && echo -v) "$@"; }

if ! pika sessions >/dev/null 2>&1; then
    PIKA_LOG=$(mktemp)

    # Keep the daemon alive when the launcher signals the script's process group
    if [[ "$DEBUG" -eq 1 ]]; then
        ( exec setsid pika -v serve > >(tee -a "$PIKA_LOG" >>"$DEBUG_LOG") 2>&1 ) &
    else
        ( exec setsid pika serve >"$PIKA_LOG" 2>&1 ) &
    fi
    PIKA_PID=$!
    STARTED_DAEMON=1

    for _ in {1..50}; do
        if pika sessions >/dev/null 2>&1; then
            break
        fi

        if ! kill -0 "$PIKA_PID" 2>/dev/null; then
            log "pika serve exited unexpectedly:"
            cat "$PIKA_LOG"
            exit 1
        fi

        sleep 0.1
    done

    if ! pika sessions >/dev/null 2>&1; then
        log "Pika daemon did not become ready."
        cat "$PIKA_LOG"
        exit 1
    fi
fi

# Prints the current value at an address as the given pika dtype
original_value() {
    pika read "$PID" "$1" -l 4 --json 2>/dev/null | jq -er ".interpretations.$2"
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

# Freezes a value and queues the value it had before for restoration on exit
freeze_value() {
    local addr="$1" dtype="$2" value="$3" original=""
    original=$(original_value "$addr" "$dtype") || original=""
    pika freeze --dtype "$dtype" --interval 250 "$PID" "$addr" -- "$value" || return 1
    FROZEN_ADDRS+=("$addr")
    remember_original "$addr" "$dtype" "$original"
}

cleanup() {
    local addr i
    if (( ${#CONSOLE_PATCHES[@]} )) && is_game_running; then
        restore_console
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

    if (( ${#BO3_DVAR_VALUE_ADDRS[@]} )) && is_game_running; then
        restore_bo3_dvars
    fi

    if [[ "$STARTED_DAEMON" -eq 1 && -n "$PIKA_PID" ]]; then
        kill "$PIKA_PID" 2>/dev/null || true
        wait "$PIKA_PID" 2>/dev/null || true
    fi

    if [[ -n "$PIKA_LOG" ]]; then
        rm -f "$PIKA_LOG"
    fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

PID=""
GAME_EXE=""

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

if [[ -z "$GAME_PID" ]]; then
    match=$(find_game)
    PID="${match%% *}"
    GAME_EXE="${match#* }"

    if [[ -z "${PID:-}" ]]; then
        log "No recognized Call of Duty executable is running."
        exit 1
    fi

    log "Found $GAME_EXE with PID $PID"
else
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
fi

# One instance per game; the kernel releases the lock on exit.
if ! { exec {INSTANCE_LOCK_FD}<>"${XDG_RUNTIME_DIR:-/tmp}/cod-qol-$GAME_EXE.lock" && flock -n "$INSTANCE_LOCK_FD"; }; then
    log "Error: another cod-qol instance is already attached to $GAME_EXE."
    exit 1
fi

SETTINGS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/cod-qol/settings.conf"
SETTING_KEYS=(fov fov-scale fov-auto fps lodbias lodbias-model dof fog console)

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
        log "Error: [$GAME_EXE] in $SETTINGS_FILE sets both fov-auto and fov-scale."
        exit 1
    fi
    for key in "${SETTING_KEYS[@]}"; do
        [[ -v saved[$key] ]] || continue
        if setting_overridden "$key"; then continue; fi
        value=${saved[$key]}
        if [[ "$key" == console ]]; then
            if [[ "$value" != 0 && "$value" != 1 ]]; then
                log "Error: invalid setting $key=$value in $SETTINGS_FILE."
                exit 1
            fi
            if [[ "$value" == 1 ]]; then
                ENABLE_CONSOLE=1
                applied+=("--console")
            fi
            continue
        fi
        if ! ( parse_option "--$key" "$value" ); then
            log "Error: invalid setting $key=$value in $SETTINGS_FILE."
            exit 1
        fi
        parse_option "--$key" "$value"
        applied+=("--$key $value")
    done
    if (( ${#applied[@]} )); then
        log "Applied saved settings from $SETTINGS_FILE: ${applied[*]}"
    fi
}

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

if [[ -n "$FOV_AUTO" && "$GAME_EXE" != BlackOps3.exe ]]; then
    if (( FOV_GIVEN )); then
        log "Auto FOV $FOV_AUTO (16:9) for $GAME_EXE uses cg_fov=$CG_FOV."
    else
        log "Auto FOV $FOV_AUTO (16:9) for $GAME_EXE tracks the live cg_fov."
    fi
fi

ADDRESS_FILE="${ADDRESS_FILE_OVERRIDE:-${XDG_CACHE_HOME:-$HOME/.cache}/cod-qol/addresses.conf}"

# Config sections are keyed by process name (e.g. "[iw4mp.exe]") so one
# file can hold addresses for multiple binaries/games without collision.
config_section() {
    awk -v exe="$GAME_EXE" '
        $0 == "[" exe "]" { found=1; next }
        /^\[/ { found=0 }
        found { print }
    ' "$ADDRESS_FILE"
}

load_config() {
    [[ -f "$ADDRESS_FILE" ]] || return 1

    CG_FOV_VALUE="" CG_FOVSCALE_VALUE="" COM_MAXFPS_VALUE=""
    # shellcheck disable=SC1090
    source <(config_section) 2>/dev/null || return 1

    [[ -n "$CG_FOV_VALUE" && -n "$CG_FOVSCALE_VALUE" && -n "$COM_MAXFPS_VALUE" ]]
}

# Only call after a verified discover_dvar_addresses success,
# not after --trust-addresses, which doesn't confirm this build's address.
save_config() {
    mkdir -p "$(dirname "$ADDRESS_FILE")"

    local tmp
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
        echo "CG_FOV_VALUE=$CG_FOV_VALUE"
        echo "CG_FOVSCALE_VALUE=$CG_FOVSCALE_VALUE"
        echo "COM_MAXFPS_VALUE=$COM_MAXFPS_VALUE"
    } >> "$tmp"

    mv "$tmp" "$ADDRESS_FILE"
    log "Saved discovered addresses to $ADDRESS_FILE (section [$GAME_EXE])"
}

# A wrong address can still read successfully
# a manually-corrupted config with addresses that read fine but weren't
# actually the right dvars can crash the game once the dvar values are frozen.
is_plausible_value() {
    local dvar="$1" addr="$2" dtype="f32" val

    case "$dvar" in
        com_maxfps|data_validation_allow_drop|r_dof_enable|r_fog) dtype="i32" ;;
    esac

    val=$(pika read "$PID" "$addr" -l 4 --json 2>/dev/null | jq -r ".interpretations.${dtype} // empty") || return 1
    [[ -n "$val" ]] || return 1

    case "$dvar" in
        cg_fov)      awk -v v="$val" 'BEGIN { exit !(v >= 1 && v <= 180) }' ;;
        cg_fovscale) awk -v v="$val" 'BEGIN { exit !(v >= 0.2 && v <= 2) }' ;;
        com_maxfps)  awk -v v="$val" 'BEGIN { exit !(v >= 0 && v <= 1000) }' ;;
        data_validation_allow_drop|r_dof_enable|r_fog) [[ "$val" == 0 || "$val" == 1 ]] ;;
        r_lodBiasRigid|r_lodBiasSkinned)
                     awk -v v="$val" 'BEGIN { exit !(v >= -1000 && v <= 0) }' ;;
        r_modelLodBias) awk -v v="$val" 'BEGIN { exit !(v >= 0 && v <= 10) }' ;;
        *)           return 1 ;;
    esac
}

config_values_plausible() {
    is_plausible_value cg_fov "$CG_FOV_VALUE" &&
    is_plausible_value cg_fovscale "$CG_FOVSCALE_VALUE" &&
    is_plausible_value com_maxfps "$COM_MAXFPS_VALUE"
}

# Locates each dvar's address by pattern-scanning memory
# for the name string, then scanning for a pointer to check it's plausibility.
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

read_i32() {
    pika read "$PID" "$(printf '0x%x' $(( $1 )))" -l 4 --json 2>/dev/null | jq -r '.interpretations.i32 // empty'
}

holds_f32() {
    local val
    val=$(pika read "$PID" "$(printf '0x%x' $(( $1 )))" -l 4 --json 2>/dev/null | jq -r '.interpretations.f32 // empty') || return 1
    [[ -n "$val" ]] && awk -v v="$val" -v e="$2" 'BEGIN { exit !(v == e) }'
}

# Sets PTR_SIZE from the PE header's Machine field and MODULE_END from its
# SizeOfImage. Wine can map just the header page from the exe file (seen for
# BlackOpsMP.exe), so pika maps alone can understate the image's extent.
read_pe_header() {
    local pe_offset machine image_size
    pe_offset=$(read_i32 $(( MODULE_START + 0x3c ))) && [[ -n "$pe_offset" ]] || return 1
    machine=$(read_i32 $(( MODULE_START + pe_offset + 4 ))) && [[ -n "$machine" ]] || return 1
    image_size=$(read_i32 $(( MODULE_START + pe_offset + 0x50 ))) && [[ -n "$image_size" ]] || return 1

    case $(( machine & 0xffff )) in
        $(( 0x14c )))  PTR_SIZE=4 ;;
        $(( 0x8664 ))) PTR_SIZE=8 ;;
        *)             return 1 ;;
    esac

    MODULE_END=$(( MODULE_START + image_size ))
}

aob_addresses() {
    local pattern="$1" extra_flags="${2:-}" hits
    hits=$(pika aob "$PID" "$pattern" $extra_flags --json 2>/dev/null) || return 1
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

# Counts `pattern` hits inside the game image's executable ranges.
bo3_count_in_code() {
    local pattern="$1" base=0x140000000 pe_offset image_size image_end
    pe_offset=$(read_i32 $(( base + 0x3c ))) && [[ -n "$pe_offset" ]] || return 1
    image_size=$(read_i32 $(( base + pe_offset + 0x50 ))) && [[ -n "$image_size" ]] || return 1
    image_end=$(( base + image_size ))

    local -a exec_ranges=()
    mapfile -t exec_ranges < <(pika maps "$PID" --json 2>/dev/null \
        | jq -r '.[] | select(.permissions | contains("x")) | "\(.start) \(.end)"')

    local hit addr range start end inside count=0
    while read -r hit; do
        addr=$(( hit ))
        (( addr >= base && addr < image_end )) || continue
        inside=0
        for range in "${exec_ranges[@]}"; do
            read -r start end <<<"$range"
            if (( addr >= start && addr < end )); then
                inside=1
                break
            fi
        done
        (( inside )) && count=$(( count + 1 ))
    done < <(aob_addresses "$pattern" --include-readonly)
    echo "$count"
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
    local base=0x140000000 pe_offset image_size image_end
    pe_offset=$(read_i32 $(( base + 0x3c ))) && [[ -n "$pe_offset" ]] || return 1
    image_size=$(read_i32 $(( base + pe_offset + 0x50 ))) && [[ -n "$image_size" ]] || return 1
    image_end=$(( base + image_size ))

    local -a exec_ranges=()
    mapfile -t exec_ranges < <(pika maps "$PID" --json 2>/dev/null \
        | jq -r '.[] | select(.permissions | contains("x")) | "\(.start) \(.end)"')

    # The three checksum-comparison idioms and their always-equal replacements,
    # from BOIII's patch_checksum_comparisons_new (src/client/component/arxan.cpp).
    local -a variants=(
        "8b0c8b330c82:4831c9909090"
        "8b0c8bf7d9030c82:4831c99090909090"
        "8b04828b148b3bc2:4831c04831d2"
    )
    local -a counts=() sites=() hits=()
    local v sig patch pattern siglen hit addr range start end in_code count
    for v in "${variants[@]}"; do
        sig=${v%%:*}
        patch=${v##*:}
        siglen=$(( ${#sig} / 2 ))
        pattern=$(bo3_spaced_hex "$sig")
        hits=()
        mapfile -t hits < <(aob_addresses "$pattern" --include-readonly)
        count=0
        for hit in "${hits[@]}"; do
            addr=$(( hit ))
            (( addr >= base && addr + siglen <= image_end )) || continue
            in_code=0
            for range in "${exec_ranges[@]}"; do
                read -r start end <<<"$range"
                if (( addr >= start && addr + siglen <= end )); then
                    in_code=1
                    break
                fi
            done
            (( in_code )) || continue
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
    local lock_fd base
    local -a unsupported=()

    if (( TRUST_ADDRESSES )); then
        log 'Error: --trust-addresses is unsupported in Black Ops III.'
        return 1
    fi
    if (( FPS_GIVEN )); then unsupported+=(--fps); fi
    if (( ${#unsupported[@]} )); then
        log "Black Ops III is ignoring unsupported options ${unsupported[*]}."
    fi
    if ! { exec {lock_fd}<"/proc/$PID" && flock -n "$lock_fd"; }; then
        log 'Error: could not lock the Black Ops III process for patching.'
        return 1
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
    if bo3_t7patch_present; then
        log 'T7 Patch is loaded in the Black Ops III process.'
    fi
}

enable_bo3_console() {
    local addr expected actual i
    local -a addrs=(0x141344e64 0x14133d31e) patches=('eb e8' 'eb')
    local signatures='0x141344e4e 488d1597e1fd03eb5d803d8ee1fd03000f8481010000488d15c51bbf01
0x14133d31a d80084c0751383259dc80104fe83250ed90104fe4883c428c38335'

    while read -r addr expected; do
        if ! actual=$(read_hex "$addr" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: Black Ops III console signature mismatch at $addr."
            return 1
        fi
    done <<< "$signatures"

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

restore_bo3_console() {
    local i
    for ((i = ${#CONSOLE_PATCHES[@]} - 1; i >= 0; i--)); do
        if ! pika restore "$PID" "${CONSOLE_PATCHES[i]}" >/dev/null; then
            log "Could not restore Black Ops III console code at ${CONSOLE_PATCHES[i]}."
        fi
    done
}

enable_bo3_fov() {
    local site=0x1404dadd0 cave=0x142efd600 hip_ptr hip_addr hip scale target
    local stub expected addr actual attempt jump='e9 2b 28 a2 02 90 90 90'
    local signatures='0x1404dada7 e884b4fffff30f104528f30f1183681d1300f30f104d20f30f118b6c1d1300f30f104520f30f104d18f30f1183701d1300f30f118b741d1300'

    while read -r addr expected; do
        if ! actual=$(read_hex "$addr" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: Black Ops III FOV signature mismatch at $addr."
            return 1
        fi
    done <<< "$signatures"

    for (( attempt = 0; attempt < 30; attempt++ )); do
        hip_ptr=$(pika read "$PID" 0x1449b2a78 -l 8 --json | jq -er '.interpretations.u64') || return 1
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
    hip=$(pika read "$PID" "$hip_addr" -l 4 --json | jq -er '.interpretations.f32') || return 1
    if (( FOV_GIVEN )); then
        if [[ ! "$CG_FOV" =~ ^[0-9]+([.][0-9]*)?$ ]] ||
            ! awk -v v="$CG_FOV" 'BEGIN { exit !(v >= 60 && v <= 120) }'; then
            log 'Error: Black Ops III requires --fov from 60 to 120.'
            return 1
        fi
        if ! freeze_value "$hip_addr" f32 "$CG_FOV"; then
            log 'Error: could not set the Black Ops III FOV slider.'
            return 1
        fi
        log "Set Black Ops III FOV slider = $CG_FOV at $hip_addr."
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
track_bo3_fov() {
    local hip scale hex
    while is_game_running; do
        if hip=$(pika read "$PID" "$BO3_FOV_HIP_ADDR" -l 4 --json | jq -er '.interpretations.f32') &&
            awk -v h="$hip" -v last="$BO3_FOV_LAST_HIP" 'BEGIN { exit !(h >= 60 && h <= 120 && h != last) }'; then
            scale=$(LC_ALL=C awk -v hip="$hip" -v target="$BO3_FOV_TARGET" 'BEGIN {
                r = atan2(0, -1) / 360
                printf "%.9f", (sin(target * r) / cos(target * r)) / (sin(hip * r) / cos(hip * r))
            }')
            hex=$(bo3_f32_hex "$scale")
            pika patch "$PID" "$BO3_FOV_SCALE_ADDR" "$hex" >/dev/null 2>&1 || true
            BO3_FOV_LAST_HIP="$hip"
        fi
        sleep 0.25
    done
}

restore_bo3_fov() {
    if [[ -n "$BO3_HOOK" ]]; then
        if ! pika restore "$PID" "$BO3_HOOK" >/dev/null; then
            log "Could not restore the Black Ops III FOV hook at $BO3_HOOK."
            return 1
        fi
        sleep 0.25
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

# A BO3 dvar_t starts with its name hash (FNV-1a, offset 0x4B9ACE2F, prime
# 0x01000193, over the lowercased name plus its null terminator) and 4 zero
# pad bytes. _debugName at +0x08 is null in the menu but populated in a match,
# so the pattern stops at the pad; the type at +0x1c confirms the match. The
# lock flags are at +0x18 and the current value at +0x28. $1 is the hash bytes,
# $2 the type (1 bool, 2 float, 6 int, 7 enum), $3 the value, $4 the dvar name.
bo3_unlock_dvar() {
    local hash_bytes="$1" want_type="$2" value="$3" label="$4"
    local dtype=i32
    (( want_type == 2 )) && dtype=f32
    local pattern="$hash_bytes 00 00 00 00"
    local -a candidates=() matches=()
    local addr ty flags orig flags_addr value_addr
    mapfile -t candidates < <(aob_addresses "$pattern")
    for addr in "${candidates[@]}"; do
        ty=$(pika read "$PID" "$(printf '0x%x' $(( addr + 0x1c )))" -l 4 --json | jq -er '.interpretations.u32') || continue
        [[ "$ty" == "$want_type" ]] && matches+=("$addr")
    done
    if (( ${#matches[@]} != 1 )); then
        log "Error: expected one $label dvar, found ${#matches[@]}."
        return 1
    fi
    addr=${matches[0]}
    flags_addr=$(printf '0x%x' $(( addr + 0x18 )))
    value_addr=$(printf '0x%x' $(( addr + 0x28 )))
    flags=$(pika read "$PID" "$flags_addr" -l 4 --json | jq -er '.interpretations.u32') || return 1
    orig=$(pika read "$PID" "$value_addr" -l 4 --json | jq -er ".interpretations.$dtype") || return 1
    BO3_DVAR_FLAGS_ADDRS+=("$flags_addr")
    BO3_DVAR_FLAGS_ORIG+=("$flags")
    BO3_DVAR_VALUE_ADDRS+=("$value_addr")
    BO3_DVAR_VALUE_ORIG+=("$orig")
    BO3_DVAR_DTYPES+=("$dtype")
    # Clear CHEAT (0x100) and ROM (0x20) so the game cannot write-protect the value.
    if ! pika write --dtype u32 "$PID" "$flags_addr" "$(( flags & ~0x120 ))" >/dev/null; then
        log "Error: could not unlock $label."
        return 1
    fi
    if ! pika freeze --dtype "$dtype" --interval 250 "$PID" "$value_addr" -- "$value"; then
        log "Error: could not set $label."
        return 1
    fi
    FROZEN_ADDRS+=("$value_addr")
    log "Set $label = $value at $value_addr."
}

restore_bo3_dvars() {
    local i
    for (( i = 0; i < ${#BO3_DVAR_VALUE_ADDRS[@]}; i++ )); do
        pika write --dtype "${BO3_DVAR_DTYPES[i]}" "$PID" "${BO3_DVAR_VALUE_ADDRS[i]}" "${BO3_DVAR_VALUE_ORIG[i]}" >/dev/null 2>&1 || true
        pika write --dtype u32 "$PID" "${BO3_DVAR_FLAGS_ADDRS[i]}" "${BO3_DVAR_FLAGS_ORIG[i]}" >/dev/null 2>&1 || true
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
    local base addr expected actual toggle padding signatures i lock_fd
    local -a addrs patches
    # Keep the process directory locked until cleanup completes
    if ! { exec {lock_fd}<"/proc/$PID" && flock -n "$lock_fd"; }; then
        log "Error: could not lock the Black Ops process for console patching."
        return 1
    fi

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

    while read -r addr expected; do
        if ! actual=$(read_hex "$addr" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: console signature mismatch or unreadable memory at $addr in $GAME_EXE."
            return 1
        fi
    done <<< "$signatures"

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
    local i focus
    local failed=0
    for ((i = ${#CONSOLE_PATCHES[@]} - 1; i > 0; i--)); do
        if ! pika restore "$PID" "${CONSOLE_PATCHES[i]}" >/dev/null; then
            log "Could not restore Black Ops console code at ${CONSOLE_PATCHES[i]}."
            failed=1
        fi
    done
    (( failed == 0 )) || return 0

    if (( ${#CONSOLE_PATCHES[@]} > 1 )); then
        if ! focus=$(read_i32 0x2910160) || [[ ! "$focus" =~ ^-?[0-9]+$ ]]; then
            log "Could not read Black Ops console focus."
        elif (( focus & 1 )) && ! pika write --dtype i32 "$PID" 0x2910160 -- "$(( focus & ~1 ))"; then
            log "Could not clear Black Ops console focus."
        fi
    fi
    if ! pika restore "$PID" "${CONSOLE_PATCHES[0]}" >/dev/null; then
        log "Could not restore Black Ops console code at ${CONSOLE_PATCHES[0]}."
    fi
}

enable_waw_mp_console() {
    local lock_fd addr=0x493d6f check expected actual
    # Keep the process directory locked until cleanup completes
    if ! { exec {lock_fd}<"/proc/$PID" && flock -n "$lock_fd"; }; then
        log "Error: could not lock the World at War process for console patching."
        return 1
    fi

    while read -r check expected; do
        if ! actual=$(read_hex "$check" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: console signature mismatch or unreadable memory at $check in $GAME_EXE."
            return 1
        fi
    done <<'SIGNATURES'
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

restore_waw_mp_console() {
    pika restore "$PID" "${CONSOLE_PATCHES[0]}" >/dev/null ||
        log "Could not restore World at War console code at ${CONSOLE_PATCHES[0]}."
}

# Prints a value as four little-endian hex bytes.
le32_hex() {
    local v=$(( $1 & 0xffffffff ))
    printf '%02x %02x %02x %02x' $(( v & 255 )) $(( v >> 8 & 255 )) $(( v >> 16 & 255 )) $(( v >> 24 & 255 ))
}

enable_mw3_mp_console() {
    local lock_fd addr expected actual new char stub stub_len
    local stub_addr=0x140446320 drop_addr=0x1400b47ee resume_addr=0x1400b4761
    # Keep the process directory locked until cleanup completes
    if ! { exec {lock_fd}<"/proc/$PID" && flock -n "$lock_fd"; }; then
        log "Error: could not lock the Modern Warfare 3 process for console patching."
        return 1
    fi

    # Temporary fix: the filter drops a fixed list of characters that the console key types
    # on non-US layouts (grave, tilde, section, half, not, degree, superscripts, ordinals)
    # TODO: drop the one character event that follows the toggle keypress instead
    stub=
    for char in 0x7e 0xa7 0xbd 0xac 0xb0 0xb2 0xb3 0xba 0xaa; do
        stub+="81 fa $(le32_hex "$char") 0f 84 $(le32_hex "$(( drop_addr - (stub_addr + (${#stub} + 1) / 3 + 12) ))") "
    done
    stub+="e9 $(le32_hex "$(( resume_addr - (stub_addr + (${#stub} + 1) / 3 + 5) ))")"
    stub_len=$(( (${#stub} + 1) / 3 ))

    while read -r addr expected; do
        if ! actual=$(read_hex "$addr" "$(( ${#expected} / 2 ))") || [[ "$actual" != "$expected" ]]; then
            log "Error: console signature mismatch or unreadable memory at $addr in $GAME_EXE."
            return 1
        fi
    done <<'SIGNATURES'
0x140000138 50450000648607005e3a746a
0x1400b4758 83fa7e0f848d000000
0x1400b4d2b 488b054e791603807810000f841afdffff488b0545ca5201807810000f8409fdffff
0x1400b5164 0f84fb0000008bcee87fca1b00
SIGNATURES
    printf -v expected '%0*d' $(( stub_len * 2 )) 0
    if ! actual=$(read_hex "$stub_addr" "$stub_len") || [[ "$actual" != "$expected" ]]; then
        log "Error: console signature mismatch or unreadable memory at $stub_addr in $GAME_EXE."
        return 1
    fi

    # The key handler drops the toggle unless the server allows client consoles and
    # cl_enableRCon is set. Enter wraps the line in a whitelisted rcon command, so the
    # call is retargeted at Cbuf_AddText.
    while read -r addr new; do
        if ! pika patch "$PID" "$addr" "$new" >/dev/null; then
            log "Error: could not enable the Modern Warfare 3 console at $addr."
            restore_mw3_mp_console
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

restore_mw3_mp_console() {
    local i
    for ((i = ${#CONSOLE_PATCHES[@]} - 1; i >= 0; i--)); do
        pika restore "$PID" "${CONSOLE_PATCHES[i]}" >/dev/null ||
            log "Could not restore Modern Warfare 3 console code at ${CONSOLE_PATCHES[i]}."
    done
}

# Unwinds whichever title enable_console patched; only those four can own a patch.
restore_console() {
    case "$GAME_EXE" in
        BlackOps3.exe)               restore_bo3_console ;;
        BlackOps.exe|BlackOpsMP.exe) restore_bo1_console ;;
        CoDWaWmp.exe)                restore_waw_mp_console ;;
        iw5mp.exe)                   restore_mw3_mp_console ;;
    esac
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
        log "Discovery: no '$name' name string found."
        return 1
    fi

    for addr in "${name_hits[@]}"; do
        mapfile -t ptr_hits < <(find_field_pointers_for "$addr")
        debug "'$name' field pointer for $addr: ${#ptr_hits[@]} candidate(s) (${ptr_hits[*]:-none})"
        all_hits+=("${ptr_hits[@]}")
    done

    if [[ "${#all_hits[@]}" -eq 0 ]]; then
        log "Discovery: no field pointer found for '$name'."
        return 1
    fi

    printf '%s\n' "${all_hits[@]}"
}

# A dvar_t starts with its name pointer, a second pointer into the same name
# pool (either direction from the name, e.g. r_blur holds name-0x20), and a
# small type field (1 bool, 2 float, 6 int). Other structures can hold the name
# pointer by coincidence, which is what leaves several candidates behind.
dvar_header_plausible() {
    local field=$1 name_ptr name2 type
    name_ptr=$(read_i32 "$field") || return 1
    name2=$(read_i32 $(( field + 4 ))) || return 1
    type=$(read_i32 $(( field + 0x10 ))) || return 1
    [[ -n "$name_ptr" && -n "$name2" && -n "$type" ]] || return 1
    (( name2 > 0x10000 && type >= 0 && type <= 15 )) || return 1
    (( name2 > name_ptr - 0x1000 && name2 < name_ptr + 0x1000 ))
}

# Picks whichever pooled candidate for $1 matches at the already-known $3
# value_offset. With $4, a match holds $4 as its reset value (0x20 past the
# current value). Otherwise a match has a plausible current value for $2.
resolve_dvar_field() {
    local name="$1" plausibility_key="$2" value_offset="$3" reset_default="${4:-}"
    local -a candidates matches=() structured=()
    local field

    mapfile -t candidates < <(pool_field_candidates "$name") || return 1

    for field in "${candidates[@]}"; do
        if [[ -n "$reset_default" ]]; then
            holds_f32 $(( field + value_offset + 0x20 )) "$reset_default" && matches+=("$field")
        else
            is_plausible_value "$plausibility_key" "$(printf '0x%x' $(( field + value_offset )))" && matches+=("$field")
        fi
    done

    if [[ "${#matches[@]}" -gt 1 ]]; then
        for field in "${matches[@]}"; do
            dvar_header_plausible "$field" && structured+=("$field")
        done
        matches=("${structured[@]}")
    fi

    if [[ "${#matches[@]}" -ne 1 ]]; then
        log "Discovery: '$name' has ${#candidates[@]} field candidate(s), ${#matches[@]} matching - expected exactly 1."
        return 1
    fi

    echo "${matches[0]}"
}

# Prints "<field_addr> <value_offset>" for whichever candidate matches.
# Scans high to low so the reset value (0x20 past the current value) wins
# over an earlier slot that also holds 65.0.
calibrate_value_offset() {
    local field off

    for field in "$@"; do
        for (( off = 0x34 + PTR_SIZE; off >= 0x28; off -= 4 )); do
            if holds_f32 $(( field + off )) 65; then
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
        log "Discovery: couldn't find $GAME_EXE's own module in memory."
        return 1
    }

    read_pe_header || {
        log "Discovery: couldn't read $GAME_EXE's PE header."
        return 1
    }
    debug "$GAME_EXE image range: $(printf '0x%x-0x%x' "$MODULE_START" "$MODULE_END"), pointer size: $PTR_SIZE bytes"

    mapfile -t fov_candidates < <(pool_field_candidates "cg_fov")
    [[ "${#fov_candidates[@]}" -gt 0 ]] || return 1

    read -r FOV_FIELD VALUE_OFFSET < <(calibrate_value_offset "${fov_candidates[@]}") || {
        log "Discovery: couldn't calibrate cg_fov's value offset (no candidate held 65.0 in the expected window)."
        return 1
    }
}

discover_dvar_addresses() {
    local fovscale_field maxfps_field

    discover_fov_layout || return 1
    CG_FOV_VALUE=$(printf '0x%x' $(( FOV_FIELD + VALUE_OFFSET )))

    fovscale_field=$(resolve_dvar_field "cg_fovScale" "cg_fovscale" "$VALUE_OFFSET" 1) || return 1
    maxfps_field=$(resolve_dvar_field "com_maxfps" "com_maxfps" "$VALUE_OFFSET") || return 1

    CG_FOVSCALE_VALUE=$(printf '0x%x' $(( fovscale_field + VALUE_OFFSET )))
    COM_MAXFPS_VALUE=$(printf '0x%x' $(( maxfps_field + VALUE_OFFSET )))
}

prepare_aw_drop() {
    local name=data_validation_allow_drop field addr drop

    [[ -n "$VALUE_OFFSET" ]] || discover_fov_layout || return 1
    field=$(resolve_dvar_field "$name" "$name" "$VALUE_OFFSET") || return 1
    addr=$(printf '0x%x' $(( field + VALUE_OFFSET )))
    [[ "$addr" != "$CG_FOV_VALUE" && "$addr" != "$CG_FOVSCALE_VALUE" && "$addr" != "$COM_MAXFPS_VALUE" ]] || return 1

    drop=$(read_i32 "$addr") || return 1
    [[ "$drop" == 0 || "$drop" == 1 ]] || return 1

    pika write --dtype i32 "$PID" "$addr" 0
}

# Freezes the optional visual dvars, retrying while the game may still be
# registering them. A dvar that stays missing is skipped so the rest apply.
freeze_visual_dvars() {
    local -a pending=()
    [[ -n "$DOF_VALUE" ]] && pending+=("r_dof_enable:$DOF_VALUE:i32")
    [[ -n "$FOG_VALUE" ]] && pending+=("r_fog:$FOG_VALUE:i32")
    if [[ -n "$LOD_BIAS" ]]; then
        case "$GAME_EXE" in
            iw6sp64_ship.exe|iw6mp64_ship.exe)
                log "Skipping --lodbias because $GAME_EXE does not support it." ;;
            *) pending+=("r_lodBiasRigid:$LOD_BIAS:f32" "r_lodBiasSkinned:$LOD_BIAS:f32") ;;
        esac
    fi
    [[ -n "$LOD_BIAS_MODEL" ]] && pending+=("r_modelLodBias:$LOD_BIAS_MODEL:f32")
    (( ${#pending[@]} )) || return 0

    local round entry name value dtype field addr
    for (( round = 0; round < 3 && ${#pending[@]}; round++ )); do
        (( round == 0 )) || sleep 3
        local -a still=()
        for entry in "${pending[@]}"; do
            name="${entry%%:*}"
            value="${entry#*:}"
            value="${value%%:*}"
            dtype="${entry##*:}"
            # The float dvars default to 0 in the reset slot; the bool dvars
            # default to 1, so they match on a plausible live value instead
            local -a reset_arg=()
            [[ "$dtype" == f32 ]] && reset_arg=(0)
            if field=$(resolve_dvar_field "$name" "$name" "$VALUE_OFFSET" "${reset_arg[@]}"); then
                addr=$(printf '0x%x' $(( field + VALUE_OFFSET )))
                if is_plausible_value "$name" "$addr" &&
                    [[ "$addr" != "$CG_FOV_VALUE" && "$addr" != "$CG_FOVSCALE_VALUE" && "$addr" != "$COM_MAXFPS_VALUE" ]] &&
                    freeze_value "$addr" "$dtype" "$value"; then
                    log "Set $name = $value at $addr"
                    continue
                fi
            fi
            still+=("$entry")
        done
        pending=("${still[@]}")
    done
    for entry in "${pending[@]}"; do
        log "Skipping ${entry%%:*} because discovery did not find a unique plausible match."
    done
}

# Holds the rendered FOV at FOV_AUTO by recomputing cg_fovScale from the live
# cg_fov, so slider and console edits change the base without losing the target.
# Neither dvar is frozen in this mode.
track_fov() {
    local base live scale differs
    remember_original "$CG_FOVSCALE_VALUE" f32 "$(original_value "$CG_FOVSCALE_VALUE" f32 || true)"
    while is_game_running; do
        if base=$(pika read "$PID" "$CG_FOV_VALUE" -l 4 --json 2>/dev/null | jq -er '.interpretations.f32') &&
            awk -v b="$base" 'BEGIN { exit !(b >= 1 && b <= 180) }' &&
            scale=$(auto_fov_scale "$FOV_AUTO" "$base") &&
            live=$(pika read "$PID" "$CG_FOVSCALE_VALUE" -l 4 --json 2>/dev/null | jq -er '.interpretations.f32'); then
            # f32 values read back widened to f64, so compare with a tolerance
            differs=$(awk -v a="$live" -v b="$scale" 'BEGIN { d = a - b; if (d < 0) d = -d; print (d > 0.001) }')
            if [[ "$differs" -eq 1 ]]; then
                pika write --dtype f32 "$PID" "$CG_FOVSCALE_VALUE" "$scale" >/dev/null 2>&1 || true
            fi
        fi
        sleep 0.25
    done
}

VALUE_OFFSET=""
CG_FOV_VALUE=""
CG_FOVSCALE_VALUE=""
COM_MAXFPS_VALUE=""

if [[ "$GAME_EXE" == BlackOps3.exe ]]; then
    prepare_bo3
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
    if [[ -n "$BO3_FOV_TARGET" ]]; then
        track_bo3_fov
    else
        while is_game_running; do
            sleep 1
        done
    fi
    exit 0
fi

if (( ENABLE_CONSOLE )); then
    enable_console || true
fi

if [[ "$TRUST_ADDRESSES" -eq 1 ]]; then
    if ! load_config; then
        log "Skipping FOV and FPS settings: --trust-addresses found no usable [$GAME_EXE] section in $ADDRESS_FILE."
    else
        log "Using addresses from the address file (--trust-addresses, unverified):" \
            "cg_fov=$CG_FOV_VALUE cg_fovScale=$CG_FOVSCALE_VALUE com_maxfps=$COM_MAXFPS_VALUE"
    fi
else
    USED_CONFIG=0

    if load_config && config_values_plausible; then
        USED_CONFIG=1
        log "Using saved addresses from $ADDRESS_FILE:" \
            "cg_fov=$CG_FOV_VALUE cg_fovScale=$CG_FOVSCALE_VALUE com_maxfps=$COM_MAXFPS_VALUE"
    fi

    if [[ "$USED_CONFIG" -eq 0 ]]; then
        log "Locating dvar addresses..."

        # Dvars can be unregistered until the game is past its main menu
        # (e.g. singleplayer only creates cg_fov's dvar_t once a level is
        # loaded), so a single discovery attempt right after launch can
        # find the name string but no dvar_t referencing it yet.
        DISCOVERY_RETRY_INTERVAL=3
        DISCOVERY_TIMEOUT=120
        elapsed=0

        discovered=1
        until discover_dvar_addresses; do
            if ! kill -0 "$PID" 2>/dev/null; then
                log "Game process exited during discovery."
                exit 1
            fi

            elapsed=$(( elapsed + DISCOVERY_RETRY_INTERVAL ))
            if [[ "$elapsed" -ge "$DISCOVERY_TIMEOUT" ]]; then
                discovered=0
                break
            fi

            log "Retrying in ${DISCOVERY_RETRY_INTERVAL}s (make sure you're past the main menu, in a loaded level/match)..."
            sleep "$DISCOVERY_RETRY_INTERVAL"
        done

        if (( discovered )); then
            log "Discovered cg_fov=$CG_FOV_VALUE cg_fovScale=$CG_FOVSCALE_VALUE com_maxfps=$COM_MAXFPS_VALUE"
            save_config
        elif (( ${#CONSOLE_PATCHES[@]} )); then
            log "Skipping FOV and FPS settings because address discovery timed out after ${DISCOVERY_TIMEOUT}s."
        else
            log "Error: dynamic address discovery timed out after ${DISCOVERY_TIMEOUT}s."
            exit 1
        fi
    fi
fi

# Advanced Warfare multiplayer drops the player a few seconds after a protected
# dvar changes unless this is cleared before the first write. It is left cleared
# on exit because restoring it freezes the game.
if [[ -n "$CG_FOV_VALUE" && "$GAME_EXE" == s1_mp64_ship.exe ]] &&
    ! prepare_aw_drop; then
    log "Error: could not clear data_validation_allow_drop, so no dvar was changed."
    exit 1
fi

if [[ -n "$LOD_BIAS" || -n "$LOD_BIAS_MODEL" || -n "$DOF_VALUE" || -n "$FOG_VALUE" ]]; then
    if [[ -n "$VALUE_OFFSET" ]] || discover_fov_layout; then
        freeze_visual_dvars
    else
        log "Skipping visual overrides because the dvar layout could not be determined."
    fi
fi

if [[ -n "$CG_FOV_VALUE" ]]; then
    if [[ -n "$FOV_AUTO" ]] && (( ! FOV_GIVEN )); then
        log "Tracking cg_fov at $CG_FOV_VALUE to hold the rendered FOV at $FOV_AUTO (16:9)."
    elif [[ -n "$FOV_AUTO" ]] && ! CG_FOVSCALE=$(auto_fov_scale "$FOV_AUTO" "$CG_FOV"); then
        log "Skipping --fov-auto $FOV_AUTO: with --fov $CG_FOV it needs a cg_fovScale outside 0.2 to 2."
    else
        if (( FOV_GIVEN )); then
            if freeze_value "$CG_FOV_VALUE" f32 "$CG_FOV"; then
                log "Set cg_fov      = $CG_FOV at $CG_FOV_VALUE"
            else
                log "Could not freeze cg_fov at $CG_FOV_VALUE."
            fi
        fi
        if [[ -n "$CG_FOVSCALE" ]]; then
            if freeze_value "$CG_FOVSCALE_VALUE" f32 "$CG_FOVSCALE"; then
                log "Set cg_fovScale = $CG_FOVSCALE at $CG_FOVSCALE_VALUE"
            else
                log "Could not freeze cg_fovScale at $CG_FOVSCALE_VALUE."
            fi
        fi
    fi
fi

if [[ -n "$CG_FOV_VALUE" ]] && (( FPS_GIVEN )); then
    if freeze_value "$COM_MAXFPS_VALUE" i32 "$COM_MAXFPS"; then
        log "Set com_maxfps  = $COM_MAXFPS at $COM_MAXFPS_VALUE"
    else
        log "Could not freeze com_maxfps at $COM_MAXFPS_VALUE."
    fi
fi

if [[ -n "$FOV_AUTO" && -n "$CG_FOV_VALUE" ]] && (( ! FOV_GIVEN )); then
    track_fov
else
    while is_game_running; do
        sleep 1
    done
fi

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
