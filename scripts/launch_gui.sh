#!/bin/bash
#
# The "UT Automata GUI" button on the car's desktop. Installed to
# ~/.local/bin/launch_gui.sh by bootstrap.sh (desktop stage).
#
# Runs ut_automata's gui on the car's touchscreen without opening a terminal
# window, inside ut_automata's airfield container, the same way the gui pane
# in roboracer_ws's plans/teleop.yaml does. That needs ~/roboracer_ws/.air to
# share /tmp/.X11-unix, /run/user/$UID/gdm, ~/roboracer_ws/plans, and
# /run/user/$UID/roboracer-plan-control.

LOG_FILE="$HOME/.cache/ut-automata-gui.log"
mkdir -p "$HOME/.cache"
exec >>"$LOG_FILE" 2>&1

_show_error() {
    local msg=$1
    echo "$(date -Is) ERROR: $msg"
    if [ -n "${DISPLAY:-}" ] && command -v zenity >/dev/null 2>&1; then
        zenity --error --title="UT Automata GUI" --width=360 --text="$msg" >/dev/null 2>&1 || true
    fi
}

exec 9>"/tmp/launch-gui-$(id -u).lock"
flock -n 9 || exit 0

if command -v docker >/dev/null 2>&1 && docker ps --no-trunc --format '{{.Image}}\t{{.Command}}' 2>/dev/null | grep -qE 'airfield-pkg-ut_automata.*DISPLAY=:0.*ros2 run ut_automata gui'; then
    exit 0
fi

cd "$HOME/roboracer_ws" || {
    _show_error "No ~/roboracer_ws. Run ot_orin_ros2's bootstrap.sh first."
    exit 1
}
export PATH="$HOME/.local/bin:$PATH"

systemctl --user start roboracer-plan-control.service 2>/dev/null || true
for _ in $(seq 1 20); do
    [ -S "/run/user/$(id -u)/roboracer-plan-control/control.sock" ] && break
    sleep 0.1
done

echo "=== Launching UT Automata GUI at $(date -Is) ==="
airfield package cmd ut_automata -- bash -lc \
    'DISPLAY=:0 XAUTHORITY=/run/user/$(id -u)/gdm/Xauthority ros2 run ut_automata gui'
status=$?

if [ "$status" != 0 ]; then
    _show_error "UT Automata GUI exited with status $status. See $LOG_FILE for details."
fi
exit "$status"
