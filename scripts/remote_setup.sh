#!/bin/bash
# This script is used to set up the Jetson Orin remotely.

# Require a hostname argument
if [ -z "$1" ]; then
    echo "Usage: $0 [hostname] <ssh_target> <ssh_user>"
    exit 1
fi

HOSTNAME="$1"
# Optional ssh target
SSH_TARGET=${2:-"orin"}
# Optional ssh user
SSH_USER=${3:-"orin"}

echo "Setting up remote Jetson Orin at $SSH_TARGET with user $SSH_USER"

DISPLAY=:1

# reset ssh key, if the target is orin
if [ "$SSH_TARGET" == "orin" ]; then
    ssh-keygen -f "$HOME/.ssh/known_hosts" -R "$SSH_TARGET"
fi

# test if ssh works without password
ssh -o PasswordAuthentication=no -o BatchMode=yes "$SSH_USER@$SSH_TARGET" exit 2>/dev/null
if [ $? -ne 0 ]; then
    echo "SSH connection to $SSH_USER@$SSH_TARGET failed without password. Copying ssh key..."
    # Copy the ssh key to the Jetson Orin.
    sshpass -p "orin" ssh-copy-id -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_rsa.pub "$SSH_TARGET"
fi

# Copy just the bootstrap script to a temporary directory on the Orin
ssh "$SSH_USER@$SSH_TARGET" "mkdir -p /tmp/bootstrap"
scp ./scripts/mac_configuration.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/bootstrap.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/launch_gui.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/system_deps.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/gsettings.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/install_set_time.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/
scp ./scripts/install_jetson_clocks.sh "$SSH_USER@$SSH_TARGET":/tmp/bootstrap/

# Check the mac address configuration for the wireless interface
MAC_ADDRESS=$(jq -r ".devices.\"$HOSTNAME\".mac_address" configurations/network.json)
if [ "$MAC_ADDRESS" != "null" ] && [ -n "$MAC_ADDRESS" ]; then
    echo "Configuring MAC address $MAC_ADDRESS for device $HOSTNAME"
    ssh "$SSH_USER@$SSH_TARGET" "echo 'orin' | sudo -S bash /tmp/bootstrap/mac_configuration.sh '$HOSTNAME' '$MAC_ADDRESS'"
else
    echo "No MAC address configuration found for device $HOSTNAME; skipping MAC address configuration"
fi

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





