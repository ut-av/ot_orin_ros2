#!/bin/bash

# UT Automata GUI Launcher with Debugging
# This script is called from the desktop entry to launch the UT Automata GUI
# It includes optional logging for easier debugging
#
# Usage: ENABLE_LOGGING=1 ./launch_gui.sh   (to enable logging)
#        ./launch_gui.sh                      (logging disabled by default)

LOG_FILE="/home/orin/roboracer_ws/log/gui_launch.log"
ENABLE_LOGGING=${ENABLE_LOGGING:-0}

if [ "$ENABLE_LOGGING" = "1" ]; then
    mkdir -p "$(dirname "$LOG_FILE")"
fi

{
    echo "========================================="
    echo "GUI Launcher started at $(date '+%Y-%m-%d %H:%M:%S')"
    echo "========================================="
    
    # Log environment
    echo "User: $(whoami)"
    echo "UID: $UID"
    echo "Home: $HOME"
    echo "Display: $DISPLAY"
    echo "XDG_RUNTIME_DIR: $XDG_RUNTIME_DIR"
    echo ""
    
    # Set environment variables if not already set
    if [ -z "$XDG_RUNTIME_DIR" ]; then
        export XDG_RUNTIME_DIR="/run/user/$UID"
        echo "Set XDG_RUNTIME_DIR to $XDG_RUNTIME_DIR"
    fi
    
    if [ -z "$DISPLAY" ]; then
        export DISPLAY=:0
        echo "Set DISPLAY to :0"
    fi
 
    echo "Changing to workspace directory..."
    if cd /home/orin/roboracer_ws; then
        echo "Successfully changed to $(pwd)"
    else
        echo "ERROR: Failed to change to /home/orin/roboracer_ws"
        exit 1
    fi
    
    echo ""
    echo "Checking for container script..."
    if [ ! -f ./container ]; then
        echo "ERROR: container script not found in $(pwd)"
        ls -la
        exit 1
    fi
    
    echo "container script found"
    echo ""
    echo "Launching: ./container cmd 'ros2 run ut_automata gui'"
    echo "========================================="
    
    # Run the container command
    ./container cmd "ros2 run ut_automata gui"
    
    EXIT_CODE=$?
    echo ""
    echo "========================================="
    echo "Command exited with code: $EXIT_CODE"
    echo "========================================="
    
    exit $EXIT_CODE

} 2>&1 | if [ "$ENABLE_LOGGING" = "1" ]; then tee -a "$LOG_FILE"; else cat; fi


