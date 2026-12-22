#!/usr/bin/env bash
# Hand the guest only the verified installer and test fixtures on a read-only CD.
set -euo pipefail
cd "${RUNNER_TEMP:?}"
mkdir -p seed/tests/{installed,arch-desktop,fixtures}
cp "$GITHUB_WORKSPACE/tests/arch-desktop/media.cjs" seed/tests/arch-desktop/
cp "$GITHUB_WORKSPACE"/tests/fixtures/speech.{wav,json} seed/tests/fixtures/
cp "$GITHUB_WORKSPACE"/tests/arch-desktop/{guest,session}.sh seed/
cp "$GITHUB_WORKSPACE/tests/app-smoke.cjs" seed/tests/
cp "$GITHUB_WORKSPACE/tests/installed/profile.cjs" seed/tests/installed/
cp "$GITHUB_WORKSPACE/build/icon.png" seed/clipboard.png
cp candidate/*-linux-x64.pkg.tar.xz seed/candidate.pkg.tar.xz
cp candidate/*-linux-x86_64.AppImage seed/Tranzl.AppImage
printf '%s\n' "$INFERENCE" > seed/inference
printf '%s\n' "$DESKTOP" > seed/desktop
printf 'instance-id: tranzl-arch\nlocal-hostname: tranzl-arch\n' > seed/meta-data
cat > seed/user-data <<'EOF'
#!/bin/bash
exec >/dev/ttyS0 2>&1
set -e
# Terminal programs can leave cursor escape sequences on the current line.
trap 'printf "\nTRANZL_ARCH_EXIT=%d\n" "$?"; systemctl poweroff --no-block' EXIT
echo TRANZL_ARCH_START
mount -o ro -L cidata /mnt
bash /mnt/guest.sh
EOF
genisoimage -quiet -V cidata -J -R -o seed.iso seed
qemu-img resize arch.qcow2 22G
cp /usr/share/OVMF/OVMF_VARS_4M.fd vars.fd

# No SSH, host mounts or port forwarding. Require an explicit success from cloud-init.
touch serial.log
tail -n +1 -f serial.log &
log_pid=$!
trap 'kill "$log_pid" 2>/dev/null || true' EXIT
timeout 32m qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 3 -m 12288 \
  -display none -vga virtio -serial file:serial.log -no-reboot -device virtio-rng-pci \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file=vars.fd \
  -drive if=virtio,format=qcow2,file=arch.qcow2 -cdrom seed.iso \
  -nic user,model=virtio-net-pci &
vm_pid=$!
for _ in {1..180}; do
  if grep -q TRANZL_ARCH_START serial.log; then break; fi
  kill -0 "$vm_pid"
  sleep 1
done
if ! grep -q TRANZL_ARCH_START serial.log; then
  echo 'Arch cloud-init did not start the test'
  kill "$vm_pid"
  exit 1
fi
wait "$vm_pid"
tr -d '\r' < serial.log | grep -Fx TRANZL_ARCH_EXIT=0
