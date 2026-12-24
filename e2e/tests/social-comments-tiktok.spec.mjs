// Scenarios of behavior contract `social-comments` that are about TikTok,
// grouped by requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// TikTok is the stand-in of e2e/stand-in-tiktok-business; its sign-in page is
// answered in the browser (e2e/lib/tiktok-comments.mjs). The store is the one
// of social-comments.spec.mjs. Every test has a TikTok account of its own and
// disconnects it, so none depends on another.
import { test, expect } from '@playwright/test';
import { eventually, signIn, users } from '../lib/helpdesk.mjs';
import { account, admin, findStore, openConversation, openSection, sleep, withMeta } from '../lib/comments.mjs';
import {
  commentedOnVideo, connectTiktok, connectedTiktok, conversationsUnder, disconnectTiktok, itemsOf, opened, ownerAllows, publishedOnVideo, tiktok, tiktokAccountOf, tiktokReceives,
} from '../lib/tiktok-comments.mjs';

let withTiktok = true;
// The accounts this file connected, disconnected again after each test.
const connected = [];
const ownAccount = async name => {
  const store = await connectedTiktok(name);
  connected.push(store);
  return store;
};

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async ({ playwright }) => {
  const status = await tiktok.status().catch(() => null);
  withTiktok = status !== null;
  if (!withTiktok) return;
  // A stack with the stand-in but without the app's secret is set up wrong: said, not skipped.
  expect(status.configured, "the stand-in TikTok holds the stack's app").toBe(true);
  await findStore(playwright);
});
test.beforeEach(() => test.skip(!withTiktok || !withMeta, 'this stack has no stand-in TikTok for comments'));
test.afterEach(async () => {
  for (const store of connected.splice(0)) await disconnectTiktok(store);
});

// The section with the list of Pages and accounts open, as the administrator.
async function openAccounts(page) {
  await openSection(page, users.admin);
  const toggle = page.getByTestId('inclamo-comment-accounts-toggle');
  if ((await toggle.getAttribute('aria-expanded')) === 'false') await toggle.click();
}
const row = (page, store) => page.locator(`[data-testid="inclamo-comment-account"][data-account-id="${store.id}"]`);
const stateOf = async one => (await itemsOf(one.conversationId))[0].state;

test.describe('A TikTok account is connected by its owner', () => {
  test('An administrator connects a TikTok account', async ({ page }) => {
    const username = `e2e.lamps.${String(Date.now()).slice(-6)}`;
    const { open_id: openId } = await tiktok.account(username);
    await openSection(page, users.admin);
    await ownerAllows(page, openId);
    await page.getByTestId('inclamo-comments-tiktok-connect').click();
    await expect(page.getByTestId('inclamo-comments-tiktok-result')).toHaveText('The TikTok account is connected. New comments under its videos come in here.', { timeout: 45_000 });
    await expect(page).toHaveURL(new RegExp(`/accounts/${account}/comments$`));

    const store = await tiktokReceives(openId);
    connected.push(store);
    const one = await opened(await commentedOnVideo({ openId }, 'Is it in stock?'));
    const conversation = (await admin.get(`/conversations/${one.conversationId}`)).body;
    expect(conversation.inbox_id).toBe(store.inbox_id);
    await expect(page.getByTestId('inclamo-post').filter({ hasText: one.caption })).toBeVisible({ timeout: 30_000 });
  });

  test('A TikTok account of another store', async ({ page }) => {
    const store = await ownAccount('e2e.first');
    const other = process.env.E2E_ACCOUNT_ID;
    expect(await connectTiktok(store.openId, other)).toBe('connected_elsewhere');
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${other}/comments?tiktok=connected_elsewhere`);
    await expect(page.getByTestId('inclamo-comments-tiktok-result')).toHaveText(/already connected to another account/, { timeout: 45_000 });
    await expect(page.getByTestId('inclamo-comment-account')).toHaveCount(0);

    expect((await tiktokAccountOf(store.openId)).receiving).toBe(true);
    await opened(await commentedOnVideo(store, 'Is it in stock?'));
  });

  test('An administrator disconnects a TikTok account', async ({ page }) => {
    const store = await ownAccount('e2e.leaving');
    const one = await opened(await commentedOnVideo(store, 'Is it in stock?'));
    await openAccounts(page);
    await row(page, store).getByTestId('inclamo-comment-account-disconnect').click();
    await expect(row(page, store).getByTestId('inclamo-comment-account-disconnect-confirm')).toContainText('and the conversations stay');
    await row(page, store).getByTestId('inclamo-comment-account-disconnect-yes').click();
    await expect(row(page, store).getByTestId('inclamo-comment-account-trouble')).toContainText('This TikTok account was disconnected here.');

    await eventually(() => tiktok.requests(), calls => calls.some(call => call.path.endsWith('/oauth2/revoke/') && call.code === 0));
    const videos = async () => (await tiktok.requests()).filter(call => call.path.endsWith('/video/list/')).length;
    const before = await videos();
    // TikTok has no address for its events any more; nor is anything read.
    const after = await commentedOnVideo(store, 'And in black?', { deliver: false });
    await admin.post(`/inclamo/comments/accounts/${store.id}/recheck`);
    await sleep(5_000);
    expect(await videos()).toBe(before);
    expect((await admin.get('/inclamo/comments/posts')).body.posts.filter(post => post.caption === after.caption)).toEqual([]);
    expect((await admin.get(`/conversations/${one.conversationId}`)).status).toBe(200);
  });
});

test.describe("A TikTok account's tokens are renewed, and an ended authorization stops it", () => {
  test('The owner takes the access back', async ({ page }) => {
    const store = await ownAccount('e2e.taken.back');
    await tiktok.revoke(store.openId);
    await admin.post(`/inclamo/comments/accounts/${store.id}/recheck`);
    await eventually(() => tiktokAccountOf(store.openId), entry => entry.stopped_reason === 'authorization_revoked');
    await openAccounts(page);
    await expect(row(page, store).getByTestId('inclamo-comment-account-trouble')).toContainText("TikTok no longer accepts this account's sign-in. Connect the account again.");
    await expect(row(page, store).getByTestId('inclamo-comment-account-trouble')).toContainText(/Since .+\./);

    expect(await connectTiktok(store.openId)).toBe('connected');
    expect((await tiktokReceives(store.openId)).inbox_id).toBe(store.inboxId);
    await opened(await commentedOnVideo(store, 'Is it in stock?'));
  });
});

test.describe("TikTok's events are taken only with its signature, once", () => {
  test('A comment is hidden in TikTok', async ({ page }) => {
    const store = await ownAccount('e2e.hidden');
    const one = await opened(await commentedOnVideo(store, 'Is it in stock?'));
    const before = Date.now();
    await sleep(1_500);
    expect((await tiktok.change(one.commentId, 'set_to_friends_only')).status).toBe(200);
    await eventually(() => stateOf(one), state => state === 'hidden');
    expect((await tiktok.change(one.commentId, 'set_to_public', { at: before })).status).toBe(200);
    // Events are taken in turn, so the next comment is shown after the late one.
    await opened(await commentedOnVideo(store, 'And in black?'));
    expect(await stateOf(one)).toBe('hidden');
    const card = await openConversation(page, one.conversationId, users.admin);
    await expect(card.getByTestId('inclamo-comment-mark')).toHaveText('Hidden');
  });
});

test.describe("The helpdesk stays inside TikTok's limits", () => {
  test('A comment no event told of', async () => {
    const store = await ownAccount('e2e.quiet');
    const one = await commentedOnVideo(store, 'Is it in stock?', { deliver: false });
    await admin.post(`/inclamo/comments/accounts/${store.id}/recheck`);
    const { post, conversationId } = await opened(one);
    expect((await conversationsUnder(post)).map(conversation => conversation.id)).toEqual([conversationId]);
  });
});

test.describe('The team acts on TikTok only as TikTok allows', () => {
  test('A comment under a TikTok video', async ({ page }) => {
    const store = await ownAccount('e2e.video');
    const one = await opened(await commentedOnVideo(store, 'Is it in stock?'));
    const card = await openConversation(page, one.conversationId, users.admin);
    await expect(page.getByTestId('inclamo-public-reply')).toHaveText('Public reply, everybody sees it');
    for (const action of ['hide', 'like']) await expect(card.getByTestId(`inclamo-comment-${action}`)).toBeVisible();
    for (const action of ['private', 'delete']) await expect(card.getByTestId(`inclamo-comment-${action}`)).toHaveCount(0);
    const refused = await admin.delete(`/inclamo/comments/items/${one.item.id}`);
    expect([refused.status, refused.body.error]).toEqual([422, 'tiktok_delete_own_only']);
    expect(refused.body.message).toBeTruthy();

    await card.getByTestId('inclamo-comment-hide').click();
    await expect(card.getByTestId('inclamo-comment-show')).toBeVisible();
    expect((await tiktok.comments(one.videoId))[0].status).toBe('HIDDEN');
  });

  test('A reply that is too long for TikTok', async () => {
    const store = await ownAccount('e2e.long');
    const one = await opened(await commentedOnVideo(store, 'What is it made of?'));
    const sent = await admin.post(`/conversations/${one.conversationId}/messages`, { content: 'a'.repeat(1_201), message_type: 'outgoing' });
    expect(sent.status).toBe(200);
    const messages = async () => (await admin.get(`/conversations/${one.conversationId}/messages`)).body.payload;
    const message = await eventually(async () => (await messages()).find(entry => entry.id === sent.body.id), entry => entry?.status === 'failed');
    expect(message.content_attributes.external_error).toContain('1,200');
    expect(await publishedOnVideo(one)).toEqual([]);
  });
});
