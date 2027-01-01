// Tests of the stand-in for Google itself: it must send the browser back and
// sign as Google's OpenID Connect pages say, and refuse what Google refuses,
// or the end-to-end tests of coming in with Google prove nothing.
//   node --test e2e/stand-in-google/server.test.mjs
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createVerify } from 'node:crypto';
import { AUTHORIZE_PATH, TOKEN_PATH, createStandIn } from './server.mjs';

const CLIENT = 'client-for-tests.apps.googleusercontent.com';
const SECRET = 'client-secret-for-tests';
const REDIRECT = 'http://helpdesk.test/inclamo/google/callback';
const PERSON = 'e2e_person@gmail.com';

let google;
let googleUrl;

before(async () => {
  google = createStandIn({ clientId: CLIENT, clientSecret: SECRET, redirectUris: [REDIRECT], quiet: true });
  googleUrl = await new Promise(resolve => { google.server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${google.server.address().port}`)); });
  await account({ email: PERSON, name: 'A Person' });
});

after(() => google.server.close());

async function account(body) {
  const response = await fetch(`${googleUrl}/__e2e/accounts`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  assert.equal(response.status, 204);
}

// The page, opened as the helpdesk sends a browser there (custom/lib/inclamo/google_sign_in.rb).
async function open(changes = {}) {
  const query = { client_id: CLIENT, redirect_uri: REDIRECT, response_type: 'code', scope: 'openid email profile', state: 'a-state', nonce: 'a-nonce', prompt: 'select_account', ...changes };
  const response = await fetch(`${googleUrl}${AUTHORIZE_PATH}?${new URLSearchParams(query)}`);
  const page = await response.text();
  const links = [...page.matchAll(/<a href="([^"]+)">([^<]+)<\/a>/g)].map(([, href, text]) => [unescape(text), unescape(href)]);
  return { status: response.status, page, links: Object.fromEntries(links) };
}
const unescape = text => text.replace(/&#(\d+);/g, (whole, code) => String.fromCharCode(Number(code)));

// Where a link of the page sends the browser.
async function follow(href) {
  const response = await fetch(new URL(href, googleUrl), { redirect: 'manual' });
  assert.equal(response.status, 302);
  return new URL(response.headers.get('location'));
}

const codeFor = async (email, changes) => (await follow((await open(changes)).links[email])).searchParams.get('code');

// The exchange, as the helpdesk asks for it (custom/lib/inclamo/google_sign_in/exchange.rb).
async function exchange(code, changes = {}) {
  const form = { code, client_id: CLIENT, client_secret: SECRET, redirect_uri: REDIRECT, grant_type: 'authorization_code', ...changes };
  const response = await fetch(`${googleUrl}${TOKEN_PATH}`, { method: 'POST', body: new URLSearchParams(form) });
  return { status: response.status, body: await response.json() };
}

const claimsOf = token => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));

// The helpdesk's check of the claims, written again here
// (custom/lib/inclamo/google_sign_in/identity.rb): what is wrong first, or null.
function refusedFor(token, { nonce = 'a-nonce', now = Date.now() / 1000 } = {}) {
  const claims = claimsOf(token);
  if (!['https://accounts.google.com', 'accounts.google.com'].includes(claims.iss)) return 'wrong_issuer';
  if (claims.aud !== CLIENT) return 'wrong_audience';
  if (!Number.isInteger(claims.exp) || claims.exp <= now) return 'token_expired';
  if (claims.nonce !== nonce) return 'wrong_nonce';
  if (claims.email_verified !== true) return 'email_unverified';
  return null;
}

test('the page offers the accounts it was given, and sends the browser back with a code and the state', async () => {
  const { status, links } = await open();
  assert.equal(status, 200);
  assert.ok(links[PERSON]);

  const back = await follow(links[PERSON]);
  assert.equal(`${back.origin}${back.pathname}`, REDIRECT);
  assert.equal(back.searchParams.get('state'), 'a-state');
  assert.ok(back.searchParams.get('code'));
  assert.equal(back.searchParams.get('error'), null);
});

test('a person who declines is sent back with the state and without a code', async () => {
  const back = await follow((await open()).links.Cancel);
  assert.deepEqual(Object.fromEntries(back.searchParams), { state: 'a-state', error: 'access_denied' });
});

test('a client or a redirect address it does not know is refused on the page, and nobody is sent back', async () => {
  for (const [changes, error] of [
    [{ client_id: 'another-client' }, 'invalid_client'],
    [{ redirect_uri: 'http://elsewhere.test/callback' }, 'redirect_uri_mismatch'],
    [{ response_type: 'token' }, 'unsupported_response_type'],
    [{ scope: 'email' }, 'invalid_scope'],
  ]) {
    const { status, page, links } = await open(changes);
    assert.equal(status, 400);
    assert.ok(page.includes(error), error);
    assert.deepEqual(links, {});
  }
});

test('a code gives an identity token that is signed and that the check accepts', async () => {
  const answer = await exchange(await codeFor(PERSON));
  assert.equal(answer.status, 200);
  assert.equal(answer.body.token_type, 'Bearer');

  const token = answer.body.id_token;
  const [header, payload, signature] = token.split('.');
  assert.equal(JSON.parse(Buffer.from(header, 'base64url')).alg, 'RS256');
  assert.ok(createVerify('RSA-SHA256').update(`${header}.${payload}`).verify(google.publicKey, Buffer.from(signature, 'base64url')));
  assert.equal(refusedFor(token), null);
  const claims = claimsOf(token);
  assert.deepEqual([claims.email, claims.name, claims.hd], [PERSON, 'A Person', undefined]);
  // Google's number for a person does not change between two visits.
  assert.equal(claimsOf((await exchange(await codeFor(PERSON))).body.id_token).sub, claims.sub);
});

test('an account of a Workspace is named with it', async () => {
  await account({ email: 'e2e@workspace.test', hd: 'workspace.test' });
  assert.equal(claimsOf((await exchange(await codeFor('e2e@workspace.test'))).body.id_token).hd, 'workspace.test');
});

test('it signs the answers the check refuses, each for its own reason', async () => {
  const second = Math.floor(Date.now() / 1000);
  for (const [changes, reason] of [
    [{ email_verified: false }, 'email_unverified'],
    [{ claims: { iss: 'https://accounts.elsewhere.test' } }, 'wrong_issuer'],
    [{ claims: { aud: 'another-client' } }, 'wrong_audience'],
    [{ claims: { exp: second - 1 } }, 'token_expired'],
    [{ claims: { nonce: 'of-another-attempt' } }, 'wrong_nonce'],
  ]) {
    await account({ email: 'e2e_refused@gmail.com', ...changes });
    const answer = await exchange(await codeFor('e2e_refused@gmail.com'));
    assert.equal(answer.status, 200);
    assert.equal(refusedFor(answer.body.id_token), reason);
  }
  assert.equal(refusedFor((await exchange(await codeFor(PERSON, { nonce: 'another' }))).body.id_token), 'wrong_nonce');
});

test('the next code alone is refused as a test plans it', async () => {
  const plan = error => fetch(`${googleUrl}/__e2e/next`, { method: 'POST', body: JSON.stringify({ error }) });
  assert.equal((await plan('invalid_client')).status, 204);

  const refused = await exchange(await codeFor(PERSON));
  assert.deepEqual([refused.status, refused.body.error], [401, 'invalid_client']);
  assert.equal((await exchange(await codeFor(PERSON))).status, 200);
  assert.equal((await plan('')).status, 400);
});

test('a code is taken once', async () => {
  const code = await codeFor(PERSON);
  assert.equal((await exchange(code)).status, 200);
  assert.deepEqual([(await exchange(code)).status, (await exchange(code)).body.error], [400, 'invalid_grant']);
});

test('an exchange with another secret, client, redirect address or code is refused', async () => {
  for (const [changes, status, error] of [
    [{ client_secret: 'not-the-secret' }, 401, 'invalid_client'],
    [{ client_id: 'another-client' }, 401, 'invalid_client'],
    [{ redirect_uri: 'http://elsewhere.test/callback' }, 400, 'redirect_uri_mismatch'],
    [{ code: 'never-given' }, 400, 'invalid_grant'],
    [{ grant_type: 'refresh_token' }, 400, 'unsupported_grant_type'],
  ]) {
    const answer = await exchange(await codeFor(PERSON), changes);
    assert.deepEqual([answer.status, answer.body.error], [status, error]);
  }
});

test('it tells what the page was asked for, and never a state, a nonce or the secret', async () => {
  await open({ state: 'state-to-hide', nonce: 'nonce-to-hide' });
  const text = await (await fetch(`${googleUrl}/__e2e/attempts`)).text();
  assert.deepEqual(JSON.parse(text).attempts.at(-1), {
    client_id: CLIENT, redirect_uri: REDIRECT, response_type: 'code', scope: 'openid email profile', prompt: 'select_account', refused: null,
  });
  for (const hidden of ['state-to-hide', 'nonce-to-hide', SECRET]) assert.ok(!text.includes(hidden));
});

test('without the client it refuses every attempt and says so', async () => {
  const bare = createStandIn({ redirectUris: [REDIRECT], quiet: true });
  const url = await new Promise(resolve => { bare.server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${bare.server.address().port}`)); });
  try {
    assert.deepEqual(await (await fetch(`${url}/__e2e/status`)).json(), { configured: false });
    assert.equal((await fetch(`${url}${AUTHORIZE_PATH}?client_id=&redirect_uri=${encodeURIComponent(REDIRECT)}&response_type=code&scope=openid`)).status, 400);
    assert.equal((await fetch(`${url}${TOKEN_PATH}`, { method: 'POST', body: new URLSearchParams({ client_id: '', client_secret: '' }) })).status, 401);
  } finally {
    bare.server.close();
  }
});
