#!/bin/bash

# Check if the user is root
if [ "$(id -u)" != "0" ]; then
    echo "This script must be run as root"
    exit 1
fi

# Only run on Ubuntu 22.04 on NVIDIA Jetson Orin
EXPECTED_RELEASE="Ubuntu 22.04.5 LTS"
EXPECTED_ARCH="aarch64"
# Check if the system is Ubuntu 22.04.5 LTS
if [ "$(lsb_release -d | awk '{print $2}')" != "$EXPECTED_RELEASE" ]; then
    echo "This script is only supported on Ubuntu 22.04.5 LTS"
    exit 1
fi
# Check if the system is aarch64
if [ "$(uname -m)" != "$EXPECTED_ARCH" ]; then
    echo "This script is only supported on aarch64"
    exit 1
fi

# named arguments:
# hostname: the desired hostname for the device

# Default values
HOSTNAME=""
WIRELESS_INTERFACE=""
MAC_ADDRESS=""
# Parse named arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --hostname)
            HOSTNAME="$2"
            shift 2
            ;;
        --wireless-interface)
            WIRELESS_INTERFACE="$2"
            shift 2
            ;;
        --mac-address)
            MAC_ADDRESS="$2"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1"
            exit 1
            ;;
    esac
done
if [ -n "$HOSTNAME" ]; then
    echo "Setting hostname to $HOSTNAME"
    hostnamectl set-hostname "$HOSTNAME"
fi
# if wireless interface is empty, get it from the network interface
if [ -z "$WIRELESS_INTERFACE" ]; then
    WIRELESS_INTERFACE=$(ip link show | grep "wl" | awk '{print $2}' | cut -d ':' -f 1)
fi
# if mac address is not set, get it from the network.yaml file
if [ -z "$MAC_ADDRESS" ]; then
    MAC_ADDRESS=$(grep -A2 "devices:" configurations/network.yaml | grep "mac_address:" | awk '{print $2}')
fi
# check if the machine's current mac address matches the expected value
if [ "$MAC_ADDRESS" != "$(ip link show dev $WIRELESS_INTERFACE | grep "link/ether" | awk '{print $2}')" ]; then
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
    echo "Connecting to wireless network $WIRELESS_NETWORK"
    nmcli device wifi connect "$WIRELESS_NETWORK" password "$WIRELESS_PASSWORD"
fi

# Run the display config script
source _display_config.sh

# Setup Docker
