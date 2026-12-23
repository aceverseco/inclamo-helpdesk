// TikTok's side of the end-to-end tests of comments: the stand-in TikTok API
// for Business of e2e/stand-in-tiktok-business/server.mjs, which has the
// accounts, videos and comments a test gives it, sends its events signed with
// the stack's app secret, and tells what stands under a video; and TikTok's
// sign-in page, which the browser is sent to by Connect and which is answered
// here, never opened. The store is that of e2e/lib/comments.mjs. Only
// administrators see the inbox of a TikTok account's comments until somebody
// adds others to it, so everything here is read as the administrator.
import { expect } from '@playwright/test';
import { eventually, users } from './helpdesk.mjs';
import { signInWith } from './app.mjs';
import { helpdeskUrl } from './website.mjs';
import { account, accounts, admin, run, sleep } from './comments.mjs';

const tiktokUrl = () => process.env.E2E_TIKTOK_BUSINESS_URL || 'http://stand-in-tiktok-business:8094';

async function control(method, path, body) {
  const response = await fetch(`${tiktokUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in TikTok answered ${response.status} to ${path}: ${await response.text()}`);
  return response.json();
}

export const tiktok = {
  // { configured, callback_url }: whether it holds the stack's app, and where its events go.
  status: () => control('GET', 'status'),
  // A TikTok account: { open_id }.
  account: username => control('POST', 'accounts', { username, display_name: username }),
  // Its owner answered on the sign-in page at `url`: { location }, the helpdesk's callback.
  authorize: (url, openId, options = {}) => control('POST', 'authorize', { url, open_id: openId, ...options }),
  video: async (openId, caption) => (await control('POST', 'videos', { open_id: openId, caption })).item_id,
  // A comment under a video: { comment_id, status }; options: username, parent_comment_id, owner, deliver.
  comment: (videoId, text, options = {}) => control('POST', 'comments', { item_id: videoId, text, ...options }),
  // delete, set_to_hidden, set_to_friends_only or set_to_public; `at` sends only a late event of that time.
  change: (commentId, action, options = {}) => control('POST', 'change', { comment_id: commentId, action, ...options }),
  // The owner took the authorization back in TikTok.
  revoke: openId => control('POST', 'revoke', { open_id: openId }),
  // What stands under a video as TikTok has it.
  comments: async videoId => (await control('GET', `comments?item_id=${videoId}`)).comments,
  // The calls the helpdesk made, never a token.
  requests: async () => (await control('GET', 'requests')).requests,
};

const SIGN_IN_PAGE = /^https:\/\/www\.tiktok\.com\/v2\/auth\/authorize\b/;

// The next visit of `page` to TikTok's sign-in page is the owner of `openId`
// allowing the app there: the browser is sent on to the helpdesk's callback, once.
export const ownerAllows = (page, openId) =>
  page.route(
    SIGN_IN_PAGE,
    async route => {
      const { location } = await tiktok.authorize(route.request().url(), openId);
      await route.fulfill({ status: 200, contentType: 'text/html', body: `<!DOCTYPE html><title>TikTok</title><script>location.replace(${JSON.stringify(location)});</script>` });
    },
    { times: 1 }
  );

// Connect and TikTok's page as the browser goes through them, without the
// browser: the callback's cookie is the one Connect set. Answers what the
// callback says of it.
export async function connectTiktok(openId, accountId = account) {
  const { headers } = await signInWith(users.admin.email, users.admin.password);
  const started = await fetch(`${helpdeskUrl()}/api/v1/accounts/${accountId}/inclamo/comments/tiktok/connect`, {
    method: 'POST',
    headers: { ...headers, 'Content-Type': 'application/json' },
  });
  expect(started.status).toBe(200);
  const cookie = started.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const { location } = await tiktok.authorize((await started.json()).authorize_url, openId);
  const back = await fetch(location, { headers: { cookie }, redirect: 'manual' });
  expect(back.status).toBe(302);
  return new URL(back.headers.get('location'), helpdeskUrl()).searchParams.get('tiktok');
}

// The account as the section has it.
export const tiktokAccountOf = async openId => (await accounts()).find(entry => entry.external_id === openId);

// Until its comments are received and TikTok knows where to send its events.
export async function tiktokReceives(openId) {
  const receiving = await eventually(() => tiktokAccountOf(openId), entry => entry?.receiving);
  await eventually(() => tiktok.status(), status => Boolean(status.callback_url));
  // A comment of the second in which receiving started would count as an old one.
  await sleep(2_000);
  return receiving;
}

// A new TikTok account, connected: { openId, name, id, inbox_id }.
export async function connectedTiktok(name) {
  const username = `${name}.${String(Date.now()).slice(-6)}`;
  const { open_id: openId } = await tiktok.account(username);
  expect(await connectTiktok(openId)).toBe('connected');
  const { id, inbox_id: inboxId } = await tiktokReceives(openId);
  return { openId, username, id, inboxId };
}
export const disconnectTiktok = store => admin.delete(`/inclamo/comments/tiktok/accounts/${store.id}`);

const listed = async caption => (await admin.get('/inclamo/comments/posts')).body.posts.find(post => post.caption === caption);
export const conversationsUnder = async post => (await admin.get(`/inclamo/comments/posts/${post.id}/conversations`)).body.conversations;
export const itemsOf = async conversationId => (await admin.get(`/inclamo/comments/conversations/${conversationId}/card`)).body.comments;

// A person's comment under a new video of the account, as TikTok has it.
const stamp = String(Date.now()).slice(-7);
let sequence = 0;
export async function commentedOnVideo(store, words, options = {}) {
  sequence += 1;
  const caption = `New lamps on video ${run} ${stamp}${sequence}`;
  const videoId = await tiktok.video(store.openId, caption);
  const comment = await tiktok.comment(videoId, words, { username: `viewer.${stamp}${sequence}`, ...options });
  if (options.deliver !== false) expect(comment.status, "the helpdesk's answer to the event").toBe(200);
  return { store, caption, videoId, words, commentId: comment.comment_id };
}
// The same with the conversation it opened.
export async function opened(one) {
  const post = await eventually(() => listed(one.caption), found => found?.counts.received === 1);
  const [conversation] = await conversationsUnder(post);
  return { ...one, post, conversationId: conversation.id, item: (await itemsOf(conversation.id))[0] };
}
// What the account itself wrote under the video.
export const publishedOnVideo = async one => (await tiktok.comments(one.videoId)).filter(comment => comment.owner).map(comment => comment.text);
