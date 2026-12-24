const assert = require('node:assert/strict');
const { setTimeout: sleep } = require('node:timers/promises');

// Deliver keys to this renderer only, even when the runner has no interactive console.
async function checkShortcuts(page) {
  async function ctrl(key, code, windowsVirtualKeyCode) {
    for (const type of ['rawKeyDown', 'keyUp']) {
      await page.send('Input.dispatchKeyEvent', { type, modifiers: 2, key, code, windowsVirtualKeyCode });
    }
  }

  await page.evaluate("document.getElementById('choose-lmstudio').click()");
  for (let i = 0; i < 50 && !await page.evaluate("document.getElementById('setup-overlay').classList.contains('hidden')"); i++) await sleep(100);
  assert.equal(await page.evaluate(`(() => {
    const source = document.getElementById('source');
    source.focus();
    return document.activeElement === source && source.title.includes('Ctrl+Enter');
  })()`), true);

  await ctrl('v', 'KeyV', 86);
  const input = "document.getElementById('source').value";
  for (let i = 0; i < 50 && !await page.evaluate(input); i++) await sleep(100);
  assert.equal(await page.evaluate(input), 'Clipboard test ü');

  // Running on empty input clears stale output immediately without a model server.
  await page.evaluate(`${input} = ''; document.getElementById('output').textContent = 'previous result'`);
  await ctrl('Enter', 'Enter', 13);
  assert.equal(await page.evaluate("document.getElementById('output').textContent"), '');
  assert.equal(await page.evaluate(input), '');
  console.log('Windows Ctrl+V and Ctrl+Enter passed');
}

module.exports = { checkShortcuts };
