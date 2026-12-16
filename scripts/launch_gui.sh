#!/bin/bash
#
# The "UT Automata GUI" button on the car's desktop. Installed to
# ~/.local/bin/launch_gui.sh by bootstrap.sh (desktop stage).
#
# Runs ut_automata's gui on the car's touchscreen, inside ut_automata's
# airfield container, the same way the gui pane in roboracer_ws's
# plans/teleop.yaml does. That needs ~/roboracer_ws/.air to share
# /tmp/.X11-unix and /run/user/$UID/gdm (the workspace stage writes it).
#
# The button opens a terminal, so any errors stay on screen.

cd "$HOME/roboracer_ws" || { echo "No ~/roboracer_ws. Run ot_orin_ros2's bootstrap.sh first."; read -rp "Press Enter to close."; exit 1; }
export PATH="$HOME/.local/bin:$PATH"

systemctl --user start roboracer-plan-control.service 2>/dev/null || true
for _ in $(seq 1 20); do
    [ -S "/run/user/$(id -u)/roboracer-plan-control/control.sock" ] && break
    sleep 0.1
done

airfield package cmd ut_automata -- bash -lc \
    'DISPLAY=:0 XAUTHORITY=/run/user/$(id -u)/gdm/Xauthority ros2 run ut_automata gui'
status=$?

if [ "$status" != 0 ]; then
    echo
    echo "The gui exited with status $status."
    read -rp "Press Enter to close."
fi
exit "$status"
