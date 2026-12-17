#!/usr/bin/env bash
# common.sh - shared helpers: distro family, package manager, bootloader, display manager, desktop.
# Source with:  . "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

# ---- Distro family: fedora | debian (Ubuntu, Mint, Pop...) | arch (CachyOS, Manjaro...) | unknown
detect_distro() {
    local id="" like=""
    if [ -r /etc/os-release ]; then
        id=$(. /etc/os-release; echo "${ID:-}")
        like=$(. /etc/os-release; echo "${ID_LIKE:-}")
    fi
    case " $id $like " in
        *" fedora "*|*" rhel "*|*" centos "*) DISTRO_FAMILY=fedora ;;
        *" debian "*|*" ubuntu "*)            DISTRO_FAMILY=debian ;;
        *" arch "*|*" archlinux "*)           DISTRO_FAMILY=arch ;;
        *)                                    DISTRO_FAMILY=unknown ;;
    esac
    DISTRO_ID="$id"
}
detect_distro

# ---- Display manager: gdm | sddm | lightdm | other
detect_dm() {
    local dm=""
    dm=$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null)" .service 2>/dev/null)
    case "$dm" in
        gdm*) DM=gdm ;;
        sddm*) DM=sddm ;;
        lightdm*) DM=lightdm ;;
        *) DM="${dm:-other}" ;;
    esac
}
detect_dm

# ---- Desktop environment of the invoking session (gnome | kde | cinnamon | xfce | other)
detect_de() {
    local d s
    d=$(echo "${XDG_CURRENT_DESKTOP:-}" | tr 'A-Z' 'a-z')
    # sudo strips XDG_CURRENT_DESKTOP: ask logind for the active graphical session
    if [ -z "$d" ] && command -v loginctl >/dev/null 2>&1; then
        for s in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
            d=$(loginctl show-session "$s" -p Desktop --value 2>/dev/null | tr 'A-Z' 'a-z')
            [ -n "$d" ] && break
        done
    fi
    # Last resort: look at running desktop processes
    if [ -z "$d" ]; then
        if pgrep -x plasmashell >/dev/null 2>&1; then d=kde
        elif pgrep -x cinnamon >/dev/null 2>&1; then d=cinnamon
        elif pgrep -x gnome-shell >/dev/null 2>&1; then d=gnome
        elif pgrep -x xfce4-session >/dev/null 2>&1; then d=xfce
        fi
    fi
    case "$d" in
        *gnome*) DE=gnome ;;
        *kde*|*plasma*) DE=kde ;;
        *cinnamon*|*x-cinnamon*) DE=cinnamon ;;
        *xfce*) DE=xfce ;;
        *) DE=other ;;
    esac
}
detect_de

# ---- Packages. Usage: pkg_install <fedora-names> <debian-names> <arch-names>
pkg_install() {
    case "$DISTRO_FAMILY" in
        fedora) dnf install -y $1 ;;
        debian) DEBIAN_FRONTEND=noninteractive apt-get install -y $2 ;;
        arch)   pacman -S --needed --noconfirm $3 ;;
        *) echo "[!] Unsupported distro: install manually: $1 / $2 / $3"; return 1 ;;
    esac
}
pkg_try() { pkg_install "$@" >/dev/null 2>&1; }

# ---- GRUB regeneration across distros. Returns 1 if no GRUB found.
update_grub() {
    if command -v update-grub >/dev/null 2>&1; then update-grub
    elif command -v grub-mkconfig >/dev/null 2>&1; then
        grub-mkconfig -o /boot/grub/grub.cfg
    elif command -v grub2-mkconfig >/dev/null 2>&1; then
        grub2-mkconfig -o /boot/grub2/grub.cfg
    else
        return 1
    fi
}

# True when kernel params live in /etc/default/grub (false for systemd-boot, Limine, rEFInd, UKI)
uses_grub() {
    [ -f /etc/default/grub ] || return 1
    command -v update-grub >/dev/null 2>&1 || command -v grub-mkconfig >/dev/null 2>&1 || command -v grub2-mkconfig >/dev/null 2>&1
}

# ---- PAM helpers (always back up once; idempotent)
backup_once() { [ -f "$1" ] && [ ! -f "$1.eldrid.bak" ] && cp -a "$1" "$1.eldrid.bak"; return 0; }
restore_backup() { [ -f "$1.eldrid.bak" ] && mv -f "$1.eldrid.bak" "$1"; return 0; }
