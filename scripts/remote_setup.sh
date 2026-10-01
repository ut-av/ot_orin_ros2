#!/bin/bash
#
# Run bootstrap.sh on a car from a Linux or macOS laptop (or WSL), for when you
# can't, or don't want to, clone this repo on the car itself. Typically right
# after flashing, over the USB-C cable, before the car is on any network:
#
#   ./scripts/remote_setup.sh <car-name> [<ssh-target>] [<ssh-user>] [-- <bootstrap options>]
#
#   <car-name>    utavXX or atXX
#   <ssh-target>  the car's address. Default 192.168.55.1, the car's end of
#                 the USB-C cable.
#   <ssh-user>    the car's login account. Default: the car name, because new
#                 cars' accounts are named after them (utav01 logs in as utav01).
#
# Examples:
#   ./scripts/remote_setup.sh utav01                          # first run, over USB
#   ./scripts/remote_setup.sh utav01 10.1.0.101               # later, over the VPN
#   ./scripts/remote_setup.sh utav01 10.1.0.101 utav01 -- --check
#
# It copies this repo to /tmp/ot_orin_ros2 on the car and runs bootstrap.sh
# there with sudo. The first time, sudo asks for the car's password (orin).

set -euo pipefail

if [ $# -lt 1 ] || [[ "$1" == -* ]]; then
    sed -n '3,21s/^# \{0,1\}//p' "$0"
    exit 1
fi

CAR_NAME=$1; shift
SSH_TARGET=192.168.55.1
SSH_USER=$CAR_NAME
if [ $# -gt 0 ] && [ "$1" != -- ]; then SSH_TARGET=$1; shift; fi
if [ $# -gt 0 ] && [ "$1" != -- ]; then SSH_USER=$1; shift; fi
[ "${1:-}" != -- ] || shift
BOOTSTRAP_ARGS=("$@")

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$SSH_USER@$SSH_TARGET"

# Over USB the car is always 192.168.55.1, so every freshly flashed car shows
# up under the same address with a new host key. Forget the old one.
if [ "$SSH_TARGET" = 192.168.55.1 ]; then
    ssh-keygen -f "$HOME/.ssh/known_hosts" -R "$SSH_TARGET" >/dev/null 2>&1 || true
fi

# Install your SSH key on the car, so this is the last time you type the SSH password.
if ! ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$DEST" true 2>/dev/null; then
    echo "Copying your SSH key to $DEST (the password is 'orin')..."
    ssh-copy-id -o StrictHostKeyChecking=accept-new "$DEST"
fi

echo "Copying $REPO_DIR to $DEST:/tmp/ot_orin_ros2 ..."
tar -C "$REPO_DIR" --exclude=.git -czf - . |
    ssh "$DEST" 'rm -rf /tmp/ot_orin_ros2 && mkdir -p /tmp/ot_orin_ros2 && tar -C /tmp/ot_orin_ros2 -xzf -'

# -t gives sudo (and utav19's password prompt, in the workspace stage) a terminal.
# (The odd-looking expansion keeps macOS's bash 3.2 happy when there are no options.)
ssh -t "$DEST" sudo bash /tmp/ot_orin_ros2/scripts/bootstrap.sh "$CAR_NAME" ${BOOTSTRAP_ARGS[@]+"${BOOTSTRAP_ARGS[@]}"}
