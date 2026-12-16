#!/bin/bash
#
# Set up a UT-AV F1TENTH car (Jetson Orin Nano) after it has been flashed with
# JetPack 7.2.1. Run it ON THE CAR, from the car's own account, with sudo:
#
#   sudo ./scripts/bootstrap.sh [<car-name>] [options]
#
# It covers everything between "freshly flashed" and "scripts/up launches the
# navigation stack": the operating system, desktop, VPN, Docker, airfield, the
# roboracer_ws code, the car's hardware, and the build. How to use it, what
# each stage does and the few things left to do by hand are on the
# documentation website: https://ut-av.pages.dev/hardware/car_bringup/
#
# Every step checks first and only acts if something is missing or wrong, so
# it's safe to run again at any time: on a new car, a half-set-up car, or to
# repair one. Everything a real run prints is also saved to
# /var/log/ot_orin_ros2.log.

set -Eeuo pipefail

THIS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=config.sh
source "$THIS_DIR/config.sh"
# shellcheck source=lib.sh
source "$THIS_DIR/lib.sh"

ALL_STAGES=(system desktop vpn docker airfield workspace hardware build)
LOG=/var/log/ot_orin_ros2.log

usage() {
    cat <<EOF
Usage: [sudo] $0 [<car-name>] [options]

  <car-name>     utavXX or atXX. Sets the hostname and the VPN address. Optional
                 when the hostname or the login account already has that form.
  --check        change nothing, only report what would change
  --only a,b     run only these stages
  --skip a,b     run every stage except these
  --update       also move airfield and its recipes to the newest commit of their
                 branch, and rebuild the ROS packages
  --user NAME    the car's login account (default: the account that ran sudo)

Stages, in order: ${ALL_STAGES[*]}
Note: --only airfield,workspace,build (any subset) runs without sudo.
EOF
}

ORIG_ARGS=("$@")
CAR_NAME=""
ONLY=""
SKIP=""
UPDATE=0
TARGET_USER="${SUDO_USER:-}"
while [ $# -gt 0 ]; do
    case "$1" in
        --check)   CHECK_ONLY=1 ;;
        --update)  UPDATE=1 ;;
        --only)    ONLY=${2:?--only needs a list of stages}; shift ;;
        --only=*)  ONLY=${1#*=} ;;
        --skip)    SKIP=${2:?--skip needs a list of stages}; shift ;;
        --skip=*)  SKIP=${1#*=} ;;
        --user)    TARGET_USER=${2:?--user needs an account name}; shift ;;
        --user=*)  TARGET_USER=${1#*=} ;;
        -h|--help) usage; exit 0 ;;
        -*)        usage >&2; die "unknown option: $1" ;;
        *)         [ -z "$CAR_NAME" ] || die "more than one car name given: $CAR_NAME, $1"
                   CAR_NAME=$1 ;;
    esac
    shift
done

for s in ${ONLY//,/ } ${SKIP//,/ }; do
    [[ " ${ALL_STAGES[*]} " == *" $s "* ]] || die "unknown stage '$s'. Stages: ${ALL_STAGES[*]}"
done

selected() {
    if [ -n "$ONLY" ]; then [[ ",$ONLY," == *",$1,"* ]]; else [[ ",$SKIP," != *",$1,"* ]]; fi
}

needs_root=0
for s in "${ALL_STAGES[@]}"; do
    selected "$s" || continue
    case "$s" in
        airfield|workspace|build) ;;
        *) needs_root=1 ;;
    esac
done

if [ "$(id -u)" != 0 ]; then
    [ "$needs_root" = 0 ] || die "Run this with sudo (only airfield, workspace, build can run without root): sudo $0 ${ORIG_ARGS[*]}"
    current_user=$(id -un)
    if [ -n "$TARGET_USER" ] && [ "$TARGET_USER" != "$current_user" ]; then
        die "Running for another user (--user $TARGET_USER) requires sudo."
    fi
    TARGET_USER=$current_user
    LOG="${XDG_CACHE_HOME:-$HOME/.cache}/ot_orin_ros2.log"
fi

# On a failure: say where, say where the details are, and list the to-dos
# noted so far, since one of them can be the cause (say, code that's behind
# GitHub).
on_error() {
    local status=$1 where=$2
    echo "ERROR: command failed (exit $status) at $where during: ${CURRENT_STEP:-preflight}" >&2
    if [ "$CHECK_ONLY" = 0 ]; then
        echo "The first error message above says why. Everything is also in $LOG." >&2
    fi
    if [ ${#TODO[@]} -gt 0 ]; then
        echo "Noted before the failure:" >&2
        printf '   - %s\n' "${TODO[@]}" >&2
    fi
}

main() {
    trap 'on_error $? "${BASH_SOURCE[0]##*/}:$LINENO"' ERR

    section "Preflight"

    # --- Whose car is this? -------------------------------------------------
    # The login account made when the car was flashed: utavXX by convention
    # (utav19 predates that and is `orin`). Its home folder gets the workspace.
    if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = root ]; then
        die "Can't tell which account is the car's. Run with sudo from that account, or pass --user NAME."
    fi
    TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
    [ -n "$TARGET_HOME" ] || die "no account named $TARGET_USER"
    TARGET_UID=$(id -u "$TARGET_USER")
    TARGET_GROUP=$(id -gn "$TARGET_USER")
    WS_DIR="$TARGET_HOME/$WS_NAME"
    ok "account: $TARGET_USER (home $TARGET_HOME)"

    # --- Is this the hardware and OS these scripts were written for? --------
    # shellcheck source=/dev/null
    . /etc/os-release
    [ "${VERSION_ID:-}" = 24.04 ] || die "expects Ubuntu 24.04 (JetPack 7.2); this is ${PRETTY_NAME:-unknown}"
    [ "$(uname -m)" = aarch64 ] || die "expects a Jetson (aarch64); this is $(uname -m)"

    # JetPack 7.2.x is L4T 39.2.x. The fleet is on one exact point release,
    # because the base image built in the build stage copies the car's exact
    # L4T version, and roboracer_ws's airfield.yaml names that image.
    local l4t
    l4t=$(dpkg-query -W -f='${Version}' nvidia-l4t-core 2>/dev/null || true)
    L4T_RELEASE=${l4t%%-*}
    case "$L4T_RELEASE" in
        39.2.*) ;;
        "")     die "nvidia-l4t-core isn't installed: is this a flashed Jetson?" ;;
        *)      die "expects JetPack 7.2.x (L4T 39.2.x); this car has L4T $L4T_RELEASE" ;;
    esac
    if [ "$L4T_RELEASE" = "$FLEET_L4T_RELEASE" ]; then
        ok "L4T $L4T_RELEASE (the fleet's JetPack)"
    else
        warn "L4T $L4T_RELEASE, but the fleet is on $FLEET_L4T_RELEASE (L4T 39.2.x is JetPack 7.2.x). Everything else still gets set up, but the build stage can't make the base image the project uses. Reflashing with the fleet's JetPack fixes that."
    fi

    # --- The car's name -----------------------------------------------------
    if [ -z "$CAR_NAME" ]; then
        if [[ "$(hostname)" =~ ^(utav|at)[0-9]+$ ]]; then
            CAR_NAME=$(hostname)
        elif [[ "$TARGET_USER" =~ ^(utav|at)[0-9]+$ ]]; then
            CAR_NAME=$TARGET_USER
        else
            die "Give the car's name, e.g.: sudo $0 utav01"
        fi
    fi
    [[ "$CAR_NAME" =~ ^[a-z0-9-]+$ ]] || die "car name '$CAR_NAME' isn't a valid hostname"
    ok "car name: $CAR_NAME"

    if [ "$(date +%Y)" -lt 2025 ]; then
        warn "the clock says $(date). The system stage fixes it; downloads fail until then."
    fi
    [ "$CHECK_ONLY" = 1 ] && info "--check: nothing will be changed"

    local stage
    for stage in "${ALL_STAGES[@]}"; do
        selected "$stage" || continue
        # shellcheck source=/dev/null
        source "$THIS_DIR"/stages/*_"$stage".sh
        section "Stage: $stage"
        "stage_$stage"
    done

    section "Summary"
    if [ ${#CHANGED_STEPS[@]} -eq 0 ]; then
        ok "Nothing to change: this car is set up."
    else
        if [ "$CHECK_ONLY" = 1 ]; then echo "Steps that would change something:"; else echo "Steps that changed something:"; fi
        printf '   - %s\n' "${CHANGED_STEPS[@]}"
    fi
    if [ ${#REBOOT_REASONS[@]} -gt 0 ]; then
        echo
        echo "Reboot when it's convenient (sudo reboot):"
        printf '%s\n' "${REBOOT_REASONS[@]}" | sort -u | sed 's/^/   - /'
    fi
    if [ ${#TODO[@]} -gt 0 ]; then
        echo
        echo "Still to do by hand:"
        local i=1 t
        for t in "${TODO[@]}"; do printf '   %d. %s\n' "$i" "$t"; i=$((i + 1)); done
    fi
    if [ ${#REMINDERS[@]} -gt 0 ]; then
        echo
        echo "Once per car (skip what's already done):"
        printf '   - %s\n' "${REMINDERS[@]}"
    fi
    echo
    echo "To launch the car: cd ~/$WS_NAME && scripts/up"
}

# Show everything on screen, and for a real run also append it to the log.
if [ "$CHECK_ONLY" = 1 ]; then
    main 2>&1
else
    mkdir -p "$(dirname "$LOG")"
    main 2>&1 | tee -a "$LOG"
fi
