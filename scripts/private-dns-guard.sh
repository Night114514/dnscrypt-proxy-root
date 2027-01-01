# SPDX-FileCopyrightText: 2026 Night114514
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Private DNS boot guard. While strict keeps Private DNS off, common.sh installs
# this file as /data/adb/service.d/dnscrypt-proxy-root-private-dns.sh and puts
# MODDIR, MODE and SPECIFIER (the setting to restore) in front of it.
#
# A disabled module is not started again, and root managers run uninstall.sh
# before Android's settings service is up. After a quick reboot nothing inside
# the module could turn Private DNS back on, so this copy lives outside of it.

# With its saved state in place, an enabled module restores the setting itself.
module_in_charge() {
  [ -f "$MODDIR/state/private-dns.state" ] \
    && [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ]
}

module_in_charge && exit 0
tries=0
until [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] \
  && current=$(settings get global private_dns_mode 2>/dev/null); do
  tries=$((tries + 1))
  [ "$tries" -lt 300 ] || exit 1 # Still installed, so the next boot tries again.
  sleep 2
done
module_in_charge && exit 0

# Any other value is a choice the user has made since.
if [ "$current" = off ]; then
  # The specifier goes first so hostname mode never uses a stale provider.
  case "$SPECIFIER" in
    null) settings delete global private_dns_specifier ;;
    *) settings put global private_dns_specifier "$SPECIFIER" ;;
  esac >/dev/null 2>&1 || exit 1
  case "$MODE" in
    null) settings delete global private_dns_mode ;;
    *) settings put global private_dns_mode "$MODE" ;;
  esac >/dev/null 2>&1 || exit 1
fi
rm -f "$MODDIR/state/private-dns.state" "$0"
