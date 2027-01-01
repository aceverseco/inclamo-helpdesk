// Tests of the stand-in for hCaptcha itself: its script must leave an answer in
// the page's form, and its check must refuse what hCaptcha's developer guide
// says it refuses, or the end-to-end tests of making an account prove nothing.
//   node --test e2e/stand-in-captcha/server.test.mjs
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { runInNewContext } from 'node:vm';
import { ANSWER_PATH, SCRIPT_PATH, VERIFY_PATH, createStandIn } from './server.mjs';

const SITE_KEY = 'site-key-for-tests';
const SECRET = 'secret-for-tests';

let captcha;
let captchaUrl;

before(async () => {
  captcha = createStandIn({ siteKey: SITE_KEY, secret: SECRET, quiet: true });
  captchaUrl = await new Promise(resolve => { captcha.server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${captcha.server.address().port}`)); });
});

after(() => {
  captcha.server.closeAllConnections();
  captcha.server.close();
});

async function solve(siteKey = SITE_KEY) {
  const response = await fetch(`${captchaUrl}${ANSWER_PATH}`, { method: 'POST', body: siteKey });
  return { status: response.status, answer: await response.text(), origin: response.headers.get('access-control-allow-origin') };
}

// The check, as the helpdesk asks for it (custom/lib/inclamo/website_sign_up/captcha.rb).
async function check(answer, changes = {}, options = {}) {
  const form = new URLSearchParams({ secret: SECRET, response: answer, sitekey: SITE_KEY, ...changes });
  const response = await fetch(`${captchaUrl}${VERIFY_PATH}`, { method: 'POST', body: form, ...options });
  assert.equal(response.status, 200);
  return response.json();
}

const plan = answer => fetch(`${captchaUrl}/__e2e/next`, { method: 'POST', body: JSON.stringify({ answer }) });
const checks = async () => (await (await fetch(`${captchaUrl}/__e2e/checks`)).json()).checks;

test('an answer is confirmed once', async () => {
  const { status, answer, origin } = await solve();
  // The page is of another origin than the stand-in.
  assert.deepEqual([status, origin], [200, '*']);

  assert.equal((await check(answer)).success, true);
  assert.deepEqual(await check(answer), { success: false, 'error-codes': ['already-seen-response'] });
});

test('a page of another origin may ask with a header of its own', async () => {
  const response = await fetch(`${captchaUrl}${ANSWER_PATH}`, { method: 'OPTIONS' });
  assert.equal(response.status, 204);
  assert.deepEqual(['origin', 'headers'].map(name => response.headers.get(`access-control-allow-${name}`)), ['*', '*']);
});

test('an answer nobody gave, a wrong secret and another site key are refused', async () => {
  assert.deepEqual(await check('made-up'), { success: false, 'error-codes': ['invalid-input-response'] });
  assert.deepEqual(await check(''), { success: false, 'error-codes': ['missing-input-response'] });
  assert.deepEqual(await check((await solve()).answer, { secret: 'another' }), { success: false, 'error-codes': ['invalid-input-secret'] });
  assert.deepEqual(await check((await solve()).answer, { secret: '' }), { success: false, 'error-codes': ['missing-input-secret'] });
  assert.deepEqual(await check((await solve()).answer, { sitekey: 'another' }), { success: false, 'error-codes': ['sitekey-secret-mismatch'] });
  assert.equal((await solve('another')).status, 400);
});

test('an answer holds for two minutes', async context => {
  context.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const { answer } = await solve();
  context.mock.timers.tick(121_000);

  assert.deepEqual(await check(answer), { success: false, 'error-codes': ['expired-input-response'] });
});

test('the next check alone goes as a test plans it', async () => {
  await plan('refuse');
  assert.equal((await check((await solve()).answer)).success, false);
  assert.equal((await check((await solve()).answer)).success, true);

  await plan('wrong-secret');
  assert.deepEqual(await check((await solve()).answer), { success: false, 'error-codes': ['invalid-input-secret'] });
  assert.equal((await check((await solve()).answer)).success, true);

  await plan('silence');
  await assert.rejects(check((await solve()).answer, {}, { signal: AbortSignal.timeout(300) }), { name: 'TimeoutError' });
  assert.equal((await check((await solve()).answer)).success, true);
  assert.equal((await plan('something else')).status, 400);
});

test('it tells how each check went and whether the visitor was named, and no secret', async () => {
  const before = (await checks()).length;
  await check((await solve()).answer);
  await check((await solve()).answer, { remoteip: '203.0.113.9' });

  assert.deepEqual((await checks()).slice(before), [{ outcome: 'success', visitor: false }, { outcome: 'success', visitor: true }]);
  assert.equal(JSON.stringify(await checks()).includes(SECRET), false);
  assert.deepEqual(await (await fetch(`${captchaUrl}/__e2e/status`)).json(), { configured: true });
});

test('without its keys it gives no answer and confirms none', async () => {
  const bare = createStandIn({ quiet: true });
  const url = await new Promise(resolve => { bare.server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${bare.server.address().port}`)); });
  try {
    assert.deepEqual(await (await fetch(`${url}/__e2e/status`)).json(), { configured: false });
    assert.equal((await fetch(`${url}${ANSWER_PATH}`, { method: 'POST', body: '' })).status, 400);
    const refused = await fetch(`${url}${VERIFY_PATH}`, { method: 'POST', body: new URLSearchParams({ secret: 'any', response: 'any' }) });
    assert.deepEqual(await refused.json(), { success: false, 'error-codes': ['invalid-input-secret'] });
  } finally {
    bare.server.closeAllConnections();
    bare.server.close();
  }
});

// The few parts of a page the script touches.
function pageWithWidget() {
  const element = tag => ({
    tag,
    children: [],
    listeners: {},
    append(...children) { this.children.push(...children); },
    addEventListener(name, listener) { this.listeners[name] = listener; },
  });
  const widget = Object.assign(element('div'), { dataset: { sitekey: SITE_KEY } });
  const document = {
    currentScript: { src: `${captchaUrl}${SCRIPT_PATH}?hl=en` },
    querySelectorAll: selector => (selector === '.h-captcha' ? [widget] : []),
    createElement: element,
  };
  return { widget, document };
}

test('its script draws a box, and ticking it leaves a good answer in the form', async () => {
  const script = await fetch(`${captchaUrl}${SCRIPT_PATH}?hl=en`);
  assert.match(script.headers.get('content-type'), /javascript/);
  const { widget, document } = pageWithWidget();
  runInNewContext(await script.text(), { document, fetch, URL });

  const [label, ...fields] = widget.children;
  const [box, words] = label.children;
  assert.deepEqual([box.type, words.trim()], ['checkbox', 'I am human']);
  assert.deepEqual(fields.map(field => [field.tag, field.name, field.hidden]), [['textarea', 'g-recaptcha-response', true], ['textarea', 'h-captcha-response', true]]);

  await box.listeners.change();

  assert.equal(fields[0].value, fields[1].value);
  assert.equal((await check(fields[1].value)).success, true);
});
