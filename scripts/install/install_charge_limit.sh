#!/usr/bin/env bash
# install_charge_limit.sh
# Persists the battery charge limit across reboots on Eldrid (cros_charge-control).
# The EC resets charge_control_end_threshold (80%) at boot and UPower/GNOME does not reapply it.
# This installs a oneshot systemd service that reapplies the user's choice at boot/resume.
# Choice: /etc/eldrid/charge_limit (number 50-100). If absent, follows UPower's saved
# GNOME toggle; if that cannot be read, defaults to 100 (full charge).

set -e
if [ "$EUID" -ne 0 ]; then exec sudo bash "$0" "$@"; fi

mkdir -p /etc/eldrid /usr/local/sbin

# Remove the hardcoded 80/75 thresholds forced by the legacy power-profile script
PP=/usr/local/lib/cros-power/set-power-profile.sh
[ -f "$PP" ] && sed -i '/charge_control_end_threshold\|charge_control_start_threshold/d' "$PP"

cat > /usr/local/sbin/eldrid-charge-limit <<'EOF'
#!/usr/bin/env bash
BAT=/sys/class/power_supply/BAT0/charge_control_end_threshold
[ -w "$BAT" ] || exit 0
if [ -r /etc/eldrid/charge_limit ]; then
    LIMIT=$(tr -dc '0-9' < /etc/eldrid/charge_limit)
else
    LIMIT=100
    if grep -qiE '^(1|true|enabled|yes)$' /var/lib/upower/charging-threshold-status 2>/dev/null; then LIMIT=80; fi
fi
[ -n "$LIMIT" ] && [ "$LIMIT" -ge 50 ] && [ "$LIMIT" -le 100 ] || LIMIT=100
echo "$LIMIT" > "$BAT"
EOF
chmod 755 /usr/local/sbin/eldrid-charge-limit

cat > /etc/systemd/system/eldrid-charge-limit.service <<'EOF'
[Unit]
Description=Apply Eldrid battery charge limit
After=upower.service systemd-modules-load.service cros-power-profile.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/eldrid-charge-limit
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/udev/rules.d/91-eldrid-charge-limit.rules <<'EOF'
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT0", RUN+="/usr/local/sbin/eldrid-charge-limit"
EOF

systemctl daemon-reload
systemctl enable --now eldrid-charge-limit.service
udevadm control --reload-rules
echo "Done. Force a value with: echo 100 | sudo tee /etc/eldrid/charge_limit && sudo systemctl restart eldrid-charge-limit"
