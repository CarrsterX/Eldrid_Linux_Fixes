#!/usr/bin/env bash
# install_boot_splash.sh
# Installs a custom OEM-style Plymouth boot splash using the native `two-step` module.
# Shows BOTH:
#   - Your custom OEM logo centered in the upper-middle (baked into background-tile.png)
#   - The distribution's own spinner & bottom watermark logo (symlinked from `spinner`)
#
# Compatible with Red Hat/Fedora-based (dracut) and Debian/Ubuntu-based (update-initramfs) distros.
# Does NOT ship any copyrighted logo assets. Pass your own SVG/PNG via --logo.
#
# Usage:
#   sudo ./scripts/install/install_boot_splash.sh
#   sudo ./scripts/install/install_boot_splash.sh --logo /path/to/logo.svg [--height 180] [--theme-name hp-logo]
#   sudo ./scripts/install/install_boot_splash.sh --uninstall [--theme-name hp-logo]

set -e

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
. "$SCRIPT_DIR/../lib/common.sh"

LOGO_PATH=""
LOGO_HEIGHT=""
DEFAULT_HEIGHT=180
THEME_NAME="hp-logo"
UNINSTALL=0

usage() {
    cat <<EOF
Usage: sudo $0 [options]

Options:
  --logo <file>        Path to your OEM logo file (.png or .svg).
                       If omitted in interactive mode, you will be prompted.
  --height <px>        Logo height in pixels (default: 180).
                       If omitted in interactive mode, you will be prompted.
  --theme-name <name>  Plymouth theme directory/name (default: hp-logo).
  --uninstall          Remove the custom theme and restore the default splash.
  -h, --help           Show this help message.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --logo)       LOGO_PATH="$2"; shift 2 ;;
        --height)     LOGO_HEIGHT="$2"; shift 2 ;;
        --theme-name) THEME_NAME="$2"; shift 2 ;;
        --uninstall)  UNINSTALL=1; shift ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "[!] Unknown option: $1"; usage; exit 1 ;;
    esac
done

if [ "$EUID" -ne 0 ]; then
    echo "[!] Superuser privileges required."
    exec sudo bash "$0" "$@"
fi

THEME_DIR="/usr/share/plymouth/themes/${THEME_NAME}"
SPINNER_DIR="/usr/share/plymouth/themes/spinner"

rebuild_initramfs() {
    case "$DISTRO_FAMILY" in
        fedora)
            echo "[*] Regenerating initramfs (dracut)..."
            dracut -f
            ;;
        debian)
            echo "[*] Regenerating initramfs (update-initramfs)..."
            update-initramfs -u
            ;;
        arch)
            if command -v mkinitcpio >/dev/null 2>&1; then
                echo "[*] Regenerating initramfs (mkinitcpio)..."
                mkinitcpio -P
            elif command -v dracut >/dev/null 2>&1; then
                dracut -f
            fi
            ;;
        *)
            echo "[!] Unknown distro family ($DISTRO_FAMILY): please regenerate initramfs manually."
            ;;
    esac
}

set_plymouth_theme() {
    local target="$1"
    local plymouth_file="/usr/share/plymouth/themes/${target}/${target}.plymouth"

    if command -v plymouth-set-default-theme >/dev/null 2>&1; then
        plymouth-set-default-theme -R "$target"
        return 0
    fi

    if [ "$DISTRO_FAMILY" = "debian" ] && command -v update-alternatives >/dev/null 2>&1; then
        if [ -f "$plymouth_file" ]; then
            update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth "$plymouth_file" 200
            update-alternatives --set default.plymouth "$plymouth_file"
        fi
        rebuild_initramfs
        return 0
    fi

    echo "[!] Could not find plymouth-set-default-theme or update-alternatives."
    return 1
}

# ---- Uninstall mode
if [ "$UNINSTALL" = 1 ]; then
    echo "[*] Removing Plymouth theme '$THEME_NAME'..."
    FALLBACK="bgrt"
    [ -d /usr/share/plymouth/themes/bgrt ] || FALLBACK="spinner"

    if [ "$DISTRO_FAMILY" = "debian" ] && command -v update-alternatives >/dev/null 2>&1; then
        update-alternatives --remove default.plymouth "${THEME_DIR}/${THEME_NAME}.plymouth" 2>/dev/null || true
    fi

    rm -rf "$THEME_DIR"
    if [ -d "/usr/share/plymouth/themes/${FALLBACK}" ]; then
        set_plymouth_theme "$FALLBACK"
        echo "[+] Restored default Plymouth theme: $FALLBACK"
    else
        rebuild_initramfs
    fi
    exit 0
fi

# ---- Detect native eDP panel resolution (fallback: 1920x1080)
RES=""
for m in /sys/class/drm/card*-eDP-*/modes; do
    if [ -r "$m" ]; then
        RES=$(head -n 1 "$m" 2>/dev/null | grep -E '^[0-9]+x[0-9]+$' || true)
        [ -n "$RES" ] && break
    fi
done
[ -z "$RES" ] && RES="1920x1080"
SCR_W="${RES%x*}"
SCR_H="${RES#*x}"

# ---- Ask user for logo path if not passed via --logo
if [ -z "$LOGO_PATH" ]; then
    if [ -t 0 ]; then
        echo ""
        read -r -p "Enter path to your OEM logo (.png or .svg): " LOGO_PATH
    else
        echo "[!] No logo file specified. Pass your own PNG or SVG with:"
        echo "    sudo $0 --logo /path/to/logo.svg"
        exit 1
    fi
fi

# Strip surrounding quotes if the user pasted a quoted path and expand leading ~
LOGO_PATH="${LOGO_PATH#\"}"
LOGO_PATH="${LOGO_PATH%\"}"
LOGO_PATH="${LOGO_PATH#\'}"
LOGO_PATH="${LOGO_PATH%\'}"
case "$LOGO_PATH" in
    "~/"*)
        TARGET_HOME="$HOME"
        [ -n "${SUDO_USER:-}" ] && TARGET_HOME=$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || echo "$HOME")
        LOGO_PATH="${TARGET_HOME}/${LOGO_PATH#\~/}"
        ;;
esac

echo "=================================================================="
echo " CUSTOM PLYMOUTH BOOT SPLASH (OEM + DISTRO LOGO) "
echo " Distro: $DISTRO_FAMILY ($DISTRO_ID) | Theme: $THEME_NAME"
echo " Logo:   $LOGO_PATH | Screen: ${SCR_W}x${SCR_H}"
echo "=================================================================="

# ---- Ensure Python 3, ImageMagick and Plymouth spinner theme are installed
if ! command -v python3 >/dev/null 2>&1; then
    echo "[*] Installing python3..."
    pkg_install "python3" "python3" "python"
fi

if ! command -v magick >/dev/null 2>&1 && ! command -v convert >/dev/null 2>&1; then
    echo "[*] Installing ImageMagick..."
    pkg_install "ImageMagick" "imagemagick" "imagemagick"
fi

if [ ! -d "$SPINNER_DIR" ]; then
    echo "[*] Installing Plymouth spinner theme..."
    pkg_install "plymouth-theme-spinner" "plymouth-themes" "plymouth"
fi

if [ ! -d "$SPINNER_DIR" ]; then
    echo "[!] Expected spinner theme directory not found: $SPINNER_DIR"
    exit 1
fi

# ---- Build theme directory
mkdir -p "$THEME_DIR"

# Validate, auto-size (with upscale warning for small PNGs), and render background-tile.png
PY_ARGS=(--logo "$LOGO_PATH" --output "${THEME_DIR}/background-tile.png" --width "$SCR_W" --height "$SCR_H")
[ -n "$LOGO_HEIGHT" ] && PY_ARGS+=(--logo-height "$LOGO_HEIGHT")
python3 "$SCRIPT_DIR/prepare_boot_splash.py" "${PY_ARGS[@]}"

# Symlink all spinner assets INCLUDING watermark.png (preserves the distro logo at the bottom)
rm -f "${THEME_DIR}"/*.png.tmp 2>/dev/null || true
for f in "$SPINNER_DIR"/*.png; do
    [ -e "$f" ] || continue
    base=$(basename "$f")
    [ "$base" = "background-tile.png" ] && continue
    ln -sf "$f" "${THEME_DIR}/${base}"
done

# Write two-step Plymouth theme descriptor
cat > "${THEME_DIR}/${THEME_NAME}.plymouth" <<EOF
[Plymouth Theme]
Name=${THEME_NAME}
Description=Custom OEM logo (background) with distro spinner and bottom watermark
ModuleName=two-step

[two-step]
Font=Cantarell 12
TitleFont=Cantarell Light 30
ImageDir=${THEME_DIR}
DialogHorizontalAlignment=.5
DialogVerticalAlignment=.382
TitleHorizontalAlignment=.5
TitleVerticalAlignment=.382
HorizontalAlignment=.5
VerticalAlignment=.7
WatermarkHorizontalAlignment=.5
WatermarkVerticalAlignment=.96
Transition=none
TransitionDuration=0.0
BackgroundStartColor=0x000000
BackgroundEndColor=0x000000
ProgressBarBackgroundColor=0x606060
ProgressBarForegroundColor=0xffffff
DialogClearsFirmwareBackground=true
MessageBelowAnimation=true

[boot-up]
UseEndAnimation=false
UseFirmwareBackground=false

[shutdown]
UseEndAnimation=false
UseFirmwareBackground=false

[reboot]
UseEndAnimation=false
UseFirmwareBackground=false

[updates]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Installing Updates...
SubTitle=Do not turn off your computer

[system-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading System...
SubTitle=Do not turn off your computer

[firmware-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading Firmware...
SubTitle=Do not turn off your computer

[system-reset]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Resetting System...
SubTitle=Do not turn off your computer
EOF
chmod 644 "${THEME_DIR}/${THEME_NAME}.plymouth"

# ---- Activate theme and rebuild initramfs
echo "[*] Activating Plymouth theme '${THEME_NAME}'..."
set_plymouth_theme "$THEME_NAME"

echo ""
echo "[+] Done! Reboot to see your OEM logo + spinner + distro logo."
echo "    To revert later: sudo $0 --uninstall --theme-name ${THEME_NAME}"
