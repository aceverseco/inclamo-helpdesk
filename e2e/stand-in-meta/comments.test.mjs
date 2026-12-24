// Tests of the comments side of the stand-in Meta: it must sign and check as
// Meta's pages say, and refuse what Meta refuses, or the end-to-end tests of the
// Comments section prove nothing.
//   node --test e2e/stand-in-meta/comments.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHmac } from 'node:crypto';
import { CODES, signatureOf } from './comments.mjs';
import { LOGIN_PERMISSIONS, VERSION, createStandIn } from './server.mjs';

const APP_ID = '900000000000001';
const SECRET = 'app-secret-for-tests';
const TOKEN = 'page-token-for-tests';
const PAGE = '100000000000001';
const INSTAGRAM = '17840000000000001';
const PERMISSIONS = [...LOGIN_PERMISSIONS, 'pages_read_user_content', 'pages_manage_engagement', 'instagram_manage_comments', 'instagram_manage_engagement'];
const INVALID_TOKEN = 190;
const JAMIE = { id: '5000000000000001', name: 'Jamie Example' };

let meta;
let metaUrl;
let helpdesk;
// What the stand-in sent to the helpdesk.
const events = [];

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}`)));

before(async () => {
  helpdesk = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      events.push({ path: request.url, headers: request.headers, raw, body: JSON.parse(raw) });
      response.end();
    });
  });
  meta = createStandIn({ app: { id: APP_ID, secret: SECRET }, helpdeskUrl: await listen(helpdesk), quiet: true });
  metaUrl = await listen(meta.server);
  await control('POST', 'pages', { id: PAGE, name: 'Example Store', token: TOKEN, instagram_id: INSTAGRAM, username: 'example.store' });
  await control('POST', 'subscriptions', { id: PAGE, fields: ['messages', 'feed'] });
});

after(() => {
  meta.server.close();
  helpdesk.close();
});

// The events of the test before come a moment after its calls.
beforeEach(async () => {
  await new Promise(resolve => setTimeout(resolve, 100));
  events.length = 0;
  await control('POST', 'actions', { refuse: null, silent: 0 });
  await grant(PERMISSIONS);
});

const grant = scopes => control('POST', 'grants', { token: TOKEN, scopes });

async function control(method, path, body) {
  const response = await fetch(`${metaUrl}/__e2e/${path}`, { method, body: body === undefined ? undefined : JSON.stringify(body) });
  return response.json();
}

const proofOf = (token, secret) => createHmac('sha256', secret).update(token).digest('hex');

// A call as the helpdesk makes it (custom/lib/inclamo/comments/client.rb).
async function call(method, path, { query = {}, form, json, token = TOKEN, proof = proofOf(token, SECRET) } = {}) {
  const type = json ? 'application/json' : 'application/x-www-form-urlencoded';
  const body = json ? JSON.stringify(json) : form && new URLSearchParams(form).toString();
  const response = await fetch(`${metaUrl}/${VERSION}/${path}?${new URLSearchParams({ ...query, appsecret_proof: proof })}`, {
    method,
    headers: { Authorization: `Bearer ${token}`, ...(body ? { 'content-type': type } : {}) },
    body,
  });
  return { status: response.status, body: await response.json() };
}

async function eventually(accept) {
  const deadline = Date.now() + 3_000;
  for (;;) {
    const found = events.find(accept);
    if (found) return found;
    if (Date.now() > deadline) throw new Error(`no such event among ${events.length}`);
    await new Promise(resolve => setTimeout(resolve, 20));
  }
}

async function commented({ account = PAGE, ...more } = {}) {
  const post = await control('POST', 'posts', { account_id: account, text: 'New lamps' });
  const comment = await control('POST', 'comments', { post_id: post.id, from: JAMIE, text: 'How much?', ...more });
  return { post: post.id, comment: comment.id };
}

const held = async post => (await control('GET', `comments?post_id=${post}`)).comments;
const marks = async post => (await held(post)).map(one => [one.hidden, one.liked]);
const FACEBOOK_FIELDS = 'id,message,created_time,from{id,name},parent{id},is_hidden,user_likes';
const INSTAGRAM_FIELDS = 'id,text,replies.limit(50){id,text,from{id,username},parent_id}';
const change = event => event.body.entry[0].changes?.[0].value;

test('a call needs a known token and its proof', async () => {
  const { comment } = await commented();
  assert.equal((await call('GET', comment)).body.id, comment);
  assert.equal((await call('GET', comment, { token: 'another' })).body.error.code, INVALID_TOKEN);
  assert.equal((await call('GET', comment, { proof: '' })).body.error.code, CODES.INVALID_PARAMETER);
  const requests = JSON.stringify(await control('GET', 'requests'));
  assert.ok(!requests.includes(TOKEN) && !requests.includes(SECRET));
});

test('a call needs the permission Meta names for it', async () => {
  const facebook = await commented();
  const instagram = await commented({ account: INSTAGRAM });
  const calls = {
    pages_read_user_content: ['GET', `${facebook.post}/comments`],
    pages_manage_engagement: ['POST', facebook.comment, { form: { is_hidden: true } }],
    instagram_manage_comments: ['GET', `${instagram.post}/comments`],
    instagram_manage_engagement: ['POST', `${INSTAGRAM}/likes`, { query: { comment_id: instagram.comment } }],
    pages_messaging: ['POST', `${PAGE}/messages`, { json: { recipient: { comment_id: facebook.comment }, message: { text: 'Hello' } } }],
  };
  for (const [permission, asked] of Object.entries(calls)) {
    await grant(PERMISSIONS.filter(name => name !== permission));
    const { status, body } = await call(...asked);
    assert.deepEqual([permission, status, body.error?.code], [permission, 403, CODES.NO_PERMISSION]);
    await grant([permission]);
    assert.equal((await call(...asked)).status, 200, permission);
  }
});

test('a call that asks for a field Meta does not have is refused', async () => {
  const { post, comment } = await commented();
  assert.deepEqual(Object.keys((await call('GET', comment, { query: { fields: 'id,from{id,name}' } })).body), ['id', 'from']);
  assert.equal((await call('GET', `${post}/comments`, { query: { fields: 'id,likes_total' } })).body.error.code, CODES.INVALID_PARAMETER);
});

test('a Page that does not send its feed tells nothing of its comments', async () => {
  await control('POST', 'subscriptions', { id: PAGE, fields: ['messages'] });
  await commented();
  assert.deepEqual(events, []);
  await control('POST', 'subscriptions', { id: PAGE, fields: ['messages', 'feed'] });
});

test('a comment is delivered signed, and again when it is asked for', async () => {
  const facebook = await commented();
  assert.equal(events[0].path, '/bot');
  assert.equal(events[0].headers['x-hub-signature'], signatureOf(events[0].raw, SECRET, 'sha1'));
  assert.deepEqual([events[0].body.object, events[0].body.entry[0].id, events[0].body.entry[0].changes[0].field], ['page', PAGE, 'feed']);
  const value = change(events[0]);
  assert.deepEqual([value.item, value.verb, value.comment_id, value.parent_id, value.from], ['comment', 'add', facebook.comment, facebook.post, JAMIE]);

  const instagram = await commented({ account: INSTAGRAM });
  assert.equal(events[1].path, '/webhooks/instagram');
  assert.equal(events[1].headers['x-hub-signature-256'], signatureOf(events[1].raw, SECRET));
  assert.deepEqual([change(events[1]).id, change(events[1]).media.id, change(events[1]).from.username], [instagram.comment, instagram.post, 'Jamie Example']);

  await control('POST', 'redeliver', { comment_id: facebook.comment });
  assert.deepEqual(change(events[2]), value);
  await commented({ deliver: false });
  assert.equal(events.length, 3);

  await control('POST', 'redeliver', { comment_id: instagram.comment, ad: { id: '120000000000001', media_id: '18000000000000001' } });
  assert.deepEqual([change(events[3]).id, change(events[3]).media], [
    instagram.comment,
    { id: '18000000000000001', ad_id: '120000000000001', original_media_id: instagram.post, media_product_type: 'AD' },
  ]);
});

test('posts and comments are read page by page', async () => {
  const { post, comment } = await commented({ created_at: '2026-12-20T10:00:00Z' });
  const second = await control('POST', 'comments', { post_id: post, parent_id: comment, from: JAMIE, text: 'In black?', created_at: '2026-12-20T11:00:00Z' });
  assert.ok((await call('GET', `${PAGE}/published_posts`, { query: { limit: 100 } })).body.data.some(one => one.id === post));

  const first = (await call('GET', `${post}/comments`, { query: { fields: FACEBOOK_FIELDS, filter: 'stream', limit: 1 } })).body;
  assert.deepEqual([first.data[0].id, first.data[0].parent], [second.id, { id: comment }]);
  assert.ok(first.paging.next);
  const last = (await call('GET', `${post}/comments`, { query: { fields: FACEBOOK_FIELDS, filter: 'stream', limit: 1, after: first.paging.cursors.after } })).body;
  assert.deepEqual([last.data[0].id, last.data[0].created_time, last.paging.next], [comment, '2026-12-20T10:00:00+0000', undefined]);

  const instagram = await commented({ account: INSTAGRAM });
  await call('POST', `${instagram.comment}/replies`, { form: { message: '49 pounds' } });
  const [read] = (await call('GET', `${instagram.post}/comments`, { query: { fields: INSTAGRAM_FIELDS } })).body.data;
  assert.deepEqual([read.id, read.replies.data[0].text, read.replies.data[0].parent_id], [instagram.comment, '49 pounds', instagram.comment]);
  assert.equal((await call('GET', INSTAGRAM, { query: { fields: 'username' } })).body.username, 'example.store');
});

test("a public reply stands under the first-level comment, and is told as the account's own", async () => {
  const { post, comment } = await commented();
  const under = await control('POST', 'comments', { post_id: post, parent_id: comment, from: JAMIE, text: 'In black?' });
  const { id } = (await call('POST', `${under.id}/comments`, { form: { message: 'Yes' } })).body;
  assert.deepEqual((await held(post)).at(-1), { id, parent_id: comment, from: { id: PAGE, name: 'Example Store' }, own: true, text: 'Yes', hidden: false, liked: false, private_reply: null });
  assert.equal(change(await eventually(event => change(event)?.comment_id === id)).from.id, PAGE);
});

test('Instagram takes no reply to a reply and none under a hidden comment', async () => {
  const { comment } = await commented({ account: INSTAGRAM });
  const { id } = (await call('POST', `${comment}/replies`, { form: { message: 'Yes' } })).body;
  assert.equal((await call('POST', `${id}/replies`, { form: { message: 'Yes' } })).status, 400);
  await call('POST', comment, { query: { hide: true } });
  assert.equal((await call('POST', `${comment}/replies`, { form: { message: 'Yes' } })).status, 400);
});

test("a comment is hidden, shown, liked and deleted by each platform's own calls", async () => {
  const facebook = await commented();
  assert.deepEqual((await call('POST', facebook.comment, { form: { is_hidden: true } })).body, { success: true });
  await call('POST', `${facebook.comment}/likes`);
  assert.deepEqual(await marks(facebook.post), [[true, true]]);
  await call('POST', facebook.comment, { form: { is_hidden: false } });
  await call('DELETE', `${facebook.comment}/likes`);
  assert.deepEqual(await marks(facebook.post), [[false, false]]);

  const instagram = await commented({ account: INSTAGRAM });
  await call('POST', instagram.comment, { query: { hide: true } });
  await call('POST', `${INSTAGRAM}/likes`, { query: { comment_id: instagram.comment } });
  assert.deepEqual(await marks(instagram.post), [[true, true]]);
  assert.equal((await call('POST', `${instagram.comment}/likes`)).status, 400);

  assert.deepEqual((await call('DELETE', instagram.comment)).body, { success: true });
  assert.deepEqual(await held(instagram.post), []);
  const missing = (await call('DELETE', instagram.comment)).body.error;
  assert.deepEqual([missing.code, missing.error_subcode], [CODES.INVALID_PARAMETER, 33]);
});

test('a private reply is sent once and in time, echoed, and answered by the person', async () => {
  const { post, comment } = await commented();
  const privately = (id, text = 'Here is the lamp') => call('POST', `${PAGE}/messages`, { json: { recipient: { comment_id: id }, message: { text } } });
  const sent = (await privately(comment)).body;
  assert.equal(sent.recipient_id, JAMIE.id);
  assert.deepEqual((await held(post))[0].private_reply, { id: sent.message_id, text: 'Here is the lamp' });
  const echo = (await eventually(event => event.body.entry[0].messaging)).body.entry[0].messaging[0];
  assert.deepEqual([echo.sender.id, echo.recipient.id, echo.message], [PAGE, JAMIE.id, { mid: sent.message_id, text: 'Here is the lamp', is_echo: true, app_id: APP_ID }]);
  assert.equal((await privately(comment)).body.error.code, CODES.ALREADY_REPLIED);

  await control('POST', 'answers', { comment_id: comment, text: 'I take it' });
  const answer = events.at(-1).body.entry[0].messaging[0];
  assert.deepEqual([answer.sender.id, answer.recipient.id, answer.message.text], [JAMIE.id, PAGE, 'I take it']);

  const old = await commented({ account: INSTAGRAM, created_at: new Date(Date.now() - 8 * 24 * 3600 * 1000).toISOString() });
  assert.equal((await privately(old.comment)).body.error.code, CODES.TOO_LATE);
  const long = await commented({ account: INSTAGRAM });
  assert.equal((await privately(long.comment, 'é'.repeat(501))).status, 400);
});

test('an action is refused, or done without an answer, when a test says so', async () => {
  const { post, comment } = await commented();
  await control('POST', 'actions', { refuse: { code: 368, message: 'Temporarily blocked' } });
  const refused = await call('POST', `${comment}/comments`, { form: { message: 'Yes' } });
  assert.deepEqual([refused.status, refused.body.error.code, refused.body.error.message], [400, 368, 'Temporarily blocked']);
  assert.equal((await held(post)).length, 1);

  await control('POST', 'actions', { silent: 1 });
  events.length = 0;
  await assert.rejects(call('POST', `${comment}/comments`, { form: { message: 'Yes' } }));
  assert.equal((await held(post)).length, 2);
  assert.equal((await call('GET', `${comment}/comments`, { query: { fields: FACEBOOK_FIELDS } })).body.data[0].message, 'Yes');
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.deepEqual(events, []);
});

test('reading is refused until a test lifts it, and actions are not', async () => {
  const { post, comment } = await commented();
  await control('POST', 'reading', { refuse: { code: 10, message: 'No permission' } });
  assert.deepEqual([(await call('GET', `${post}/comments`)).body.error.code, (await call('GET', `${PAGE}/published_posts`)).body.error.code], [10, 10]);
  assert.deepEqual((await call('POST', `${comment}/likes`)).body, { success: true });
  await control('POST', 'reading', { refuse: null });
  assert.equal((await call('GET', `${post}/comments`)).status, 200);
});

test('an edit and a deletion by the author are told on Facebook only', async () => {
  const facebook = await commented();
  await control('POST', 'edit', { comment_id: facebook.comment, text: 'How much is it?' });
  await control('POST', 'remove', { comment_id: facebook.comment });
  assert.deepEqual(events.map(event => [change(event).verb, change(event).message]), [['add', 'How much?'], ['edited', 'How much is it?'], ['remove', undefined]]);
  assert.deepEqual(await held(facebook.post), []);

  const instagram = await commented({ account: INSTAGRAM });
  await control('POST', 'remove', { comment_id: instagram.comment });
  assert.equal(events.length, 4);
});
