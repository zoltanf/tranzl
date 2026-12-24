// Inspect the archives users download. Never install anything or run package hooks.
// Pass a different dist directory as the first argument for isolated local builds.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const { join, resolve } = require('node:path');
const { execFileSync } = require('node:child_process');
const { version } = require('../package.json');
const read = file => fs.readFileSync(file, 'utf8');
const linux = join(__dirname, '../build/linux');

function verifyLinux(dir, format) {
  const image = format === 'AppImage';
  const base = image ? dir : join(dir, 'opt/Tranzl');
  // Check spelling explicitly so fixtures can also catch case errors on macOS.
  assert.ok(fs.readdirSync(base).includes('tranzl'), `${format}: missing lowercase tranzl executable`);
  fs.accessSync(join(base, 'tranzl'), fs.constants.X_OK);
  const desktop = read(join(dir, image ? 'tranzl.desktop' : 'usr/share/applications/tranzl.desktop'));
  const command = image ? 'AppRun' : '/opt/Tranzl/tranzl';
  assert.deepEqual(desktop.match(/^Exec=.*$/gm), [`Exec=${command} %U`], `${format}: unexpected launcher`);
  if (image) {
    fs.accessSync(join(dir, 'AppRun'), fs.constants.X_OK);
    const launcher = read(join(dir, 'AppRun'));
    assert.equal(launcher, read(join(linux, 'AppRun')), 'AppImage must contain our sandboxed launcher');
    assert.doesNotMatch(launcher, /--no-sandbox/);
  } else {
    if (process.platform !== 'win32') {
      assert.equal(fs.statSync(base).mode & 0o777, 0o755, `${format}: /opt/Tranzl must be 0755 for desktop users`);
    }
    fs.accessSync(join(base, 'chrome-sandbox'), fs.constants.X_OK);
    const profile = read(join(base, 'resources/apparmor-profile'));
    assert.equal(profile, read(join(linux, 'apparmor-tranzl')));
    assert.ok(profile.includes('profile tranzl /opt/Tranzl/tranzl ') && profile.includes('userns,'));
    if (format === 'deb') {
      const install = read(join(dir, 'DEBIAN/postinst'));
      assert.ok(install.includes('install -m 0644 /opt/Tranzl/resources/apparmor-profile /etc/apparmor.d/tranzl'),
        'Debian postinst must install the bundled apparmor-profile');
      assert.ok(read(join(dir, 'DEBIAN/postrm')).includes('/etc/apparmor.d/tranzl'));
    }
  }
  return base;
}

// Packager edits Tranzl.exe before Builder creates the NSIS and ZIP archives.
// Check the actual resource group in both copies, including the small taskbar sizes.
function verifyWindowsExecutable(bytes) {
  const { Data, NtExecutable, NtExecutableResource, Resource } = require('resedit');
  const exe = NtExecutable.from(bytes, { ignoreCert: true });
  assert.equal(exe.newHeader.fileHeader.machine, 0x8664, 'Expected a Windows x64 executable');
  const { entries } = NtExecutableResource.from(exe);
  const groups = Resource.IconGroupEntry.fromEntries(entries);
  assert.equal(groups.length, 1, 'Expected one Windows application icon group');
  const actual = groups[0].getIconItemsFromEntries(entries);
  const source = Data.IconFile.from(fs.readFileSync(join(__dirname, '../build/icon.ico')));
  for (const { data } of source.icons) {
    assert.ok(actual.some(item => item.isRaw() && Buffer.from(item.bin).equals(Buffer.from(data.bin))),
      `Missing Tranzl icon at ${data.width}px`);
  }
}

function verify(dist, tmp) {
  const out = join(dist, 'installers');
  const prefix = join(out, `Tranzl-${version}-`);
  const run = (cmd, args) => execFileSync(cmd, args, { cwd: tmp, stdio: ['ignore', 'ignore', 'inherit'] });
  function checkApp(base, executable) {
    fs.accessSync(join(base, executable), fs.constants.X_OK);
    const app = join(base, process.platform === 'darwin' ? 'Resources/app' : 'resources/app');
    assert.equal(JSON.parse(read(join(app, 'package.json'))).version, version, 'Stale package');
    fs.accessSync(join(app, 'src/main.js'));
  }
  if (process.platform === 'darwin') {
    run('ditto', ['-x', '-k', prefix + 'arm64.zip', tmp]);
    run('codesign', ['--verify', '--deep', '--strict', join(tmp, 'Tranzl.app')]);
    checkApp(join(tmp, 'Tranzl.app/Contents'), 'MacOS/Tranzl');
  } else if (process.platform === 'win32') {
    const extract = (file, dest) => run('7z', ['x', '-y', file, '-o' + dest]);
    extract(prefix + 'win-x64.zip', 'zip');
    extract(prefix + 'win-x64.exe', 'nsis');
    extract(join(tmp, 'nsis/$PLUGINSDIR/app-64.7z'), 'installer');
    for (const dir of ['zip', 'installer']) {
      checkApp(join(tmp, dir), 'Tranzl.exe');
      verifyWindowsExecutable(fs.readFileSync(join(tmp, dir, 'Tranzl.exe')));
    }
  } else if (process.platform === 'linux') {
    const arm = process.arch === 'arm64';
    const deb = prefix + (arm ? 'linux-arm64.deb' : 'linux-amd64.deb');
    const archPrefix = `Tranzl-${version}-linux-${arm ? 'aarch64' : 'x64'}.pkg.tar.`;
    const arch = fs.readdirSync(out).filter(f => f.startsWith(archPrefix) && /\.(xz|zst|gz)$/.test(f));
    assert.equal(arch.length, 1, 'Expected exactly one native Arch package');
    run('dpkg-deb', ['-R', deb, 'deb']);
    fs.mkdirSync(join(tmp, 'pacman'));
    run('bsdtar', ['-xf', join(out, arch[0]), '-C', 'pacman']);
    // Native extraction uses the AppImage runtime without requiring a FUSE mount.
    run(prefix + (arm ? 'linux-arm64.AppImage' : 'linux-x86_64.AppImage'), ['--appimage-extract']);
    for (const format of ['deb', 'pacman', 'AppImage']) {
      const dir = join(tmp, format === 'AppImage' ? 'squashfs-root' : format);
      const base = verifyLinux(dir, format);
      checkApp(base, 'tranzl');
      if (process.env.TRANZL_SMOKE_INSTALLERS === '1') {
        const exe = join(base, format === 'AppImage' ? 'AppRun' : 'tranzl');
        execFileSync(process.execPath, ['--test', join(__dirname, '../tests/app-smoke.cjs')], {
          stdio: 'inherit', env: { ...process.env, TRANZL_EXECUTABLE: exe },
        });
      }
    }
  } else throw new Error('Unsupported installer platform');
  console.log(`Verified ${version} ${process.platform}-${process.arch} installers`);
}

if (require.main === module) {
  const tmp = fs.mkdtempSync(join(os.tmpdir(), 'tranzl-installers-'));
  try { verify(resolve(process.argv[2] || 'dist'), tmp); }
  finally { fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 }); }
}
module.exports = { verifyLinux, verifyWindowsExecutable };
