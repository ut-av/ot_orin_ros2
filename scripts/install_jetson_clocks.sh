#!/bin/bash

# Define the service name
SERVICE_NAME="jetson-clocks.service"

# Define the service file content
SERVICE_CONTENT="[Unit]
Description=Run jetson_clocks at startup
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/bin/jetson_clocks
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
"

# Check if the script is run as root
if [ "$EUID" -ne 0 ]; then
  echo "This script must be run with sudo."
  exit 1
fi

echo "Installing $SERVICE_NAME..."

# Write the service file
echo "$SERVICE_CONTENT" > /etc/systemd/system/$SERVICE_NAME

# Reload the systemd daemon to register the new service
systemctl daemon-reload

# Enable the service to start at boot
systemctl enable $SERVICE_NAME

# Start the service immediately
systemctl start $SERVICE_NAME

# Check the status of the service
systemctl status $SERVICE_NAME

echo "Installation complete."