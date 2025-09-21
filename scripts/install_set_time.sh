#!/bin/bash
set -e

# Create the time sync script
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

# Create the systemd service file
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

# Reload systemd and enable service
systemctl daemon-reload
systemctl enable set-time.service

# Make sure systemd waits for network-online.target
systemctl enable systemd-networkd-wait-online.service || true
systemctl enable NetworkManager-wait-online.service || true

# Start immediately for testing
systemctl start set-time.service

echo "Setup complete. Check logs with: journalctl -u set-time.service"