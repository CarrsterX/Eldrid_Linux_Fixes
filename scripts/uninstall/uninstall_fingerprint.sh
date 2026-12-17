#!/usr/bin/env bash
# uninstall_fingerprint.sh
# Removes fingerprint bridge service, unmasks upstream fprintd, and restores PAM

set -e

if [ "$EUID" -ne 0 ]; then
    echo "[!] Superuser privileges required."
    exec sudo bash "$0" "$@"
fi

echo "[*] Stopping and disabling cros-fprint-bridge.service..."
systemctl disable --now cros-fprint-bridge.service 2>/dev/null || true
rm -f /etc/systemd/system/cros-fprint-bridge.service
rm -f /usr/local/bin/cros-fprint-bridge.py

echo "[*] Unmasking upstream fprintd.service..."
systemctl unmask fprintd.service 2>/dev/null || true

echo "[*] Removing sleep hook for fingerprint..."
rm -f /lib/systemd/system-sleep/fingerprint-resume.sh

echo "[*] Restoring PAM files from backups..."
. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
for svc in gdm-password gdm-fingerprint sddm lightdm kde kde-fingerprint cinnamon-screensaver xscreensaver xfce4-screensaver lightdm-greeter; do
    f="/etc/pam.d/$svc"
    if [ -f "$f.eldrid.bak" ]; then
        restore_backup "$f"
    elif [ -f "$f" ] && grep -q librust_fp_pam_module.so "$f" && [ "$svc" != gdm-fingerprint ]; then
        sed -i '/librust_fp_pam_module.so/d' "$f"
    fi
done

systemctl daemon-reload

echo "[+] Fingerprint bridge and custom sleep hooks removed."

