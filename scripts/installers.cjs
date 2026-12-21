// Builds installers for the host OS from the already packaged, tested app directory
// (dist/Tranzl-<platform>-<arch>, from scripts/pack.cjs). Builds only; never publishes.
// Usage: node scripts/installers.cjs [--arch=x64|arm64]
const path = require('node:path');
const fs = require('node:fs');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const arch = (process.argv.find(arg => arg.startsWith('--arch=')) || `--arch=${process.arch}`).split('=')[1];
const prepackaged = path.join(root, 'dist', `Tranzl-${process.platform}-${arch}`);
if (!fs.existsSync(prepackaged)) throw new Error(`Package first (npm run pack): ${prepackaged} is missing`);
if (arch !== process.arch || !['x64', 'arm64'].includes(arch)) throw new Error('Build each installer on its native architecture.');
const env = { ...process.env, CSC_IDENTITY_AUTO_DISCOVERY: 'false', WIN_CSC_LINK: '', CSC_LINK: '' };
function build(dir, ...targets) {
  // Arch compares 0.3.0_rc.3 *above* 0.3.0. Use its pre-release form (0.3.0rc4).
  const version = require('../package.json').version;
  const config = ['--config.extends=' + path.join(root, 'electron-builder.yml')];
  if (targets.includes('pacman')) {
    config.push('--config.pacman.fpm=--after-upgrade', '--config.pacman.fpm=build/linux/after-upgrade.sh');
    if (/-rc\.\d+$/.test(version)) {
      config.push('--config.pacman.fpm=--version', '--config.pacman.fpm=' + version.replace('-rc.', 'rc'));
    }
  }
  execFileSync(process.execPath, [require.resolve('electron-builder/cli.js'), '--prepackaged', dir,
    ...targets, `--${arch}`, '--publish', 'never', ...config],
    { stdio: 'inherit', cwd: root, env });
}

if (process.platform === 'win32') {
  build(prepackaged, '--win', 'nsis', 'zip');
} else if (process.platform === 'linux') {
  fs.accessSync(path.join(prepackaged, 'tranzl'), fs.constants.X_OK);
  // Packager's temporary directory is private (0700). FPM preserves that mode
  // under /opt, where the owner is root rather than the desktop user.
  fs.chmodSync(prepackaged, 0o755);
  // Builder writes a fallback AppRun, then overlays the prepackaged tree. Supply our
  // launcher only to AppImage, without changing the app used by the system packages.
  const stage = fs.mkdtempSync(path.join(root, 'dist', 'appimage-'));
  try {
    fs.cpSync(prepackaged, stage, { recursive: true, verbatimSymlinks: true });
    fs.copyFileSync(path.join(root, 'build/linux/AppRun'), path.join(stage, 'AppRun'));
    build(stage, '--linux', 'AppImage');
  } finally { fs.rmSync(stage, { recursive: true, force: true }); }
  build(prepackaged, '--linux', 'deb', 'pacman');
} else {
  throw new Error('Use the release workflow for the macOS ZIP.');
}
const out = path.join(root, 'dist', 'installers');
// electron-builder names Arch packages ".pacman"; give them the extension pacman users expect, by actual compression.
for (const name of fs.readdirSync(out).filter(n => n.endsWith('.pacman'))) {
  const head = Buffer.alloc(6); const fd = fs.openSync(path.join(out, name), 'r'); fs.readSync(fd, head, 0, 6, 0); fs.closeSync(fd);
  const ext = head.readUInt32LE(0) === 0xFD2FB528 ? 'pkg.tar.zst' : head.toString('hex').startsWith('fd377a585a00') ? 'pkg.tar.xz' : head[0] === 0x1f && head[1] === 0x8b ? 'pkg.tar.gz' : null;
  if (!ext) throw new Error(`Unknown Arch package compression: ${name}`);
  fs.renameSync(path.join(out, name), path.join(out, name.replace(/\.pacman$/, `.${ext}`)));
}
console.log(fs.readdirSync(out).filter(name => /\.(deb|pkg\.tar\.(zst|xz|gz)|AppImage|exe|zip)$/.test(name)).map(name => `${name} (${Math.round(fs.statSync(path.join(out, name)).size / 1048576)} MB)`).join('\n'));
