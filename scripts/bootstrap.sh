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

# require the hostname as an argument
if [ -z "$1" ]; then
    echo "Usage: $0 <hostname>"
    exit 1
fi

# reset the time using wget and google.com
date -s "$(wget -qSO- --max-redirect=0 google.com 2>&1 | grep Date: | cut -d' ' -f5-8)Z"

# update all dependencies and install required packages
apt update && apt upgrade -y

# install jetpack
apt install -y nvidia-jetpack

# install tools
apt install -y dnsutils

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


# Disable systemd-networkd-wait-online for all interfaces except wlP1p1s0 to speed up boot
mkdir -p /etc/systemd/network
cat > /etc/systemd/network/99-disable-wait-online.network <<EOF
# Disable wait-online for all interfaces
[Match]
Name=*

[Link]
RequiredForOnline=no

EOF

# Enable wait-online for the wireless interface
cat > /etc/systemd/network/01-wifi-wait-online.network <<EOF
# Enable wait-online for wireless interface
[Match]
Name=wlP1p1s0

[Link]
RequiredForOnline=yes

EOF

# Stop and disable Apport service
sudo systemctl stop apport.service 2>/dev/null
sudo systemctl disable apport.service 2>/dev/null

# Disable Apport in config file
if [ -f /etc/default/apport ]; then
    sudo sed -i 's/^enabled=.*/enabled=0/' /etc/default/apport
    echo "Set enabled=0 in /etc/default/apport"
else
    echo "/etc/default/apport not found, skipping..."
fi

# Disable Whoopsie (if installed)
if systemctl list-unit-files | grep -q whoopsie; then
    sudo systemctl stop whoopsie.service 2>/dev/null
    sudo systemctl disable whoopsie.service 2>/dev/null
    echo "Disabled Whoopsie (error reporting uploader)"
fi

# Configure systemd-resolved with robust DNS servers (idempotent)
echo "Configuring DNS for robustness..."
RESOLVED_CONF="/etc/systemd/resolved.conf"
if [ ! -f "${RESOLVED_CONF}.bak" ]; then
    cp "$RESOLVED_CONF" "${RESOLVED_CONF}.bak"
fi

# Create a robust DNS configuration with fallback servers
cat > "$RESOLVED_CONF" <<'EOF'
[Resolve]
# Primary DNS servers (Google and Cloudflare)
DNS=8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1
# Fallback DNS servers
FallbackDNS=8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1
# Enable DNSSEC with best-effort mode (don't fail if DNSSEC validation fails)
DNSSEC=no
# DNS-over-TLS support
#DNSOverTLS=no
# Multicast DNS support
MulticastDNS=yes
# LLMNR support (Link-Local Multicast Name Resolution)
LLMNR=yes
# Number of retries for DNS queries
DNSStubListener=yes
EOF

# Restart systemd-resolved to apply changes
systemctl restart systemd-resolved
echo "DNS configuration updated and systemd-resolved restarted"

# Verify DNS is working with retries
echo "Testing DNS resolution..."
for i in {1..5}; do
    if nslookup google.com >/dev/null 2>&1; then
        echo "DNS is working properly (attempt $i)"
        break
    elif [ $i -lt 5 ]; then
        echo "DNS not responding yet (attempt $i/5), waiting..."
        sleep 2
    else
        echo "Warning: DNS may not be fully operational after 5 attempts"
    fi
done

# if the current hostname is not the same as the argument, set the hostname
HOSTNAME="$1"
MAC_ADDRESS="$2"
if [ "$(hostname)" != "$1" ]; then
    echo "Setting hostname to $1"
    hostnamectl set-hostname "$1"
fi

# get the wireless interface name
WIRELESS_INTERFACE=$(ip link show | grep "wl" | awk '{print $2}' | cut -d ':' -f 1)

# connect to the wireless network
# this will create or modify the configuration file in /etc/NetworkManager/system-connections/
if [ -n "$WIRELESS_NETWORK" ]; then
    # Check if connection profile already exists
    if ! nmcli connection show "$WIRELESS_NETWORK" >/dev/null 2>&1; then
        echo "Creating persistent connection profile for $WIRELESS_NETWORK"
        # Create a persistent connection profile
        nmcli connection add \
            type wifi \
            con-name "$WIRELESS_NETWORK" \
            ifname "$WIRELESS_INTERFACE" \
            ssid "$WIRELESS_NETWORK" \
            wifi-sec.key-mgmt wpa-psk \
            wifi-sec.psk "$WIRELESS_PASSWORD" \
            connection.autoconnect yes
        if [ -n "$MAC_ADDRESS" ] && [ "$MAC_ADDRESS" != "null" ]; then
            nmcli connection modify "$WIRELESS_NETWORK" wifi.cloned-mac-address "$MAC_ADDRESS"
        fi
    else
        echo "Connection profile for $WIRELESS_NETWORK already exists"
        if [ -n "$MAC_ADDRESS" ] && [ "$MAC_ADDRESS" != "null" ]; then
            nmcli connection modify "$WIRELESS_NETWORK" wifi.cloned-mac-address "$MAC_ADDRESS"
        fi
    fi
    
    # Check if already connected to the target network
    CURRENT_NETWORK=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active | grep "$WIRELESS_INTERFACE" | head -1 | cut -d: -f1 || true)
    if [ "$CURRENT_NETWORK" != "$WIRELESS_NETWORK" ]; then
        if [ -z "$CURRENT_NETWORK" ]; then
            echo "No active WiFi connection found; connecting to $WIRELESS_NETWORK"
            nmcli connection up "$WIRELESS_NETWORK" || echo "nmcli connection up failed (may already be connected)"
            sleep 2
        else
            echo "Already connected to a working WiFi network ($CURRENT_NETWORK); skipping connection to $WIRELESS_NETWORK"
        fi
    else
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
Terminal=true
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

# Ensure device ID is two digits (pad with leading zero if necessary)
if [ ${#DEVICE_ID} -eq 1 ]; then
    DEVICE_ID="0${DEVICE_ID}"
fi


WG_IP_ADDRESS=""
if [[ "$HOSTNAME" =~ ^orin[0-9]+$ ]]; then
    # orinXX -> 10.1.0.XX (e.g., orin13 -> 10.1.0.113)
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

# Generate keys if they don't exist
if [ ! -f "$WG_ROOT/wg-private.key" ] || [ ! -f "$WG_ROOT/wg-public.key" ]; then
    echo "Generating new Wireguard keys..."
    cd "$WG_ROOT"
    umask 077
    wg genkey | tee wg-private.key | wg pubkey > wg-public.key
fi

# Check if config needs update
CURRENT_WG_IP=""
if [ -f "$WG_ROOT/wg0.conf" ]; then
    CURRENT_WG_IP=$(grep "Address =" "$WG_ROOT/wg0.conf" | awk '{print $3}')
fi

if [ "$CURRENT_WG_IP" == "$WG_IP_ADDRESS" ]; then
    echo "Wireguard config already up-to-date; skipping generation"
else
    echo "Updating Wireguard config with new IP: $WG_IP_ADDRESS"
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

# ensure docker is installed
if command -v docker >/dev/null 2>&1; then
    echo "Docker already installed"
else
    apt-get install -y docker-ce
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

# Set up swap
sudo fallocate -l 16G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
free -h
sudo cp /etc/fstab /etc/fstab.bak
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# Set the wired ethernet to the static ip 192.168.0.1 to connect with the hokuyo which has ip 192.168.0.10
# Configure routing to ensure the wired interface is only used for Hokuyo traffic (192.168.0.10)
# All other traffic goes through WiFi
# Auto-detect the wired ethernet interface (handle both enP8p1s0 and eno1 naming schemes)
WIRED_INTERFACE=$(ip link show | grep -E "^[0-9]+: (enP8p1s0|eno1)" | awk -F': ' '{print $2}' | head -1)
if [ -z "$WIRED_INTERFACE" ]; then
    echo "Warning: Could not auto-detect wired ethernet interface"
    echo "Available interfaces:"
    ip link show | grep "^[0-9]:" | awk -F': ' '{print $2}'
    WIRED_INTERFACE="enP8p1s0"  # fallback to default
    echo "Using fallback interface: $WIRED_INTERFACE"
fi
echo "Configuring wired interface: $WIRED_INTERFACE for Hokuyo connection"

# Configure the wired interface with static IP for Hokuyo connection
# Use ip commands directly instead of netplan to avoid breaking existing WiFi connections
echo "Configuring static IP on $WIRED_INTERFACE for Hokuyo connection..."

# Check if interface exists before configuring
if ip link show "$WIRED_INTERFACE" >/dev/null 2>&1; then
    # Bring up the interface if it's down
    ip link set "$WIRED_INTERFACE" up 2>/dev/null || true
    
    # Remove any existing addresses on this interface
    ip addr flush dev "$WIRED_INTERFACE" 2>/dev/null || true
    
    # Add the static IP address
    ip addr add 192.168.0.1/32 dev "$WIRED_INTERFACE" 2>/dev/null || true
    
    echo "Static IP configuration applied to $WIRED_INTERFACE"
else
    echo "Warning: $WIRED_INTERFACE not found, skipping configuration"
fi

# Also configure via netplan for persistence across reboots
mkdir -p /etc/netplan
NETPLAN_FILE="/etc/netplan/01-netcfg.yaml"
NETPLAN_CONTENT=$(cat <<EOF
network:
    version: 2
    renderer: NetworkManager
    ethernets:
        $WIRED_INTERFACE:
            dhcp4: no
            addresses: 
                - 192.168.0.1/24
EOF
)

# Only update if the file doesn't exist or content differs
if [ ! -f "$NETPLAN_FILE" ] || ! grep -q "192.168.0.1/24" "$NETPLAN_FILE"; then
    echo "$NETPLAN_CONTENT" > "$NETPLAN_FILE"
    sudo chown root:root "$NETPLAN_FILE"
    sudo chmod 600 "$NETPLAN_FILE"
    # Don't run netplan apply - let NetworkManager handle it
    echo "Netplan configuration written (will be applied by NetworkManager on next boot)"
else
    echo "Netplan configuration already up-to-date"
fi