// Tests of OLX's part of the stand-in marketplaces: it must sign in, answer and
// refuse as OLX's pages say, or the end-to-end tests of OLX accounts prove
// nothing.
//   node --test e2e/stand-in-marketplaces/olx.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createStandIn } from './server.mjs';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const CLIENT = { client_id: '200001', client_secret: 'secret-of-the-tests' };
const RETURN = 'https://helpdesk.example.test/inclamo/olx/callback';
const MINUTE = 60;
const DAY = 24 * 60 * MINUTE;

let standIn;
let url;
// The clock of the stand-in, which only the tests move.
let clock = Date.now();
const later = seconds => {
  clock += seconds * 1000;
};
// Everything the stand-in printed or answered in this run but the answers that
// hand a code or a token over, to look for secrets in.
const output = [];
const secrets = [CLIENT.client_secret];
const print = console.log;

const listening = async server => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return `http://127.0.0.1:${server.address().port}`;
};
const started = async env => {
  let address;
  const one = createStandIn({ publicUrl: { toString: () => address }, now: () => clock, env });
  address = await listening(one.server);
  return { ...one, address };
};
const stop = server => {
  server.closeAllConnections();
  server.close();
};

before(async () => {
  console.log = (...args) => output.push(args.join(' '));
  standIn = await started({ OLX_UA_CLIENT_ID: CLIENT.client_id, OLX_UA_CLIENT_SECRET: CLIENT.client_secret, OLX_UA_CALLBACK_URL: RETURN });
  url = standIn.address;
});

after(() => {
  console.log = print;
  stop(standIn.server);
});

beforeEach(async () => {
  await next();
  await done('reset', {});
  await control('DELETE', 'log');
});

const answerOf = async (response, { secret = false } = {}) => {
  const text = await response.text();
  if (!secret) output.push(text);
  const isJson = String(response.headers.get('content-type')).startsWith('application/json');
  return { status: response.status, headers: response.headers, text, body: text && isJson ? JSON.parse(text) : null };
};
const json = data => ({ headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) });
const control = async (method, path, data, options) => answerOf(await fetch(`${url}/__e2e/${path}`, { method, ...(data ? json(data) : {}) }), options);
const next = (...rules) => control('POST', 'olx/behaviour', { next: rules });

async function done(path, data, options) {
  const { status, body } = await control('POST', `olx/${path}`, data, options);
  assert.ok([200, 201].includes(status), `${path}: ${JSON.stringify(body)}`);
  return body;
}
const requests = async (query = '') => (await control('GET', `olx/requests${query}`)).body.requests;
const sent = async (query = '') => (await control('GET', `olx/sent${query}`)).body.sent;

// --- OLX as the helpdesk calls it ---------------------------------------------------

const signInPage = (fields = {}, site = 'https://www.olx.ua') => {
  const query = { client_id: CLIENT.client_id, response_type: 'code', scope: 'read write v2', state: 'state-1', redirect_uri: RETURN, ...fields };
  const given = Object.entries(query).filter(([, value]) => value !== undefined);
  return `${site}/oauth/authorize/?${new URLSearchParams(given)}`;
};
// Where the seller comes back to, as a URL.
async function comesBack(shop, options = {}, page = signInPage()) {
  const { location } = await done('authorize', { url: page, shop, ...options }, { secret: true });
  const back = new URL(location);
  if (back.searchParams.has('code')) secrets.push(back.searchParams.get('code'));
  return back;
}
const codeFor = async (shop, options, page) => (await comesBack(shop, options, page)).searchParams.get('code');

async function askToken(fields, { form = false } = {}) {
  const body = { ...CLIENT, ...fields };
  const answer = await answerOf(await fetch(`${url}/olx/api/open/oauth/token`, { method: 'POST', ...(form ? { body: new URLSearchParams(body) } : json(body)) }), { secret: true });
  if (answer.status === 200) secrets.push(answer.body.access_token, answer.body.refresh_token);
  else output.push(answer.text);
  return answer;
}
const exchange = (code, fields = {}, options) => askToken({ grant_type: 'authorization_code', code, scope: 'v2 read write', redirect_uri: RETURN, ...fields }, options);
const renew = (refreshToken, fields = {}, options) => askToken({ grant_type: 'refresh_token', refresh_token: refreshToken, ...fields }, options);

// A seller who has signed in: { id, name, access_token, refresh_token, ... }.
async function seller(options = {}, signIn = {}) {
  const shop = await done('shops', options);
  const { status, body } = await exchange(await codeFor(shop.id, signIn));
  assert.equal(status, 200, JSON.stringify(body));
  return { ...shop, ...body };
}

const headersFor = token => ({ Version: '2.0', ...(token && { Authorization: `Bearer ${token}` }) });
const get = async (token, path, { query = {}, headers = {} } = {}) => {
  const all = Object.entries({ ...headersFor(token), ...headers }).filter(([, value]) => value !== undefined);
  return answerOf(await fetch(`${url}/olx/api/partner${path}?${new URLSearchParams(query)}`, { headers: Object.fromEntries(all) }));
};
const post = async (token, path, data) => {
  const { headers, body } = json(data);
  return answerOf(await fetch(`${url}/olx/api/partner${path}`, { method: 'POST', headers: { ...headersFor(token), ...headers }, body }));
};
const listOf = async (token, path, query) => (await get(token, path, { query })).body.data;
const until = async (read, accept) => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const value = await read();
    if (accept(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  throw new Error('still not as expected');
};

// --- the sign-in page ---------------------------------------------------------------

test('the seller comes back to the return address with a code and the same state, and nothing else', async () => {
  const shop = await done('shops', { name: 'Olena Example' });
  const back = await comesBack(shop.id, {}, signInPage({ state: 'a state/with+signs==' }));
  assert.equal(`${back.origin}${back.pathname}`, RETURN);
  assert.deepEqual([...back.searchParams.keys()].sort(), ['code', 'state']);
  assert.equal(back.searchParams.get('state'), 'a state/with+signs==');
  assert.match(back.searchParams.get('code'), /^[0-9a-f]{40}$/);
  // At the stand-in's own address, without a state, and with the scope left to OLX.
  const plain = await comesBack(shop.id, {}, signInPage({ state: undefined, scope: undefined }, `${url}/olx`));
  assert.deepEqual([...plain.searchParams.keys()], ['code']);
});

test('an address OLX would not accept is refused, and says which parameter, never its value', async () => {
  const { id: shop } = await done('shops', {});
  const wrong = [
    [signInPage({}, 'https://www.olx.pl'), /not the sign-in page/],
    [signInPage({ client_id: 'someone-else' }), /^client_id/],
    [signInPage({ client_id: undefined }), /^client_id/],
    [signInPage({ response_type: 'token' }), /^response_type/],
    [signInPage({ scope: 'read write v2 everything' }), /scope/],
    [signInPage({ redirect_uri: 'https://elsewhere.example.test/callback' }), /^redirect_uri/],
    [signInPage({ client_secret: CLIENT.client_secret }), /no parameter client_secret/],
    ['the page', /^url/],
  ];
  for (const [page, says] of wrong) {
    const { status, body } = await control('POST', 'olx/authorize', { url: page, shop });
    assert.equal(status, 400, page);
    assert.match(body.message, says);
    assert.doesNotMatch(body.message, /someone-else|elsewhere|everything/);
  }
  await done('application', { state: 'inactive' });
  assert.match((await control('POST', 'olx/authorize', { url: signInPage(), shop })).body.message, /switched off/);
});

test('an application with several return addresses needs the one that is meant', async () => {
  const first = url;
  const several = await started({ OLX_UA_CLIENT_ID: '1', OLX_UA_CLIENT_SECRET: 'secret-of-another', OLX_UA_CALLBACK_URL: `https://one.example.test/back ${RETURN}` });
  const none = await started({});
  try {
    url = several.address;
    const { id } = await done('shops', {});
    assert.match((await control('POST', 'olx/authorize', { url: signInPage({ client_id: '1', redirect_uri: undefined }), shop: id })).body.message, /^redirect_uri is needed/);
    assert.equal((await comesBack(id, {}, signInPage({ client_id: '1' }))).origin, new URL(RETURN).origin);
    url = none.address;
    const shop = (await done('shops', {})).id;
    assert.match((await control('POST', 'olx/authorize', { url: signInPage(), shop })).body.message, /no application/);
    assert.equal((await renew('any')).body.error, 'invalid_client');
  } finally {
    url = first;
    [several, none].forEach(({ server }) => stop(server));
  }
});

test('a seller who declines comes back without a code, with or without an error', async () => {
  const back = await comesBack(undefined, { decline: true });
  assert.deepEqual(Object.fromEntries(back.searchParams), { error: 'access_denied', state: 'state-1' });
  await done('settings', { declined: 'nothing' });
  assert.deepEqual(Object.fromEntries((await comesBack(undefined, { decline: true })).searchParams), { state: 'state-1' });
});

// --- a code ---------------------------------------------------------------------------

test('a code is changed for tokens once', async () => {
  const { id } = await done('shops', {});
  const code = await codeFor(id);
  const { status, body } = await exchange(code);
  assert.equal(status, 200);
  assert.deepEqual(Object.keys(body).sort(), ['access_token', 'expires_in', 'refresh_token', 'scope', 'token_type']);
  assert.deepEqual([body.expires_in, body.token_type, body.scope], [900, 'bearer', 'v2 read write']);
  assert.match(body.access_token, /^[0-9a-f]{40}$/);
  assert.notEqual(body.access_token, body.refresh_token);

  const again = await exchange(code);
  assert.equal(again.status, 400);
  assert.deepEqual(again.body, { error: 'invalid_grant', error_description: "Authorization code doesn't exist or is invalid for the client" });
  // The tokens of the first time go on working.
  assert.equal((await get(body.access_token, '/users/me')).status, 200);
});

test('a code ends after ten minutes, and a test can have one that is used or ended', async () => {
  const { id } = await done('shops', {});
  const inTime = await codeFor(id);
  const tooLate = await codeFor(id);
  later(10 * MINUTE - 1);
  assert.equal((await exchange(inTime)).status, 200);
  later(1);
  assert.equal((await exchange(tooLate)).body.error, 'invalid_grant');
  for (const kind of ['used', 'ended']) assert.equal((await exchange(await codeFor(id, { code: kind }))).body.error, 'invalid_grant', kind);
});

test('the token call names what is wrong with it', async () => {
  const { id } = await done('shops', {});
  const code = await codeFor(id);
  const cases = [
    [{ grant_type: undefined }, 400, 'invalid_request', 'The grant type was not specified in the request'],
    [{ code: undefined }, 400, 'invalid_request', 'Missing parameter: "code" is required'],
    [{ code: 'nobody-has-this-one' }, 400, 'invalid_grant', "Authorization code doesn't exist or is invalid for the client"],
    [{ scope: 'v2 everything' }, 400, 'invalid_scope', 'The scope requested is invalid for this client'],
    [{ client_secret: 'wrong' }, 400, 'invalid_client', 'The client credentials are invalid'],
    [{ client_id: 'wrong' }, 400, 'invalid_client', 'The client credentials are invalid'],
    [{ redirect_uri: undefined }, 400, 'invalid_grant', 'The redirect URI is missing or is not the one of the authorization request'],
    [{ redirect_uri: `${RETURN}/` }, 400, 'invalid_grant', 'The redirect URI is missing or is not the one of the authorization request'],
    [{ grant_type: 'client_credentials' }, 400, 'unauthorized_client', 'The grant type is unauthorized for this client_id'],
  ];
  for (const [fields, status, error, description] of cases) {
    const answer = await exchange(code, fields);
    assert.deepEqual([answer.status, answer.body.error, answer.body.error_description], [status, error, description], JSON.stringify(fields));
  }
  // None of them used the code up, and a form is read as well as JSON.
  assert.equal((await exchange(code, {}, { form: true })).status, 200);
  // Without a redirect_uri at the sign-in page none is needed here.
  const plain = await codeFor(id, {}, signInPage({ redirect_uri: undefined }));
  assert.equal((await exchange(plain, { redirect_uri: undefined })).status, 200);
});

// --- tokens ---------------------------------------------------------------------------

test('a renewal before the end returns the same token with the time left', async () => {
  const shop = await seller();
  later(5 * MINUTE);
  const early = (await renew(shop.refresh_token)).body;
  assert.equal(early.access_token, shop.access_token);
  assert.equal(early.refresh_token, shop.refresh_token);
  assert.equal(early.expires_in, 10 * MINUTE);

  later(10 * MINUTE);
  assert.equal((await get(shop.access_token, '/users/me')).status, 401);
  const fresh = (await renew(shop.refresh_token)).body;
  assert.notEqual(fresh.access_token, shop.access_token);
  assert.deepEqual([fresh.expires_in, fresh.refresh_token], [900, shop.refresh_token]);
  assert.equal((await get(shop.access_token, '/users/me')).status, 401);
  assert.equal((await get(fresh.access_token, '/users/me')).status, 200);
});

test('the test sets the life of a token, and ends one at once', async () => {
  await done('settings', { expires_in: 7 });
  const shop = await seller();
  assert.equal(shop.expires_in, 7);
  later(6);
  assert.equal((await get(shop.access_token, '/users/me')).status, 200);
  later(1);
  const ended = await get(shop.access_token, '/users/me');
  assert.deepEqual([ended.status, ended.body], [401, { error: 'invalid_token', error_description: 'The access token provided is invalid' }]);

  await done('settings', { expires_in: 900 });
  const second = (await renew(shop.refresh_token)).body;
  assert.equal(second.expires_in, 900);
  await done('access', { shop: shop.id, expires_in: 0 });
  assert.equal((await get(second.access_token, '/users/me')).status, 401);
  assert.notEqual((await renew(shop.refresh_token)).body.access_token, second.access_token);
});

test('a new refresh token comes a day later, when the test asks, or each time', async () => {
  const shop = await seller();
  later(DAY - MINUTE);
  assert.equal((await renew(shop.refresh_token)).body.refresh_token, shop.refresh_token);
  later(2 * MINUTE);
  const second = (await renew(shop.refresh_token)).body.refresh_token;
  assert.notEqual(second, shop.refresh_token);
  assert.equal((await renew(second)).body.refresh_token, second);

  await done('access', { shop: shop.id, refresh: 'new' });
  const third = (await renew(second)).body.refresh_token;
  assert.notEqual(third, second);
  assert.equal((await renew(third)).body.refresh_token, third);

  await done('settings', { refresh_token: 'each' });
  assert.notEqual((await renew(third)).body.refresh_token, third);
});

test('the refresh token before the latest one is refused, unless the test lets it pass', async () => {
  const shop = await seller();
  await done('access', { shop: shop.id, refresh: 'new' });
  const latest = (await renew(shop.refresh_token)).body.refresh_token;
  const refused = await renew(shop.refresh_token);
  assert.equal(refused.status, 400);
  assert.deepEqual(refused.body, {
    error: 'invalid_grant',
    error_description: 'Invalid refresh token',
    error_human_title: 'Provided authorization credentials are invalid or expired.',
  });
  await done('settings', { previous_refresh: 'taken' });
  assert.equal((await renew(shop.refresh_token)).body.refresh_token, latest);
});

test('a refresh token ends after 30 days, on request, or with the application removed at OLX', async () => {
  const unused = await seller();
  later(30 * DAY - MINUTE);
  const inTime = (await renew(unused.refresh_token)).body;
  later(30 * DAY + MINUTE);
  assert.equal((await renew(inTime.refresh_token)).body.error, 'invalid_grant');

  await done('settings', { refused_refresh_status: 401 });
  const ended = await seller();
  await done('access', { shop: ended.id, refresh: 'ended' });
  assert.equal((await get(ended.access_token, '/users/me')).status, 200);
  assert.deepEqual([(await renew(ended.refresh_token)).status, (await renew(ended.refresh_token)).body.error], [401, 'invalid_grant']);

  const removed = await seller();
  await done('access', { shop: removed.id, removed: true });
  assert.equal((await get(removed.access_token, '/users/me')).status, 401);
  assert.equal((await renew(removed.refresh_token)).body.error, 'invalid_grant');
  // Signing in again gives a new access.
  const back = (await exchange(await codeFor(removed.id))).body;
  assert.equal((await get(back.access_token, '/users/me')).status, 200);
});

test('an application that is switched off or has a new secret gets no token, and works again afterwards', async () => {
  const shop = await seller();
  for (const [state, status, description] of [['inactive', 401, 'Client is not active'], ['new_secret', 400, 'The client credentials are invalid']]) {
    await done('application', { state });
    const { status: answered, body } = await renew(shop.refresh_token);
    assert.deepEqual([answered, body], [status, { error: 'invalid_client', error_description: description }]);
    assert.equal((await get(shop.access_token, '/users/me')).status, 200);
  }
  await done('application', { state: 'active' });
  assert.equal((await renew(shop.refresh_token)).status, 200);
});

// --- what every call of the Partner API needs --------------------------------------------

test('a call without the version, or a GET that says its content is JSON, is refused', async () => {
  const shop = await seller();
  const without = await get(shop.access_token, '/threads', { headers: { Version: undefined } });
  assert.deepEqual([without.status, without.body], [400, { data: { error: { status: 400, title: 'Bad Request', detail: 'Missing required header' } } }]);
  assert.equal((await get(shop.access_token, '/threads', { headers: { Version: '1.0' } })).status, 400);
  for (const type of ['application/json', 'application/json; charset=utf-8']) {
    const typed = await get(shop.access_token, '/threads', { headers: { 'Content-Type': type } });
    assert.deepEqual([typed.status, typed.body], [400, { error: { status: 400, title: 'Bad Request', detail: 'Bad Request' } }]);
  }
  assert.equal((await get(shop.access_token, '/threads')).status, 200);
  assert.deepEqual((await requests('?call=threads')).map(entry => entry.status), [400, 400, 400, 400, 200]);
});

test('an answer in a form the caller does not accept is 406', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id });
  await done('messages', { thread, text: 'Like this', files: [{ name: 'photo.png' }] });
  const refused = await get(shop.access_token, '/threads', { headers: { Accept: 'text/html' } });
  assert.deepEqual([refused.status, refused.body], [406, { error: { status: 406, title: 'Not Acceptable', detail: 'Not Acceptable' } }]);
  const [{ uuid }] = await listOf(shop.access_token, `/threads/${thread}/messages`);
  const file = `/threads/${thread}/messages/${uuid}/attachments/0`;
  const statuses = async (path, accepted) => (await Promise.all(accepted.map(accept => get(shop.access_token, path, { headers: { Accept: accept } })))).map(answer => answer.status);
  assert.deepEqual(await statuses('/threads', ['application/json', '*/*', 'text/html, application/*;q=0.8']), [200, 200, 200]);
  assert.deepEqual(await statuses(file, ['application/json', '*/*', 'application/octet-stream']), [406, 200, 200]);
});

test('a token that is missing or unknown is 401, and one that allows less is insufficient_scope', async () => {
  for (const token of [null, 'nobody-has-this-token']) assert.equal((await get(token, '/users/me')).body.error, 'invalid_token');

  const reader = await seller({}, { scope: 'v2 read' });
  assert.equal(reader.scope, 'v2 read');
  const { thread } = await done('threads', { shop: reader.id, messages: ['Hello'] });
  assert.equal((await get(reader.access_token, '/threads')).status, 200);
  const refused = await post(reader.access_token, `/threads/${thread}/messages`, { text: 'Hi' });
  assert.deepEqual([refused.status, refused.body], [401, {
    error: 'insufficient_scope',
    error_description: 'The request requires higher privileges than provided by the access token',
    error_human_title: 'Insufficient scope.',
  }]);
  assert.deepEqual((await sent()).map(entry => entry.outcome), ['refused']);

  const old = await seller({}, { scope: 'read write' });
  assert.equal((await get(old.access_token, '/users/me')).body.error, 'insufficient_scope');
  await done('access', { shop: old.id, scope: 'v2 read write' });
  assert.equal((await get(old.access_token, '/users/me')).status, 200);
  assert.equal((await renew(old.refresh_token)).body.scope, 'v2 read write');
});

// --- the account, people and adverts --------------------------------------------------------

test('the account has the fields of OLX, with and without the wrapper', async () => {
  const shop = await seller({ id: 4101, name: 'Olena Example', email: 'olena@example.test', phone: '+15005550101' });
  assert.deepEqual([shop.id, shop.name], ['4101', 'Olena Example']);
  const { data } = (await get(shop.access_token, '/users/me')).body;
  assert.deepEqual(
    [data.id, data.name, data.email, data.phone, data.status, data.avatar, data.is_business],
    [4101, 'Olena Example', 'olena@example.test', '+15005550101', 'confirmed', null, true]
  );
  assert.match(data.created_at, /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/);
  await done('settings', { wrapper: 'none' });
  assert.deepEqual((await get(shop.access_token, '/users/me')).body, data);
  await done('shops', { id: 4101, name: '' });
  assert.equal((await get(shop.access_token, '/users/me')).body.name, '');
});

test('a buyer has a name only, and only the own adverts that exist are shown', async () => {
  const shop = await seller();
  const chat = await done('threads', { shop: shop.id, buyer: { id: 5101, name: 'Buyer Example' }, advert: { id: 6101, title: 'Desk lamp' }, messages: ['Hello'] });
  assert.deepEqual((await get(shop.access_token, '/users/5101')).body, { data: { id: 5101, name: 'Buyer Example', avatar: null } });
  assert.equal((await get(shop.access_token, '/users/1')).status, 404);

  await done('settings', { wrapper: 'none' });
  const { data } = (await get(shop.access_token, '/adverts/6101')).body;
  assert.deepEqual([data.id, data.title, data.url, data.status], [6101, 'Desk lamp', chat.advert.url, 'active']);
  await done('threads', { shop: shop.id, buyer: { id: 5101 }, advert: { id: 6101, deleted: true } });
  await done('threads', { shop: shop.id, advert: { id: 6102, own: false }, messages: [{ author: 'shop', text: 'Is it still for sale?' }] });
  for (const advert of [6101, 6102, 1]) {
    const { status, body } = await get(shop.access_token, `/adverts/${advert}`);
    assert.deepEqual([status, body], [404, { error: { status: 404, title: 'Not Found', detail: 'Not Found' } }]);
  }
  const other = await seller();
  assert.equal((await get(other.access_token, '/adverts/6101')).status, 404);
});

// --- chats ----------------------------------------------------------------------------------

test('a chat has the fields of OLX, shows once it has a message, and belongs to one account', async () => {
  const shop = await seller();
  const chat = await done('threads', { shop: shop.id, buyer: { id: 5201 }, advert: { id: 6201 } });
  assert.match(chat.thread, UUID);
  assert.deepEqual((await get(shop.access_token, '/threads')).body, { data: [] });
  await done('messages', { thread: chat.thread, text: 'Hello', written_at: '2026-12-20T10:30:00Z' });
  await done('messages', { thread: chat.thread, text: 'Still there?', written_at: '2026-12-20T10:31:00Z' });
  const answer = {
    id: chat.id, uuid: chat.thread, advert_id: 6201, interlocutor_id: 5201, total_count: 2, unread_count: 2, created_at: '2026-12-20 12:30:00', is_favourite: false,
  };
  assert.deepEqual((await get(shop.access_token, '/threads')).body, { data: [answer] });
  await done('settings', { wrapper: 'none', zone: 'UTC' });
  assert.deepEqual((await get(shop.access_token, '/threads')).body, [{ ...answer, created_at: '2026-12-20 10:30:00' }]);
  // The old number still names it, for its own account only.
  for (const name of [chat.thread, chat.id]) assert.equal((await get(shop.access_token, `/threads/${name}`)).body.uuid, chat.thread);
  const other = await seller();
  assert.deepEqual((await get(other.access_token, '/threads')).body, []);
  assert.equal((await get(other.access_token, `/threads/${chat.thread}/messages`)).status, 404);
  assert.deepEqual((await requests('?call=thread')).map(entry => entry.thread), [chat.thread, chat.thread]);
});

test('chats come in the order the test sets, page by page', async () => {
  const shop = await seller();
  const chats = [];
  for (let day = 1; day <= 5; day += 1) chats.push((await done('threads', { shop: shop.id, buyer: { id: 5300 + day }, advert: { id: 6300 }, messages: [{ text: 'Hello', written_at: `2026-11-0${day}T08:00:00Z` }] })).thread);
  await done('messages', { thread: chats[1], text: 'Still there?', written_at: '2026-11-09T08:00:00Z' });
  const uuids = async query => (await listOf(shop.access_token, '/threads', query)).map(thread => thread.uuid);
  assert.deepEqual(await uuids(), [chats[1], chats[4], chats[3], chats[2], chats[0]]);
  await done('settings', { thread_order: 'created' });
  assert.deepEqual(await uuids(), [...chats].reverse());
  await done('settings', { thread_order: 'oldest' });
  assert.deepEqual(await uuids(), chats);
  assert.deepEqual(await uuids({ limit: 2, offset: 1 }), chats.slice(1, 3));
  assert.deepEqual(await uuids({ interlocutor_id: 5304 }), [chats[3]]);
  assert.deepEqual(await uuids({ advert_id: 1 }), []);
  // A page smaller than asked for, and an empty one after the last.
  await done('settings', { page: 3 });
  assert.deepEqual(await uuids({ limit: 50 }), chats.slice(0, 3));
  assert.deepEqual(await uuids({ limit: 50, offset: 3 }), chats.slice(3));
  assert.deepEqual(await uuids({ limit: 50, offset: 5 }), []);
  const wrong = await get(shop.access_token, '/threads', { query: { limit: 'all' } });
  assert.deepEqual([wrong.status, wrong.body.error.validation[0].field], [400, 'limit']);
});

test('messages have the fields of OLX, and what the seller wrote in the app is sent', async () => {
  const shop = await seller();
  const { thread, id } = await done('threads', { shop: shop.id });
  const { ids: [first] } = await done('messages', { thread, text: 'Two\nlines', written_at: '2026-07-20T10:30:00Z' });
  await done('messages', { thread, author: 'shop', text: 'Answered in the app', written_at: '2026-07-20T10:31:00Z' });
  await done('messages', { thread, type: 'notice', raw: { created_at: 'yesterday' }, written_at: '2026-07-20T10:32:00Z' });
  const [buyer, own, notice] = await listOf(shop.access_token, `/threads/${thread}/messages`);
  assert.equal(Number.isInteger(buyer.id), true);
  assert.deepEqual(buyer, {
    id: buyer.id, uuid: first, thread_id: id, thread_uuid: thread, created_at: '2026-07-20 13:30:00', type: 'received', text: 'Two\nlines', is_read: true, attachments: null, cvs: [],
  });
  assert.deepEqual([own.type, own.text, own.is_read], ['sent', 'Answered in the app', true]);
  assert.deepEqual([notice.type, notice.text, notice.created_at], ['notice', null, 'yesterday']);
  assert.equal((await get(shop.access_token, `/threads/${thread}/messages/${first}`)).body.data.uuid, first);
  assert.equal((await get(shop.access_token, `/threads/${thread}/messages/${thread}`)).status, 404);
  await done('settings', { message_order: 'newest', page: 2 });
  assert.deepEqual((await listOf(shop.access_token, `/threads/${thread}/messages`)).map(message => message.type), ['notice', 'sent']);
  assert.deepEqual((await listOf(shop.access_token, `/threads/${thread}/messages`, { offset: 2 })).map(message => message.uuid), [first]);
});

test('the messages of a chat take an offset, or do not, as the test sets it', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id, messages: ['1', '2', '3', '4', '5'] });
  const texts = async query => (await listOf(shop.access_token, `/threads/${thread}/messages`, query)).map(message => message.text);
  await done('settings', { page: 2 });
  assert.deepEqual([await texts(), await texts({ offset: 2 }), await texts({ offset: 4 }), await texts({ offset: 5 })], [['1', '2'], ['3', '4'], ['5'], []]);
  await done('settings', { message_paging: 'ignored' });
  assert.deepEqual([await texts({ offset: 2 }), await texts({ offset: 4, limit: 1 })], [['1', '2'], ['1', '2']]);
  await done('settings', { message_paging: 'refused' });
  assert.deepEqual(await texts(), ['1', '2']);
  const refused = await get(shop.access_token, `/threads/${thread}/messages`, { query: { offset: 2 } });
  assert.deepEqual([refused.status, refused.body.error.validation[0].field], [400, 'offset']);
  // The list of chats has both by OLX's reference.
  assert.equal((await listOf(shop.access_token, '/threads', { offset: 0, limit: 1 })).length, 1);
});

test('a chat counts every message, or only those of the buyer', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id, messages: ['Hello', { author: 'shop', text: 'Good day' }, 'Is it new?'] });
  const counted = async () => {
    const { total_count: total, unread_count: unread } = (await get(shop.access_token, `/threads/${thread}`)).body.data;
    return [total, unread];
  };
  assert.deepEqual(await counted(), [3, 1]);
  await done('settings', { total_count: 'received' });
  assert.deepEqual(await counted(), [2, 1]);
});

test('reading leaves a chat unread; the app, the command and the setting mark it', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id, messages: ['First'] });
  const counts = async () => (await listOf(shop.access_token, '/threads')).map(one => [one.total_count, one.unread_count, one.is_favourite])[0];
  const read = () => listOf(shop.access_token, `/threads/${thread}/messages`);
  await read();
  assert.deepEqual(await counts(), [1, 1, false]);
  await done('open', { thread });
  assert.deepEqual(await counts(), [1, 0, false]);
  await done('messages', { thread, text: 'Second' });
  assert.deepEqual((await read()).map(message => message.is_read), [true, false]);
  const command = await post(shop.access_token, `/threads/${thread}/commands`, { command: 'mark-as-read' });
  assert.deepEqual([command.status, command.text], [204, '']);
  assert.deepEqual(await counts(), [2, 0, false]);
  assert.equal((await post(shop.access_token, `/threads/${thread}/commands`, { command: 'set-favourite', is_favourite: true })).status, 204);
  assert.deepEqual(await counts(), [2, 0, true]);
  for (const wrong of [{ command: 'delete' }, { command: 'set-favourite' }]) assert.equal((await post(shop.access_token, `/threads/${thread}/commands`, wrong)).status, 400);
  await done('messages', { thread, text: 'Third' });
  await done('settings', { reading: 'marks_read' });
  assert.deepEqual((await read()).map(message => message.is_read), [true, true, false]);
  assert.deepEqual(await counts(), [3, 0, true]);
});

test('a file opens with the seller\'s token only, and a CV has an address of its own', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id });
  await done('messages', { thread, text: 'Like this', files: [{ name: 'фото 1.png' }, { name: 'gone.png', missing: true }], cvs: [{ name: 'cv.pdf', content_type: 'application/pdf' }] });
  const [message] = await listOf(shop.access_token, `/threads/${thread}/messages`);
  assert.deepEqual(message.attachments.map(file => file.name), ['фото 1.png', 'gone.png']);
  const [photo, gone] = message.attachments.map(file => file.url);
  assert.equal(photo, `${url}/olx/api/partner/threads/${thread}/messages/${message.uuid}/attachments/0`);
  const opened = await fetch(photo, { headers: headersFor(shop.access_token) });
  assert.deepEqual([opened.status, opened.headers.get('content-type')], [200, 'application/octet-stream']);
  assert.equal(Buffer.from(await opened.arrayBuffer()).subarray(1, 4).toString(), 'PNG');
  assert.equal((await fetch(photo, { headers: { Version: '2.0' } })).status, 401);
  assert.equal((await fetch(photo, { headers: headersFor((await seller()).access_token) })).status, 404);
  const missing = await answerOf(await fetch(gone, { headers: headersFor(shop.access_token) }));
  assert.deepEqual([missing.status, missing.body.error.detail], [404, 'Attachment not found']);
  await next({ call: 'attachment', answer: 'refuse', status: 502, message: 'Attachment download failed' });
  assert.equal((await fetch(photo, { headers: headersFor(shop.access_token) })).status, 502);
  const cv = await fetch(message.cvs[0].url);
  assert.deepEqual([cv.status, cv.headers.get('content-type')], [200, 'application/pdf']);
});

// --- sending ----------------------------------------------------------------------------------

test('a message goes into its chat, and the answer names it or not', async () => {
  const shop = await seller();
  const { thread, id } = await done('threads', { shop: shop.id, messages: ['Is it in stock?'] });
  const first = await post(shop.access_token, `/threads/${thread}/messages`, { text: 'Yes, it is' });
  assert.equal(first.status, 200);
  assert.deepEqual([first.body.data.type, first.body.data.text, first.body.data.thread_uuid, 'thread_id' in first.body.data], ['sent', 'Yes, it is', thread, false]);
  assert.equal((await post(shop.access_token, `/threads/${id}/messages`, { text: 'By the old number' })).body.data.thread_id, id);
  await done('settings', { sent_answer: 'empty' });
  const unnamed = await post(shop.access_token, `/threads/${thread}/messages`, { text: 'Two are left' });
  assert.deepEqual([unnamed.status, unnamed.text], [200, '']);
  const messages = await listOf(shop.access_token, `/threads/${thread}/messages`);
  assert.deepEqual(messages.map(message => [message.type, message.text]), [['received', 'Is it in stock?'], ['sent', 'Yes, it is'], ['sent', 'By the old number'], ['sent', 'Two are left']]);
  assert.deepEqual((await sent(`?thread=${thread}`)).map(entry => [entry.shop, entry.text, entry.outcome, entry.message_id]), messages.slice(1).map(message => [shop.id, message.text, 'accepted', message.uuid]));
  const dialog = (await control('GET', `olx/messages?thread=${thread}`)).body.messages;
  assert.deepEqual(dialog.map(message => [message.id, message.author]), messages.map((message, index) => [message.uuid, index ? 'shop' : 'buyer']));
});

test('a phone and a link in a message stay, or are taken out as the test sets it', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id, messages: ['How do I reach you?'] });
  const text = 'Call +1 500 555 0123 or see https://shop.example/desk, 25 pieces for 1200';
  const send = async () => (await post(shop.access_token, `/threads/${thread}/messages`, { text })).body.data.text;
  assert.equal(await send(), text);
  await done('settings', { contacts: 'removed' });
  assert.equal(await send(), 'Call *** or see *** 25 pieces for 1200');
  // The list `sent` has what was sent, the chat what became of it.
  assert.deepEqual((await sent(`?thread=${thread}`)).map(entry => entry.text), [text, text]);
  assert.equal((await listOf(shop.access_token, `/threads/${thread}/messages`)).at(-1).text, 'Call *** or see *** 25 pieces for 1200');
});

test('OLX opens the files of a message at the addresses it is given', async () => {
  const asked = [];
  const files = createServer((request, response) => {
    asked.push([request.url, request.headers.authorization]);
    if (request.url === '/moved.png') return response.writeHead(302, { Location: '/a.png' }).end();
    if (request.url === '/gone.png') return response.writeHead(404).end();
    return response.writeHead(200, { 'Content-Type': request.url.includes('pdf') ? 'application/pdf' : 'image/png' }).end('picture');
  });
  const store = await listening(files);
  try {
    const shop = await seller();
    const { thread } = await done('threads', { shop: shop.id, messages: ['Send me a photo'] });
    const send = (text, names) => post(shop.access_token, `/threads/${thread}/messages`, { text, attachments: names.map(name => ({ url: `${store}/${name}` })) });
    const taken = await send('Front and side', ['a.png?signature=one', encodeURIComponent('збоку.png')]);
    assert.deepEqual(taken.body.data.attachments.map(file => file.name), ['a.png', 'збоку.png']);
    assert.deepEqual(asked[0], ['/a.png?signature=one', undefined]);
    for (const names of [['gone.png'], ['moved.png'], ['a.pdf'], Array(10).fill('a.png')]) {
      const { status, body } = await send('Look', names);
      assert.deepEqual([status, body.error.title, body.error.validation[0].field], [400, 'Invalid request', 'attachments'], names[0]);
    }
    const [{ files: got }, ...refused] = await sent();
    assert.deepEqual(got.map(file => [file.url, file.name, file.content_type, file.size]), [
      [`${store}/a.png?signature=one`, 'a.png', 'image/png', 7],
      [`${store}/${encodeURIComponent('збоку.png')}`, 'збоку.png', 'image/png', 7],
    ]);
    assert.deepEqual(refused.map(entry => entry.outcome), ['refused', 'refused', 'refused', 'refused']);
    assert.equal((await listOf(shop.access_token, `/threads/${thread}/messages`)).length, 2);
  } finally {
    stop(files);
  }
});

test('a message without a text, too long, or not in JSON is refused and reaches no chat', async () => {
  const shop = await seller();
  const { thread } = await done('threads', { shop: shop.id, messages: ['Hello'] });
  const path = `/threads/${thread}/messages`;
  assert.equal((await post(shop.access_token, path, { text: 'я'.repeat(4000) })).status, 200);
  for (const data of [{}, { text: ' ' }, { text: 'я'.repeat(4001) }, { attachments: [{ url: `${url}/a.png` }] }]) {
    const { status, body } = await post(shop.access_token, path, data);
    assert.deepEqual([status, body.error.detail, body.error.validation[0].field], [400, 'Data validation error occurred', 'text']);
  }
  const form = await fetch(`${url}/olx/api/partner${path}`, { method: 'POST', headers: headersFor(shop.access_token), body: new URLSearchParams({ text: 'Hi' }) });
  assert.equal(form.status, 415);
  const broken = await answerOf(await fetch(`${url}/olx/api/partner${path}`, { method: 'POST', headers: { ...headersFor(shop.access_token), 'Content-Type': 'application/json' }, body: '{"text":' }));
  assert.deepEqual([broken.status, broken.body], [400, { data: { error: { status: 400, title: 'Bad Request', detail: 'Error while decoding JSON data: Syntax error' } } }]);
  assert.equal((await post(shop.access_token, `/threads/${crypto.randomUUID()}/messages`, { text: 'Hi' })).status, 404);
  assert.equal((await listOf(shop.access_token, path)).length, 2);
});

// --- the answers a test asks for -----------------------------------------------------------------

test('refuse: OLX\'s own refusals by name, by status, or the usual one of the call', async () => {
  const shop = await seller();
  const me = async rule => {
    await next({ call: 'me', answer: 'refuse', ...rule });
    return get(shop.access_token, '/users/me');
  };
  const forbidden = { error: { status: 403, title: 'Forbidden', detail: 'Forbidden' } };
  assert.deepEqual((await me({})).body, forbidden);
  assert.deepEqual((await me({ error: 'forbidden' })).body, forbidden);
  assert.deepEqual([(await me({ error: 'insufficient_scope' })).status, (await me({ error: 'invalid_token' })).body.error], [401, 'invalid_token']);
  const broken = await me({ status: 500, message: 'Something broke' });
  assert.deepEqual([broken.status, broken.body.error.title, broken.body.error.detail], [500, 'Internal Server Error', 'Something broke']);

  const renewal = async rule => {
    await next({ call: 'renew', answer: 'refuse', ...rule });
    const { status, body } = await renew(shop.refresh_token);
    return [status, body.error];
  };
  assert.deepEqual(await renewal({}), [400, 'invalid_grant']);
  assert.deepEqual(await renewal({ error: 'invalid_grant', status: 401 }), [401, 'invalid_grant']);
  assert.deepEqual(await renewal({ error: 'inactive_client' }), [401, 'invalid_client']);
  assert.deepEqual(await renewal({ error: 'invalid_client' }), [400, 'invalid_client']);
  assert.deepEqual(await renewal({ error: 'unauthorized_client' }), [400, 'unauthorized_client']);
  assert.equal((await renewal({ status: 503 }))[0], 503);
  assert.equal((await renew(shop.refresh_token)).status, 200);
  const code = await codeFor(shop.id);
  await next({ call: 'exchange', answer: 'refuse' });
  assert.match((await exchange(code)).body.error_description, /^Authorization code/);
});

test('refuse: the block of the server\'s address is a page in HTML, for every call', async () => {
  const shop = await seller();
  await next({ call: '*', answer: 'refuse', error: 'blocked', times: 'always' });
  for (const answer of [await get(shop.access_token, '/threads'), await renew(shop.refresh_token)]) {
    assert.deepEqual([answer.status, answer.headers.get('content-type')], [403, 'text/html']);
    assert.match(answer.text, /The request could not be satisfied[\s\S]+Request ID: \S+/);
  }
  await next();
  assert.equal((await get(shop.access_token, '/threads')).status, 200);
});

test('throttle, silence and a lost answer', async () => {
  const shop = await seller();
  await next({ call: 'threads', answer: 'throttle' }, { call: 'threads', answer: 'throttle', retry_after: 7 });
  const plain = await get(shop.access_token, '/threads');
  assert.deepEqual([plain.status, plain.body.error.title, plain.headers.get('retry-after')], [429, 'Too Many Requests', null]);
  assert.equal((await get(shop.access_token, '/threads')).headers.get('retry-after'), '7');

  await next({ call: 'me', answer: 'hold' });
  const held = get(shop.access_token, '/users/me');
  await until(() => requests('?call=me'), list => list.some(entry => entry.outcome === 'held'));
  await next();
  assert.equal((await held).status, 200);

  // The code is used up by an exchange whose answer was lost.
  const code = await codeFor(shop.id);
  await next({ call: 'exchange', answer: 'drop_answer' });
  await assert.rejects(exchange(code));
  assert.equal((await exchange(code)).body.error, 'invalid_grant');
});

// --- the control API ------------------------------------------------------------------------------

test('a control call that asks for something that cannot be says so', async () => {
  const shop = await done('shops', {});
  const { thread, advert } = await done('threads', { shop: shop.id });
  const other = await done('shops', {});
  for (const [path, data] of [
    ['shops', { key: 'a key' }], ['shops', { id: 'lamps' }],
    ['threads', { shop: '1' }], ['threads', { shop: shop.id, site: 'promua' }], ['threads', { shop: shop.id, buyer: { phone: '1' } }], ['threads', { shop: other.id, advert: { id: advert.id } }],
    ['messages', { thread: 'nobody', text: 'Hi' }], ['messages', { thread }], ['messages', { thread, text: 'Hi', author: 'system' }],
    ['authorize', { url: signInPage(), shop: '1' }], ['authorize', { url: signInPage(), shop: shop.id, code: 'old' }],
    ['access', { shop: shop.id, expires_in: 5 }], ['application', { state: 'asleep' }], ['open', { thread: 'nobody' }],
    ['settings', { wrapper: 'paper' }], ['settings', { expires_in: 0 }], ['settings', { order: 'changed' }],
    ['behaviour', { next: [{ call: 'rooms', answer: 'refuse' }] }], ['behaviour', { next: [{ call: 'me', answer: 'refuse', error: 'tired' }] }],
  ]) {
    const { status, body } = await control('POST', `olx/${path}`, data);
    assert.equal(status, 400, `${path} ${JSON.stringify(data)}`);
    assert.equal(typeof body.message, 'string');
  }
  assert.equal((await control('PATCH', 'olx/messages', { id: 1, text: 'Other' })).status, 400);
  assert.equal((await control('POST', 'olx/toString', {})).status, 404);
});

test('a test can ask what was given to an account, and gets nothing of another', async () => {
  const shop = await seller();
  const other = await seller();
  await done('access', { shop: shop.id, expires_in: 0, refresh: 'new' });
  const later = (await renew(shop.refresh_token)).body;
  const { application, codes, tokens } = await done('secrets', { shop: shop.id }, { secret: true });
  assert.equal(application, CLIENT.client_secret);
  assert.equal(codes.length, 1);
  assert.ok(secrets.includes(codes[0]));
  assert.deepEqual([...tokens].sort(), [shop.access_token, shop.refresh_token, later.access_token, later.refresh_token].sort());
  assert.ok(![...codes, ...tokens].some(value => [other.access_token, other.refresh_token].includes(value)));
});

test('reset brings back the usual settings and the application', async () => {
  await done('settings', { expires_in: 5, wrapper: 'none', thread_order: 'oldest' });
  await done('application', { state: 'new_secret' });
  const settings = await done('reset', {});
  assert.deepEqual([settings.expires_in, settings.wrapper, settings.thread_order], [900, 'data', 'changed']);
  assert.equal((await seller()).expires_in, 900);
});

test('the lists tell a sign-in, a renewal and each call by the seller', async () => {
  const shop = await seller();
  await renew(shop.refresh_token);
  await get(shop.access_token, '/threads', { query: { limit: 1, token: shop.access_token } });
  await done('access', { shop: shop.id, expires_in: 0 });
  await get(shop.access_token, '/users/me');
  await get('nobody-has-this-token', '/users/me');
  await renew('nobody-has-this-one');
  await answerOf(await fetch(`${url}/olx/api/partner/adverts?access_token=${shop.access_token}`));
  assert.deepEqual((await requests()).map(entry => [entry.call, entry.shop, entry.status, entry.query]), [
    ['exchange', shop.id, 200, {}],
    ['renew', shop.id, 200, {}],
    ['threads', shop.id, 200, { limit: '1' }],
    ['me', shop.id, 401, {}],
    ['me', null, 401, {}],
    ['renew', null, 400, {}],
    [null, null, 404, {}],
  ]);
  assert.equal((await requests(`?shop=${shop.id}&call=renew`)).length, 1);
});

// Runs last: over everything the tests above were answered and shown.
test('no code, token or secret is in anything it printed or answered', () => {
  assert.ok(secrets.length > 60 && output.some(line => line.startsWith('stand-in marketplaces: olx renew')));
  const seen = output.join('\n');
  assert.deepEqual(secrets.filter(secret => seen.includes(secret)), []);
});
