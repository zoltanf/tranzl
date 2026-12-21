const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const { dirname, join } = require('node:path');
const { execFileSync } = require('node:child_process');
const { verifyLinux } = require('../scripts/verify-installers.cjs');

const source = name => fs.readFileSync(join(__dirname, '../build/linux', name), 'utf8');
function fixture(t) {
  const dir = fs.mkdtempSync(join(os.tmpdir(), 'tranzl package '));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  function put(file, content = '') {
    const target = join(dir, file);
    fs.mkdirSync(dirname(target), { recursive: true });
    fs.writeFileSync(target, content, { mode: 0o755 });
  }
  return { dir, put };
}

test('system packages require a case-correct desktop launcher and matching AppArmor installer', t => {
  const { dir, put } = fixture(t);
  put('usr/share/applications/tranzl.desktop', 'Exec=/opt/Tranzl/tranzl %U\n');
  put('opt/Tranzl/Tranzl');
  put('opt/Tranzl/chrome-sandbox');
  put('opt/Tranzl/resources/apparmor-profile', source('apparmor-tranzl'));
  put('DEBIAN/postinst', source('after-install.sh'));
  put('DEBIAN/postrm', source('after-remove.sh'));
  for (const format of ['deb', 'pacman']) assert.throws(() => verifyLinux(dir, format), /lowercase/);
  fs.unlinkSync(join(dir, 'opt/Tranzl/Tranzl'));
  put('opt/Tranzl/tranzl');
  if (process.platform !== 'win32') {
    fs.chmodSync(join(dir, 'opt/Tranzl'), 0o700);
    for (const format of ['deb', 'pacman']) assert.throws(() => verifyLinux(dir, format), /0755/);
    fs.chmodSync(join(dir, 'opt/Tranzl'), 0o755);
  }
  for (const format of ['deb', 'pacman']) verifyLinux(dir, format);
  put('DEBIAN/postinst', source('after-install.sh').replace('apparmor-profile', 'apparmor-tranzl'));
  assert.throws(() => verifyLinux(dir, 'deb'), /apparmor-profile/);
});

test('AppImage rejects both desktop and runtime sandbox bypasses', t => {
  const { dir, put } = fixture(t);
  put('tranzl');
  put('AppRun', source('AppRun'));
  put('tranzl.desktop', 'Exec=AppRun %U\n');
  verifyLinux(dir, 'AppImage');
  put('tranzl.desktop', 'Exec=AppRun --no-sandbox %U\n');
  assert.throws(() => verifyLinux(dir, 'AppImage'), /launcher/);
  put('tranzl.desktop', 'Exec=AppRun %U\n');
  put('AppRun', 'exec "$APPDIR/tranzl" --no-sandbox');
  assert.throws(() => verifyLinux(dir, 'AppImage'), /sandboxed launcher/);
});

test('AppRun launches the bundled binary from any directory and preserves arguments', { skip: process.platform === 'win32' }, t => {
  const { dir, put } = fixture(t);
  put('AppRun', source('AppRun'));
  put('tranzl', '#!/bin/sh\nprintf "%s\\n" "$@"\n');
  const args = ['--remote-debugging-port=1234', 'path with spaces', '*'];
  const output = execFileSync(join(dir, 'AppRun'), args, { encoding: 'utf8', cwd: os.tmpdir() });
  assert.equal(output, args.join('\n') + '\n');
});
