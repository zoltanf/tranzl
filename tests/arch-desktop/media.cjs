// Use the installed app's renderer and IPC in both network namespaces.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');

async function checkMedia(page, step) {
  // Acquire the projector online. Use a different image after restarting offline.
  const color = step === 'seed' ? 'blue' : 'red';
  const image = await page.evaluate(`(() => {
    const canvas = document.createElement('canvas');
    canvas.width = 200;
    canvas.height = 150;
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '${color}';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    return canvas.toDataURL('image/png').split(',')[1];
  })()`);
  async function ask(content, attachment, effort) {
    const options = { requestId: attachment.kind, effort,
      messages: [{ role: 'user', content, media: [attachment] }] };
    const result = await page.evaluate(`window.tranzl.chatSend(${JSON.stringify(options)})`, 10 * 60000);
    assert.ok(result.ok, result.error);
    return result.translation;
  }
  const answer = await ask('Name the color of this image. Answer with one word.',
    { kind: 'image', mime: 'image/png', data: image }, 'fast');
  assert.match(answer, new RegExp('\\b' + color + '\\b', 'i'));
  console.log('Image recognition passed:', step);
  if (step === 'seed') return;

  const audio = fs.readFileSync(path.join(__dirname, '../fixtures/speech.wav'));
  const { expect, sha256 } = require('../fixtures/speech.json');
  assert.equal(createHash('sha256').update(audio).digest('hex'), sha256);
  const transcript = await ask('Transcribe the spoken words. Output only the transcript.',
    { kind: 'audio', format: 'wav', mime: 'audio/wav', data: audio.toString('base64') }, 'thorough');
  for (const word of expect) assert.ok(transcript.toLowerCase().includes(word.toLowerCase()), 'Missing word: ' + word);
  console.log('Offline audio transcription passed');

  // Cancel after a streamed token. The next smoke check translates on the same backend.
  const result = await page.evaluate(`(async () => {
    let stopped = false;
    window.tranzl.onChatEvent(event => {
      if (!stopped && event.requestId === 'cancel' && event.type === 'chunk') {
        stopped = true;
        window.tranzl.chatStop();
      }
    });
    const response = await window.tranzl.chatSend({requestId: 'cancel', effort: 'fast',
      messages: [{role: 'user', content: 'List the integers from 1 to 200 in ascending order.'}]});
    return {stopped, aborted: response.aborted};
  })()`, 120000);
  assert.deepEqual(result, { stopped: true, aborted: true });
  console.log('Canceled an active offline generation');
}

module.exports = { checkMedia };
