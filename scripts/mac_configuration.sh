#!/bin/bash

HOSTNAME="$1"
MAC_ADDRESS="$2"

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