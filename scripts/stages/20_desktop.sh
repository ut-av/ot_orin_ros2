# Stage "desktop": the car's touchscreen. Sourced by bootstrap.sh.
#
# After power-on the screen logs straight in and shows the car's name, IP
# addresses and load, plus launcher buttons, upside down to match how the
# screen is mounted.

stage_desktop() {
    if [ ! -d /etc/gdm3 ]; then
        warn "no GNOME desktop on this system; skipping the desktop stage"
        return 0
    fi
    desktop_autologin
    desktop_conky
    desktop_launchers
    desktop_rotation
    desktop_gnome_settings
    desktop_disable_update_notifier
    desktop_tmux
    desktop_plan_control
}

# Files in the car user's home folder are written as that user.
_user_file() { write_file "$1" "$2" "$TARGET_USER:$TARGET_GROUP"; }

desktop_autologin() {
    step "Log in automatically on the touchscreen"
    # There's no keyboard on the car, so the desktop has to come up by itself.
    # Xorg instead of Wayland: xrandr/xinput (screen rotation) and the gui
    # pane's DISPLAY=:0 need an X server.
    write_config /etc/gdm3/custom.conf 644 <<EOF
# Written by ot_orin_ros2 (scripts/stages/20_desktop.sh).
[daemon]
WaylandEnable=false
AutomaticLoginEnable=true
AutomaticLogin=$TARGET_USER

[security]

[xdmcp]

[chooser]

[debug]
EOF
    if [ "$WROTE" = 1 ]; then
        needs_reboot "the touchscreen logs in as $TARGET_USER"
    fi
}

desktop_conky() {
    step "Status overlay on the desktop (conky)"
    # Car name, Wi-Fi and VPN addresses, CPU, upstream update status and RAM,
    # drawn on the wallpaper. The Wi-Fi address is what you SSH to before the
    # VPN is registered.
    _user_file "$TARGET_HOME/.local/bin/check_updates.sh" 755 <"$THIS_DIR/check_updates.sh"
    _user_file "$TARGET_HOME/.config/conky/conky.conf" 644 <<'EOF'
conky.config = {
    update_interval = 1,
    total_run_times = 0,
    double_buffer = true,
    own_window = true,
    own_window_type = 'desktop',
    own_window_transparent = false,
    own_window_hints = 'undecorated,below,sticky,skip_taskbar,skip_pager',
    own_window_title = 'Conky',
    alignment = 'top_left',
    gap_x = 80,
    gap_y = 25,
    minimum_width = 300, minimum_height = 200,
    maximum_width = 520,
    draw_shades = false,
    draw_outline = false,
    draw_borders = false,
    draw_graph_borders = false,
    default_color = 'white',
    default_outline_color = 'black',
    default_shade_color = 'black',
    use_xft = true,
    xftalpha = 0.8,
    font = 'Ubuntu Mono:size=18',
    override_utf8_locale = true,
    use_spacer = 'none',
}

conky.text = [[
${color grey}${color white}${nodename}
${color grey}WiFi IP: ${color white}${addr wlP1p1s0}
${color grey}  WG IP: ${color white}${addr wg0}

${color grey}CPU: ${color white}${cpu}%
${cpubar 6,180}${color}
${cpugraph 30,180 000000 ff0000}
${execpi 15 $HOME/.local/bin/check_updates.sh --conky}

${color grey}RAM: ${color white}${mem} / ${memmax}
${membar 6,180}${color}
${memgraph 30,180 000000 00ff00}
]]
EOF
    if [ "$CHECK_ONLY" = 0 ] && pgrep -u "$TARGET_USER" -x gnome-shell >/dev/null 2>&1; then
        if [ "$WROTE" = 1 ]; then
            pkill -u "$TARGET_USER" -x conky 2>/dev/null || true
            local _i
            for _i in 1 2 3 4 5 6; do
                pgrep -u "$TARGET_USER" -x conky >/dev/null 2>&1 || break
                sleep 0.5
            done
        fi
        if ! pgrep -u "$TARGET_USER" -x conky >/dev/null 2>&1; then
            local xauth="/run/user/$TARGET_UID/gdm/Xauthority"
            [ -f "$xauth" ] || xauth="$TARGET_HOME/.Xauthority"
            as_user sh -c "DISPLAY=:0 XAUTHORITY='$xauth' nohup /usr/bin/conky </dev/null >/dev/null 2>&1 &"
            sleep 0.5
        fi
    fi
    _user_file "$TARGET_HOME/.config/autostart/conky.desktop" 644 <<'EOF'
[Desktop Entry]
Type=Application
Exec=sh -c "sleep 10 && /usr/bin/conky"
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
Name=Conky
EOF
}

desktop_launchers() {
    step "Launcher buttons: car GUI and shutdown"
    # The sidebar (see desktop_gnome_settings) shows these two buttons.
    # "UT Automata GUI" runs ut_automata's gui on the touchscreen through
    # airfield; launch_gui.sh explains how.
    _user_file "$TARGET_HOME/.local/bin/launch_gui.sh" 755 <"$THIS_DIR/launch_gui.sh"
    _user_file "$TARGET_HOME/.local/share/applications/car.desktop" 644 <<EOF
[Desktop Entry]
Name=UT Automata GUI
Exec=$TARGET_HOME/.local/bin/launch_gui.sh
Comment=Launch the UT Automata GUI
Terminal=false
StartupNotify=false
Type=Application
Icon=display-projector
EOF
    _user_file "$TARGET_HOME/.local/share/applications/shutdown.desktop" 644 <<'EOF'
[Desktop Entry]
Name=Shutdown
Exec=bash -c 'exec 9>>"${XDG_RUNTIME_DIR:-/tmp}/shutdown-confirm-$(id -u).lock"; flock -n 9 || exit 0; if zenity --question --text="Are you sure you want to shutdown the computer?" --title="Confirm Shutdown" --width=300; then systemctl poweroff; fi'
Comment=Shutdown the computer
Terminal=false
StartupNotify=false
Type=Application
Icon=system-shutdown
EOF
}

desktop_rotation() {
    step "Turn the screen upside down"
    # The screen is mounted upside down on the car. GNOME turns the picture
    # from monitors.xml, and turns it again every time the screen reconnects.
    # A one-off xrandr at login doesn't survive that: unplugging a keyboard, or
    # a jolt while driving, put utav02's picture back the right way up, which
    # on the car is upside down. GNOME recognises the fleet's 5" Addi-Data
    # screen by these vendor, product and serial values (from its DisplayConfig
    # D-Bus interface). It reads the file at login.
    _user_file "$TARGET_HOME/.config/monitors.xml" 644 <<'EOF'
<monitors version="2">
  <configuration>
    <logicalmonitor>
      <x>0</x>
      <y>0</y>
      <scale>1</scale>
      <primary>yes</primary>
      <transform>
        <rotation>upside_down</rotation>
        <flipped>no</flipped>
      </transform>
      <monitor>
        <monitorspec>
          <connector>DP-1</connector>
          <vendor>ADA</vendor>
          <product>0x0004</product>
          <serial>0x00000001</serial>
        </monitorspec>
        <mode>
          <width>800</width>
          <height>480</height>
          <rate>65.681442260742188</rate>
        </mode>
      </monitor>
    </logicalmonitor>
  </configuration>
</monitors>
EOF
    if [ "$WROTE" = 1 ]; then
        needs_reboot "the screen stays upside down when it reconnects"
    fi
    # At login: xrandr turns a screen that monitors.xml doesn't match (another
    # model); the xinput matrix flips the touch input to match the picture.
    _user_file "$TARGET_HOME/.config/autostart/rotate-display.desktop" 644 <<'EOF'
[Desktop Entry]
Type=Application
Exec=bash -c 'xrandr --output DP-1 --rotate inverted; xinput set-prop "ILITEK ILITEK-TP" "Coordinate Transformation Matrix" -1 0 1 0 -1 1 0 0 1'
Hidden=false
X-GNOME-Autostart-enabled=true
Name=Rotate Display
EOF
}

# Wanted GNOME settings as "schema key|value". Each value is written exactly
# the way `gsettings get` prints it, so the same text serves for checking and
# for setting.
GNOME_SETTINGS=(
    "org.gnome.desktop.session idle-delay|uint32 0"                       # never blank the screen
    "org.gnome.desktop.screensaver lock-enabled|false"                    # never lock it
    "org.gnome.desktop.background picture-uri|''"                         # plain black background
    "org.gnome.desktop.background picture-uri-dark|''"
    "org.gnome.desktop.background primary-color|'#000000'"
    "org.gnome.shell favorite-apps|['car.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Terminal.desktop', 'shutdown.desktop']"
    "org.gnome.desktop.notifications show-banners|false"                  # no pop-ups over the car's screen
    "com.ubuntu.update-notifier no-show-notifications|true"
    "com.ubuntu.update-notifier hide-reboot-notification|true"
)

# gsettings talks to the user's desktop session over D-Bus. Use the running
# session when there is one, so changes show up right away. Otherwise (first
# run, or run over SSH before anyone logged in), start a private session bus
# just for the command; the settings still land in the user's dconf database.
_gsettings() {
    local bus="/run/user/$TARGET_UID/bus"
    if [ -S "$bus" ]; then
        as_user env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" gsettings "$@"
    else
        as_user dbus-run-session -- gsettings "$@"
    fi
}

desktop_gnome_settings() {
    step "Desktop settings: no screen lock, black background, launcher sidebar, no pop-ups"
    local entry schema key want have
    for entry in "${GNOME_SETTINGS[@]}"; do
        read -r schema key <<<"${entry%%|*}"
        want=${entry#*|}
        if ! have=$(_gsettings get "$schema" "$key" 2>/dev/null); then
            info "skip $schema $key: not on this system"
            continue
        fi
        if [ "$have" = "$want" ]; then
            ok "$schema $key = $want"
        else
            _mark_changed
            if [ "$CHECK_ONLY" = 1 ]; then
                info "would set $schema $key to $want (now $have)"
            else
                info "+ gsettings set $schema $key \"$want\""
                _gsettings set "$schema" "$key" "$want" 2>/dev/null ||
                    warn "couldn't set $schema $key"
            fi
        fi
    done
}

desktop_disable_update_notifier() {
    step "Disable Ubuntu Software Updater pop-ups"
    # JetPack L4T packages are intentionally pinned and apt updates are managed
    # by course staff; hide update-notifier autostart so students aren't
    # prompted to upgrade packages or reboot the car.
    _user_file "$TARGET_HOME/.config/autostart/update-notifier.desktop" 644 <<'EOF'
[Desktop Entry]
Hidden=true
EOF
    local proc
    for proc in update-notifier update-manager; do
        if pgrep -u "$TARGET_USER" -x "$proc" >/dev/null 2>&1; then
            if [ "$CHECK_ONLY" = 1 ]; then
                _mark_changed
                info "would stop running $proc"
            else
                pkill -u "$TARGET_USER" -x "$proc" 2>/dev/null || true
                info "stopped $proc"
            fi
        fi
    done
}

desktop_tmux() {
    step "Mouse support in tmux"
    # Click to pick a pane and scroll back through a pane's output, in the
    # tmux session that airfield launches.
    local conf="$TARGET_HOME/.tmux.conf"
    if grep -qxF 'set -g mouse on' "$conf" 2>/dev/null; then
        ok "$conf has 'set -g mouse on'"
    else
        run_as_user sh -c "echo 'set -g mouse on' >> '$conf'"
    fi
}

desktop_plan_control() {
    step "Host Airfield plan control daemon (roboracer-plan-control.service)"
    _user_file "$TARGET_HOME/.config/systemd/user/roboracer-plan-control.service" 644 <<'EOF'
[Unit]
Description=RoboRacer Airfield Plan Control Daemon
After=default.target

[Service]
Type=simple
Environment=PATH=%h/.local/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=/usr/bin/python3 %h/roboracer_ws/scripts/plan_control_daemon.py
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF
    if [ "$CHECK_ONLY" = 0 ] && [ -S "/run/user/$TARGET_UID/bus" ]; then
        as_user env             XDG_RUNTIME_DIR="/run/user/$TARGET_UID"             DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TARGET_UID/bus"             systemctl --user daemon-reload 2>/dev/null || true
        as_user env             XDG_RUNTIME_DIR="/run/user/$TARGET_UID"             DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TARGET_UID/bus"             systemctl --user enable --now roboracer-plan-control.service 2>/dev/null ||             warn "couldn't start roboracer-plan-control.service"
        if [ "$WROTE" = 1 ]; then
            as_user env                 XDG_RUNTIME_DIR="/run/user/$TARGET_UID"                 DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TARGET_UID/bus"                 systemctl --user restart roboracer-plan-control.service 2>/dev/null || true
        fi
    fi
}
