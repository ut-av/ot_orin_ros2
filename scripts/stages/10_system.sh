# Stage "system": the car's operating-system settings. Sourced by bootstrap.sh.
#
# Order matters at the top: name and network first (everything after needs the
# internet), then the clock (apt rejects downloads while the date is wrong),
# then packages.

stage_system() {
    system_hostname
    system_wifi
    system_mac_addresses
    system_dns
    system_clock
    system_hold_jetpack
    system_packages
    system_sudo
    system_crash_reporting
    system_ssh
    system_swap
    system_power_mode
    system_jetson_clocks
    system_groups
}

system_hostname() {
    step "Hostname: $CAR_NAME"
    # Shows up on the car's screen, in the shell prompt, and on the network.
    if [ "$(hostname)" = "$CAR_NAME" ]; then
        ok "hostname is $CAR_NAME"
    else
        run hostnamectl set-hostname "$CAR_NAME"
    fi
}

system_wifi() {
    step "Wi-Fi: $WIFI_SSID"
    # NetworkManager saves the profile under /etc/NetworkManager/system-connections/
    # and reconnects to it on every boot.
    local devices wifi_dev active
    devices=$(nmcli -t -f DEVICE,TYPE device)
    wifi_dev=$(awk -F: '$2 == "wifi" { print $1; exit }' <<<"$devices")
    if [ -z "$wifi_dev" ]; then
        warn "no Wi-Fi device found; skipping"
        return 0
    fi

    if grep -qxF "$WIFI_SSID" <<<"$(nmcli -t -f NAME connection show)"; then
        ok "a profile for $WIFI_SSID exists"
    else
        if [ -z "${WIFI_PSK:-}" ] && [ "$CHECK_ONLY" = 0 ] && [ -t 0 ]; then
            read -rsp "Wi-Fi password for $WIFI_SSID (leave blank to skip): " WIFI_PSK
            echo
        fi
        if [ -z "${WIFI_PSK:-}" ]; then
            if [ "$CHECK_ONLY" = 1 ]; then
                info "would create Wi-Fi profile for $WIFI_SSID (requires WIFI_PSK)"
            else
                warn "WIFI_PSK is not set; skipping $WIFI_SSID profile"
                todo "Set WIFI_PSK (or create scripts/config.local.sh) and re-run: sudo -E ~/ot_orin_ros2/scripts/bootstrap.sh --only system"
            fi
            return 0
        fi
        run nmcli connection add type wifi con-name "$WIFI_SSID" ifname "$wifi_dev" \
            ssid "$WIFI_SSID" wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$WIFI_PSK" \
            connection.autoconnect yes
    fi

    # Connect now only if Wi-Fi isn't connected to anything. If it's on some
    # other network that works, switching could cut off this very session.
    active=$(nmcli -g GENERAL.CONNECTION device show "$wifi_dev")
    if [ "$active" = "$WIFI_SSID" ]; then
        ok "connected to $WIFI_SSID"
    elif [ -n "$active" ]; then
        ok "connected to '$active'; leaving it (the car moves to $WIFI_SSID when it's in range and '$active' isn't)"
    else
        run nmcli connection up "$WIFI_SSID" || warn "couldn't connect to $WIFI_SSID right now"
    fi
}

system_mac_addresses() {
    step "Network cards use their own MAC addresses"
    # A MAC address is the ID a network card shows the network, and every card
    # has its own. Versions of this script from July 2025 to June 2026 made
    # each car's Wi-Fi card claim another device's MAC address instead
    # (spoofing), taken from a per-car list and saved in the Wi-Fi profile.
    # These scripts never set a MAC address any more. This step removes such a
    # leftover, then checks that every card really uses its own address.

    # 1. No saved NetworkManager profile may ask for a different address. An
    #    empty value (the default), "preserve" and "permanent" all keep the
    #    card's own.
    local uuid type prop value name fixed=0 wifi_borrowed=""
    while IFS=: read -r uuid type; do
        case "$type" in
            802-11-wireless) prop=802-11-wireless.cloned-mac-address ;;
            802-3-ethernet)  prop=802-3-ethernet.cloned-mac-address ;;
            *)               continue ;;
        esac
        value=$(nmcli --escape no -g "$prop" connection show "$uuid" 2>/dev/null || true)
        case "$value" in
            "" | preserve | permanent) continue ;;
        esac
        name=$(nmcli --escape no -g connection.id connection show "$uuid" 2>/dev/null || true)
        warn "the '${name:-$uuid}' network profile makes its card use MAC address $value; clearing that"
        run nmcli connection modify "$uuid" "$prop" ""
        fixed=1
        if [ "$type" = 802-11-wireless ]; then wifi_borrowed=$value; fi
    done <<<"$(nmcli -t -f UUID,TYPE connection show)"
    if [ "$fixed" = 0 ]; then
        ok "no network profile overrides a MAC address"
    fi

    # 2. A card's own address is burned into it, and `ip link` lists it as
    #    "permaddr" only while the card is using a different one. Only the real
    #    cards are checked (wl* Wi-Fi, en*/eth* Ethernet): the USB-cable network,
    #    Docker's bridges and the VPN make up their own addresses by design, and
    #    those never reach another network.
    local path dev current own wifi_own=""
    for path in /sys/class/net/*; do
        dev=${path##*/}
        case "$dev" in wl* | en* | eth*) ;; *) continue ;; esac
        current=$(cat "$path/address" 2>/dev/null || true)
        [ -n "$current" ] || continue
        own=$(ip -o link show dev "$dev" 2>/dev/null | sed -n 's/.* permaddr \([0-9a-f:]*\).*/\1/p' || true)
        case "$dev" in wl*) wifi_own=${own:-$current} ;; esac
        if [ -z "$own" ]; then
            ok "$dev uses its own MAC address, $current"
        elif [ "$fixed" = 1 ]; then
            needs_reboot "$dev goes back to its own MAC address ($own) instead of $current"
        else
            warn "$dev uses MAC address $current instead of its own ($own), and no NetworkManager profile asks for that"
            todo "Find what makes $dev use MAC address $current instead of its own ($own), remove it, and reboot. Places to look: MACAddress= in /etc/systemd/network/*.link, macaddress: in /etc/netplan/*.yaml, cloned-mac-address in /etc/NetworkManager/conf.d/."
        fi
    done

    if [ -n "$wifi_borrowed" ]; then
        todo "This car's Wi-Fi was using another device's MAC address ($wifi_borrowed). From the next reboot it uses its own${wifi_own:+, $wifi_own}. If it can't get on $WIFI_SSID after that, register its own address for $WIFI_SSID. See $DOCS_URL/hardware/car_bringup/#mac-addresses"
    fi
}

system_dns() {
    step "DNS servers"
    # Public DNS servers, so name lookups work on any network the car joins.
    write_config /etc/systemd/resolved.conf 644 <<'EOF'
# Written by ot_orin_ros2 (scripts/stages/10_system.sh).
[Resolve]
DNS=8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1
FallbackDNS=8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1
DNSSEC=no
MulticastDNS=yes
LLMNR=yes
DNSStubListener=yes
EOF
    if [ "$WROTE" = 1 ]; then
        run systemctl restart systemd-resolved
    fi
}

system_clock() {
    step "Clock"
    # The Orin has no clock battery, so it can boot believing it's 1970, and apt
    # then rejects every download as "not valid yet". Two fixes:
    #  - systemd-timesyncd keeps the clock right over NTP whenever it's online.
    #  - set-time.service sets it once at boot from the Date header of a web
    #    request to google.com, for networks that block NTP.
    if [ "$(timedatectl show -p NTP --value)" = yes ]; then
        ok "NTP time sync is on"
    else
        run timedatectl set-ntp true
    fi

    write_file /usr/local/bin/set-time.sh 755 <<'EOF'
#!/bin/bash
# Written by ot_orin_ros2. Sets the clock from the Date header of an HTTP reply
# from google.com. Retries for a minute while the network comes up at boot.
for _ in $(seq 30); do
    d=$(wget -qSO /dev/null --max-redirect=0 http://google.com 2>&1 | sed -n 's/^ *Date: //p' | head -1)
    if [ -n "$d" ] && date -s "$d"; then
        hwclock -w 2>/dev/null || true
        exit 0
    fi
    sleep 2
done
echo "set-time: no reply from google.com" >&2
exit 1
EOF

    write_config /etc/systemd/system/set-time.service 644 <<'EOF'
# Written by ot_orin_ros2 (scripts/stages/10_system.sh).
[Unit]
Description=Set the clock from google.com at boot
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/set-time.sh

[Install]
WantedBy=multi-user.target
EOF
    if [ "$WROTE" = 1 ]; then
        run systemctl daemon-reload
    fi
    if systemctl is-enabled --quiet set-time.service 2>/dev/null; then
        ok "set-time.service runs at boot"
    else
        run systemctl enable set-time.service
    fi

    # Fix it right now if it's obviously wrong.
    if [ "$(date +%Y)" -lt 2025 ]; then
        run /usr/local/bin/set-time.sh
    else
        ok "the date is $(date '+%Y-%m-%d %H:%M')"
    fi
}

system_hold_jetpack() {
    step "Keep JetPack at the flashed version"
    # The build stage makes a base image that copies this car's exact L4T
    # version, and roboracer_ws's airfield.yaml names that image. NVIDIA adds
    # point releases (39.2.0, 39.2.1, ...) to the same apt source, so a single
    # `apt upgrade` would quietly move the car to a newer one and break that
    # match. Holding the L4T packages makes apt skip them, even when someone
    # runs `sudo apt upgrade` by hand later.
    #
    # To move the fleet to a new JetPack on purpose:
    #   sudo apt-mark unhold 'nvidia-l4t-*' && sudo apt upgrade
    # then update FLEET_L4T_RELEASE in config.sh and base_image: in
    # roboracer_ws's airfield.yaml, and re-run the build stage on each car.
    local installed held to_hold=()
    # The status's second letter says whether a package is installed. The first
    # turns from "i" to "h" once it's held, so match on the second.
    installed=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'nvidia-l4t-*' 2>/dev/null |
                awk 'substr($1, 2, 1) == "i" { print $2 }')
    held=$(apt-mark showhold)
    local p
    for p in $installed; do
        grep -qxF "$p" <<<"$held" || to_hold+=("$p")
    done
    if [ ${#to_hold[@]} -eq 0 ]; then
        ok "all $(wc -w <<<"$installed") nvidia-l4t packages are held"
    else
        run apt-mark hold "${to_hold[@]}"
    fi
}

# Host packages. Everything ROS runs inside airfield's containers, so the car
# itself only needs the tools around them.
APT_PACKAGES=(
    git curl wget             # downloading code and installers
    pipx                      # installs airfield
    tmux tmuxinator           # airfield shows a launched plan as tmux panes
    nvidia-container          # lets containers use the GPU and cameras (nvidia-ctk)
    wireguard-tools           # the VPN (wg, wg-quick)
    wireguard-go              # the L4T kernel has no WireGuard module, so the VPN runs in userspace
    build-essential dkms      # building the game-controller driver (hardware stage)
    dnsutils                  # nslookup, for checking DNS
    conky-all                 # CPU/RAM/IP overlay on the car's screen
    zenity                    # the "Shutdown?" dialog on the desktop
    x11-xserver-utils xinput  # xrandr and xinput, for turning the screen upside down
    vim htop                  # for people working on the car
)

system_packages() {
    step "System packages"
    # Installs only what's missing. It never upgrades anything (see the hold above).
    local p missing=()
    for p in "${APT_PACKAGES[@]}"; do
        is_installed "$p" || missing+=("$p")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        ok "all ${#APT_PACKAGES[@]} packages installed"
    else
        run apt-get update
        run env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-upgrade "${missing[@]}"
    fi

    # JetPack's SDK components (CUDA, TensorRT, ...). Normally the flash already
    # installed them; this only covers a flash that skipped them.
    if is_installed nvidia-jetpack; then
        ok "nvidia-jetpack installed"
    else
        run env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-upgrade nvidia-jetpack ||
            warn "couldn't install nvidia-jetpack; the car can still run without it"
    fi
}

system_sudo() {
    step "Passwordless sudo for $TARGET_USER"
    # Lets scripts/up restart the camera daemon, and lets these scripts be
    # re-run from a laptop without typing a password.
    write_file "/etc/sudoers.d/$TARGET_USER" 440 <<EOF
$TARGET_USER ALL=(ALL) NOPASSWD: ALL
EOF
}

system_crash_reporting() {
    step "Turn off Ubuntu's crash-report pop-ups"
    # They cover the car's small touchscreen and wait for someone to click them.
    if systemctl is-enabled --quiet apport.service 2>/dev/null; then
        run systemctl disable --now apport.service
    else
        ok "apport is off"
    fi
    if [ -f /etc/default/apport ] && ! grep -q '^enabled=0' /etc/default/apport; then
        run sed -i 's/^enabled=.*/enabled=0/' /etc/default/apport
    fi
    if systemctl is-enabled --quiet whoopsie.service 2>/dev/null; then
        run systemctl disable --now whoopsie.service
    else
        ok "whoopsie is off"
    fi
}

system_ssh() {
    step "Fast SSH logins"
    # Stop sshd from looking up each client's hostname, which stalls every
    # login for seconds on networks without reverse DNS.
    if grep -qx 'usedns no' <<<"$(sshd -T 2>/dev/null)"; then
        ok "UseDNS is off"
    else
        write_file /etc/ssh/sshd_config.d/60-ot-orin.conf 644 <<'EOF'
# Written by ot_orin_ros2 (scripts/stages/10_system.sh).
UseDNS no
EOF
        run systemctl try-reload-or-restart ssh
    fi
}

system_swap() {
    step "Swap file: ${SWAP_SIZE_GB} GB at /swapfile"
    # Compiling the ROS packages can use 4-5 GB per compiler; with 8 GB of RAM
    # the swap file turns an out-of-memory reboot into a slower build.
    local want have used_kb avail_kb disk_free recreated=0
    want=$((SWAP_SIZE_GB * 1024 * 1024 * 1024))
    have=$(stat -c %s /swapfile 2>/dev/null || echo 0)

    if [ "$have" = "$want" ]; then
        ok "/swapfile is ${SWAP_SIZE_GB} GB"
    else
        disk_free=$(df --output=avail -B1 / | tail -1)
        if [ $((disk_free + have)) -lt $((want + 10 * 1024 * 1024 * 1024)) ]; then
            warn "not enough free disk for a ${SWAP_SIZE_GB} GB swap file (plus 10 GB to spare); skipping"
            return 0
        fi
        if grep -qx /swapfile <<<"$(swapon --show=NAME --noheadings)"; then
            # swapoff has to move what's in the swap file back into RAM.
            used_kb=$(awk '$1 == "/swapfile" { print $4 }' /proc/swaps)
            avail_kb=$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)
            if [ "$((used_kb + 1024 * 1024))" -gt "$avail_kb" ]; then
                warn "/swapfile is $((have / 1024 / 1024)) MB and holds ${used_kb} kB that won't fit back in RAM right now; stop the car's programs (scripts/down) and re-run"
                return 0
            fi
            run swapoff /swapfile
        fi
        run rm -f /swapfile
        run fallocate -l "${SWAP_SIZE_GB}G" /swapfile
        run chmod 600 /swapfile
        run mkswap /swapfile
        recreated=1
    fi

    if [ "$recreated" = 0 ] && grep -qx /swapfile <<<"$(swapon --show=NAME --noheadings)"; then
        ok "/swapfile is in use"
    else
        run swapon /swapfile
    fi

    # And after every boot:
    if grep -qE '^\s*/swapfile\s' /etc/fstab; then
        ok "/etc/fstab turns it on at boot"
    else
        [ -e /etc/fstab.bak ] || run cp -a /etc/fstab /etc/fstab.bak
        run sh -c "echo '/swapfile none swap sw 0 0' >> /etc/fstab"
    fi
}

system_power_mode() {
    step "Power mode: $POWER_MODE"
    # The Orin's fastest power mode. The mode's number differs between boards,
    # so look it up by name.
    local id current
    id=$(sed -n "s/^< POWER_MODEL ID=\([0-9]*\) NAME=${POWER_MODE} >.*/\1/p" /etc/nvpmodel.conf)
    if [ -z "$id" ]; then
        warn "no power mode named $POWER_MODE in /etc/nvpmodel.conf; skipping"
        return 0
    fi

    # The DEFAULT line only counts on the very first boot. After that the Orin
    # boots into whatever mode it last ran, so the mode also has to be set now.
    if grep -qx "< PM_CONFIG DEFAULT=$id >" /etc/nvpmodel.conf; then
        ok "default mode is $POWER_MODE"
    else
        [ -e /etc/nvpmodel.conf.bak ] || run cp -a /etc/nvpmodel.conf /etc/nvpmodel.conf.bak
        run sed -i "s/^< PM_CONFIG DEFAULT=[0-9]* >/< PM_CONFIG DEFAULT=$id >/" /etc/nvpmodel.conf
    fi

    current=$(nvpmodel -q 2>/dev/null | tail -1 || true)
    if [ "$current" = "$id" ]; then
        ok "running in $POWER_MODE"
        return 0
    fi
    # nvpmodel asks before rebooting when a mode change needs one; answer no.
    # It then keeps the old mode, and a plain reboot keeps it too, so the
    # switch has to happen with --force, which reboots straight into it.
    run sh -c "echo no | nvpmodel -m $id" || true
    if [ "$CHECK_ONLY" = 0 ] && [ "$(nvpmodel -q 2>/dev/null | tail -1)" != "$id" ]; then
        needs_reboot "the power mode needs a reboot to switch to $POWER_MODE: reboot with 'sudo nvpmodel -m $id --force'"
        todo "Switch the power mode to $POWER_MODE and reboot, in one command: sudo nvpmodel -m $id --force"
    fi
}

system_jetson_clocks() {
    step "jetson_clocks at boot"
    # Holds the CPU, GPU and memory clocks at the power mode's maximum instead of
    # letting them ramp up and down, so the control loops run at a steady rate.
    write_config /etc/systemd/system/jetson-clocks.service 644 <<'EOF'
# Written by ot_orin_ros2 (scripts/stages/10_system.sh).
[Unit]
Description=Run jetson_clocks at startup
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/bin/jetson_clocks
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    if [ "$WROTE" = 1 ]; then
        run systemctl daemon-reload
    fi
    if systemctl is-enabled --quiet jetson-clocks.service 2>/dev/null; then
        ok "jetson-clocks.service runs at boot"
    else
        run systemctl enable jetson-clocks.service
    fi
    if systemctl is-active --quiet jetson-clocks.service 2>/dev/null; then
        ok "jetson-clocks.service has run"
    else
        run systemctl start jetson-clocks.service
    fi
}

system_groups() {
    step "Hardware access for $TARGET_USER"
    # dialout: the motor controller (VESC) and the RPLIDAR's serial ports.
    # i2c: the IMU. (The docker group comes in the docker stage.)
    add_to_group dialout
    add_to_group i2c
}
