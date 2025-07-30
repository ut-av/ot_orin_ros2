#!/bin/bash

# This script is used to set up the Jetson Orin remotely.

# Copy the ssh key to the Jetson Orin.
ssh-copy-id -i ~/.ssh/id_rsa.pub orin

# SSH into the Jetson Orin.
ssh orin

# Require a hostname argument
if [ -z "$1" ]; then
    echo "Usage: $0 <hostname>"
    exit 1
fi

HOSTNAME="$1"

# Based on a hostname argument and look up the mac address in the network.json file
MAC_ADDRESS=$(jq -r ".devices.\"$HOSTNAME\".mac_address" configurations/network.json)

# Call the bootstrap script with the hostname and mac address
./scripts/bootstrap.sh "$HOSTNAME" "$MAC_ADDRESS"






