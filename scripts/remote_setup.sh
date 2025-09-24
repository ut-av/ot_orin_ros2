#!/bin/bash
# This script is used to set up the Jetson Orin remotely.

# Require a hostname argument
if [ -z "$1" ]; then
    echo "Usage: $0 <hostname>"
    exit 1
fi

# Optional ssh target
SSH_TARGET=${2:-"orin"}
# Optional ssh user
SSH_USER=${3:-"orin"}

DISPLAY=:1

# reset ssh key, if the target is orin
if [ "$SSH_TARGET" == "orin" ]; then
    ssh-keygen -f "$HOME/.ssh/known_hosts" -R "192.168.55.1"
fi

# Copy the ssh key to the Jetson Orin.
sshpass -p "orin" ssh-copy-id -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_rsa.pub "$SSH_TARGET"

HOSTNAME="$1"

# Based on a hostname argument and look up the mac address in the network.json file
MAC_ADDRESS=$(jq -r ".devices.\"$HOSTNAME\".mac_address" configurations/network.json)

# Copy just the bootstrap script to a temporary directory on the Orin
ssh "$SSH_USER@$SSH_TARGET" "mkdir -p /tmp/bootstrap"
scp ./scripts/bootstrap.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/system_deps.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/gsettings.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/install_set_time.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/

# Call the bootstrap script with sudo on the Orin
ssh "$SSH_USER@$SSH_TARGET" "echo 'orin' | sudo -S bash /tmp/bootstrap/bootstrap.sh '$HOSTNAME' '$MAC_ADDRESS'"

# Wait a few seconds for device to obtain an IP
sleep 5

# Get the wireless network adapter ip address and record it in the configurations/address.json file
WIRELESS_IP=$(ssh "$SSH_USER@$SSH_TARGET" "ip addr show \$(ip link show | grep 'wl' | awk '{print \$2}' | cut -d ':' -f 1) | grep 'inet ' | awk '{print \$2}' | cut -d'/' -f1")
echo "Wireless IP address: $WIRELESS_IP"

# Check wireguard status and if active, print the ip
WG_IP=$(ssh "$SSH_USER@$SSH_TARGET" "sudo wg show wg0 || echo 'Wireguard not active'")
echo "Wireguard IP address: $(ssh "$SSH_USER@$SSH_TARGET" "ip addr show wg0 | grep 'inet ' | awk '{print \$2}' | cut -d'/' -f1")"

# Update the address.json file with the IP address
jq ".devices.\"$HOSTNAME\".wireless_network_ip = \"$WIRELESS_IP\"" configurations/address.json > configurations/address.json.tmp && mv configurations/address.json.tmp configurations/address.json

# Remove the temporary directory on the Orin
#ssh orin "rm -rf /tmp/bootstrap"

echo "Remote setup completed."
echo "You should verify the wireguard configuration on robofleet with the following configuration: "
ssh "$SSH_USER@$SSH_TARGET" "echo 'orin'|sudo cat /etc/wireguard/wg-public.key"
echo "Also, you need to run \`/tmp/bootstrap/gsettings.sh\` from a GUI on the Orin to set up the display settings."





