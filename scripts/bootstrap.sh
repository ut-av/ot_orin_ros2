#!/bin/bash

# Exit on error and print commands
set -e
set -x

# This script is used to set up the Jetson Orin.
# It is designed to be run on a fresh install of Ubuntu 22.04.5 LTS on NVIDIA Jetson Orin.
# It should not depend on any other files as it will be copied to the Jetson Orin via the command line and run there.

THISDIR=$(dirname "$0")
USER=orin
export DISPLAY=:0

# Wireless network and password
WIRELESS_NETWORK="utexas-iot"
WIRELESS_PASSWORD="REDACTED_WIFI_PSK"
# Only run on Ubuntu 22.04 on NVIDIA Jetson Orin
EXPECTED_RELEASE="Ubuntu 22.04.5 LTS"
EXPECTED_ARCH="aarch64"

# Check if the user is root
if [ "$(id -u)" != "0" ]; then
    echo "This script must be run as root"
    exit 1
fi

# Check if the system is Ubuntu 22.04.5 LTS
if [ "$(lsb_release -d | sed 's/Description:\s*//')" != "$EXPECTED_RELEASE" ]; then
    echo "This script is only supported on Ubuntu 22.04.5 LTS"
    echo "Current release: $(lsb_release -d | awk '{print $2}')"
    exit 1
fi
# Check if the system is aarch64
if [ "$(uname -m)" != "$EXPECTED_ARCH" ]; then
    echo "This script is only supported on aarch64"
    echo "Current architecture: $(uname -m)"
    exit 1
fi

# require the hostname and desired mac address as arguments
if [ -z "$1" ] || [ -z "$2" ]; then
    echo "Usage: $0 <hostname> <mac_address>"
    exit 1
fi

# reset the time using wget and google.com
date -s "$(wget -qSO- --max-redirect=0 google.com 2>&1 | grep Date: | cut -d' ' -f5-8)Z"

# update all dependencies and install required packages
apt update && apt upgrade -y

# install dependencies, will fail the first run without internet
${THISDIR}/system_deps.sh || true

# install the set-time service to set the time on boot
${THISDIR}/install_set_time.sh || true

# install the jetson-clocks service to set max performance on boot
${THISDIR}/install_jetson_clocks.sh || true

# Idempotent set passwordless sudo for the orin
if [ ! -f /etc/sudoers.d/orin ]; then
    echo "orin ALL=(ALL) NOPASSWD: ALL" | tee /etc/sudoers.d/orin
    chmod 0440 /etc/sudoers.d/orin
fi

# Set the wired ethernet eno1 to the static ip 192.168.0.1 to connect with the hokuyo which has ip 192.168.0.10
mkdir -p /etc/netplan
cat > /etc/netplan/01-netcfg.yaml <<EOF
network:
    version: 2
    ethernets:
        eno1:
            dhcp4: no
            addresses: 
                - 192.168.0.1/32
            routes:
                - to: 192.168.0.10/32
                  via: 0.0.0.0
EOF
sudo chown root:root /etc/netplan/01-netcfg.yaml
sudo chmod 600 /etc/netplan/01-netcfg.yaml
netplan apply

HOSTNAME="$1"
MAC_ADDRESS="$2"

# if the current hostname is not the same as the argument, set the hostname
if [ "$(hostname)" != "$1" ]; then
    echo "Setting hostname to $1"
    hostnamectl set-hostname "$1"
fi

# get the wireless interface name
WIRELESS_INTERFACE=$(ip link show | grep "wl" | awk '{print $2}' | cut -d ':' -f 1)
echo "[MAC Debug] Detected wireless interface: $WIRELESS_INTERFACE"

# check if wireless interface was found and exists
if [ -n "$WIRELESS_INTERFACE" ] && ip link show "$WIRELESS_INTERFACE" >/dev/null 2>&1; then
    # check if the machine's current mac address matches the expected value
    CURRENT_MAC=$(ip link show dev "$WIRELESS_INTERFACE" | grep "link/ether" | awk '{print $2}' || true)
    # Normalize both MAC addresses to lowercase for comparison
    CURRENT_MAC_NORMALIZED=$(echo "$CURRENT_MAC" | tr '[:upper:]' '[:lower:]')
    EXPECTED_MAC_NORMALIZED=$(echo "$MAC_ADDRESS" | tr '[:upper:]' '[:lower:]')
    
    echo "[MAC Debug] Current MAC address on $WIRELESS_INTERFACE: $CURRENT_MAC"
    echo "[MAC Debug] Expected MAC address: $MAC_ADDRESS"
    echo "[MAC Debug] Normalized current MAC: $CURRENT_MAC_NORMALIZED"
    echo "[MAC Debug] Normalized expected MAC: $EXPECTED_MAC_NORMALIZED"
    
    if [ -n "$CURRENT_MAC" ] && [ "$EXPECTED_MAC_NORMALIZED" != "$CURRENT_MAC_NORMALIZED" ]; then
        # if mac address is not correct, set it
        echo "[MAC Debug] MAC address mismatch detected. Setting mac address to $MAC_ADDRESS on interface $WIRELESS_INTERFACE"
        echo "Setting mac address to $MAC_ADDRESS on interface $WIRELESS_INTERFACE"
        echo "[MAC Debug] Bringing $WIRELESS_INTERFACE down"
        ip link set dev "$WIRELESS_INTERFACE" down
        sleep 1
        echo "[MAC Debug] Setting MAC address to $MAC_ADDRESS"
        ip link set dev "$WIRELESS_INTERFACE" address "$MAC_ADDRESS"
        echo "[MAC Debug] Bringing $WIRELESS_INTERFACE up"
        ip link set dev "$WIRELESS_INTERFACE" up
        sleep 1
        # Verify the change
        NEW_MAC=$(ip link show dev "$WIRELESS_INTERFACE" | grep "link/ether" | awk '{print $2}' || true)
        NEW_MAC_NORMALIZED=$(echo "$NEW_MAC" | tr '[:upper:]' '[:lower:]')
        echo "[MAC Debug] MAC address after setting: $NEW_MAC (normalized: $NEW_MAC_NORMALIZED)"
    else
        echo "[MAC Debug] MAC address matches expected value"
        echo "MAC address for $WIRELESS_INTERFACE already set to $CURRENT_MAC"
    fi
else
    echo "[MAC Debug] Wireless interface not found or unavailable"
    echo "Wireless interface not found; skipping MAC address change and NMCLI profile steps"
fi
# connect to the wireless network
if [ -n "$WIRELESS_NETWORK" ]; then
    echo "[MAC Debug] Checking NetworkManager connection for $WIRELESS_NETWORK"
    # Check if connection profile already exists
    if ! nmcli connection show "$WIRELESS_NETWORK" >/dev/null 2>&1; then
        echo "[MAC Debug] Connection profile does not exist, creating new one"
        echo "Creating persistent connection profile for $WIRELESS_NETWORK"
        # Create a persistent connection profile with MAC address
        nmcli connection add \
            type wifi \
            con-name "$WIRELESS_NETWORK" \
            ifname "$WIRELESS_INTERFACE" \
            ssid "$WIRELESS_NETWORK" \
            wifi-sec.key-mgmt wpa-psk \
            wifi-sec.psk "$WIRELESS_PASSWORD" \
            wifi.cloned-mac-address "$MAC_ADDRESS" \
            connection.autoconnect yes
        echo "[MAC Debug] Connection profile created with cloned MAC: $MAC_ADDRESS"
    else
        echo "[MAC Debug] Connection profile already exists for $WIRELESS_NETWORK"
        echo "Connection profile for $WIRELESS_NETWORK already exists"
        # Update existing connection with MAC address if needed
        echo "[MAC Debug] Updating MAC address for existing connection profile to $MAC_ADDRESS"
        echo "Updating MAC address for existing connection profile"
        nmcli connection modify "$WIRELESS_NETWORK" wifi.cloned-mac-address "$MAC_ADDRESS"
        # Verify the update
        PROFILE_MAC=$(nmcli connection show "$WIRELESS_NETWORK" | grep "wifi.cloned-mac-address" | awk '{print $2}' || echo "UNSET")
        echo "[MAC Debug] Cloned MAC address in profile after update: $PROFILE_MAC"
    fi
    
    # Check if already connected to the target network
    CURRENT_NETWORK=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active | grep "$WIRELESS_INTERFACE" | head -1 | cut -d: -f1 || true)
    echo "[MAC Debug] Currently active network on $WIRELESS_INTERFACE: $CURRENT_NETWORK"
    if [ "$CURRENT_NETWORK" != "$WIRELESS_NETWORK" ]; then
        if [ -z "$CURRENT_NETWORK" ]; then
            echo "[MAC Debug] No active WiFi connection, bringing up $WIRELESS_NETWORK"
            echo "No active WiFi connection found; connecting to $WIRELESS_NETWORK"
            nmcli connection up "$WIRELESS_NETWORK" || echo "nmcli connection up failed (may already be connected)"
            echo "[MAC Debug] nmcli connection up completed"
            sleep 2
            # Verify MAC after connection
            FINAL_MAC=$(ip link show dev "$WIRELESS_INTERFACE" | grep "link/ether" | awk '{print $2}' || true)
            echo "[MAC Debug] MAC address after bringing up connection: $FINAL_MAC"
        else
            echo "[MAC Debug] Already connected to different network ($CURRENT_NETWORK), not changing to $WIRELESS_NETWORK"
            echo "Already connected to a working WiFi network ($CURRENT_NETWORK); skipping connection to $WIRELESS_NETWORK"
        fi
    else
        echo "[MAC Debug] Already connected to target network $WIRELESS_NETWORK"
        echo "Already connected to $WIRELESS_NETWORK"
    fi
fi

# Write the config ~/.config/conky/conky.conf
echo "Creating Conky config directory"
# Create configs as $USER
sudo -u "$USER" mkdir -p /home/${USER}/.config/conky
sudo -u "$USER" cat > /home/${USER}/.config/conky/conky.conf <<'EOF'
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
    gap_y = 50,
    minimum_width = 300, minimum_height = 200,
    maximum_width = 300,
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
${cpugraph 40,180 000000 ff0000}

${color grey}RAM: ${color white}${mem} / ${memmax}
${membar 6,180}${color}
${memgraph 40,180 000000 00ff00}
]]
EOF

# Start Conky on boot via ~/.config/autostart/conky.desktop
sudo -u "$USER" mkdir -p /home/${USER}/.config/autostart
sudo -u "$USER" cat > /home/${USER}/.config/autostart/conky.desktop <<EOF
[Desktop Entry]
Type=Application
Exec=sh -c "sleep 10 && /usr/bin/conky"
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
Name=Conky
EOF

# Create a shutdown shortcut for the sidebar
sudo -u "$USER" mkdir -p /home/${USER}/.local/share/applications/
sudo -u "$USER" cat > /home/${USER}/.local/share/applications/shutdown.desktop <<EOF
[Desktop Entry]
Name=Shutdown
Exec=bash -c 'if zenity --question --text="Are you sure you want to shutdown the computer?" --title="Confirm Shutdown" --width=300; then systemctl poweroff; fi'
Comment=Shutdown the computer
Terminal=false
Type=Application
Icon=system-shutdown
EOF

# Create a sidebar shortcut for launch the gui app within the container
# Copy the launch script to the system
mkdir -p /home/${USER}/.local/bin/
cp "${THISDIR}/launch_gui.sh" /home/${USER}/.local/bin/launch_gui.sh
chmod +x /home/${USER}/.local/bin/launch_gui.sh
chown ${USER}:${USER} /home/${USER}/.local/bin/launch_gui.sh

# Create the desktop entry that calls the launch script
sudo -u "$USER" mkdir -p /home/${USER}/.local/share/applications/
sudo -u "$USER" cat > /home/${USER}/.local/share/applications/car.desktop <<EOF
[Desktop Entry]
Name=UT Automata GUI
Exec=/home/orin/.local/bin/launch_gui.sh
Comment=Launch the UT Automata GUI
Terminal=false
Type=Application
Icon=display-projector
EOF

# run the gsettings commands as the $USER to disable screen lock, set black background, set favorites, and add desktop shortcuts
sudo -u "$USER" "$THISDIR/gsettings.sh"

# Flip landscape display and set touch correctly
sudo -u "$USER" mkdir -p /home/${USER}/.config/autostart
sudo -u "$USER" cat > /home/${USER}/.config/autostart/rotate-display.desktop <<EOF
[Desktop Entry]
Type=Application
Exec=bash -c 'xrandr --output DP-1 --rotate inverted; xinput set-prop "ILITEK ILITEK-TP" "Coordinate Transformation Matrix" -1 0 1 0 -1 1 0 0 1'
Hidden=false
X-GNOME-Autostart-enabled=true
Name=Rotate Display
EOF

# Build and Install Wireguard (idempotent)
if lsmod | grep -q '^wireguard\b'; then
    echo "wireguard kernel module already loaded; skipping build/install"
else
    # If the module is already installed on the system (but not loaded), load it.
    if modinfo wireguard >/dev/null 2>&1; then
        echo "wireguard module already installed; loading module"
        modprobe wireguard || true
    else
        cd
        TARGET_DIR="$HOME/wireguard-linux-compat"
        if [ -d "$TARGET_DIR" ]; then
            echo "Removing existing $TARGET_DIR"
            rm -rf "$TARGET_DIR"
        fi
        git clone https://github.com/MrVasquez96/wireguard-linux-compat.git
        cd "$TARGET_DIR"
        make -C src -j$(nproc)
        sudo make -C src install
        cd
        rm -rf wireguard-linux-compat
    fi
fi

# Build and Install Wireguard tools (idempotent)
if command -v wg >/dev/null 2>&1 && command -v wg-quick >/dev/null 2>&1; then
    echo "wireguard-tools already installed; skipping build/install"
else
    cd
    TARGET_DIR="$HOME/wireguard-tools"
    if [ -d "$TARGET_DIR" ]; then
        echo "Removing existing $TARGET_DIR"
        rm -rf "$TARGET_DIR"
    fi
    git clone https://git.zx2c4.com/wireguard-tools
    cd "$TARGET_DIR/src"
    make
    sudo make install
    cd
    rm -rf wireguard-tools
fi

# Setup wireguard (idempotent)
DEVICE_ID=$(echo "$HOSTNAME" | grep -o '[0-9]*$')
# Handle empty device ID (no numbers found)
if [ -z "$DEVICE_ID" ]; then
    echo "Warning: No numeric ID found in hostname '$HOSTNAME', using 00"
    DEVICE_ID="00"
fi

WG_IP_ADDRESS=""
if [[ "$HOSTNAME" =~ ^orin[0-9]+$ ]]; then
    # orinXX -> 10.1.0.10XX (concatenate 10 + device ID)
    WG_IP_ADDRESS=10.1.0.1${DEVICE_ID}/24
elif [[ "$HOSTNAME" =~ ^at[0-9]+$ ]]; then
    # atXX -> 10.1.0.6X (starting at 60 for at01, 61 for at02, etc.)
    ALPHA_IP=$((59 + 10#${DEVICE_ID}))
    WG_IP_ADDRESS=10.1.0.${ALPHA_IP}/24
else
    echo "Hostname $HOSTNAME does not match expected patterns; WG IP is unset"
fi
WG_ROOT=/etc/wireguard
mkdir -p "$WG_ROOT"

if [ -f "$WG_ROOT/wg0.conf" ] && [ -f "$WG_ROOT/wg-private.key" ] && [ -f "$WG_ROOT/wg-public.key" ]; then
    echo "Wireguard config and keys already exist; skipping generation"
else
    cd "$WG_ROOT"
    wg genkey | tee wg-private.key | wg pubkey > wg-public.key

    cat > "$WG_ROOT/wg0.conf" <<EOF
[Interface]
Address = $WG_IP_ADDRESS
PrivateKey = $(cat $WG_ROOT/wg-private.key)

[Peer]
PublicKey = AANZBeRHBxUGO1W6Flq63ThnlJlxT93XNuGtqiwPz1w=
AllowedIPs = 10.0.0.0/24,10.1.0.0/16,10.2.0.0/16,10.3.0.0/16 # routes all traffic from 10.0.0.[0-255] and 10.[1-3].[0-255].[0-255].
# Use DNS host lookups for regular clients:
Endpoint = robofleet.csres.utexas.edu:51820
# Use the following line instead of the above on robots, to bypass host lookups:
# Endpoint = 128.83.143.97:51820
PersistentKeepalive = 10
EOF
fi

# Ensure the service is enabled and started (idempotent)
if systemctl is-enabled --quiet wg-quick@wg0; then
    echo "wg-quick@wg0 already enabled"
else
    systemctl enable wg-quick@wg0
fi

if systemctl is-active --quiet wg-quick@wg0; then
    systemctl restart wg-quick@wg0
else
    systemctl start wg-quick@wg0
fi

echo "========================================"
echo "Register the wireguard peer with the following information:"
echo "          IP: $WG_IP_ADDRESS"
echo "  Public Key: $(cat $WG_ROOT/wg-public.key)"
echo "========================================"

# Install jetson-stats
if [ command -v jtop >/dev/null 2>&1 ]; then
    echo "jetson-stats already installed; skipping"
else
    apt-get install -y python3-pip
fi

# Enable MAXN_SUPER mode by editing /etc/nvpmodel.conf setting < PM_CONFIG DEFAULT=0 >
# backup /etc/nvpmodel.conf if there is not already a backup
if [ ! -f /etc/nvpmodel.conf.bak ]; then
    cp /etc/nvpmodel.conf /etc/nvpmodel.conf.bak
fi
# Update the configuration
sed -i 's/PM_CONFIG DEFAULT=1/PM_CONFIG DEFAULT=2/' /etc/nvpmodel.conf

# Overwrite /etc/gdm3/custom.conf with a known, idempotent content
CUSTOM_CONF="/etc/gdm3/custom.conf"
NEW_CONTENT=$(mktemp)
cat > "$NEW_CONTENT" <<'EOF'
[daemon]
# Uncomment the line below to force the login screen to use Xorg
WaylandEnable=false

# Enabling automatic login
AutomaticLoginEnable=true
AutomaticLogin=orin

# Enabling timed login
#  TimedLoginEnable = true
#  TimedLogin = user1
#  TimedLoginDelay = 10

[security]

[xdmcp]

[chooser]

[debug]
# Uncomment the line below to turn on debugging
# More verbose logs
# Additionally lets the X server dump core if it crashes
#Enable=true
EOF

if [ -f "$CUSTOM_CONF" ]; then
    if [ ! -f "$CUSTOM_CONF.bak" ]; then
        echo "Backing up $CUSTOM_CONF to $CUSTOM_CONF.bak..."
        cp "$CUSTOM_CONF" "$CUSTOM_CONF.bak"
    else
        echo "Backup $CUSTOM_CONF.bak already exists"
    fi
fi


# Replace the file only if content differs (keeps operation idempotent)
if [ -f "$CUSTOM_CONF" ] && sudo cmp -s "$NEW_CONTENT" "$CUSTOM_CONF"; then
    echo "$CUSTOM_CONF already up-to-date"
    rm -f "$NEW_CONTENT"
else
    mv "$NEW_CONTENT" "$CUSTOM_CONF" && echo "Wrote $CUSTOM_CONF"
fi

# Disable DNS for openssh to make the boot time faster
if [ -f /etc/ssh/sshd_config ]; then
    if grep -q "^UseDNS no" /etc/ssh/sshd_config; then
        echo "UseDNS already set to no in /etc/ssh/sshd_config"
    elif grep -q "^#.*UseDNS" /etc/ssh/sshd_config; then
        echo "Uncommenting and setting UseDNS no in /etc/ssh/sshd_config"
        cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
        sed -i 's/^#.*UseDNS.*/UseDNS no/' /etc/ssh/sshd_config
        systemctl restart sshd
    else
        echo "Setting UseDNS no in /etc/ssh/sshd_config"
        cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
        echo "UseDNS no" >> /etc/ssh/sshd_config
        systemctl restart sshd
    fi
else
    echo "/etc/ssh/sshd_config not found"
fi

# Add user to docker group if not already a member
if id -nG "$USER" | grep -qw docker; then
    echo "User $USER is already in docker group"
else
    usermod -aG docker "$USER" && echo "Added $USER to docker group"
fi

# Add user to i2c group if not already a member
if id -nG "$USER" | grep -qw i2c; then
    echo "User $USER is already in i2c group"
else
    usermod -aG i2c "$USER" && echo "Added $USER to i2c group"
fi

# Add user to dialout group if not already a member
if id -nG "$USER" | grep -qw dialout; then
    echo "User $USER is already in dialout group"
else
    usermod -aG dialout "$USER" && echo "Added $USER to dialout group"
fi