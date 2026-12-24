// Launches the real app (or a packaged build: TRANZL_EXECUTABLE) with a throwaway profile and
// drives its page over a local DevTools port. Checks that IPC works from the app page, that the
// window cannot navigate away, optionally a real translation (TRANZL_SMOKE_MODEL=<model.gguf>),
// and that it quits cleanly: one SIGTERM on macOS/Linux, a normal close request on Windows.
// TRANZL_EXPECT_EMBEDDED=available|unavailable asserts how the embedded backend is reported.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawn, execFile, execFileSync } = require('node:child_process');
const fs = require('node:fs');
const net = require('node:net');
const os = require('node:os');
const path = require('node:path');
const appRoot = process.env.TRANZL_APP_ROOT || path.resolve(__dirname, '..');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
// Deadline whose timer is cleared when the promise settles, so it never keeps the process alive.
async function within(ms, what, promise) {
  let timer;
  try { return await Promise.race([promise, new Promise((_, reject) => { timer = setTimeout(() => reject(new Error(`Timed out after ${ms / 1000} s: ${what}`)), ms); })]); }
  finally { clearTimeout(timer); }
}
// Keep tests off real OS keychains: macOS uses Chromium's mock keychain (no item, no access
// prompt); Linux uses the unprotected basic store, which Tranzl must refuse to persist with.
const KEYCHAIN_FLAGS = { darwin: ['--use-mock-keychain'], linux: ['--password-store=basic'] }[process.platform] || [];

const freePort = () => new Promise((resolve, reject) => {
  const server = net.createServer().once('error', reject);
  server.listen(0, '127.0.0.1', () => { const { port } = server.address(); server.close(() => resolve(port)); });
});
async function connect(port, child, diagnostics) {
  for (const end = Date.now() + 60000; Date.now() < end; await sleep(250)) {
    if (child.exitCode !== null || child.signalCode !== null) throw new Error(`App exited before DevTools was ready: ${diagnostics()}`);
    try {
      const target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === 'page' && t.url.endsWith('/renderer/index.html'));
      if (!target) continue;
      const ws = new WebSocket(target.webSocketDebuggerUrl);
      await within(10000, 'DevTools connection', new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; }));
      let id = 0; const pending = new Map();
      ws.onmessage = message => { const data = JSON.parse(message.data); pending.get(data.id)?.(data); pending.delete(data.id); };
      async function send(method, params, ms = 10000) {
        const reply = await within(ms, params.expression?.slice(0, 120) || method, new Promise(resolve => {
          const n = ++id;
          pending.set(n, resolve);
          ws.send(JSON.stringify({ id: n, method, params }));
        }));
        if (reply.error) throw new Error(reply.error.message);
        return reply.result;
      }
      return {
        send,
        // A hung call (e.g. an OS keychain prompt nobody can answer) fails with its expression.
        async evaluate(expression, ms = 60000) {
          const reply = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }, ms);
          if (reply.exceptionDetails) throw new Error(reply.exceptionDetails.exception?.description || reply.exceptionDetails.text);
          return reply.result?.value;
        },
        close: () => ws.close(),
      };
    } catch {}
  }
  throw new Error('The app page did not become available over DevTools');
}

test('the real app serves IPC to its page, cannot navigate away and quits cleanly', { timeout: 30 * 60000 }, async t => {
  const step = process.env.TRANZL_UPGRADE_STEP;
  const upgrade = step && require('./installed/profile.cjs').upgradeProfile(step);
  const profile = upgrade?.dir || fs.mkdtempSync(path.join(os.tmpdir(), 'tranzl-smoke-'));
  if (!upgrade) t.after(() => { try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 3 }); } catch {} });
  const model = process.env.TRANZL_SMOKE_MODEL;
  if (upgrade) assert.ok(!model, 'Run inference in its own temporary profile');
  if (model) fs.writeFileSync(path.join(profile, 'settings.json'), JSON.stringify({ backend: 'local', localModelPath: model }));
  const port = await freePort();
  // The keyring harness runs with a private D-Bus session and a disposable home.
  let keychain = KEYCHAIN_FLAGS;
  if (process.platform === 'linux' && upgrade && (step !== 'locked' || process.env.TRANZL_TEST_NO_BUS === 'true')) {
    keychain = process.env.TRANZL_TEST_AUTO_KEYRING === 'true' ? [] : ['--password-store=gnome-libsecret'];
    console.log('Linux password store:', keychain[0] || 'desktop default');
  }
  const flags = [`--remote-debugging-port=${port}`, '--remote-allow-origins=http://127.0.0.1', ...keychain];
  const [command, args] = process.env.TRANZL_EXECUTABLE ? [process.env.TRANZL_EXECUTABLE, flags] : [require('electron'), [appRoot, ...flags]];
  const child = spawn(command, args, { env: { ...process.env, TRANZL_TEST_PROFILE: profile }, stdio: ['ignore', 'ignore', 'pipe'] });
  let stderr = ''; child.stderr.on('data', chunk => { stderr += chunk; });
  const stderrClosed = new Promise(resolve => child.stderr.once('close', resolve));
  const exited = new Promise(resolve => child.once('exit', (code, signal) => resolve({ code, signal })));
  let page;
  try {
    page = await connect(port, child, () => stderr.slice(-1500));
    for (let i = 0; i < 100 && !(await page.evaluate(`document.readyState === 'complete' && !!window.tranzl`)); i++) await sleep(100);

    const setup = await page.evaluate('window.tranzl.getSetup()');
    assert.equal(typeof setup.modelLabel, 'string', 'IPC from the app page works');
    if (step === 'seed' && process.env.TRANZL_SMOKE_CLIPBOARD === 'true') {
      const image = await page.evaluate('window.tranzl.clipboardImage()');
      assert.ok(image.file, image.error || 'Expected the test image on the desktop clipboard');
      const { mime, width, height } = image.file;
      assert.deepEqual([mime, width, height], ['image/png', 512, 512]);
      console.log('Read the desktop clipboard image through the installed app');
    }
    const chats = await page.evaluate('window.tranzl.chatLoad()');
    // With the basic store Electron reports encryption unavailable or basic_text; either way nothing may persist.
    if (upgrade) await upgrade.check(page, setup, chats);
    else if (process.platform === 'linux') { assert.equal(chats.persistent, false, 'the basic store is never used for saved data'); assert.match(chats.error, /only last until you close the app/); }
    else assert.equal(chats.persistent, true);
    if (process.env.TRANZL_EXPECT_EMBEDDED === 'unavailable') assert.match(setup.embeddedUnavailable || '', /needs glibc [\d.]+ or newer/);
    if (process.env.TRANZL_EXPECT_EMBEDDED === 'available') assert.equal(setup.embeddedUnavailable, null);

    if (process.platform === 'win32' && step === 'read' && process.env.TRANZL_SMOKE_KEYS === 'true') {
      await require('./windows-desktop/keys.cjs').checkShortcuts(page);
    }

    const home = await page.evaluate('location.href');
    // A non-https URL, so the lock is tested without the app handing anything to the system browser
    // (on CI that launched Chrome, whose crash handler then held this test's pipes open).
    for (const url of ['http://127.0.0.1:9/', path.join(profile, 'dropped.html')]) {
      const web = /^https?:/.test(url);
      if (!web) fs.writeFileSync(url, '<h1>dropped</h1>');
      await page.evaluate(`location.href = ${JSON.stringify(web ? url : require('node:url').pathToFileURL(url).href)}; true`).catch(() => {});
      await sleep(1000);
      assert.equal(await page.evaluate('location.href'), home, `navigation to ${url} must be blocked`);
    }

    if (upgrade && step !== 'locked' && process.env.TRANZL_SMOKE_MEDIA === 'true') {
      await require('./arch-desktop/media.cjs').checkMedia(page, step);
    }
    if (model || (step === 'read' && process.env.TRANZL_UPGRADE_INFERENCE === 'true')) {
      const result = await page.evaluate(`window.tranzl.translate({ text: 'Good morning', targetLanguage: 'German', style: 'translate', effort: 'fast', requestId: 'smoke' })`, 20 * 60000);
      assert.equal(result.ok, true, result.error); assert.match(result.translation, /Guten Morgen/i);
      // The status bar names what runs the model: a listed GPU device, or CPU (the Windows/Linux runtimes are CPU builds).
      for (let i = 0; i < 100 && !/Ready/.test(await page.evaluate(`document.getElementById('status').textContent`)); i++) await sleep(100);
      const status = await page.evaluate(`document.getElementById('status').textContent`);
      assert.match(status, process.platform === 'darwin' ? /Ready .* GPU \(/ : /Ready .* CPU/, status);
    }

    page.close();
    if (process.platform === 'win32') execFile('taskkill', ['/PID', String(child.pid)]); // a close request, not /F
    else child.kill('SIGTERM');
    const result = await within(30000, 'clean exit', exited);
    assert.deepEqual(result, { code: 0, signal: null }, `expected a clean exit\n${stderr.slice(-2000)}`);
    upgrade?.afterExit();
    // A process the app left behind can hold its stderr pipe open and keep this test alive
    // forever. Name any such process, then release the pipe.
    if (await within(3000, 'stderr close', stderrClosed).then(() => false, () => true)) {
      let survivors = '(unavailable)';
      if (process.platform !== 'win32') try { survivors = execFileSync('ps', ['-eo', 'pid,ppid,etime,args'], { encoding: 'utf8' }).split('\n').filter(line => /electron|tranzl|dbus|crashpad|llama/i.test(line)).join('\n'); } catch {}
      console.warn(`stderr pipe still open 3 s after the app exited; possible leftover processes:\n${survivors}`);
    }
  } finally {
    child.stderr.destroy();
    page?.close();
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
  }
});
