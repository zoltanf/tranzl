#!/usr/bin/env bash
# Only run in a disposable GitHub-hosted Ubuntu VM. Keep its system sandbox policy.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${TRANZL_RUNNER:-} == github-hosted && ! -e /opt/Tranzl ]]
old=("$RUNNER_TEMP"/candidates/*-rc.3-*.deb)
new=("$RUNNER_TEMP"/candidates/*-rc.4-*.deb)
desktop=/usr/share/applications/tranzl.desktop
profile=/etc/apparmor.d/tranzl
export TRANZL_EXECUTABLE=/opt/Tranzl/tranzl
TRANZL_UPGRADE_ROOT=$(mktemp -d /tmp/tranzl-upgrade-XXXXXXXX)
export TRANZL_UPGRADE_ROOT TMPDIR=/tmp
export HOME="$TRANZL_UPGRADE_ROOT/home" XDG_RUNTIME_DIR="$TRANZL_UPGRADE_ROOT/runtime"
mkdir -m 700 "$HOME" "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
printf %s 'disposable-session' | gnome-keyring-daemon --unlock --components=secrets
gnome-keyring-daemon --start --components=secrets
check_package() {
  test "$(dpkg-query -W -f='${Version}' tranzl)" = '0.3.0~rc.4'
  desktop-file-validate "$desktop"
  grep -Fx "Exec=$TRANZL_EXECUTABLE %U" "$desktop"
  find /usr/share/icons/hicolor -name tranzl.png | grep .
  cmp "$profile" /opt/Tranzl/resources/apparmor-profile
  sudo apparmor_parser --skip-kernel-load "$profile"
  if sudo aa-enabled; then
    sudo aa-status --json | node -e "if (!Object.hasOwn(JSON.parse(require('fs').readFileSync(0)).profiles, 'tranzl')) process.exit(1)"
  fi
  test "$(stat -c '%u:%a' /opt/Tranzl/chrome-sandbox)" = 0:4755
}
remove_package() {
  sudo dpkg --purge tranzl
  [[ ! -e "$TRANZL_EXECUTABLE" && ! -e "$desktop" && ! -e "$profile" ]]
}
sudo apt-get install -y --no-install-recommends "${new[0]}"
check_package
node --test tests/app-smoke.cjs
remove_package
sudo dpkg -i "${old[0]}"
# RC3 installs a private root directory. Allow access only to seed the old fixture.
sudo chmod 0755 /opt/Tranzl
TRANZL_UPGRADE_STEP=seed node --test tests/app-smoke.cjs
sudo chmod 0700 /opt/Tranzl
sudo dpkg -i "${new[0]}"
check_package
for mode in read locked read; do
  TRANZL_UPGRADE_STEP="$mode" node --test tests/app-smoke.cjs
done
remove_package
test -s "$TRANZL_UPGRADE_ROOT/Test profile ü/chats.enc"
test -s "$TRANZL_UPGRADE_ROOT/Test profile ü/history.enc"
