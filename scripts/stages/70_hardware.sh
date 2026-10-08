# Stage "hardware": the car's sensors and controls. Sourced by bootstrap.sh.
#
# The parts of the car that the operating system has to know about: the
# lidar's network port, the game-controller driver, the camera connector, and
# the device groups the containers use. It also looks for the lidar, the motor
# controller and a paired controller. Physical calibration (steering, motor)
# can't be scripted; the summary at the end lists it.

stage_hardware() {
    hardware_lidar_network
    hardware_devices_found
    hardware_controller_driver
    hardware_camera
    hardware_device_groups
    hardware_manual_steps
}

hardware_lidar_network() {
    step "Lidar network port: $LIDAR_HOST_ADDRESS"
    # The Hokuyo UST-10LX lidar has a fixed address, 192.168.0.10, and plugs
    # into the Orin's Ethernet port. The port needs a fixed address on the same
    # subnet, or nothing can reach the lidar: no /scan, and navigation aborts at
    # startup. never-default keeps internet traffic on Wi-Fi. A USB RPLIDAR C1
    # doesn't use this, and it does no harm there.
    local iface=$LIDAR_IFACE
    if [ -z "$iface" ]; then
        iface=$(ip -o link show | awk -F': ' '$2 ~ /^en/ { print $2; exit }')
    fi
    if [ -z "$iface" ]; then
        warn "no Ethernet port found; skipping"
        return 0
    fi

    local settings=(
        connection.interface-name "$iface"
        ipv4.method manual
        ipv4.addresses "$LIDAR_HOST_ADDRESS"
        ipv4.never-default yes
        ipv6.method disabled
        connection.autoconnect yes
        connection.autoconnect-priority 100   # wins the port over any other wired profile
    )
    if ! grep -qx lidar <<<"$(nmcli -t -f NAME connection show)"; then
        run nmcli connection add type ethernet con-name lidar "${settings[@]}"
    else
        local have want
        have=$(nmcli -g connection.interface-name,ipv4.method,ipv4.addresses,ipv4.never-default,ipv6.method,connection.autoconnect,connection.autoconnect-priority connection show lidar | tr '\n' ' ')
        want="$iface manual $LIDAR_HOST_ADDRESS yes disabled yes 100 "
        if [ "$have" = "$want" ]; then
            ok "NetworkManager connection 'lidar' on $iface"
        else
            info "have: $have"
            run nmcli connection modify lidar "${settings[@]}"
        fi
    fi

    # Older versions of this script set the address with a netplan file instead.
    # The 'lidar' connection replaces it.
    if [ -f /etc/netplan/01-netcfg.yaml ] && grep -q '192.168.0.1/24' /etc/netplan/01-netcfg.yaml; then
        run rm /etc/netplan/01-netcfg.yaml
        run netplan generate
        run nmcli connection reload
    fi
}

LIDAR_FOUND=""

hardware_devices_found() {
    step "Lidar and motor controller"
    # Only looks; neither needs setting up. The Hokuyo and the motor controller
    # (VESC) run off the car's battery, so on the bench they don't show up, and
    # that isn't a setup problem. The lidar pane picks its driver the same way
    # as this: a USB serial device is an RPLIDAR C1 (nothing else on the car is
    # ttyUSB), otherwise it talks to a Hokuyo at $LIDAR_ADDRESS.
    local missing=() tty
    tty=$(compgen -G '/dev/ttyUSB*' | head -1 || true)
    if [ -n "$tty" ]; then
        LIDAR_FOUND=rplidar
        ok "an RPLIDAR C1 is plugged in by USB ($tty)"
    elif ping -c 2 -W 1 "$LIDAR_ADDRESS" >/dev/null 2>&1; then
        LIDAR_FOUND=hokuyo
        ok "the Hokuyo answers at $LIDAR_ADDRESS"
    else
        info "no lidar: nothing on USB, and nothing answers at $LIDAR_ADDRESS"
        missing+=("a lidar")
    fi
    # The port vesc.lua names. airfield hands it to the containers only if it
    # exists when a plan starts, so the battery goes on before the plan.
    if [ -e /dev/ttyACM0 ]; then
        ok "the motor controller (VESC) is plugged in (/dev/ttyACM0)"
    else
        info "no motor controller (VESC) at /dev/ttyACM0"
        missing+=("the motor controller (VESC)")
    fi
    if [ ${#missing[@]} -gt 0 ]; then
        remind "Connect the battery, turn the car on, and run this script again with --check until it finds $(printf '%s and ' "${missing[@]}" | sed 's/ and $//'). Steps: $DOCS_URL/hardware/car_bringup/#check-the-lidar-and-motor-controller"
    fi
}

hardware_controller_driver() {
    step "Game controller (DualShock 4 / AceGamer): driver and pairing"
    # JetPack's kernel leaves out the PlayStation controller driver. Without it
    # the fleet's controllers get the wrong button mapping and won't pair over
    # Bluetooth at all. roboracer_ws builds it from source with DKMS, so it
    # survives kernel updates.
    if modinfo -F filename hid-playstation >/dev/null 2>&1; then
        ok "hid-playstation is installed ($(modinfo -F filename hid-playstation))"
    elif [ -x "$WS_DIR/scripts/install_ds4_driver.sh" ]; then
        run "$WS_DIR/scripts/install_ds4_driver.sh"
    else
        info "installs from ~/$WS_NAME/scripts/install_ds4_driver.sh once the workspace stage has run"
    fi

    # Pairing needs hands on the controller, so the script only looks for one
    # that's already paired. timeout: bluetoothctl waits forever when the
    # Bluetooth service isn't running.
    local paired
    paired=$(timeout 5 bluetoothctl devices Paired 2>/dev/null |
             awk 'tolower($0) ~ /controller/ { mac = $2; $1 = $2 = ""; sub(/^ +/, ""); print $0 " (" mac ")" }' |
             paste -sd ',' | sed 's/,/, /g' || true)
    if [ -n "$paired" ]; then
        ok "paired: $paired"
    else
        info "no game controller is paired yet"
        remind "Pair each game controller: plug it in by USB once, unplug, hold SHARE+PS until it flashes, then bluetoothctl pair/trust/connect. Steps: $DOCS_URL/hardware/joystick/#pair-a-controller"
    fi
}

hardware_camera() {
    step "CSI camera connector: ${CSI_CAMERA:-(none)}"
    # The Orin's camera connectors need a device-tree overlay that says which
    # camera is attached. jetson-io writes it into the boot configuration
    # (/boot/extlinux/extlinux.conf), and it takes effect after a reboot.
    if [ -z "$CSI_CAMERA" ]; then
        ok "no camera configured in config.sh; skipping"
        return 0
    fi
    local conf=/boot/extlinux/extlinux.conf
    if grep -qx 'DEFAULT JetsonIO' "$conf" && grep -qF "<CSI $CSI_CAMERA>" "$conf"; then
        ok "boots with the '$CSI_CAMERA' overlay"
        return 0
    fi
    # Which header (connector) offers that camera? `-l` lists them by number.
    local tool=/opt/nvidia/jetson-io/config-by-hardware.py list header
    list=$(python3 "$tool" -l 2>/dev/null || true)
    header=$(awk -v cam="$CSI_CAMERA" '
        /^Header [0-9]+/ { h = $2; sub(/:.*/, "", h) }
        { line = $0; sub(/^ *[0-9]+\. /, "", line); if (line == cam) { print h; exit } }' <<<"$list")
    if [ -z "$header" ]; then
        warn "jetson-io doesn't offer '$CSI_CAMERA' on this board; set CSI_CAMERA in config.sh to a name from: sudo $tool -l"
        return 0
    fi
    run python3 "$tool" -n "$header=$CSI_CAMERA"
    needs_reboot "the camera connector is set up for '$CSI_CAMERA'"
}

hardware_device_groups() {
    step "Device group numbers for the containers"
    # The ut_automata containers reach the motor controller, IMU and joystick
    # through group numbers written in packages/ut_automata/airfield.yaml
    # (group_add: dialout, i2c, input). They have to match this car's groups.
    local yaml="$WS_DIR/packages/ut_automata/airfield.yaml"
    if [ ! -f "$yaml" ]; then
        info "checks once the workspace stage has run"
        return 0
    fi
    local have want
    have=$(getent group dialout i2c input | cut -d: -f3 | sort -n | tr '\n' ' ')
    want=$(awk '/^group_add:/ { f = 1; next } f && /^[^ ]/ { f = 0 } f && /^[[:space:]]*-/ { gsub(/[^0-9]/, ""); print }' "$yaml" | sort -n | tr '\n' ' ')
    if [ "$have" = "$want" ]; then
        ok "dialout, i2c, input = $have"
    else
        warn "this car's dialout/i2c/input groups are $have, but $yaml says $want"
        todo "Set group_add: in ~/$WS_NAME/packages/ut_automata/airfield.yaml to this car's numbers ($(getent group dialout i2c input | cut -d: -f1,3 | tr '\n' ' ')), and don't commit that change. See $DOCS_URL/tools/airfield/#device-groups"
    fi
}

hardware_manual_steps() {
    step "Per-car settings a script can't know"
    info "listed at the end"
    remind "Calibrate the driving (steering center, motor gain) with the car_calibration plan, which saves this car's values in ~/$WS_NAME/packages/ut_automata/config/car.lua. Steps: $DOCS_URL/tutorials/navigation/#1-car-calibration"
    [ "$LIDAR_FOUND" = hokuyo ] ||
        remind "If this car has an RPLIDAR C1, turn its scan to face forward: rpy=\"0 0 3.14159265\" on the laser_connect joint in ~/$WS_NAME/packages/av_description/urdf/roboracer.urdf.xml. Steps: $DOCS_URL/hardware/rplidar_c1/#scan-direction"
}
