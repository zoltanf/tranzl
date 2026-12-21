#!/bin/sh
set -e
# dpkg also runs the old postrm during an upgrade. Keep the active profile in place.
case "$1" in remove|purge) ;; *) exit 0 ;; esac
if [ -f /etc/apparmor.d/tranzl ]; then
  if command -v apparmor_parser >/dev/null 2>&1 && [ -d /sys/kernel/security/apparmor ]; then apparmor_parser -R /etc/apparmor.d/tranzl || true; fi
  rm -f /etc/apparmor.d/tranzl
fi
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database /usr/share/applications || true; fi
