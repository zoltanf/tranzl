#!/usr/bin/env bash
# A fresh Wayland compositor and secrets service for each login.
set -euo pipefail
trap 'echo "Desktop check failed at line $LINENO (status $?)" >&2' ERR
[[ $EUID != 0 && $HOME == /home/tester && -e /mnt/candidate.pkg.tar.xz ]]
export XDG_SESSION_TYPE=wayland GDK_BACKEND=wayland TRANZL_TEST_AUTO_KEYRING=true
unset DISPLAY
cd "$XDG_RUNTIME_DIR"
if [[ $XDG_CURRENT_DESKTOP == Hyprland ]]; then
  export LIBSEAT_BACKEND=seatd LIBGL_ALWAYS_SOFTWARE=1 HYPRLAND_NO_SD_VARS=1 HYPRLAND_NO_SD_TARGET=1
  printf '%s\n' '-- Isolated desktop without autostart programs' > hyprland.lua
  Hyprland -c "$PWD/hyprland.lua" > desktop.log 2>&1 &
  compositor=$!
  for _ in {1..150}; do
    sockets=(hypr/*/.socket.sock)
    if [[ -S ${sockets[0]} && -f ${sockets[0]%/*}/hyprland.lock ]]; then break; fi
    kill -0 "$compositor" 2>/dev/null || break
    sleep 0.1
  done
  [[ -S ${sockets[0]} && -f ${sockets[0]%/*}/hyprland.lock ]] || { tail -n 100 desktop.log /var/tmp/seatd.log; exit 1; }
  HYPRLAND_INSTANCE_SIGNATURE=$(hyprctl -j instances | jq -er '.[0].instance')
  export HYPRLAND_INSTANCE_SIGNATURE
  WAYLAND_DISPLAY=$(hyprctl -j instances | jq -er '.[0].wl_socket')
  export WAYLAND_DISPLAY
  hyprctl -j monitors | jq -e '.[] | select(.disabled == false) | {name,width,height,scale}'
  focused_pid() {
    hyprctl -j activewindow | jq -r 'select(.class == "tranzl" and .xwayland == false and .mapped) | .pid'
  }
else
  export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
  printf 'xwayland disable\noutput * resolution 1600x1000\n' > sway.conf
  sway -c "$PWD/sway.conf" > desktop.log 2>&1 &
  compositor=$!
  for _ in {1..100}; do
    sockets=(wayland-[0-9]*)
    ipc=(sway-ipc.*.sock)
    if [[ -S ${sockets[0]} && -S ${ipc[0]} ]]; then break; fi
    sleep 0.1
  done
  [[ -S ${sockets[0]} && -S ${ipc[0]} ]] || { cat desktop.log; exit 1; }
  export WAYLAND_DISPLAY="${sockets[0]}" SWAYSOCK="$PWD/${ipc[0]}"
  swaymsg -rt get_outputs | jq -e '.[] | select(.active) | {name,rect,scale}'
  focused_pid() {
    swaymsg -rt get_tree | jq -r '.. | objects | select(.focused and .shell == "xdg_shell" and .app_id == "tranzl") | .pid'
  }
fi
trap 'kill "$compositor" 2>/dev/null || true; wait "$compositor" || true' EXIT
printf %s 'disposable-session' | gnome-keyring-daemon --unlock --components=secrets
gnome-keyring-daemon --start --components=secrets

if [[ $1 == appimage ]]; then
  export TRANZL_EXECUTABLE="$HOME/Tranzl.AppImage"
else
  export TRANZL_EXECUTABLE=/usr/bin/tranzl
fi
test -x "$TRANZL_EXECUTABLE"
if [[ $1 == seed || $1 == appimage ]]; then
  # Start each distribution without Electron command-line overrides.
  launch=(gtk-launch tranzl)
  if [[ $1 == appimage ]]; then launch=("$TRANZL_EXECUTABLE"); fi
  TRANZL_TEST_PROFILE="$(mktemp -d /var/tmp/tranzl-smoke-XXXXXXXX)" "${launch[@]}" &
  launcher=$!
  pid=
  for _ in {1..120}; do
    pid=$(focused_pid)
    if [[ -n $pid && $(readlink "/proc/$pid/exe") == */tranzl ]]; then break; fi
    sleep 0.25
  done
  if [[ $XDG_CURRENT_DESKTOP == Hyprland ]]; then
    hyprctl -j clients | jq '.[] | {pid,class,xwayland,mapped,size}'
  else
    swaymsg -rt get_tree | jq '.. | objects | select(.pid) | {pid,app_id,shell,focused,rect}'
  fi
  exe=$(readlink "/proc/$pid/exe")
  if [[ $1 == appimage ]]; then
    [[ $exe == */tranzl ]]
    findmnt -rn -T "$exe" -o FSTYPE,TARGET | grep '^fuse'
    mount_dir=$(findmnt -rn -T "$exe" -o TARGET)
  else
    test "$exe" = /opt/Tranzl/tranzl
  fi
  if [[ $XDG_CURRENT_DESKTOP == Hyprland ]]; then
    kill -TERM "$pid"
  else
    swaymsg "[pid=$pid] kill"
  fi
  wait "$launcher"
  for _ in {1..100}; do
    [[ -d /proc/$pid ]] || break
    sleep 0.1
  done
  [[ ! -d /proc/$pid ]]
  if [[ $1 == appimage ]]; then
    # The FUSE helper unmounts asynchronously after the last client exits.
    for _ in {1..100}; do
      if ! mountpoint -q "$mount_dir" && [[ ! -e $exe ]]; then
        echo 'AppImage mount released'
        exit 0
      fi
      sleep 0.1
    done
    echo "AppImage mount still present at $mount_dir" >&2
    exit 1
  fi
  # Seed only this disposable compositor's clipboard with a known 512 x 512 PNG.
  wl-copy --type image/png < /mnt/clipboard.png
  export TRANZL_SMOKE_CLIPBOARD=true
else
  [[ $1 == read && $(ip -j link | jq -r '.[].ifname') == lo ]]
  ip -brief link
  TRANZL_UPGRADE_STEP=locked node --test /mnt/tests/app-smoke.cjs
  # With no usable session bus, auto-selected libsecret must also fail closed.
  DBUS_SESSION_BUS_ADDRESS="unix:path=$PWD/no-bus" TRANZL_TEST_NO_BUS=true \
    TRANZL_UPGRADE_STEP=locked node --test /mnt/tests/app-smoke.cjs
fi
TRANZL_SMOKE_MEDIA="$TRANZL_UPGRADE_INFERENCE" TRANZL_UPGRADE_STEP="$1" node --test /mnt/tests/app-smoke.cjs
