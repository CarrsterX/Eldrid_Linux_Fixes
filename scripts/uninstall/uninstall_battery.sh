#!/usr/bin/env bash
# uninstall_battery.sh
# Removes custom TuneD profiles and udev autosuspend rules

set -e

if [ "$EUID" -ne 0 ]; then
    echo "[!] Superuser privileges required."
    exec sudo bash "$0" "$@"
fi

echo "[*] Removing TuneD profile overrides..."
rm -rf /etc/tuned/profiles/balanced-battery
rm -rf /etc/tuned/profiles/powersave

echo "[*] Removing udev battery powersave rule..."
rm -f /etc/udev/rules.d/90-eldrid-battery-powersave.rules
udevadm control --reload-rules 2>/dev/null || true

echo "[*] Removing zswap & virtual memory sysctl tuning..."
rm -f /etc/sysctl.d/99-zswap-performance.conf
sysctl --system >/dev/null 2>&1 || true

echo "[*] Removing charge limit service..."
systemctl disable --now eldrid-charge-limit.service 2>/dev/null || true
rm -f /etc/systemd/system/eldrid-charge-limit.service /usr/local/sbin/eldrid-charge-limit /etc/udev/rules.d/91-eldrid-charge-limit.rules
rm -rf /etc/eldrid
systemctl daemon-reload
udevadm control --reload-rules 2>/dev/null || true

systemctl restart tuned.service 2>/dev/null || true

echo "[+] Battery profile overrides removed."
echo "    Note: kernel params in /etc/default/grub (mem_sleep_default, pcie_aspm.policy) were left intact."

