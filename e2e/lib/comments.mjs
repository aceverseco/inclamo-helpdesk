// The store of the comments under posts, shared by the test files of
// social-comments: its account and connected Page are made by e2e/setup.rb, and
// Meta is the stand-in of e2e/lib/meta.mjs. `findStore` in a file's beforeAll
// finds them and sets their comments up, as an administrator does on the settings
// page (docs/meta-comments.md); `account`, `admin`, `agent` and `receiving` hold them after it.
import { expect } from '@playwright/test';
import { signIn, apiAs, users, bench, proxy, runTag, eventually, openCustomerPane } from './helpdesk.mjs';
import { openStore } from './store.mjs';
import { accountNamed, helpdeskUrl } from './website.mjs';
import { meta, person, facebook, instagram, COMMENTED, COMMENTS_ACCOUNT } from './meta.mjs';

export const run = runTag('com');
export const FACEBOOK = 'facebook';
export const INSTAGRAM = 'instagram';
export const INCOMING = 0;
export const OUTGOING = 1;
export const DAY = 86_400_000;
export const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

export let account;
export let admin;
export let agent;
// The accounts of comments by platform.
export const receiving = {};
export let withMeta = true;

// The API of a signed-in user inside the account of the comments.
const within = (api, accountId) => {
  const at = path => `${helpdeskUrl()}/api/v1/accounts/${accountId}${path}`;
  return Object.fromEntries(['get', 'post', 'put', 'patch', 'delete'].map(method => [method, (path, data) => api[method](at(path), data)]));
};
export const accounts = async () => (await admin.get('/inclamo/comments/accounts')).body.accounts;
export const accountOf = async platform => (await accounts()).find(entry => entry.platform === platform);
export const recheck = platform => admin.post(`/inclamo/comments/accounts/${receiving[platform].id}/recheck`);

export async function findStore(playwright) {
  const status = await meta.status().catch(() => null);
  withMeta = status !== null;
  if (!withMeta) return;
  // A stack with the stand-in Meta but without the app's secret is set up wrong: said, not skipped.
  expect(status.configured, "the stand-in Meta holds the stack's app secret").toBe(true);
  await meta.commented();
  await meta.actions({ refuse: null, silent: 0 });
  await meta.reading(null);

  const request = await playwright.request.newContext({ baseURL: process.env.HELPDESK_URL });
  const administrator = await apiAs(request, users.admin);
  account = await accountNamed(administrator, COMMENTS_ACCOUNT);
  admin = within(administrator, account);
  agent = within(await apiAs(request, users.agent), account);
  for (const [platform, source] of [[FACEBOOK, facebook(COMMENTED)], [INSTAGRAM, instagram(COMMENTED)]]) {
    const setUp = await admin.post('/inclamo/meta/comments', { source, modes: { product_question: 'draft', link_request: 'draft' } });
    expect([200, 201], JSON.stringify(setUp.body)).toContain(setUp.status);
    // The stand-in has just been told of the Page anew, so its subscription is looked at again.
    const { body } = await admin.post('/inclamo/meta/comments/subscription', { source });
    expect(body.source.setup.subscription.status, JSON.stringify(body)).toBe('active');
    receiving[platform] = await eventually(() => accountOf(platform), Boolean, { timeout: 60_000 });
    await recheck(platform);
    receiving[platform] = await accountOf(platform);
    expect(receiving[platform], JSON.stringify(receiving[platform])).toMatchObject({ receiving: true, stopped_reason: null, unread_since: null });
  }
  // A comment of the second in which receiving started would count as an old one.
  await sleep(2_000);
}

// The post as the section lists it, found by its text.
export const listed = async caption => (await agent.get('/inclamo/comments/posts')).body.posts.find(post => post.caption === caption);
export const conversationsOf = async post => (await agent.get(`/inclamo/comments/posts/${post.id}/conversations`)).body.conversations;
export const messagesOf = async id => (await agent.get(`/conversations/${id}/messages`)).body.payload || [];
export const cardOf = async id => (await agent.get(`/inclamo/comments/conversations/${id}/card`)).body;

// A person's comment under a new post, with the conversation it opened.
export async function commented(platform, { words = 'How much is it?', name = 'Jamie Example', ad = false } = {}) {
  const from = person(name);
  const caption = `New lamps ${run} ${from.id}`;
  const postId = await meta.post(platform, caption, { ad });
  const comment = await meta.comment(postId, from, words);
  expect(comment.status, "the helpdesk's answer to the event").toBe(200);
  const post = await eventually(() => listed(caption), found => found?.counts.received === 1);
  const [conversation] = await conversationsOf(post);
  return { platform, from, caption, postId, words, commentId: comment.id, post, conversationId: conversation.id };
}

// One more comment under the same post, by somebody else unless `from` is given,
// with the conversation it is in.
export async function alsoCommented(one, words, { from = person('Robin Example'), ...options } = {}) {
  const comment = await meta.comment(one.postId, from, words, options);
  expect(comment.status, "the helpdesk's answer to the event").toBe(200);
  const conversationId = await eventually(async () => {
    for (const { id } of await conversationsOf(one.post)) {
      if ((await cardOf(id)).comments.some(entry => entry.external_id === comment.id)) return id;
    }
    return null;
  }, Boolean);
  return { ...one, from, words, commentId: comment.id, conversationId };
}

export async function openSection(page, user = users.agent) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${account}/comments`);
  await expect(page.getByTestId('inclamo-posts')).toHaveAttribute('data-state', 'ready', { timeout: 45_000 });
}
export const postRow = (page, one) => page.getByTestId('inclamo-post').filter({ hasText: one.caption });

// The conversation, with the Comments card of its sidebar.
export async function openConversation(page, id, user = users.agent) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${account}/conversations/${id}`);
  await openCustomerPane(page);
  const card = page.getByTestId('inclamo-comment-section');
  await expect(card).toHaveAttribute('data-state', /ready|direct/, { timeout: 45_000 });
  return card;
}

// What the account itself wrote under the post.
export const published = async one => (await meta.comments(one.postId)).filter(comment => comment.own).map(comment => comment.text);

// The development store with a product of this run that has a storefront link,
// connected to the account of the comments.
export async function withProduct(work) {
  const store = await openStore(run);
  try {
    const { shown } = await store.storefrontProducts();
    await admin.post('/inclamo/shopify/connection', bench());
    // The development store is password-protected and gives no storefront link:
    // the proxy answers as the open store does.
    for (const operation of ['product_search', 'product_by_id']) {
      await proxy.rule({ match: { operation }, effect: 'patch', value: { patch: 'storefront', urls: { [shown.id]: shown.url } } });
    }
    return await work(shown);
  } finally {
    await proxy.reset();
    await admin.delete('/inclamo/shopify/connection');
    const removed = await store.clean();
    expect(removed.kept).toEqual([]);
  }
}

// Picks the product of the post on its card, as the team does. The store's
// search shows a product it has just made only after a moment.
export async function confirmProduct(card, page, product) {
  await card.getByTestId('inclamo-post-product-choose').click();
  const dialog = page.getByTestId('inclamo-post-product-dialog');
  const row = dialog.getByTestId('inclamo-product').filter({ hasText: product.title }).first();
  await expect(async () => {
    await dialog.getByTestId('inclamo-product-query').fill('');
    await dialog.getByTestId('inclamo-product-query').fill(product.sku);
    await expect(row).toBeVisible({ timeout: 8_000 });
  }).toPass({ timeout: 120_000 });
  await row.getByTestId('inclamo-product-choice').click();
  await expect(card.getByTestId('inclamo-post-product-name')).toHaveText(product.title);
}
