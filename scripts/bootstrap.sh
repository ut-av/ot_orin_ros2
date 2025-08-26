#!/bin/bash

# Exit on error and print commands
set -e
set -x

# This script is used to set up the Jetson Orin.
# It is designed to be run on a fresh install of Ubuntu 22.04.5 LTS on NVIDIA Jetson Orin.
# It should not depend on any other files as it will be copied to the Jetson Orin via the command line and run there.

USER=orin
export DISPLAY=:1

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

# Idempotent set passwordless sudo for the orin
if [ ! -f /etc/sudoers.d/orin ]; then
    echo "orin ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/orin
    sudo chmod 0440 /etc/sudoers.d/orin
fi

HOSTNAME="$1"
MAC_ADDRESS="$2"

# if the current hostname is not the same as the argument, set the hostname
if [ "$(hostname)" != "$1" ]; then
    echo "Setting hostname to $1"
    hostnamectl set-hostname "$1"
fi

# get the wireless interface name
WIRELESS_INTERFACE=$(ip link show | grep "wl" | awk '{print $2}' | cut -d ':' -f 1)

# check if wireless interface was found and exists
if [ -n "$WIRELESS_INTERFACE" ] && ip link show "$WIRELESS_INTERFACE" >/dev/null 2>&1; then
    # check if the machine's current mac address matches the expected value
    CURRENT_MAC=$(ip link show dev "$WIRELESS_INTERFACE" | grep "link/ether" | awk '{print $2}' || true)
    if [ -n "$CURRENT_MAC" ] && [ "$(echo "$MAC_ADDRESS" | tr '[:upper:]' '[:lower:]')" != "$(echo "$CURRENT_MAC" | tr '[:upper:]' '[:lower:]')" ]; then
        # if mac address is not correct, set it
        echo "Setting mac address to $MAC_ADDRESS on interface $WIRELESS_INTERFACE"
        ip link set dev "$WIRELESS_INTERFACE" down
        ip link set dev "$WIRELESS_INTERFACE" address "$MAC_ADDRESS"
        ip link set dev "$WIRELESS_INTERFACE" up
    else
        echo "MAC address for $WIRELESS_INTERFACE already set to $CURRENT_MAC"
    fi
else
    echo "Wireless interface not found; skipping MAC address change and NMCLI profile steps"
fi
# connect to the wireless network
if [ -n "$WIRELESS_NETWORK" ]; then
    # Check if connection profile already exists
    if ! nmcli connection show "$WIRELESS_NETWORK" >/dev/null 2>&1; then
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
    else
        echo "Connection profile for $WIRELESS_NETWORK already exists"
        # Update existing connection with MAC address if needed
        echo "Updating MAC address for existing connection profile"
        nmcli connection modify "$WIRELESS_NETWORK" wifi.cloned-mac-address "$MAC_ADDRESS"
    fi
    
    # Check if already connected to the target network
    CURRENT_NETWORK=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active | grep "$WIRELESS_INTERFACE" | head -1 | cut -d: -f1 || true)
    if [ "$CURRENT_NETWORK" != "$WIRELESS_NETWORK" ]; then
        echo "Connecting to wireless network $WIRELESS_NETWORK"
        nmcli connection up "$WIRELESS_NETWORK" || echo "nmcli connection up failed (may already be connected)"
    else
        echo "Already connected to $WIRELESS_NETWORK"
    fi
fi

# System-wide dconf defaults path
DCONF_DIR="/etc/dconf/db/local.d"
DCONF_FILE="$DCONF_DIR/00-mysettings"

# Ensure the directory exists
if [ ! -d "$DCONF_DIR" ]; then
    echo "Creating $DCONF_DIR"
    mkdir -p "$DCONF_DIR"
fi

# Generate a hostname-specific background image and place it in the user's Pictures
# directory, then point the system dconf default to that file.
BG_DIR="/home/$USER/Pictures"
BG_FILENAME="${HOSTNAME}_background.png"
BG_PATH="$BG_DIR/$BG_FILENAME"
BG_URI="file://$BG_PATH"

mkdir -p "$BG_DIR"
chown "$USER:$USER" "$BG_DIR" || true

# Ensure Pillow is available. Try importing; if missing, attempt to install the
# distro package (python3-pil) so the embedded generator can run.
if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' 2>/dev/null
try:
    from PIL import Image
except Exception:
    raise SystemExit(1)
print('OK')
PY
    PIL_OK=$?
else
    PIL_OK=1
fi

if [ "$PIL_OK" -ne 0 ]; then
    echo "Pillow not found - attempting to install python3-pil"
    apt-get update && apt-get install -y python3-pil || echo "Failed to install python3-pil"
fi

# Generate the image using a small embedded Python snippet if Pillow is available.
if python3 - <<'PY' 2>/dev/null
try:
    from PIL import Image
except Exception:
    raise SystemExit(1)
print('OK')
PY
then
    echo "Generating background image at $BG_PATH"
    python3 - "$HOSTNAME" "$BG_PATH" <<'PYCODE'
import sys
from PIL import Image, ImageDraw, ImageFont

text = sys.argv[1]
out_path = sys.argv[2]
width, height = 800, 400
image = Image.new('RGB', (width, height), color='white')
draw = ImageDraw.Draw(image)
try:
    font = ImageFont.truetype("arial.ttf", 40)
except Exception:
    font = ImageFont.load_default()
try:
    bbox = draw.textbbox((0, 0), text, font=font)
    text_width = bbox[2] - bbox[0]
    text_height = bbox[3] - bbox[1]
except Exception:
    text_width, text_height = draw.textsize(text, font=font)
x = (width - text_width) // 2
y = (height - text_height) // 2
draw.text((x, y), text, fill='black', font=font)
image.save(out_path)
print(f"Saved {out_path}")
PYCODE
    chown "$USER:$USER" "$BG_PATH" || true
    chmod 644 "$BG_PATH" || true
else
    echo "Pillow not available; skipping background generation"
fi

# Write system-wide defaults (use the generated path if present)
echo "Writing defaults to $DCONF_FILE"
cat > "$DCONF_FILE" <<EOF
[org/gnome/desktop/session]
# Never turn off display automatically
idle-delay=uint32 0

[org/gnome/desktop/lockdown]
# Disable lock screen
disable-lock-screen=true

[org/gnome/desktop/background]
# Background image (set to an absolute path accessible to all users)
picture-uri='$BG_URI'
EOF

# Update dconf database
echo "Updating dconf database..."
dconf update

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
        sudo cp "$CUSTOM_CONF" "$CUSTOM_CONF.bak"
    else
        echo "Backup $CUSTOM_CONF.bak already exists"
    fi
fi

# Disable Screen Lock and password on resume... doesnt work. Must set manually
#sudo su - $USER -c "DISPLAY=:0 gsettings set org.gnome.desktop.session idle-delay 0 && gsettings set org.gnome.desktop.screensaver lock-enabled false"

# Replace the file only if content differs (keeps operation idempotent)
if [ -f "$CUSTOM_CONF" ] && sudo cmp -s "$NEW_CONTENT" "$CUSTOM_CONF"; then
    echo "$CUSTOM_CONF already up-to-date"
    rm -f "$NEW_CONTENT"
else
    sudo mv "$NEW_CONTENT" "$CUSTOM_CONF" && echo "Wrote $CUSTOM_CONF"
fi


# Add user to docker group if not already a member
if id -nG "$USER" | grep -qw docker; then
    echo "User $USER is already in docker group"
else
    usermod -aG docker "$USER" && echo "Added $USER to docker group"
fi
