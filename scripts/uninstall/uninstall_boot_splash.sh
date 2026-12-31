#!/usr/bin/env bash
# uninstall_boot_splash.sh
# Wrapper that removes the custom OEM Plymouth boot splash and restores the default theme.

set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$DIR/../install/install_boot_splash.sh" --uninstall "$@"
