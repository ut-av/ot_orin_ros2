#!/bin/bash
# This script is used to set up the Jetson Orin remotely.

# Require a hostname argument
if [ -z "$1" ]; then
    echo "Usage: $0 <hostname>"
    exit 1
fi

DISPLAY=:1

# reset ssh key
ssh-keygen -f "$HOME/.ssh/known_hosts" -R "192.168.55.1"

# Copy the ssh key to the Jetson Orin.
 sshpass -p "orin" ssh-copy-id -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_rsa.pub orin

HOSTNAME="$1"

# Based on a hostname argument and look up the mac address in the network.json file
MAC_ADDRESS=$(jq -r ".devices.\"$HOSTNAME\".mac_address" configurations/network.json)

# Copy just the bootstrap script to a temporary directory on the Orin
ssh orin "mkdir -p /tmp/bootstrap"
scp ./scripts/bootstrap.sh orin:/tmp/bootstrap/
scp ./scripts/system_deps.sh orin:/tmp/bootstrap/
scp ./scripts/gsettings.sh orin:/tmp/bootstrap/
scp ./scripts/install_set_time.sh orin:/tmp/bootstrap/

# Call the bootstrap script with sudo on the Orin
ssh orin "echo 'orin' | sudo -S bash /tmp/bootstrap/bootstrap.sh '$HOSTNAME' '$MAC_ADDRESS'"

# Wait a few seconds for device to obtain an IP
sleep 5

# Get the wireless network adapter ip address and record it in the configurations/address.json file
WIRELESS_IP=$(ssh orin "ip addr show \$(ip link show | grep 'wl' | awk '{print \$2}' | cut -d ':' -f 1) | grep 'inet ' | awk '{print \$2}' | cut -d'/' -f1")
echo "Wireless IP address: $WIRELESS_IP"

# Update the address.json file with the IP address
jq ".devices.\"$HOSTNAME\".wireless_network_ip = \"$WIRELESS_IP\"" configurations/address.json > configurations/address.json.tmp && mv configurations/address.json.tmp configurations/address.json

# Remove the temporary directory on the Orin
#ssh orin "rm -rf /tmp/bootstrap"






