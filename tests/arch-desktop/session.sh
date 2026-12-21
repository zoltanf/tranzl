#!/usr/bin/env bash
# A fresh Wayland compositor and secrets service for each login.
set -euo pipefail
[[ $EUID != 0 && $HOME == /home/tester && -e /mnt/candidate.pkg.tar.xz ]]
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=sway GDK_BACKEND=wayland
unset DISPLAY
cd "$XDG_RUNTIME_DIR"
printf 'xwayland disable\noutput * resolution 1600x1000\n' > sway.conf
sway -c "$PWD/sway.conf" > sway.log 2>&1 &
compositor=$!
trap 'kill "$compositor" 2>/dev/null || true' EXIT
for _ in {1..100}; do
  sockets=(wayland-[0-9]*)
  ipc=(sway-ipc.*.sock)
  if [[ -S ${sockets[0]} && -S ${ipc[0]} ]]; then break; fi
  sleep 0.1
done
[[ -S ${sockets[0]} && -S ${ipc[0]} ]] || { cat sway.log; exit 1; }
export WAYLAND_DISPLAY="${sockets[0]}" SWAYSOCK="$PWD/${ipc[0]}"
swaymsg -rt get_outputs | jq -e '.[] | select(.active) | {name,rect,scale}'
printf %s 'disposable-session' | gnome-keyring-daemon --unlock --components=secrets
gnome-keyring-daemon --start --components=secrets

export TRANZL_EXECUTABLE=/usr/bin/tranzl
test -x "$TRANZL_EXECUTABLE"
if [[ $1 == seed ]]; then
  # Exercise the actual desktop entry without any Electron command-line overrides.
  TRANZL_TEST_PROFILE="$(mktemp -d /var/tmp/tranzl-smoke-XXXXXXXX)" gtk-launch tranzl
  pid=
  for _ in {1..120}; do
    pid=$(swaymsg -rt get_tree | jq -r '.. | objects | select(.focused and .shell == "xdg_shell" and .app_id) | .pid')
    if [[ -n $pid && $(readlink "/proc/$pid/exe") == /opt/Tranzl/tranzl ]]; then break; fi
    sleep 0.25
  done
  swaymsg -rt get_tree | jq '.. | objects | select(.pid) | {pid,app_id,shell,focused,rect}'
  test "$(readlink "/proc/$pid/exe")" = /opt/Tranzl/tranzl
  swaymsg "[pid=$pid] kill"
  for _ in {1..100}; do
    [[ -d /proc/$pid ]] || break
    sleep 0.1
  done
  [[ ! -d /proc/$pid ]]
else
  [[ $1 == read && $(ip -j link | jq -r '.[].ifname') == lo ]]
  ip -brief link
  TRANZL_UPGRADE_STEP=locked node --test /mnt/tests/app-smoke.cjs
fi
TRANZL_UPGRADE_STEP="$1" node --test /mnt/tests/app-smoke.cjs
