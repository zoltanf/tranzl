// Reuse one disposable profile across launches. Never accept a path to an existing profile.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');

function upgradeProfile(step) {
  assert.ok(['seed', 'read', 'locked'].includes(step));
  const root = fs.realpathSync.native(process.env.TRANZL_UPGRADE_ROOT);
  assert.equal(path.dirname(root), fs.realpathSync.native(os.tmpdir()));
  assert.match(path.basename(root), /^tranzl-upgrade-[A-Za-z0-9]+$/);
  const inference = process.env.TRANZL_UPGRADE_INFERENCE === 'true';
  const dir = path.join(root, 'Test profile ü');
  const marker = path.join(root, 'fixture-id');
  if (step === 'seed') {
    fs.mkdirSync(dir);
    fs.writeFileSync(marker, crypto.randomUUID(), { flag: 'wx' });
  }
  assert.equal(fs.realpathSync.native(dir), dir);
  const id = fs.readFileSync(marker, 'utf8');
  assert.match(id, /^[0-9a-f-]{36}$/);
  const files = ['chats.enc', 'history.enc'].map(file => path.join(dir, file));
  const before = step === 'locked' ? files.map(file => fs.readFileSync(file)) : null;
  return {
    dir,
    async check(page, setup, chats) {
      const history = await page.evaluate('window.tranzl.loadHistory()');
      for (const store of [chats, history]) assert.equal(store.persistent, step !== 'locked', store.error);
      if (step === 'locked') {
        assert.equal((await page.evaluate('window.tranzl.saveHistory({})')).ok, false);
        assert.equal((await page.evaluate('window.tranzl.chatSave({sessions: []})')).ok, false);
        return;
      }
      if (step === 'seed') {
        assert.equal((await page.evaluate("window.tranzl.setTheme('dark')")).ok, true);
        const saved = await page.evaluate(`window.tranzl.saveHistory({sourceHistory:[{text:'history-${id}',ts:1}]})`);
        assert.equal(saved.ok, true, saved.error);
        // Change the real draft so the renderer's final save cannot undo the fixture.
        await page.evaluate(`(() => {
          const input = document.getElementById('chat-input');
          input.value = 'draft-${id}';
          input.dispatchEvent(new Event('input'));
          document.getElementById('chat-effort').dispatchEvent(new Event('change'));
        })()`);
        if (inference) {
          const choice = await page.evaluate("window.tranzl.chooseBackend('local')");
          assert.ok(choice.ok, choice.error);
          console.log('Acquiring the pinned runtime and model through the installed app');
          const result = await page.evaluate('window.tranzl.downloadModel()', 20 * 60000);
          assert.ok(result.ok, result.error);
        }
      } else {
        if (inference) {
          assert.equal(setup.backend, 'local');
          assert.ok(setup.modelReady, 'Upgrade lost the model path or model file');
        }
        assert.equal(setup.theme, 'dark');
        assert.equal(history.store?.sourceHistory?.[0]?.text, 'history-' + id);
        assert.equal(chats.sessions.find(s => s.id === chats.activeId)?.draft, 'draft-' + id);
      }
    },
    afterExit() {
      files.forEach((file, i) => {
        const bytes = fs.readFileSync(file);
        assert.ok(bytes.length > 0 && !bytes.includes(id), 'Expected encrypted fixture in ' + path.basename(file));
        if (before) assert.ok(bytes.equals(before[i]), 'Locked storage changed ' + path.basename(file));
      });
      console.log('Isolated profile check passed:', step);
    },
  };
}
module.exports = { upgradeProfile };
