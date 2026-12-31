#!/usr/bin/env bash
# optimize_battery.sh
# Power and battery optimizations for HP Chromebook x360 14c (Eldrid / Google Volteer)
# Overrides TuneD profiles in /etc/tuned/profiles/ to preserve GNOME power-profiles-daemon compatibility.
# Configures kernel sysctl, udev autosuspend rules, and GRUB parameters (S0ix s2idle, PCIe ASPM).

set -e

if [ "$EUID" -ne 0 ]; then
    echo "[!] Superuser privileges required."
    exec sudo bash "$0" "$@"
fi

. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

echo "=================================================================="
echo " BATTERY OPTIMIZATION SUITE - HP CHROMEBOOK x360 14c (ELDRID) "
echo " Distro: $DISTRO_FAMILY ($DISTRO_ID) | Desktop: $DE | DM: $DM"
echo "=================================================================="
echo ""

# TuneD profiles are used on Fedora/RHEL. Debian/Ubuntu/Mint/Arch use power-profiles-daemon instead.
HAS_TUNED=0
command -v tuned-adm >/dev/null 2>&1 && systemctl cat tuned.service >/dev/null 2>&1 && HAS_TUNED=1
if [ "$HAS_TUNED" = 0 ]; then
    echo "[i] TuneD not present: skipping TuneD profiles (power-profiles-daemon handles profiles on this system)."
fi

# Verify tuned-ppd service health before applying overrides
if [ "$HAS_TUNED" = 1 ] && ! systemctl is-active --quiet tuned-ppd.service; then
    echo "[*] tuned-ppd service inactive. Restoring default profile configuration..."
    if grep -q "eldrid" /etc/tuned/ppd.conf 2>/dev/null; then
        cat > /etc/tuned/ppd.conf << 'PPD'
[main]
default=balanced
battery_detection=true
sysfs_acpi_monitor=true

[profiles]
power-saver=powersave
balanced=balanced
performance=throughput-performance

[battery]
balanced=balanced-battery
PPD
        chmod 644 /etc/tuned/ppd.conf
        echo "      -> ppd.conf restored to defaults"
    fi
    systemctl restart tuned-ppd.service
    sleep 2
fi

# Step 1: Deploy optimized TuneD profiles to /etc/tuned/profiles/
if [ "$HAS_TUNED" = 1 ]; then
echo "[1/3] Deploying optimized TuneD profiles to /etc/tuned/profiles/..."
echo "      (Preserves standard profile names: balanced, powersave, etc.)"
echo ""

# --- balanced-battery: GNOME Balanced profile when running on battery ---
mkdir -p /etc/tuned/profiles/balanced-battery
cat > /etc/tuned/profiles/balanced-battery/tuned.conf << 'TUNED'
# Profile: balanced-battery override (HP Chromebook x360 14c Eldrid)
[main]
summary=Balanced (Eldrid) - Balanced performance and battery saving for HP Chromebook x360 14c
include=balanced

[cpu]
# Tiger Lake i3-1115G4: balance_power preference
energy_performance_preference=balance_power
boost=1

[video]
panel_power_savings=1

[audio]
timeout=10

[sysctl]
# Reduce dirty page writeback wakeups on battery
vm.dirty_writeback_centisecs=6000
TUNED
echo "      -> balanced-battery profile deployed"

# --- powersave: GNOME Power Saver profile ---
mkdir -p /etc/tuned/profiles/powersave
cat > /etc/tuned/profiles/powersave/tuned.conf << 'TUNED'
# Profile: powersave override (HP Chromebook x360 14c Eldrid)
[main]
summary=Power Saver (Eldrid) - Maximum battery life for HP Chromebook x360 14c
include=powersave

[cpu]
energy_performance_preference=power
boost=0

[acpi]
platform_profile=low-power|quiet

[eeepc_she]

[vm]

[audio]
timeout=10

[video]
radeon_powersave=dpm-battery, auto
panel_power_savings=3

[scsi_host]
alpm=min_power

[sysctl]
vm.dirty_writeback_centisecs=6000
TUNED
echo "      -> powersave profile deployed"
fi # HAS_TUNED

# Step 2: Global kernel and udev power optimizations
echo ""
echo "[2/3] Configuring udev autosuspend rules and GRUB parameters..."

# Deploy udev autosuspend rule for USB and safe PCI devices
# Excludes display controllers (0x03*, e.g. Intel i915) and NVMe controllers (0x0108*)
# to prevent Tiger Lake cold-boot / s2idle lid-resume freezes and display corruption.
mkdir -p /etc/udev/rules.d
cat > /etc/udev/rules.d/90-eldrid-battery-powersave.rules << 'UDEV'
# USB autosuspend (2s idle)
ACTION=="add", SUBSYSTEM=="usb", TEST=="power/control", ATTR{power/control}="auto"
ACTION=="add", SUBSYSTEM=="usb", TEST=="power/autosuspend_delay_ms", ATTR{power/autosuspend_delay_ms}="2000"

# PCIe runtime PM: skip display (i915) and NVMe controllers for s2idle stability
ACTION=="add", SUBSYSTEM=="pci", ATTR{class}!="0x03*", ATTR{class}!="0x0108*", TEST=="power/control", ATTR{power/control}="auto"
ACTION=="add", SUBSYSTEM=="pci", ATTR{class}=="0x03*", TEST=="power/control", ATTR{power/control}="on"
ACTION=="add", SUBSYSTEM=="pci", ATTR{class}=="0x0108*", TEST=="power/control", ATTR{power/control}="on"
UDEV
echo "      -> udev rule written: /etc/udev/rules.d/90-eldrid-battery-powersave.rules"

# Apply USB autosuspend to existing devices
USB_COUNT=0
for U in /sys/bus/usb/devices/*/power/control; do
    [ -f "$U" ] && echo "auto" > "$U" 2>/dev/null && USB_COUNT=$((USB_COUNT+1)) || true
done
echo "      -> USB autosuspend enabled on $USB_COUNT devices"

# Ensure display (i915) and NVMe PCI devices stay out of runtime D3/auto immediately
for D in /sys/bus/pci/devices/*; do
    [ -r "$D/class" ] && [ -w "$D/power/control" ] || continue
    CLS=$(cat "$D/class" 2>/dev/null)
    case "$CLS" in
        0x03*|0x0108*) echo "on" > "$D/power/control" 2>/dev/null || true ;;
    esac
done
echo "      -> PCI runtime PM set to 'on' for display (i915) and NVMe devices"

# Deploy zswap & virtual memory performance tuning (fast resume on 8GB RAM)
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-zswap-performance.conf << 'SYSCTL'
# Virtual memory tuning for zswap responsiveness on 8GB RAM
vm.swappiness = 20
vm.page-cluster = 0
vm.vfs_cache_pressure = 50
SYSCTL
chmod 644 /etc/sysctl.d/99-zswap-performance.conf
sysctl --system >/dev/null 2>&1 || sysctl -p /etc/sysctl.d/99-zswap-performance.conf 2>/dev/null || true
[ -w /sys/module/zswap/parameters/max_pool_percent ] && echo 40 > /sys/module/zswap/parameters/max_pool_percent 2>/dev/null || true
echo "      -> zswap & virtual memory tuned: /etc/sysctl.d/99-zswap-performance.conf"

# Kernel parameters: PCIe ASPM (powersave for Tiger Lake stability), S0ix s2idle, zswap pool 40%
# Note: nmi_watchdog=0 is removed/not set so hard lockups remain diagnosable.
GRUB_CONF=/etc/default/grub
PARAMS_ADD=""
GRUB_CHANGED=0
if ! uses_grub; then
    echo "      [!] GRUB not detected (systemd-boot / Limine / rEFInd?). Add these kernel params manually:"
    echo "          pcie_aspm.policy=powersave mem_sleep_default=s2idle"
    GRUB_CONF=/dev/null
fi
if grep -q "pcie_aspm.policy=powersupersave" "$GRUB_CONF" 2>/dev/null; then
    sed -i "s/pcie_aspm\.policy=powersupersave/pcie_aspm.policy=powersave/g" "$GRUB_CONF"
    GRUB_CHANGED=1
    echo "      -> GRUB: migrated pcie_aspm.policy from powersupersave to powersave"
elif ! grep -q "pcie_aspm.policy=" "$GRUB_CONF" 2>/dev/null; then
    PARAMS_ADD="$PARAMS_ADD pcie_aspm.policy=powersave"
fi

if grep -q "nmi_watchdog=0" "$GRUB_CONF" 2>/dev/null; then
    sed -i 's/ *nmi_watchdog=0//g' "$GRUB_CONF"
    GRUB_CHANGED=1
    echo "      -> GRUB: removed nmi_watchdog=0 (keeps hard-lockup detector enabled)"
fi

# S0ix Modern Standby (s2idle): Volteer lacks ACPI S3 sequencers (~1.9W leak). Native s2idle reduces draw to ~0.4W
if grep -q "mem_sleep_default=deep" "$GRUB_CONF" 2>/dev/null; then
    sed -i "s/mem_sleep_default=deep/mem_sleep_default=s2idle/g" "$GRUB_CONF"
    GRUB_CHANGED=1
    echo "      -> GRUB: migrated mem_sleep_default from deep to s2idle (native S0ix)"
elif ! grep -q "mem_sleep_default" "$GRUB_CONF" 2>/dev/null; then
    PARAMS_ADD="$PARAMS_ADD mem_sleep_default=s2idle"
fi

# Expand zswap pool to 40% in GRUB if present
if grep -q "zswap.max_pool_percent=" "$GRUB_CONF" 2>/dev/null && ! grep -q "zswap.max_pool_percent=40" "$GRUB_CONF" 2>/dev/null; then
    sed -i 's/zswap\.max_pool_percent=[0-9]\+/zswap.max_pool_percent=40/g' "$GRUB_CONF"
    GRUB_CHANGED=1
fi

if [ -n "$PARAMS_ADD" ] && [ -f "$GRUB_CONF" ] && [ "$GRUB_CONF" != /dev/null ]; then
    TRIM=$(echo "$PARAMS_ADD" | xargs)
    sed -i "s|GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 $TRIM\"|" "$GRUB_CONF"
    GRUB_CHANGED=1
fi

if [ "$GRUB_CHANGED" = 1 ] && [ -f "$GRUB_CONF" ] && [ "$GRUB_CONF" != /dev/null ]; then
    if update_grub >/dev/null 2>&1; then
        echo "      -> GRUB updated (effective on next boot)"
    else
        echo "      [!] GRUB: regenerate config manually (update-grub / grub-mkconfig / grub2-mkconfig)"
    fi
elif [ "$GRUB_CONF" = /dev/null ]; then
    :
else
    echo "      -> GRUB: parameters already present"
fi

# Apply s2idle to current session if supported
if [ -f /sys/power/mem_sleep ] && grep -q "s2idle" /sys/power/mem_sleep 2>/dev/null; then
    echo s2idle > /sys/power/mem_sleep 2>/dev/null || true
    echo "      -> Live sleep mode configured to s2idle"
fi

# Step 3: Reload TuneD daemon and guard legacy cros-power script if present
echo ""
echo "[3/3] Reloading TuneD daemon..."

# Legacy script /usr/local/lib/cros-power/set-power-profile.sh (if present from older installs)
# overwrites CPU EPP on AC plug/unplug, overriding GNOME/KDE (tuned-ppd) profiles.
LEGACY_PP=/usr/local/lib/cros-power/set-power-profile.sh
if [ -f "$LEGACY_PP" ] && ! grep -q "tuned-ppd.service" "$LEGACY_PP" 2>/dev/null; then
    sed -i '/^set_epp() {/a\    # Respect GNOME/KDE (tuned-ppd) when active; only set EPP directly as fallback\n    systemctl is-active --quiet tuned-ppd.service 2>/dev/null && return 0' "$LEGACY_PP"
    echo "      -> Legacy $LEGACY_PP patched to respect tuned-ppd"
fi

# Warn if powertop.service is enabled (powertop --auto-tune overrides our udev PCI exclusions & nmi_watchdog)
if systemctl is-enabled --quiet powertop.service 2>/dev/null; then
    echo "      [!] WARNING: powertop.service is enabled!"
    echo "          powertop --auto-tune forces runtime PM 'auto' on ALL PCI devices (including i915 & NVMe)"
    echo "          and can cause cold-boot / s2idle freezes. Disable with:"
    echo "          sudo systemctl disable --now powertop.service && sudo systemctl mask powertop.service"
fi

udevadm control --reload-rules 2>/dev/null || true
[ "$HAS_TUNED" = 1 ] && { systemctl reload tuned.service 2>/dev/null || systemctl restart tuned.service 2>/dev/null || true; }
sleep 1

echo ""
echo ""
echo "=================================================================="
echo " CONFIGURATION COMPLETE"
echo "=================================================================="
echo ""
echo "ACTIVE STATUS:"
if [ "$HAS_TUNED" = 1 ]; then
    tuned-adm active 2>/dev/null || true
    systemctl is-active --quiet tuned-ppd.service && echo "tuned-ppd: ACTIVE (desktop integration functional)" || echo "tuned-ppd: INACTIVE"
fi
echo ""
echo "GLOBAL PM SETTINGS:"
echo "  USB autosuspend: 2s (udev)"
echo "  PCIe runtime PM: auto (excludes i915 display and NVMe)"
echo "  PCIe ASPM: powersave (GRUB)"
echo "  Sleep Mode: s2idle S0ix (GRUB & live)"
echo ""
echo "BATTERY CHARGE LIMIT (optional module, install via: ./setup.sh --charge-limit):"
echo "  Set limit: echo 80 | sudo tee /etc/eldrid/charge_limit && sudo systemctl restart eldrid-charge-limit"
echo "  Without that file, the GNOME/UPower toggle is followed (default 100%)."
echo "=================================================================="
