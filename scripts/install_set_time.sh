#!/bin/bash
set -e

# Function to check if file exists and has correct content
check_file_content() {
    local file_path="$1"
    local expected_content="$2"
    
    if [ -f "$file_path" ]; then
        if [ "$(cat "$file_path")" = "$expected_content" ]; then
            return 0  # File exists and content matches
        fi
    fi
    return 1  # File doesn't exist or content differs
}

# Track if we need to reload systemd
service_changed=false

# Define the time sync script content
TIME_SYNC_SCRIPT_CONTENT='#!/bin/bash
set -e

# Fetch date from Google HTTP headers
google_date="$(wget -qSO- --max-redirect=0 google.com 2>&1 | grep Date: | cut -d'\'' '\'' -f5-8)Z"

if [ -n "$google_date" ]; then
    # Set system time
    date -s "$google_date"
    # Save to hardware clock
    hwclock -w
    echo "System time set to: $(date)"
else
    echo "Failed to fetch date from Google."
    exit 1
fi'

# Create the time sync script only if it doesn't exist or content differs
if ! check_file_content "/usr/local/bin/set-time.sh" "$TIME_SYNC_SCRIPT_CONTENT"; then
    echo "Creating/updating time sync script..."
    cat << 'EOF' > /usr/local/bin/set-time.sh
#!/bin/bash
set -e

# Fetch date from Google HTTP headers
google_date="$(wget -qSO- --max-redirect=0 google.com 2>&1 | grep Date: | cut -d' ' -f5-8)Z"

if [ -n "$google_date" ]; then
    # Set system time
    date -s "$google_date"
    # Save to hardware clock
    hwclock -w
    echo "System time set to: $(date)"
else
    echo "Failed to fetch date from Google."
    exit 1
fi
EOF
    chmod +x /usr/local/bin/set-time.sh
    echo "Time sync script created/updated."
else
    echo "Time sync script already exists with correct content."
fi

# Ensure the script is executable
if [ ! -x "/usr/local/bin/set-time.sh" ]; then
    chmod +x /usr/local/bin/set-time.sh
    echo "Made time sync script executable."
fi

# Define the systemd service content
SERVICE_CONTENT='[Unit]
Description=Set system time from Google at startup
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/set-time.sh
RemainAfterExit=no

[Install]
WantedBy=multi-user.target'

# Create the systemd service file only if it doesn't exist or content differs
if ! check_file_content "/etc/systemd/system/set-time.service" "$SERVICE_CONTENT"; then
    echo "Creating/updating systemd service file..."
    cat << 'EOF' > /etc/systemd/system/set-time.service
[Unit]
Description=Set system time from Google at startup
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/set-time.sh
RemainAfterExit=no

[Install]
WantedBy=multi-user.target
EOF
    echo "Systemd service file created/updated."
    service_changed=true
else
    echo "Systemd service file already exists with correct content."
fi

# Reload systemd daemon if service file was created/updated
if [ "$service_changed" = true ]; then
    echo "Reloading systemd daemon..."
    systemctl daemon-reload
else
    echo "Systemd daemon reload not needed."
fi

# Enable service only if not already enabled
if ! systemctl is-enabled set-time.service >/dev/null 2>&1; then
    echo "Enabling set-time.service..."
    systemctl enable set-time.service
else
    echo "set-time.service is already enabled."
fi

# Enable network wait services (these commands are already idempotent with || true)
echo "Ensuring network-online services are enabled..."
systemctl enable systemd-networkd-wait-online.service 2>/dev/null || true
systemctl enable NetworkManager-wait-online.service 2>/dev/null || true

# Start the service if it's not already running
if ! systemctl is-active set-time.service >/dev/null 2>&1; then
    echo "Starting set-time.service..."
    systemctl start set-time.service
else
    echo "set-time.service is already running or completed."
fi

echo "Setup complete. The script is now idempotent and can be run multiple times safely."
echo "Check logs with: journalctl -u set-time.service"