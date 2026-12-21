#!/usr/bin/env bash
# Run only inside a disposable Arch container with the two packages mounted read-only.
set -euo pipefail
[[ -f /.dockerenv && -e /etc/arch-release && ! -e /opt/Tranzl ]]
pacman -Syu --noconfirm --needed desktop-file-utils
old=(/candidates/*-rc.3-linux-x64.pkg.tar.xz)
new=(/candidates/*-rc.4-linux-x64.pkg.tar.xz)
desktop=/usr/share/applications/tranzl.desktop
check_package() {
  pacman -Q tranzl
  test "$(pacman -Q tranzl)" = 'tranzl 0.3.0rc4-1'
  test "$(vercmp 0.3.0-1 0.3.0rc4-1)" -gt 0
  runuser -u nobody -- test -x /usr/bin/tranzl
  test -x /usr/bin/tranzl
  test "$(readlink -f /usr/bin/tranzl)" = /opt/Tranzl/tranzl
  desktop-file-validate "$desktop"
  grep -Fx 'Exec=/opt/Tranzl/tranzl %U' "$desktop"
  find /usr/share/icons/hicolor -name tranzl.png | grep .
  ldd /opt/Tranzl/tranzl > /tmp/linked
  if grep 'not found' /tmp/linked; then exit 1; fi
}
remove_package() {
  pacman -R --noconfirm tranzl
  [[ ! -e /opt/Tranzl/tranzl && ! -L /usr/bin/tranzl && ! -e "$desktop" ]]
}
pacman -U --noconfirm "${new[0]}"
check_package
remove_package
pacman -U --noconfirm "${old[0]}"
pacman -U --noconfirm "${new[0]}"
check_package
remove_package
