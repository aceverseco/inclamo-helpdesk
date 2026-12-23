// Tests of the stand-in TikTok API for Business itself: it must check, answer and
// sign as TikTok's pages say, and refuse what TikTok refuses, or the end-to-end
// tests of comments under TikTok videos prove nothing.
//   node --test e2e/stand-in-tiktok-business/server.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { createServer } from 'node:http';
import { BASE, CODES, SCOPES, WEBHOOK_PATH, createStandIn, signEvent } from './server.mjs';

const APP_ID = '7000000000000000999';
const APP_SECRET = 'app-secret-for-tests';
const REDIRECT = 'https://helpdesk.example.com/inclamo/comments/tiktok/callback/';
const app = { client_id: APP_ID, client_secret: APP_SECRET };
const webhookApp = { app_id: APP_ID, secret: APP_SECRET, event_type: 'COMMENT' };

let clock = Date.parse('2026-12-20T10:00:00Z');
let tiktok;
let tiktokUrl;
let helpdesk;
let helpdeskUrl;
// What the stand-in sent to the helpdesk's webhook.
const events = [];

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}`)));

before(async () => {
  helpdesk = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      events.push({ path: request.url, signature: request.headers['tiktok-signature'], raw: Buffer.concat(chunks).toString('utf8') });
      response.writeHead(200);
      response.end();
    });
  });
  helpdeskUrl = await listen(helpdesk);
  tiktok = createStandIn({ appId: APP_ID, appSecret: APP_SECRET, quiet: true, now: () => clock });
  tiktokUrl = await listen(tiktok.server);
});

after(() => {
  tiktok.server.close();
  helpdesk.close();
});

beforeEach(async () => {
  events.length = 0;
  await control('POST', 'publishing', { public: true, refuse: null });
});

async function request(method, path, { body, token } = {}) {
  const headers = { 'Content-Type': 'application/json', ...(token ? { 'Access-Token': token } : {}) };
  return (await fetch(`${tiktokUrl}${path}`, { method, headers, body: body && JSON.stringify(body) })).json();
}
const control = (method, path, body) => request(method, `/__e2e/${path}`, { body });
const post = (path, body, token) => request('POST', `${BASE}/${path}/`, { body, token });
const get = (path, query, token) => {
  const params = Object.entries(query).map(([key, value]) => [key, typeof value === 'string' ? value : JSON.stringify(value)]);
  return request('GET', `${BASE}/${path}/?${new URLSearchParams(params)}`, { token });
};

const signInPage = (state = 'state-1') =>
  `https://www.tiktok.com/v2/auth/authorize?${new URLSearchParams({ client_key: APP_ID, scope: SCOPES.join(','), response_type: 'code', redirect_uri: REDIRECT, state })}`;
const until = async accept => {
  for (let turn = 0; turn < 150 && !accept(); turn += 1) await new Promise(resolve => setTimeout(resolve, 20));
  assert.ok(accept(), JSON.stringify(events));
};
const contentOf = event => JSON.parse(JSON.parse(event.raw).content.replace(/:(\d{16,})/g, ':"$1"'));
const actions = () => events.map(event => contentOf(event).comment_action);

// An account whose owner allowed the app, with a video and the app's address for events.
async function connected(scopes) {
  const { open_id: id } = await control('POST', 'accounts', { username: 'example.store' });
  const { location } = await control('POST', 'authorize', { url: signInPage(), open_id: id, scopes });
  const code = new URL(location).searchParams.get('code');
  const grant = await post('tt_user/oauth2/token', { ...app, grant_type: 'authorization_code', auth_code: code, redirect_uri: REDIRECT });
  assert.equal(grant.code, 0, grant.message);
  await post('business/webhook/update', { ...webhookApp, callback_url: `${helpdeskUrl}${WEBHOOK_PATH}` });
  const { item_id: video } = await control('POST', 'videos', { open_id: id, caption: 'Lamp' });
  return { id, code, video, token: grant.data.access_token, refresh: grant.data.refresh_token, grant: grant.data };
}

test('signs an event over its time and its body', () => {
  const header = signEvent({ body: '{"a":1}', secret: 'secret', time: 1633174587 });
  assert.equal(header, `t=1633174587,s=${createHmac('sha256', 'secret').update('1633174587.{"a":1}').digest('hex')}`);
});

test('sends the browser back with a code that is exchanged once, by the app only', async () => {
  const { id, code, grant } = await connected();
  assert.deepEqual([grant.open_id, grant.expires_in, grant.scope], [id, 86400, SCOPES.join(',')]);

  const exchange = { grant_type: 'authorization_code', auth_code: code, redirect_uri: REDIRECT };
  assert.equal((await post('tt_user/oauth2/token', { ...app, ...exchange })).code, CODES.AUTH_CODE);
  assert.equal((await post('tt_user/oauth2/token', { ...app, client_secret: 'wrong', ...exchange })).code, CODES.APP);

  const denied = await control('POST', 'authorize', { url: signInPage('state-2'), deny: true });
  assert.deepEqual(Object.fromEntries(new URL(denied.location).searchParams), { error: 'access_denied', state: 'state-2' });
  assert.equal((await control('POST', 'authorize', { url: 'https://www.tiktok.com/v2/auth/authorize?client_key=1', open_id: id })).error, 'invalid');
});

test('renews both tokens, takes the old access token no more, and ends an authorization', async () => {
  const { id, token, refresh } = await connected();
  const renew = refreshToken => post('tt_user/oauth2/refresh_token', { ...app, grant_type: 'refresh_token', refresh_token: refreshToken });
  const renewed = (await renew(refresh)).data;
  assert.equal((await get('business/get', { business_id: id, fields: ['username'] }, token)).code, CODES.ACCESS_TOKEN);
  assert.deepEqual((await get('business/get', { business_id: id, fields: ['username'] }, renewed.access_token)).data, { username: 'example.store' });
  assert.equal((await renew(refresh)).code, CODES.REFRESH_TOKEN);

  clock += 25 * 3600 * 1000;
  assert.equal((await get('business/get', { business_id: id }, renewed.access_token)).code, CODES.ACCESS_TOKEN);
  const again = (await renew(renewed.refresh_token)).data;
  assert.equal((await post('tt_user/oauth2/revoke', { ...app, access_token: again.access_token })).code, 0);
  assert.equal((await renew(again.refresh_token)).code, CODES.REFRESH_TOKEN);
});

test('answers only what the owner allowed, and only for that account', async () => {
  const { id, video, token } = await connected(['user.info.basic', 'video.list']);
  const videos = query => get('business/video/list', { business_id: id, ...query }, token);

  assert.equal((await get('business/comment/list', { business_id: id, video_id: video }, token)).code, CODES.NO_PERMISSION);
  assert.equal((await videos({ business_id: 'another', fields: ['item_id'] })).code, CODES.NO_PERMISSION);
  assert.equal((await videos({})).code, CODES.PARAMETER);
  assert.deepEqual((await videos({ fields: ['item_id', 'caption'] })).data, { videos: [{ item_id: video, caption: 'Lamp' }], cursor: 1, has_more: false });
  assert.deepEqual((await videos({ fields: ['item_id'], filters: { video_ids: ['1'] } })).data.videos, []);
});

test('lists comments in pages with up to three replies along, and the rest on request', async () => {
  const { id, video, token } = await connected();
  const write = (text, more = {}) => control('POST', 'comments', { item_id: video, text, deliver: false, ...more });
  const { comment_id: first } = await write('How much?');
  await write('In black?', { status: 'HIDDEN' });
  for (const text of ['1', '2', '3', '4']) await write(text, { parent_comment_id: first });
  const list = query => get('business/comment/list', { business_id: id, video_id: video, sort_field: 'create_time', sort_order: 'asc', include_replies: true, ...query }, token);
  const replies = comment => get('business/comment/reply/list', { business_id: id, video_id: video, comment_id: comment }, token);

  const one = (await list({ max_count: 1 })).data;
  assert.deepEqual([one.comments[0].comment_id, one.comments[0].replies, one.comments[0].reply_list.length, one.has_more], [first, 4, 3, true]);
  const two = (await list({ max_count: 1, cursor: one.cursor })).data;
  assert.deepEqual([two.comments[0].status, two.has_more], ['HIDDEN', false]);
  assert.equal((await list({ max_count: 31 })).code, CODES.PARAMETER);

  const all = (await replies(first)).data.comments;
  assert.deepEqual(all.map(reply => [reply.text, reply.parent_comment_id]), [['4', first], ['3', first], ['2', first], ['1', first]]);
  assert.deepEqual((await list({ comment_ids: [all[0].comment_id] })).data.comments.map(comment => comment.text), ['4']);
  assert.equal((await replies(two.comments[0].comment_id)).code, CODES.PARAMETER);
});

test('publishes a reply and tells of it, and never says that a suppressed one is public', async () => {
  const { id, video, token } = await connected();
  const { comment_id: comment, status } = await control('POST', 'comments', { item_id: video, text: 'How much?' });
  assert.equal(status, 200);
  const [event] = events;
  assert.equal(event.path, WEBHOOK_PATH);
  assert.equal(event.signature, signEvent({ body: event.raw, secret: APP_SECRET, time: event.signature.match(/^t=(\d+),/)[1] }));
  assert.match(JSON.parse(event.raw).content, /"comment_id":\d{19},/);
  assert.deepEqual([contentOf(event).comment_id, contentOf(event).comment_action, JSON.parse(event.raw).user_openid], [comment, 'insert', id]);

  const reply = text => post('business/comment/reply/create', { business_id: id, video_id: video, comment_id: comment, text }, token);
  const { data } = await reply('It is 49 pounds');
  assert.deepEqual([data.owner, data.parent_comment_id], [true, comment]);
  await until(() => events.length === 3);
  assert.deepEqual(actions(), ['insert', 'insert', 'set_to_public']);

  await control('POST', 'publishing', { public: false });
  await reply('It is 49 pounds');
  await until(() => events.length === 4);
  assert.equal(actions().at(-1), 'insert');
  assert.equal((await reply('a'.repeat(1201))).code, CODES.PARAMETER);
});

test("hides, shows, likes and deletes only the account's own comment", async () => {
  const { id, video, token } = await connected();
  const { comment_id: comment } = await control('POST', 'comments', { item_id: video, text: 'How much?', deliver: false });
  const act = (name, more = {}) => post(`business/comment/${name}`, { business_id: id, comment_id: comment, ...more }, token);
  const current = async () => (await control('GET', `comments?item_id=${video}`)).comments[0];

  assert.equal((await act('hide', { video_id: video, action: 'HIDE' })).code, 0);
  assert.equal((await current()).status, 'HIDDEN');
  assert.equal((await act('hide', { video_id: video, action: 'UNHIDE' })).code, 0);
  await until(() => events.length === 2);
  assert.deepEqual(actions(), ['set_to_hidden', 'set_to_public']);
  await act('like', { action: 'LIKE' });
  assert.deepEqual([(await current()).liked, (await current()).likes], [true, 1]);
  assert.equal((await act('delete')).code, CODES.NO_PERMISSION);

  await control('POST', 'publishing', { refuse: { code: 40100, message: 'Too many requests', count: 1 } });
  assert.equal((await act('like', { action: 'UNLIKE' })).code, CODES.TOO_MANY);
  assert.equal((await act('like', { action: 'UNLIKE' })).code, 0);
});

test('tells what a person or TikTok changes, again on request, and nothing once it may not', async () => {
  const { id, video } = await connected();
  const { comment_id: comment } = await control('POST', 'comments', { item_id: video, text: 'How much?', deliver: false });
  await control('POST', 'change', { comment_id: comment, action: 'set_to_friends_only' });
  await control('POST', 'redeliver', { comment_id: comment });
  await control('POST', 'change', { comment_id: comment, action: 'set_to_public', at: 1633174587000 });
  assert.equal(contentOf(events.at(-1)).timestamp, 1633174587000);
  assert.equal((await control('GET', `comments?item_id=${video}`)).comments[0].status, 'HIDDEN');
  await control('POST', 'change', { comment_id: comment, action: 'delete' });
  assert.deepEqual(actions(), ['set_to_friends_only', 'set_to_friends_only', 'set_to_public', 'delete']);
  assert.deepEqual((await control('GET', `comments?item_id=${video}`)).comments, []);

  await control('POST', 'revoke', { open_id: id });
  assert.equal((await control('POST', 'comments', { item_id: video, text: 'Hello?' })).status, null);
  assert.equal(events.length, 4);
});

test("keeps one address of the app's events, and no token in what a test may read", async () => {
  const { token } = await connected();
  assert.equal((await get('business/webhook/list', webhookApp)).data.callback_url, `${helpdeskUrl}${WEBHOOK_PATH}`);

  const again = item_list => post('business/webhook/update', { ...webhookApp, callback_url: `${helpdeskUrl}${WEBHOOK_PATH}`, item_list });
  assert.equal((await again()).data.item_list, undefined);
  await again(['1']);
  assert.deepEqual((await again(['2'])).data.item_list, ['1', '2']);
  assert.deepEqual((await again()).data.item_list, ['1', '2']);

  await post('business/webhook/delete', webhookApp);
  const { data } = await get('business/webhook/list', webhookApp);
  assert.deepEqual([data.callback_url, data.item_list], [undefined, undefined]);
  assert.equal((await get('business/webhook/list', { ...webhookApp, secret: 'wrong' })).code, CODES.APP);

  const told = JSON.stringify([await control('GET', 'requests'), await control('GET', 'webhooks'), await control('GET', 'status')]);
  assert.ok(told.includes('business/webhook/list/') && !told.includes(token) && !told.includes(APP_SECRET));
});
