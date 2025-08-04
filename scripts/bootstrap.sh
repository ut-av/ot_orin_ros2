#!/bin/bash

# Exit on error and print commands
set -e
set -x

# This script is used to set up the Jetson Orin.
# It is designed to be run on a fresh install of Ubuntu 22.04.5 LTS on NVIDIA Jetson Orin.
# It should not depend on any other files as it will be copied to the Jetson Orin via the command line and run there.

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

# Idempotent set passwordless sudo for the amrl_user
if [ ! -f /etc/sudoers.d/amrl_user ]; then
    echo "amrl_user ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/amrl_user
    sudo chmod 0440 /etc/sudoers.d/amrl_user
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

# check if the machine's current mac address matches the expected value
CURRENT_MAC=$(ip link show dev $WIRELESS_INTERFACE | grep "link/ether" | awk '{print $2}')
if [ "$(echo "$MAC_ADDRESS" | tr '[:upper:]' '[:lower:]')" != "$(echo "$CURRENT_MAC" | tr '[:upper:]' '[:lower:]')" ]; then
    # if mac address is not correct, set it
    echo "Setting mac address to $MAC_ADDRESS"
    ip link set dev "$WIRELESS_INTERFACE" down
    ip link set dev "$WIRELESS_INTERFACE" address "$MAC_ADDRESS"
    ip link set dev "$WIRELESS_INTERFACE" up
    # Persist MAC address using nmcli
    # Find the connection name for the interface
    CONN_NAME=$(nmcli -t -f NAME,DEVICE connection show --active | grep ":$WIRELESS_INTERFACE" | cut -d: -f1)
    if [ -n "$CONN_NAME" ]; then
        echo "Persisting MAC address for connection $CONN_NAME using nmcli"
        nmcli connection modify "$CONN_NAME" ethernet.cloned-mac-address "$MAC_ADDRESS"
        nmcli connection down "$CONN_NAME"
        nmcli connection up "$CONN_NAME"
    else
        echo "Warning: Could not find active NetworkManager connection for $WIRELESS_INTERFACE. MAC address will not persist after reboot."
    fi
fi
# connect to the wireless network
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
    else
        echo "Connection profile for $WIRELESS_NETWORK already exists"
    fi
    
    # Check if already connected to the target network
    CURRENT_NETWORK=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active | grep "$WIRELESS_INTERFACE" | head -1 | cut -d: -f1)
    if [ "$CURRENT_NETWORK" != "$WIRELESS_NETWORK" ]; then
        echo "Connecting to wireless network $WIRELESS_NETWORK"
        nmcli connection up "$WIRELESS_NETWORK"
    else
        echo "Already connected to $WIRELESS_NETWORK"
    fi
fi

# Set display to never turn off
gsettings set org.gnome.desktop.session idle-delay 0

# Add user to docker group
usermod -aG docker amrl_user