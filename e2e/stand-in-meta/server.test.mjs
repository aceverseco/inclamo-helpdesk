// Tests of the stand-in Meta itself: it must page, refuse and hide as Meta's
// pages say, or the end-to-end tests of the gallery and of comments prove
// nothing.
//   node --test e2e/stand-in-meta/server.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { createServer } from 'node:http';
import { LOGIN_PERMISSIONS, MESSAGING_FIELDS, VERSION, createStandIn, digest, fieldsOf } from './server.mjs';

const PAGE = '1180000000000001';
const TOKEN = 'token-of-the-page';
const INSTAGRAM = '17840000000000001';
const OTHER_PAGE = '1180000000000002';
const OTHER_TOKEN = 'token-of-the-other-page';
const POST_FIELDS = 'id,message,created_time,permalink_url,full_picture';
const APP = { id: '1180000000000009', secret: 'secret-of-the-app' };
const APP_TOKEN = `${APP.id}|${APP.secret}`;

let server;
let url;
// The helpdesk the notices go to: it keeps them and answers `answers`.
let helpdesk;
const told = [];
let answers = 200;

const listen = one => new Promise(resolve => one.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${one.address().port}`)));
const answered = async response => ({ status: response.status, body: await response.json() });
const control = async (method, path, body) =>
  answered(await fetch(`${url}/__e2e/${path}`, { method, headers: { 'Content-Type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) }));
const graph = async (path, { token = TOKEN, query = {}, form, method = form ? 'POST' : 'GET' } = {}) =>
  answered(await fetch(`${url}/${VERSION}/${path}?${new URLSearchParams(query)}`, { method, headers: token ? { Authorization: `Bearer ${token}` } : {}, body: form && new URLSearchParams(form) }));
const post = (number, extra = {}) => ({
  id: `${PAGE}_${number}`,
  message: `Post ${number}`,
  created_time: new Date(Date.UTC(2026, 11, 1, 0, number)).toISOString(),
  permalink_url: `https://www.facebook.com/${PAGE}/posts/${number}`,
  ...extra,
});
const posts = (count, sizes) => control('POST', 'lists', { id: PAGE, list: 'published_posts', items: Array.from({ length: count }, (_, index) => post(index + 1)), sizes });
const numbers = answer => answer.body.data.map(item => Number(item.id.split('_')[1]));
const latest = async () => (await control('GET', 'requests')).body.requests.at(-1);

before(async () => {
  helpdesk = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      told.push({ path: request.url, headers: request.headers, raw: Buffer.concat(chunks) });
      response.writeHead(answers).end();
    });
  });
  ({ server } = createStandIn({ quiet: true, app: APP, helpdesk: await listen(helpdesk) }));
  url = await listen(server);
});
after(() => {
  server.close();
  helpdesk.close();
});
beforeEach(async () => {
  await control('POST', 'pages', { id: PAGE, token: TOKEN, instagram_id: INSTAGRAM, name: 'Lamps', username: 'the.lamps' });
  await control('POST', 'pages', { id: OTHER_PAGE, token: OTHER_TOKEN });
  await posts(3);
  for (const [id, list] of [[PAGE, 'published_posts'], [PAGE, 'video_reels'], [INSTAGRAM, 'media']]) await control('POST', 'failing', { id, list, answer: null });
});

test('a list is given newest first, with the fields that were asked for', async () => {
  const answer = await graph(`${PAGE}/published_posts`, { query: { fields: 'id,message' } });

  assert.equal(answer.status, 200);
  assert.deepEqual(answer.body.data, [3, 2, 1].map(number => ({ id: `${PAGE}_${number}`, message: `Post ${number}` })));
  assert.equal(answer.body.paging.next, undefined);
  // An item without a field is given without it, as Meta leaves out a missing picture.
  assert.equal('full_picture' in (await graph(`${PAGE}/published_posts`, { query: { fields: POST_FIELDS } })).body.data[0], false);
});

test('Reels and Instagram media are lists of their own, dated in either form', async () => {
  await control('POST', 'lists', { id: PAGE, list: 'video_reels', items: [{ id: '1', created_time: '2026-12-02T00:00:00+0000' }, { id: '2', post_id: '77', created_time: Date.UTC(2026, 11, 3) / 1000 }] });
  await control('POST', 'lists', { id: INSTAGRAM, list: 'media', items: [{ id: '9', caption: 'Hello', timestamp: '2026-12-02T00:00:00+0000' }] });

  assert.deepEqual((await graph(`${PAGE}/video_reels`, { query: { fields: 'id,post_id' } })).body.data, [{ id: '2', post_id: '77' }, { id: '1' }]);
  assert.deepEqual((await graph(`${INSTAGRAM}/media`, { query: { fields: 'id,caption' } })).body.data, [{ id: '9', caption: 'Hello' }]);
});

test('paging goes on by the cursor until next is missing', async () => {
  await posts(5);
  const first = await graph(`${PAGE}/published_posts`, { query: { limit: '2' } });
  const second = await graph(`${PAGE}/published_posts`, { query: { limit: '2', after: first.body.paging.cursors.after } });
  const third = await graph(`${PAGE}/published_posts`, { query: { limit: '2', after: second.body.paging.cursors.after } });

  assert.deepEqual([first, second, third].map(numbers), [[5, 4], [3, 2], [1]]);
  assert.deepEqual([first, second, third].map(answer => 'next' in answer.body.paging), [true, true, false]);
  // As Meta's, `next` is a whole address that holds the token.
  assert.equal(new URL(first.body.paging.next).searchParams.get('access_token'), TOKEN);
});

test('an answer may be short or empty while there are more', async () => {
  await posts(5, [2, 0]);
  const seen = [];
  let after;
  do {
    const answer = await graph(`${PAGE}/published_posts`, { query: { limit: '50', ...(after && { after }) } });
    seen.push(numbers(answer));
    after = answer.body.paging.next && answer.body.paging.cursors.after;
  } while (after);

  assert.deepEqual(seen, [[5, 4], [], [3, 2, 1]]);
});

test('a cursor goes on from its item when a post was added on top', async () => {
  const first = await graph(`${PAGE}/published_posts`, { query: { limit: '1' } });
  await posts(4);

  assert.deepEqual(numbers(await graph(`${PAGE}/published_posts`, { query: { after: first.body.paging.cursors.after } })), [2, 1]);
  assert.equal((await graph(`${PAGE}/published_posts`, { query: { after: 'bm90LWEtY3Vyc29y' } })).body.error.code, 100);
});

test('only the token of the Page reads its lists, and only from the header', async () => {
  assert.equal((await graph(`${PAGE}/published_posts`, { token: null })).body.error.code, 190);
  assert.equal((await graph(`${PAGE}/published_posts`, { token: 'unknown' })).body.error.code, 190);
  const foreign = await graph(`${PAGE}/published_posts`, { token: OTHER_TOKEN });
  assert.deepEqual([foreign.body.error.code, foreign.body.error.error_subcode], [100, 33]);
  assert.equal((await graph(`${INSTAGRAM}/media`, { token: OTHER_TOKEN })).body.error.code, 100);
  assert.equal((await graph(`${INSTAGRAM}/media`)).status, 200);

  assert.equal((await graph(`${PAGE}/published_posts`, { query: { access_token: TOKEN } })).body.error.code, 190);
  assert.equal((await latest()).outcome, 'token_in_url');
});

test('what other people wrote needs a permission the token does not have, and spoils the whole call', async () => {
  for (const field of ['comments.summary(true)', 'likes.limit(0).summary(true)', 'reactions']) {
    const answer = await graph(`${PAGE}/published_posts`, { query: { fields: `${POST_FIELDS},${field}` } });
    assert.equal(answer.body.error.code, 10, field);
    assert.equal(answer.body.data, undefined);
  }
  assert.equal((await graph(`${PAGE}/published_posts`, { query: { fields: 'id,caption' } })).body.error.code, 100);
});

test('a limit Meta does not take is refused', async () => {
  for (const limit of ['0', '101', 'all']) assert.equal((await graph(`${PAGE}/published_posts`, { query: { limit } })).body.error.code, 100, limit);
});

test('one list fails as it was told, the others go on', async () => {
  for (const [answer, status, code] of [['token', 400, 190], ['permission', 400, 100], ['rate_limit', 400, 80001], ['outage', 500, 1]]) {
    await control('POST', 'failing', { id: PAGE, list: 'published_posts', answer });
    const failed = await graph(`${PAGE}/published_posts`);
    assert.deepEqual([failed.status, failed.body.error.code], [status, code]);
    assert.equal((await graph(`${PAGE}/video_reels`)).status, 200);
    assert.equal((await graph(`${INSTAGRAM}/media`)).status, 200);
  }
  await control('POST', 'failing', { id: PAGE, list: 'published_posts', answer: null });
  assert.equal((await graph(`${PAGE}/published_posts`)).status, 200);
});

test('every call is recorded with its method and without a token; what is not played is unknown', async () => {
  const before = (await control('GET', 'requests')).body.methods;
  await graph(`${PAGE}/published_posts`, { query: { fields: 'id', limit: '5' } });
  assert.deepEqual({ ...(await latest()), at: null }, { at: null, method: 'GET', path: `/${VERSION}/${PAGE}/published_posts`, query: { fields: 'id', limit: '5' }, access: digest(TOKEN), outcome: 'answered' });

  assert.equal((await graph(`${PAGE}/published_posts`, { method: 'POST' })).status, 400);
  assert.equal((await graph(`${PAGE}/feed`)).status, 400);
  assert.equal((await latest()).outcome, 'unknown');
  assert.equal((await fetch(`${url}/v18.0/${PAGE}/published_posts`, { headers: { Authorization: `Bearer ${TOKEN}` } })).status, 400);
  await graph(`${PAGE}/published_posts`, { query: { access_token: TOKEN, appsecret_proof: 'abc' } });

  const { requests, methods } = (await control('GET', 'requests')).body;
  assert.equal(methods.POST, (before.POST || 0) + 1);
  assert.equal(methods.GET, before.GET + 4);
  assert.equal(JSON.stringify(requests).includes(TOKEN), false);
});

const debug = (token, options = {}) => graph('debug_token', { token: APP_TOKEN, query: { input_token: token }, ...options });
const subscriptions = async (page = PAGE) => (await control('GET', 'subscriptions')).body[page];

test('what a Page token may do is told to the app, with whom each permission is for', async () => {
  const { status, body } = await debug(TOKEN);
  assert.equal(status, 200);
  assert.deepEqual({ ...body.data, granular_scopes: null }, { app_id: APP.id, type: 'PAGE', application: 'E2E', profile_id: PAGE, is_valid: true, expires_at: 0, data_access_expires_at: 0, scopes: LOGIN_PERMISSIONS, granular_scopes: null });
  const targets = Object.fromEntries(body.data.granular_scopes.map(entry => [entry.scope, entry.target_ids]));
  // One without target_ids holds for everything.
  assert.deepEqual([targets.pages_messaging, targets.instagram_basic, targets.business_management], [[PAGE], [INSTAGRAM], undefined]);

  await control('POST', 'grants', { token: TOKEN, scopes: ['pages_messaging', 'instagram_basic'], targets: { instagram_basic: ['7'] }, data_access_expires_at: 5 });
  const narrower = (await debug(TOKEN)).body.data;
  assert.deepEqual([narrower.scopes, narrower.granular_scopes, narrower.data_access_expires_at], [['pages_messaging', 'instagram_basic'], [{ scope: 'pages_messaging', target_ids: [PAGE] }, { scope: 'instagram_basic', target_ids: ['7'] }], 5]);
});

test('a dead token is told as an answer; a refused question is an error of its own', async () => {
  await control('POST', 'grants', { token: TOKEN, is_valid: false });
  const dead = await debug(TOKEN);
  // Its permissions are still listed: only is_valid says that it is dead.
  assert.deepEqual([dead.status, dead.body.data.is_valid, dead.body.data.error.code, dead.body.data.scopes], [200, false, 190, LOGIN_PERMISSIONS]);
  assert.equal((await graph(`${PAGE}/published_posts`)).body.error.code, 190);
  assert.deepEqual((await debug('unknown')).body.data, { is_valid: false, scopes: [], error: { code: 190, message: 'Invalid OAuth access token.' } });

  for (const token of [`${APP.id}|other-secret`, TOKEN, null]) {
    const refused = await debug(TOKEN, { token });
    assert.deepEqual([refused.status, refused.body.error.code, refused.body.data], [401, 190, undefined]);
  }
  assert.equal((await debug(TOKEN, { query: {} })).body.error.code, 100);
});

test('a Page sends our app what the last POST named, and nothing else', async () => {
  const listed = await graph(`${PAGE}/subscribed_apps`);
  assert.deepEqual(listed.body.data.map(app => [app.id === APP.id, app.subscribed_fields]), [[false, ['leadgen']], [true, MESSAGING_FIELDS]]);

  assert.deepEqual(await graph(`${PAGE}/subscribed_apps`, { form: { subscribed_fields: 'messages,feed' } }), { status: 200, body: { success: true } });
  assert.deepEqual(await subscriptions(), ['messages', 'feed']);
  assert.deepEqual((await graph(`${PAGE}/subscribed_apps`)).body.data[1].subscribed_fields, ['messages', 'feed']);
  assert.deepEqual(await subscriptions(OTHER_PAGE), MESSAGING_FIELDS);

  await control('POST', 'subscriptions', { id: PAGE, fields: [] });
  assert.equal((await graph(`${PAGE}/subscribed_apps`)).body.data.some(app => app.id === APP.id), false);
});

test('a subscription that is refused changes nothing', async () => {
  const subscribe = (subscribed_fields, options = {}) => graph(`${PAGE}/subscribed_apps`, { form: { subscribed_fields }, ...options });
  // Instagram's comments are no field of a Page.
  for (const fields of ['messages,comments', '']) assert.equal((await subscribe(fields)).body.error.code, 100, fields);
  assert.equal((await subscribe('feed', { token: OTHER_TOKEN })).body.error.error_subcode, 33);
  assert.equal((await graph(`${INSTAGRAM}/subscribed_apps`)).body.error.error_subcode, 33);
  assert.equal((await graph(`${PAGE}/subscribed_apps`, { method: 'DELETE' })).body.error.code, 100);

  await control('POST', 'grants', { token: TOKEN, scopes: ['pages_manage_metadata'] });
  assert.deepEqual([(await subscribe('messages,feed')).status, (await subscribe('messages,feed')).body.error.code], [403, 200]);
  await control('POST', 'grants', { token: TOKEN, scopes: ['pages_messaging'] });
  assert.equal((await subscribe('messages,feed')).body.error.code, 200);
  assert.equal((await graph(`${PAGE}/subscribed_apps`)).body.error.code, 200);
  assert.deepEqual(await subscriptions(), MESSAGING_FIELDS);
});

test('a login is exchanged for a lasting token, which lists its Pages one by one', async () => {
  await control('POST', 'logins', { user_token: 'person', pages: [{ id: OTHER_PAGE, token: 'other-new' }, { id: PAGE, token: 'page-new', scopes: ['pages_messaging'] }] });
  const trade = (query, options) => graph('oauth/access_token', { token: null, query: { grant_type: 'fb_exchange_token', client_id: APP.id, client_secret: APP.secret, fb_exchange_token: 'person', ...query }, ...options });
  const { body: { access_token: lasting, token_type: type } } = await trade();
  assert.equal(type, 'bearer');
  assert.deepEqual([(await latest()).query, (await latest()).access], [{ grant_type: 'fb_exchange_token', client_id: APP.id }, digest('person')]);

  const fields = 'id,access_token,instagram_business_account';
  const first = await graph('me/accounts', { token: lasting, query: { fields } });
  assert.deepEqual(first.body.data, [{ id: OTHER_PAGE, access_token: 'other-new' }]);
  const second = await graph('me/accounts', { token: lasting, query: { fields, after: first.body.paging.cursors.after } });
  assert.deepEqual([second.body.data, second.body.paging.next], [[{ id: PAGE, access_token: 'page-new', instagram_business_account: { id: INSTAGRAM } }], undefined]);

  // The new token has its own rights; the earlier one keeps those it had.
  assert.deepEqual((await debug('page-new')).body.data.scopes, ['pages_messaging']);
  assert.deepEqual((await debug(TOKEN)).body.data.scopes, LOGIN_PERMISSIONS);

  // The browser's own token lists nothing here, and a login that is none is refused.
  assert.equal((await graph('me/accounts', { token: 'person' })).body.error.code, 190);
  assert.equal((await trade({ fb_exchange_token: 'nobody' })).body.error.code, 190);
  assert.equal((await trade({ client_secret: 'other' })).body.error.code, 1);
  assert.equal((await trade({ grant_type: 'client_credentials' })).body.error.code, 100);
});

test('a call about a Page fails as it was told, the others go on', async () => {
  const calls = { debug_token: () => debug(TOKEN), subscribed_apps: () => graph(`${PAGE}/subscribed_apps`), subscribe: () => graph(`${PAGE}/subscribed_apps`, { form: { subscribed_fields: 'feed' } }) };
  for (const [list, permission] of [['debug_token', 100], ['subscribed_apps', 200], ['subscribe', 200]]) {
    for (const [answer, code] of [['token', 190], ['permission', permission], ['rate_limit', 80001], ['outage', 1]]) {
      await control('POST', 'failing', { id: PAGE, list, answer });
      assert.equal((await calls[list]()).body.error.code, code, `${list} ${answer}`);
      for (const other of Object.keys(calls).filter(name => name !== list)) assert.equal((await calls[other]()).status, 200, `${other} beside ${list}`);
    }
    await control('POST', 'failing', { id: PAGE, list, answer: null });
    assert.equal((await calls[list]()).status, 200);
  }
});

test('a proof of the app secret may be missing, never wrong', async () => {
  const proof = createHmac('sha256', APP.secret).update(TOKEN).digest('hex');
  assert.equal((await graph(`${PAGE}/published_posts`, { query: { appsecret_proof: proof } })).status, 200);
  assert.equal((await graph(`${PAGE}/subscribed_apps`, { form: { subscribed_fields: 'feed', appsecret_proof: proof } })).status, 200);
  assert.equal((await graph(`${PAGE}/published_posts`, { query: { appsecret_proof: 'abc' } })).body.error.code, 100);
});

test('no secret stands in the record, and the record can be forgotten', async () => {
  await control('POST', 'logins', { user_token: 'person', pages: [{ id: PAGE, token: 'page-new' }] });
  const { body: { access_token: lasting } } = await graph('oauth/access_token', { token: null, query: { grant_type: 'fb_exchange_token', client_id: APP.id, client_secret: APP.secret, fb_exchange_token: 'person' } });
  await graph('me/accounts', { token: lasting, query: { fields: 'id,access_token' } });
  await debug('page-new');
  await graph(`${PAGE}/subscribed_apps`, { form: { subscribed_fields: 'feed', access_token: TOKEN, appsecret_proof: 'abc' } });
  await fetch(`${url}/${VERSION}/me/subscribed_apps`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ access_token: TOKEN }) });
  const record = JSON.stringify((await control('GET', 'requests')).body);
  for (const secret of [TOKEN, 'page-new', '"person"', lasting, APP.secret, 'abc']) assert.equal(record.includes(secret), false, secret);
  assert.deepEqual((await latest()).form, undefined);

  await control('DELETE', 'log');
  assert.deepEqual((await control('GET', 'requests')).body, { requests: [], methods: {} });
});

// --- comments ----------------------------------------------------------------

const POST = `${PAGE}_1`;
const MEDIA = '179000000000001';
const FACEBOOK = 'id,message,from{id,name},created_time,parent{id,from{id,name}},is_hidden,attachment{type},permalink_url,message_tags';
const ON_INSTAGRAM = 'id,text,username,from{id,username},timestamp,hidden,parent_id';
const STREAM = `comments.limit(25).filter(stream).order(reverse_chronological){${FACEBOOK}}`;
const ALLOWED = [...LOGIN_PERMISSIONS, 'pages_read_user_content', 'pages_manage_engagement', 'instagram_manage_comments'];
const ANNA = { id: '7001', name: 'Anna Example' };
const BORIS = { id: '7002', name: 'boris.example' };

// The token may do everything with comments, and the Instagram account has one photo.
async function withComments() {
  await control('POST', 'grants', { token: TOKEN, scopes: ALLOWED });
  await control('POST', 'lists', { id: INSTAGRAM, list: 'media', items: [{ id: MEDIA, caption: 'A lamp', timestamp: '2026-12-02T00:00:00+0000', username: 'the.lamps' }] });
}
const second = number => new Date(Date.UTC(2026, 11, 24, 10, 0, number)).toISOString();
const write = async comment => {
  const { status, body } = await control('POST', 'comments', comment);
  assert.equal(status, 201, JSON.stringify(body));
  return body.id;
};
// A post anew for a test: comments stay with their publication.
async function newPost(number) {
  await control('POST', 'lists', { id: PAGE, list: 'published_posts', items: [post(number)] });
  return `${PAGE}_${number}`;
}
async function newMedia(id) {
  await control('POST', 'lists', { id: INSTAGRAM, list: 'media', items: [{ id, timestamp: '2026-12-02T00:00:00+0000' }] });
  return id;
}
const GONE = { status: 400, code: 100, subcode: 33 };
const refusal = ({ status, body }) => ({ status, code: body.error?.code, ...(body.error?.error_subcode && { subcode: body.error.error_subcode }) });

test('the fields of a call may have options and fields of their own', () => {
  assert.deepEqual(fieldsOf('id, a.limit(2).filter(stream){b{c},d}'), [
    { name: 'id', options: {}, fields: null, text: '' },
    {
      name: 'a', options: { limit: '2', filter: 'stream' }, text: 'b{c},d', fields: [
        { name: 'b', options: {}, text: 'c', fields: [{ name: 'c', options: {}, fields: null, text: '' }] },
        { name: 'd', options: {}, fields: null, text: '' },
      ],
    },
  ]);
  for (const broken of ['', 'id,', 'a{b', 'a{b}}', 'a{}', 'a.limit(2']) assert.equal(fieldsOf(broken), null, broken);
});

test('Facebook comments stand in the list of posts, under a post and by their own id', async () => {
  await withComments();
  const on = await newPost(11);
  const first = await write({ on, by: ANNA, text: 'How much?', written_at: second(1) });
  const answer = await write({ on, by: 'store', text: 'It is $20', under: first, written_at: second(2) });
  const unnamed = await write({ on, attachment: 'photo', written_at: second(3) });

  assert.equal(first.startsWith('11_'), true, 'the id of a comment does not name the Page');
  const link = id => `https://www.facebook.com/${on}?comment_id=${id.split('_')[1]}`;
  const expected = [
    { id: unnamed, message: '', created_time: '2026-12-24T10:00:03+0000', is_hidden: false, attachment: { type: 'photo' }, permalink_url: link(unnamed) },
    { id: answer, message: 'It is $20', from: { id: PAGE, name: 'Lamps' }, created_time: '2026-12-24T10:00:02+0000', parent: { id: first, from: ANNA }, is_hidden: false, permalink_url: link(answer) },
    { id: first, message: 'How much?', from: ANNA, created_time: '2026-12-24T10:00:01+0000', is_hidden: false, permalink_url: link(first) },
  ];
  const [listed] = (await graph(`${PAGE}/published_posts`, { query: { fields: `id,message,${STREAM}`, limit: '25' } })).body.data;
  assert.deepEqual([listed.id, listed.message, listed.comments.data], [on, 'Post 11', expected]);
  assert.equal(listed.comments.paging.next, undefined);
  const under = await graph(`${on}/comments`, { query: { fields: FACEBOOK, filter: 'stream', order: 'reverse_chronological' } });
  assert.deepEqual(under.body.data, expected);
  assert.deepEqual((await graph(answer, { query: { fields: FACEBOOK } })).body, expected[1]);
  assert.deepEqual((await graph(on, { query: { fields: `id,${STREAM}` } })).body.comments.data, expected);

  // Whoever forgets the filter and the order gets the first level alone, the oldest first.
  assert.deepEqual((await graph(`${on}/comments`)).body.data, [{ id: first }, { id: unnamed }]);
  // A comment that names somebody, and a post without comments.
  const named = await write({ on, by: ANNA, text: 'Boris Example, look', names: [{ id: '7002', name: 'Boris Example' }] });
  assert.deepEqual((await graph(named, { query: { fields: 'message_tags' } })).body.message_tags, [{ id: '7002', name: 'Boris Example', type: 'user', offset: 0, length: 13 }]);
  const quiet = await newPost(12);
  assert.deepEqual((await graph(`${PAGE}/published_posts`, { query: { fields: `id,${STREAM}` } })).body.data, [{ id: quiet }]);
  assert.deepEqual((await graph(`${quiet}/comments`)).body, { data: [] });
});

test('Instagram comments hold their replies, which are oldest first', async () => {
  await withComments();
  const on = await newMedia('179000000000011');
  const first = await write({ on, by: BORIS, text: 'Price?', written_at: second(1) });
  const answer = await write({ on, by: 'store', text: '@boris.example $20', under: first, written_at: second(2) });
  const more = await write({ on, by: BORIS, text: '@the.lamps thanks', under: first, written_at: second(3) });
  const unnamed = await write({ on, text: 'Nice', written_at: second(4) });

  const replies = [
    { id: answer, text: '@boris.example $20', username: 'the.lamps', from: { id: INSTAGRAM, username: 'the.lamps' }, timestamp: '2026-12-24T10:00:02+0000', hidden: false, parent_id: first },
    { id: more, text: '@the.lamps thanks', username: BORIS.name, from: { id: BORIS.id, username: BORIS.name }, timestamp: '2026-12-24T10:00:03+0000', hidden: false, parent_id: first },
  ];
  const [media] = (await graph(`${INSTAGRAM}/media`, { query: { fields: `id,comments.limit(25){${ON_INSTAGRAM},replies.limit(25){${ON_INSTAGRAM}}}` } })).body.data;
  const [last, asked] = media.comments.data;
  assert.deepEqual(last, { id: unnamed, text: 'Nice', timestamp: '2026-12-24T10:00:04+0000', hidden: false });
  assert.deepEqual([asked.id, asked.parent_id, asked.replies.data], [first, undefined, replies]);
  assert.deepEqual((await graph(`${first}/replies`, { query: { fields: ON_INSTAGRAM } })).body.data, replies);
  assert.deepEqual((await graph(`${on}/comments`)).body.data, [{ id: unnamed }, { id: first }]);
  assert.deepEqual((await graph(more, { query: { fields: `${ON_INSTAGRAM},media{id}` } })).body, { ...replies[1], media: { id: on } });
});

test('a list of comments goes on by its cursor, inside a post too', async () => {
  await withComments();
  const on = await newPost(13);
  const ids = [];
  for (let number = 1; number <= 3; number += 1) ids.unshift(await write({ on, by: ANNA, text: `Comment ${number}`, written_at: second(number) }));
  const inside = (await graph(on, { query: { fields: 'comments.limit(2).filter(stream).order(reverse_chronological){id}' } })).body.comments;
  assert.deepEqual([inside.data.map(one => one.id), 'next' in inside.paging], [ids.slice(0, 2), true]);
  const rest = await graph(`${on}/comments`, { query: { fields: 'id', filter: 'stream', order: 'reverse_chronological', limit: '2', after: inside.paging.cursors.after } });
  assert.deepEqual([rest.body.data, rest.body.paging.next], [[{ id: ids[2] }], undefined]);
  assert.equal((await graph(on, { query: { fields: 'comments.limit(101){id}' } })).body.error.code, 100);
});

test('a Reel is asked for its comments by its post', async () => {
  await withComments();
  await control('POST', 'lists', { id: PAGE, list: 'video_reels', items: [{ id: '55', post_id: '14', description: 'A film', created_time: '2026-12-02T00:00:00+0000' }] });
  const on = `${PAGE}_14`;
  const id = await write({ on, by: ANNA, text: 'And the price?' });
  assert.deepEqual((await graph(`${on}/comments`)).body.data, [{ id }]);
  assert.deepEqual((await graph(on, { query: { fields: 'id,message' } })).body, { id: on, message: 'A film' });
  assert.equal((await graph('55/comments')).body.error.error_subcode, 33);
});

test('comments need permissions of their own, and only the token of their Page', async () => {
  await withComments();
  const on = await newPost(15);
  const id = await write({ on, by: ANNA, text: 'Hello' });
  const media = await newMedia('179000000000015');
  const there = await write({ on: media, by: BORIS, text: 'Hello' });
  for (const comment of [id, there]) assert.deepEqual(refusal(await graph(comment, { token: OTHER_TOKEN })), GONE);

  // What Instagram allows says nothing of Facebook, nor does a permission for another account.
  await control('POST', 'grants', { token: TOKEN, scopes: ALLOWED.filter(name => !name.startsWith('pages_read_user') && !name.startsWith('pages_manage_eng')) });
  for (const path of [id, `${on}/comments`]) assert.equal((await graph(path)).body.error.code, 10, path);
  assert.equal((await graph(`${id}/comments`, { form: { message: 'Hi' } })).body.error.code, 200);
  assert.equal((await graph(there)).status, 200);
  await control('POST', 'grants', { token: TOKEN, scopes: ALLOWED, targets: { instagram_manage_comments: ['1'] } });
  assert.equal((await graph(id)).status, 200);
  for (const path of [there, `${media}/comments`, `${there}/replies`]) assert.equal((await graph(path)).body.error.code, 10, path);
  assert.equal((await graph(there, { method: 'DELETE' })).body.error.code, 200);
});

test('a reply stands where the network puts it, in the name of the account', async () => {
  await withComments();
  const on = await newPost(16);
  const id = await write({ on, by: ANNA, text: 'How much?' });
  const { status, body: { id: made } } = await graph(`${id}/comments`, { form: { message: 'It is $20' } });
  assert.equal(status, 200);
  assert.deepEqual((await latest()).form, { message: 'It is $20' });
  assert.deepEqual((await graph(made, { query: { fields: 'message,from,parent{id}' } })).body, { id: made, message: 'It is $20', from: { id: PAGE, name: 'Lamps' }, parent: { id } });
  // On Facebook a reply can be answered too; nothing is written under the post itself.
  assert.equal((await graph(`${made}/comments`, { form: { message: 'And one more' } })).status, 200);
  assert.equal((await graph(`${on}/comments`, { form: { message: 'Hello all' } })).body.error.code, 100);

  const media = await newMedia('179000000000016');
  const there = await write({ on: media, by: BORIS, text: 'Price?' });
  const under = await write({ on: media, by: ANNA, text: 'Me too', under: there });
  assert.equal((await graph(`${under}/replies`, { form: { message: '$20' } })).body.error.code, 100);
  assert.equal((await graph(`${there}/comments`, { form: { message: '$20' } })).status, 400);
  assert.equal((await graph(`${there}/replies`, { form: { message: '@Anna $20' } })).status, 200);
  assert.deepEqual((await control('GET', `comments?on=${media}`)).body.comments.map(one => [one.under, one.by, one.text]), [[null, BORIS.id, 'Price?'], [there, ANNA.id, 'Me too'], [there, INSTAGRAM, '@Anna $20']]);
  for (const message of ['', ' ', 'a'.repeat(2201)]) assert.equal((await graph(`${there}/replies`, { form: { message } })).body.error.code, 100);
});

test('a comment is hidden, shown and deleted with its replies', async () => {
  await withComments();
  for (const [on, name, list, reads] of [[await newPost(17), 'is_hidden', 'comments', 'is_hidden'], [await newMedia('179000000000017'), 'hide', 'replies', 'hidden']]) {
    const id = await write({ on, by: ANNA, text: 'Rude' });
    const other = await write({ on, by: BORIS, text: 'Polite' });
    for (const wanted of ['true', 'false']) {
      assert.deepEqual(await graph(id, { form: { [name]: wanted } }), { status: 200, body: { success: true } });
      assert.equal((await graph(id, { query: { fields: reads } })).body[reads], wanted === 'true');
    }
    assert.equal((await graph(id, { form: { [name]: 'yes' } })).body.error.code, 100);

    const { body: { id: made } } = await graph(`${id}/${list}`, { form: { message: 'Sorry to hear' } });
    assert.deepEqual(await graph(id, { method: 'DELETE' }), { status: 200, body: { success: true } });
    for (const gone of [id, made]) assert.deepEqual(refusal(await graph(gone)), GONE);
    for (const options of [{ method: 'DELETE' }, { form: { [name]: 'true' } }]) assert.deepEqual(refusal(await graph(id, options)), GONE);
    assert.deepEqual((await control('GET', `comments?on=${on}`)).body.comments.map(one => one.id), [other]);
  }
  assert.equal((await graph(POST, { method: 'DELETE' })).body.error.code, 100, 'a post is never deleted');
});

test('a call about comments fails as it was told; a lost one is carried out', async () => {
  await withComments();
  const on = await newPost(18);
  const id = await write({ on, by: ANNA, text: 'How much?' });
  const calls = { comments: () => graph(id), reply: () => graph(`${id}/comments`, { form: { message: 'It is $20' } }), hide: () => graph(id, { form: { is_hidden: 'true' } }), delete: () => graph(id, { method: 'DELETE' }) };
  for (const [list, call] of Object.entries(calls)) {
    const refused = list === 'comments' ? [] : [['refused', 100]];
    for (const [answer, code] of [['token', 190], ['permission', list === 'comments' ? 100 : 200], ['rate_limit', 80001], ['outage', 1], ...refused]) {
      await control('POST', 'failing', { id: PAGE, list, answer });
      assert.equal((await call()).body.error.code, code, `${list} ${answer}`);
    }
    await control('POST', 'failing', { id: PAGE, list, answer: null });
  }
  await control('POST', 'failing', { id: PAGE, list: 'comments', answer: 'outage' });
  assert.equal((await graph(`${PAGE}/published_posts`, { query: { fields: `id,${STREAM}` } })).status, 500);
  assert.equal((await graph(`${PAGE}/published_posts`)).status, 200, 'the posts alone are given');
  await control('POST', 'failing', { id: PAGE, list: 'comments', answer: null });

  await control('POST', 'failing', { id: PAGE, list: 'reply', answer: 'lost' });
  await assert.rejects(calls.reply);
  await control('POST', 'failing', { id: PAGE, list: 'reply', answer: null });
  assert.equal((await latest()).outcome, 'lost');
  assert.deepEqual((await control('GET', `comments?on=${on}`)).body.comments.map(one => [one.text, one.hidden]), [['How much?', false], ['It is $20', false]]);
});

test('a comment changes and goes at Meta itself', async () => {
  await withComments();
  const on = await newPost(19);
  const id = await write({ on, by: ANNA, text: 'How much?' });
  await control('POST', 'comments/change', { id, text: 'How much is it?', hidden: true });
  assert.deepEqual((await graph(id, { query: { fields: 'message,is_hidden' } })).body, { id, message: 'How much is it?', is_hidden: true });
  await control('POST', 'comments/remove', { id });
  assert.deepEqual(refusal(await graph(id)), GONE);
  for (const path of ['comments/change', 'comments/remove']) assert.equal((await control('POST', path, { id })).status, 400);
});

test('the helpdesk is told of a comment, signed with the secret of the app', async () => {
  await withComments();
  const on = await newPost(20);
  const id = await write({ on, by: ANNA, text: 'How much?' });
  const media = await newMedia('179000000000020');
  const there = await write({ on: media, by: BORIS, text: 'Price?' });
  const reply = await write({ on: media, text: 'Me too', under: there });
  const at = '2026-12-24T10:00:05.000Z';
  const time = Date.parse(at) / 1000;
  const tell = async (delivery, status = 200) => {
    assert.deepEqual(await control('POST', 'deliveries', delivery), { status: 200, body: { status } });
    const { path, headers, raw } = told.at(-1);
    return { path, headers, raw, body: JSON.parse(raw) };
  };
  const signatures = (raw, secret) => ['sha1', 'sha256'].map(kind => `${kind}=${createHmac(kind, secret).update(raw).digest('hex')}`);
  const given = ({ headers }) => [headers['x-hub-signature'], headers['x-hub-signature-256']];

  const added = await tell({ id, sent_at: at });
  assert.deepEqual([added.path, given(added)], ['/bot', signatures(added.raw, APP.secret)]);
  assert.deepEqual(added.body, { object: 'page', entry: [{ id: PAGE, time, changes: [{ field: 'feed', value: { item: 'comment', verb: 'add', comment_id: id, post_id: on, parent_id: on, from: ANNA, created_time: time, message: 'How much?' } }] }] });
  const removed = await tell({ id, verb: 'remove' });
  assert.deepEqual([removed.body.entry[0].changes[0].value.verb, removed.body.entry[0].changes[0].value.message], ['remove', undefined]);

  const onInstagram = await tell({ id: reply, sent_at: at });
  assert.deepEqual([onInstagram.path, given(onInstagram)], ['/webhooks/instagram', signatures(onInstagram.raw, APP.secret)]);
  assert.deepEqual(onInstagram.body, { object: 'instagram', entry: [{ id: INSTAGRAM, time, changes: [{ field: 'comments', value: { id: reply, media: { id: media, media_product_type: 'FEED' }, text: 'Me too', parent_id: there } }] }] });

  // Another source, another signature or none, and what the helpdesk says to it.
  assert.equal((await tell({ id, source: '404' })).body.entry[0].id, '404');
  answers = 400;
  const wrong = await tell({ id, signed: 'wrong' }, 400);
  assert.notDeepEqual(given(wrong), signatures(wrong.raw, APP.secret));
  const empty = await tell({ id, signed: 'empty' }, 400);
  assert.deepEqual(given(empty), signatures(empty.raw, ''));
  assert.deepEqual(given(await tell({ id, signed: 'not' }, 400)), [undefined, undefined]);
  answers = 200;
});

test('previews are small pictures; an expired one is not found', async () => {
  const picture = await fetch(`${url}/images/desk-lamp.svg`);
  assert.equal(picture.headers.get('content-type'), 'image/svg+xml');
  assert.match(await picture.text(), /^<svg /);
  assert.equal((await fetch(`${url}/images/gone-lamp.svg`)).status, 404);
});

test('a control call that makes no sense is refused', async () => {
  for (const [path, body] of [
    ['pages', { id: 'page', token: TOKEN }],
    ['pages', { id: PAGE }],
    ['lists', { id: '999', list: 'published_posts', items: [] }],
    ['lists', { id: PAGE, list: 'media', items: [] }],
    ['lists', { id: PAGE, list: 'published_posts', items: [{ id: '1' }] }],
    ['lists', { id: PAGE, list: 'published_posts', items: [post(1), post(1)] }],
    ['failing', { id: PAGE, list: 'published_posts', answer: 'other' }],
    ['failing', { id: INSTAGRAM, list: 'subscribe', answer: 'outage' }],
    ['grants', { token: 'unknown', scopes: [] }],
    ['grants', { token: TOKEN, scopes: 'pages_messaging' }],
    ['logins', { user_token: 'person', pages: [{ id: '999', token: 'new' }] }],
    ['logins', { pages: [] }],
    ['subscriptions', { id: PAGE, fields: ['comments'] }],
    ['failing', { id: PAGE, list: 'comments', answer: 'lost' }],
    ['failing', { id: '999', list: 'reply', answer: 'outage' }],
    ['comments', { on: '999', text: 'Hello' }],
    ['comments', { on: POST, text: 'Hello', by: 'nobody' }],
    ['comments', { on: POST, text: 'Hello', under: '1_1' }],
    ['comments', { on: POST, text: 'Hello', written_at: 'yesterday' }],
    ['deliveries', { id: '1_1' }],
  ]) assert.equal((await control('POST', path, body)).status, 400, JSON.stringify(body));
  assert.equal((await control('GET', 'nothing')).status, 404);
});
