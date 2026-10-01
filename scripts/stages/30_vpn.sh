# Stage "vpn": the WireGuard VPN to robofleet. Sourced by bootstrap.sh.
#
# Puts the car at a fixed 10.1.0.x address that laptops on the VPN can reach
# from anywhere, whatever network the car's Wi-Fi is on.

stage_vpn() {
    step "WireGuard VPN (wg0)"

    # The car's VPN address comes from its name.
    local number address
    number=$(grep -o '[0-9]*$' <<<"$CAR_NAME" || true)
    if [[ "$CAR_NAME" =~ ^utav[0-9]+$ ]]; then
        address="10.1.0.1$(printf '%02d' "$((10#$number))")/24"   # utav01 -> 10.1.0.101
    elif [[ "$CAR_NAME" =~ ^at[0-9]+$ ]]; then
        address="10.1.0.$((59 + 10#$number))/24"                  # at01 -> 10.1.0.60
    else
        warn "'$CAR_NAME' isn't utavXX or atXX, so it has no VPN address; skipping the VPN"
        return 0
    fi
    ok "VPN address: $address"

    # The car's own key pair. The private key never leaves the car; the public
    # key gets registered on robofleet (printed below).
    local dir=/etc/wireguard
    if [ -s "$dir/wg-private.key" ] && [ -s "$dir/wg-public.key" ]; then
        ok "key pair exists"
    else
        run sh -c "mkdir -p $dir && umask 077 && wg genkey | tee $dir/wg-private.key | wg pubkey > $dir/wg-public.key"
        if [ "$CHECK_ONLY" = 1 ]; then
            info "would write $dir/wg0.conf with the new key; the rest of this stage runs after that"
            return 0
        fi
    fi

    local conf_changed=0
    write_config "$dir/wg0.conf" 600 <<EOF
# Written by ot_orin_ros2 (scripts/stages/30_vpn.sh); change config.sh instead.
[Interface]
Address = $address
PrivateKey = $(cat "$dir/wg-private.key")

[Peer]
PublicKey = $WG_SERVER_PUBKEY
AllowedIPs = $WG_ALLOWED_IPS
Endpoint = $WG_ENDPOINT
PersistentKeepalive = 10
EOF
    [ "$WROTE" = 0 ] || conf_changed=1

    # The L4T kernel has no WireGuard module, so wg-quick uses wireguard-go.
    write_file /etc/systemd/system/wg-quick@wg0.service.d/override.conf 644 <<'EOF'
[Service]
Environment=WG_QUICK_USERSPACE_IMPLEMENTATION=wireguard-go
EOF
    if [ "$WROTE" = 1 ]; then
        conf_changed=1
        run systemctl daemon-reload
    fi

    if systemctl is-enabled --quiet wg-quick@wg0; then
        ok "wg-quick@wg0 starts at boot"
    else
        run systemctl enable wg-quick@wg0
    fi
    if ! systemctl is-active --quiet wg-quick@wg0; then
        run systemctl start wg-quick@wg0
    elif [ "$conf_changed" = 1 ]; then
        # If you're connected through the VPN, this drops your SSH session for a
        # moment. Running bootstrap.sh inside tmux keeps it going.
        run systemctl restart wg-quick@wg0
    else
        ok "wg-quick@wg0 is running"
    fi

    # A handshake means robofleet knows this car's key.
    local handshake
    handshake=$(wg show wg0 latest-handshakes 2>/dev/null | awk '{ print $2 }' || true)
    if [ -n "$handshake" ] && [ "$handshake" != 0 ]; then
        ok "connected to robofleet"
    else
        warn "no handshake with robofleet yet"
        todo "Register this car on robofleet, if it isn't already: address ${address%/*}, public key $(cat "$dir/wg-public.key" 2>/dev/null || echo '(generated on the real run)'). Once registered, 'sudo wg show' lists a 'latest handshake'. How: $DOCS_URL/hardware/car_bringup/#register-the-car-on-robofleet"
    fi
}
