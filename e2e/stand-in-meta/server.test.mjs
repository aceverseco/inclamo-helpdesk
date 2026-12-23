// Tests of the stand-in Meta itself: it must page, refuse and hide as Meta's
// pages say, or the end-to-end tests of the gallery prove nothing.
//   node --test e2e/stand-in-meta/server.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { VERSION, createStandIn } from './server.mjs';

const PAGE = '1180000000000001';
const TOKEN = 'token-of-the-page';
const INSTAGRAM = '17840000000000001';
const OTHER_PAGE = '1180000000000002';
const OTHER_TOKEN = 'token-of-the-other-page';
const POST_FIELDS = 'id,message,created_time,permalink_url,full_picture';

let server;
let url;

const listen = one => new Promise(resolve => one.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${one.address().port}`)));
const answered = async response => ({ status: response.status, body: await response.json() });
const control = async (method, path, body) =>
  answered(await fetch(`${url}/__e2e/${path}`, { method, headers: { 'Content-Type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) }));
const graph = async (path, { token = TOKEN, query = {}, method = 'GET' } = {}) =>
  answered(await fetch(`${url}/${VERSION}/${path}?${new URLSearchParams(query)}`, { method, headers: token ? { Authorization: `Bearer ${token}` } : {} }));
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
  ({ server } = createStandIn({ quiet: true }));
  url = await listen(server);
});
after(() => server.close());
beforeEach(async () => {
  await control('POST', 'pages', { id: PAGE, token: TOKEN, instagram_id: INSTAGRAM });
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

test('every call is recorded with its method and without a token; only the three lists are read', async () => {
  const before = (await control('GET', 'requests')).body.methods;
  await graph(`${PAGE}/published_posts`, { query: { fields: 'id', limit: '5' } });
  assert.deepEqual({ ...(await latest()), at: null }, { at: null, method: 'GET', path: `/${VERSION}/${PAGE}/published_posts`, query: { fields: 'id', limit: '5' }, outcome: 'answered' });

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
  ]) assert.equal((await control('POST', path, body)).status, 400, JSON.stringify(body));
  assert.equal((await control('GET', 'nothing')).status, 404);
});
