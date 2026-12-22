#!/usr/bin/env bash
# Cloud-init entry point. All system changes are confined to the ephemeral guest.
set -euo pipefail
[[ -e /etc/arch-release && $(systemd-detect-virt) == kvm && -f /mnt/candidate.pkg.tar.xz ]]
uname -a
df -h /
# Load the running kernel's module before pacman can replace it on disk.
modprobe fuse
desktop=$(cat /mnt/desktop)
case $desktop in
  sway) packages=(sway) ;;
  Hyprland)
    modprobe virtio_gpu
    packages=(hyprland seatd mesa)
    ;;
  *) exit 1 ;;
esac
pacman -Syu --noconfirm --noprogressbar --needed "${packages[@]}" gnome-keyring gtk3 ttf-dejavu nodejs jq iproute2 wl-clipboard
pacman -U --noconfirm --noprogressbar /mnt/candidate.pkg.tar.xz
pacman -Q tranzl "${packages[@]}" gnome-keyring
test "$(pacman -Q tranzl)" = 'tranzl 0.3.0rc4-1'
useradd -m tester
if [[ $desktop == Hyprland ]]; then
  # Let the test compositor acquire the virtual display without an interactive VT.
  usermod -aG video,render tester
  SEATD_VTBOUND=0 seatd -g video > /var/tmp/seatd.log 2>&1 &
fi
profile=$(runuser -u tester -- mktemp -d /var/tmp/tranzl-upgrade-XXXXXXXX)
run_session() {
  local runtime
  runtime=$(runuser -u tester -- mktemp -d /tmp/w-XXXXXXXX)
  local step=$1
  shift
  "$@" runuser -u tester -- env HOME=/home/tester XDG_RUNTIME_DIR="$runtime" TMPDIR=/var/tmp \
    TRANZL_UPGRADE_ROOT="$profile" TRANZL_UPGRADE_INFERENCE="$(cat /mnt/inference)" \
    XDG_CURRENT_DESKTOP="$desktop" dbus-run-session -- bash /mnt/session.sh "$step"
}

run_session seed
# Give the entire second login only loopback for the inference server and DevTools.
run_session read unshare --net bash -c 'ip link set lo up && exec "$@"' offline

pacman -R --noconfirm --noprogressbar tranzl
[[ ! -e /opt/Tranzl/tranzl && ! -L /usr/bin/tranzl && ! -e /usr/share/applications/tranzl.desktop ]]
test -s "$profile/Test profile ü/chats.enc"
test -s "$profile/Test profile ü/history.enc"

# Install FUSE only after the package test so it cannot hide a missing dependency.
pacman -S --noconfirm --noprogressbar --needed fuse2
install -m 755 -o tester /mnt/Tranzl.AppImage /home/tester/Tranzl.AppImage
run_session appimage
