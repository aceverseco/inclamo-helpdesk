// Scenarios of behavior contract `tiktok-shop-channel`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// TikTok Shop is the stand-in of e2e/stand-in-tiktok: it answers the
// channel's calls as TikTok Shop's reference pages describe them, signs its
// webhook notifications with the stack's app secret, and tells what the
// helpdesk sent. TikTok's authorization page is never opened: the browser's
// visit to it is answered here with the helpdesk's callback, as TikTok sends
// the seller back (e2e/lib/tiktok.mjs). The accounts are those of invented
// stores the stand-in store app provisions in this run, so no account or AI
// connection of the other files is touched. The AI agent is the stand-in agent
// of e2e/stand-in-agent, whose rules for a TikTok Shop conversation are
// described at its tiktokTurn: it answers from the buyer's TikTok Shop orders,
// sends TikTok cards and introduces itself in its first reply.
//
// The tests run in order: the first connects the shop the others use, and
// the last revokes it. A test that finds no connected shop connects one
// itself, through the same callback, so each can also run alone.
import { test, expect } from '@playwright/test';
import { storeApp, setPassword, personApi, signInWith } from '../lib/app.mjs';
import { signIn, eventually, openCustomerPane, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { standIn, messagesOf, fromAgent } from '../lib/agent.mjs';
import { tiktok, sellerAuthorizes, tiktokId, tiktokOrder, tiktokTracking, tiktokProduct } from '../lib/tiktok.mjs';

const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';
const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// Unique per worker as well: a worker started again after a failure makes stores of its own.
const once = Date.now().toString(36);
const store = name => `e2e-${run}-tiktok-${once}-${name}.myshopify.com`;
const person = name => ({ email: `e2e-${run}-tiktok-${once}-${name}@example.test`, name: `E2E TikTok ${name}` });
const password = name => `Own-${name}-Passw0rd!`;
// Marks the texts of this run; no long run of digits, which the agent would read as an order id.
const tag = name => `${name} ${once}`;
const INCOMING = 0;
const OUTGOING = 1;
const INBOX_NAME = shopName => `TikTok Shop \u00b7 ${shopName}`;
const AI_INTRODUCTION = 'Hi, I am the AI assistant of this shop.';
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

// What the tests learn on the way and later ones use.
const made = {};
let withStoreApp = true;
let withTiktok = true;

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async () => {
  // The accounts of this file are made through the store app.
  withStoreApp = await storeApp.status(store('probe')).then(() => true, () => false);
  const status = await tiktok.status().catch(() => null);
  withTiktok = status !== null;
  // A stack with the stand-in TikTok Shop but without the app's secret is set up wrong: said, not skipped.
  if (status) expect(status.configured, 'the stand-in TikTok Shop holds the stack\'s app key and secret').toBe(true);
});

test.beforeEach(async () => {
  test.skip(!withStoreApp, 'this stack has no store app, and the accounts of this file are made through it');
  test.skip(!withTiktok, 'this stack has no stand-in TikTok Shop');
  await standIn.failWith(null);
  await standIn.inboxSwitch(null);
  await tiktok.sending({ echo: 'after', refuse: null });
});

test.afterAll(async () => {
  await tiktok.sending({ echo: 'after', refuse: null }).catch(() => {});
});

// --- helpers of this file ---------------------------------------------------

// A new store whose administrator has set a password and finished Chatwoot's
// first-run form, with the storefront inbox the account was created with.
async function newStore(name) {
  const admin = person(name);
  const answer = await storeApp.provision(store(name), { shop: { name: `TikTok store ${name} ${run}` }, admin });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(name))).toBe(200);
  const api = await personApi(admin.email, password(name));
  const account = api.within(answer.body.account_id);
  expect((await account.patch('/onboarding', { onboarding_step: 'account_details' })).status).toBe(200);
  const chat = await storeApp.storefrontChat(store(name));
  expect(chat.status).toBe(200);
  return { name, admin, accountId: answer.body.account_id, api, account, chat: chat.body };
}

const signInAs = (page, shop) => signIn(page, { email: shop.admin.email, password: password(shop.name) });
const connectionsOf = async shop => (await shop.account.get('/inclamo/tiktok_shop/connections')).body;

// The store of the shop the tests use: its AI agent connected with a code in
// the storefront inbox, and a shop TikTok knows with one live product, so that
// the product map read at connection finds it.
async function preparedStore() {
  if (made.prepared) return made.prepared;
  const shop = await newStore('main');
  const connected = await shop.account.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [shop.chat.inbox_id] });
  expect(connected.status, JSON.stringify(connected.body)).toBe(201);
  shop.shopId = tiktokId('73');
  shop.shopName = `E2E Lamps ${run}`;
  await tiktok.shop(shop.shopId, shop.shopName);
  shop.product = tiktokProduct({ id: tiktokId('172'), title: 'Desk lamp', sku: `DL-${run}` });
  await tiktok.product(shop.shopId, shop.product);
  made.prepared = shop;
  return shop;
}

// What the shop's connection gave the store: its inbox, and the AI agent's
// connection the stand-in agent acts with.
async function settled(shop) {
  const page = await connectionsOf(shop);
  const connection = page.connections.find(entry => entry.shop_id === shop.shopId);
  expect(connection?.status).toBe('connected');
  Object.assign(shop, { connectionId: connection.id, inboxId: connection.inbox_id, agentConnectionId: (await standIn.connection(shop.accountId)).id });
  made.main = shop;
  return shop;
}

// Connect and TikTok's page as the browser goes through them, without the
// browser: the callback's cookie is the one Connect set.
async function connectedThroughCallback(shop, shopIds) {
  const session = await signInWith(shop.admin.email, password(shop.name));
  expect(session.headers).toBeTruthy();
  const started = await fetch(`${helpdeskUrl()}/api/v1/accounts/${shop.accountId}/inclamo/tiktok_shop/connections/connect`, {
    method: 'POST',
    headers: { ...session.headers, 'Content-Type': 'application/json' },
  });
  expect(started.status).toBe(200);
  const cookie = started.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const asked = new URL((await started.json()).authorize_url);
  const { location } = await tiktok.authorize({ service_id: asked.searchParams.get('service_id'), state: asked.searchParams.get('state'), shop_ids: shopIds });
  const back = await fetch(location, { headers: { cookie }, redirect: 'manual' });
  expect(back.status).toBe(302);
  return new URL(back.headers.get('location'), helpdeskUrl()).searchParams.get('result');
}

// The connected shop of the first test, or one connected now.
async function mainShop() {
  if (made.main) return made.main;
  const shop = await preparedStore();
  expect(await connectedThroughCallback(shop, [shop.shopId])).toBe('connected');
  return settled(shop);
}

async function openSettings(page, shop) {
  await page.goto(`/app/accounts/${shop.accountId}/settings/tiktok-shop`);
  const view = page.getByTestId('inclamo-tiktok-shop-page');
  await view.waitFor({ timeout: 45_000 });
  return view;
}

// A buyer of the shop writes for the first time: the TikTok conversation and
// the helpdesk's conversation it became.
async function buyerStarts(shop, text) {
  const conversation = await tiktok.conversation(shop.shopId, { user_id: tiktokId('75'), nickname: 'E2E buyer' });
  const delivered = await tiktok.buyerWrites(conversation.id, text);
  expect(delivered.status).toBe(200);
  const found = await helpdeskConversation(shop, conversation.id);
  return { conversation, id: found.id, delivered };
}

// The helpdesk's conversation of a TikTok conversation, once the webhook's job made it.
const helpdeskConversation = (shop, tiktokConversationId) =>
  eventually(
    async () => {
      const list = (await shop.account.get(`/conversations?inbox_id=${shop.inboxId}&status=all&assignee_type=all`)).body?.data?.payload || [];
      return list.find(conversation => conversation.additional_attributes?.tiktok_conversation_id === tiktokConversationId) || null;
    },
    Boolean,
    { timeout: 45_000 }
  );

const statusOf = async (shop, id) => (await shop.account.get(`/conversations/${id}`)).body.status;
const incomingOf = async (shop, id) => (await messagesOf(shop.account, id)).filter(message => message.message_type === INCOMING);
const repliesOf = async (shop, id) => (await messagesOf(shop.account, id)).filter(message => message.message_type === OUTGOING && !message.private);
const messageOf = async (shop, id, messageId) => (await messagesOf(shop.account, id)).find(message => message.id === messageId);

// What TikTok took for a conversation, oldest first.
const taken = async conversation => (await tiktok.sent(conversation.id)).filter(entry => entry.outcome === 'sent');
const textsOf = list => list.filter(entry => entry.type === 'TEXT').map(entry => entry.content?.content);

// The agent's reply reached TikTok.
const agentAnswered = (conversation, count = 1) =>
  eventually(() => taken(conversation), list => list.filter(entry => entry.sender_role === 'ROBOT' && entry.type === 'TEXT').length >= count, { timeout: 60_000 });

// The calls the stand-in agent made with the store's connection in one conversation.
const agentCalls = async (shop, id, action) =>
  (await standIn.log()).filter(entry => entry.kind === 'action' && entry.connection_id === shop.agentConnectionId && entry.conversation_id === id && entry.action === action);

// A person of the store replies through the team's API.
async function personReplies(shop, id, content) {
  const posted = await shop.account.post(`/conversations/${id}/messages`, { content });
  expect(posted.status, JSON.stringify(posted.body)).toBe(200);
  return posted.body;
}

// The conversation's TikTok Shop section in the sidebar, read.
async function openTiktokSection(page, shop, id) {
  await page.goto(`/app/accounts/${shop.accountId}/conversations/${id}`);
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled({ timeout: 45_000 });
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  const section = page.getByTestId('inclamo-tiktok-shop-section');
  await expect(section).toHaveAttribute('data-state', 'ready', { timeout: 45_000 });
  await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
  return section;
}

// The reply box of a conversation the agent holds, after "Take over".
async function takeOverAndReply(page, shop, id, words) {
  await page.goto(`/app/accounts/${shop.accountId}/conversations/${id}`);
  await page.getByRole('button', { name: 'Take over' }).click({ timeout: 45_000 });
  const replyBox = page.locator('.reply-box');
  await expect(replyBox).not.toHaveClass(/is-private/);
  const editor = replyBox.locator('.ProseMirror').first();
  await expect(editor).toBeEditable();
  await editor.fill(words);
  await expect(editor).toContainText(words);
  await replyBox.getByRole('button', { name: /^Send/ }).click();
}

// 30 sentences of 99 or 100 characters: 3,000 characters with the spaces.
function longReply() {
  const sentences = Array.from({ length: 30 }, (_, index) => {
    const words = `Line ${String(index + 1).padStart(2, '0')} of this long reply says${' the lamp leaves the depot today'.repeat(4)}`;
    return `${words.slice(0, index === 29 ? 99 : 98)}.`;
  });
  return sentences.join(' ');
}

// --- A shop is connected through TikTok Shop's authorization ----------------

test.describe("A shop is connected through TikTok Shop's authorization, never by a copied code", () => {
  test('A seller connects a shop', async ({ page }) => {
    const shop = await preparedStore();
    await signInAs(page, shop);
    const view = await openSettings(page, shop);
    expect((await connectionsOf(shop)).configured).toBe(true);
    await expect(view.getByTestId('inclamo-tiktok-shop-none')).toBeVisible();
    // An installation with the TikTok Shop app has the page in its menu.
    await withWorkspaceTools(page, menu => expect(menu.locator('a[href$="/settings/tiktok-shop"]')).toBeVisible());

    const startedAt = new Date().toISOString();
    await sellerAuthorizes(page, [shop.shopId]);
    await view.getByTestId('inclamo-tiktok-shop-connect').click();

    await expect(page.getByTestId('inclamo-tiktok-shop-result')).toHaveText('TikTok Shop connected. Shops connected now: 1.', { timeout: 60_000 });
    const row = page.getByTestId('inclamo-tiktok-shop-connection');
    await expect(row).toHaveCount(1);
    await expect(row.getByTestId('inclamo-tiktok-shop-name')).toHaveText(shop.shopName);
    await expect(row.getByTestId('inclamo-tiktok-shop-status')).toHaveText('Connected');
    await expect(row.getByTestId('inclamo-tiktok-shop-inbox')).toHaveText(`Inbox: ${INBOX_NAME(shop.shopName)}`);
    await expect(row.getByTestId('inclamo-tiktok-shop-ai-agent')).toBeVisible();

    // The code was exchanged once, by the helpdesk; the page asked for none.
    const exchanges = (await tiktok.requests()).filter(entry => entry.path === '/auth/api/v2/token/get' && entry.at > startedAt);
    expect(exchanges.map(entry => [entry.outcome, entry.shop_ids])).toEqual([['granted', [shop.shopId]]]);

    const main = await settled(shop);
    const inboxes = (await shop.account.get('/inboxes')).body.payload || [];
    expect(inboxes.filter(inbox => inbox.name === INBOX_NAME(shop.shopName)).map(inbox => inbox.id)).toEqual([main.inboxId]);
    // The AI agent serves the new inbox, and the AI service was told so.
    expect((await shop.account.get('/inclamo/ai/connection')).body.connection.inbox_ids).toContain(main.inboxId);
    expect((await standIn.connection(shop.accountId)).inbox_ids).toContain(main.inboxId);
  });

  test('The same shop from a second account', async ({ page }) => {
    const main = await mainShop();
    const other = await newStore('second');
    await signInAs(page, other);
    const view = await openSettings(page, other);

    await sellerAuthorizes(page, [main.shopId]);
    await view.getByTestId('inclamo-tiktok-shop-connect').click();

    await expect(page.getByTestId('inclamo-tiktok-shop-result')).toHaveText(
      'This shop is already connected to another account of this helpdesk, so nothing was connected here. Disconnect it there first.',
      { timeout: 60_000 }
    );
    await expect(page.getByTestId('inclamo-tiktok-shop-none')).toBeVisible();
    expect((await connectionsOf(other)).connections).toEqual([]);
    const inboxes = (await other.account.get('/inboxes')).body.payload || [];
    expect(inboxes.filter(inbox => inbox.name.startsWith('TikTok Shop'))).toEqual([]);
    // The first account keeps the shop.
    const kept = (await connectionsOf(main)).connections.map(entry => [entry.shop_id, entry.status, entry.inbox_id]);
    expect(kept).toEqual([[main.shopId, 'connected', main.inboxId]]);
  });
});

// --- A buyer's message is received once -------------------------------------

test.describe("A buyer's message is received once and echoes are never taken as the buyer's", () => {
  test('A delivery repeated', async () => {
    const shop = await mainShop();
    const text = `Hello, is the desk lamp in stock? ${tag('repeat')}`;
    const { conversation, id, delivered } = await buyerStarts(shop, text);
    // Delivered again at once, and again once it is shown, each under a notification of its own.
    const again = await tiktok.redeliver(delivered.message_id);
    expect(again.status).toBe(200);
    await eventually(() => incomingOf(shop, id), list => list.some(message => message.content === text));
    const later = await tiktok.redeliver(delivered.message_id);
    expect(later.status).toBe(200);
    expect(new Set([delivered.notification_id, again.notification_id, later.notification_id]).size).toBe(3);

    await agentAnswered(conversation);
    await sleep(8_000);
    const shown = (await incomingOf(shop, id)).filter(message => message.content === text);
    expect(shown).toHaveLength(1);
    expect(shown[0].source_id).toBe(delivered.message_id);
  });

  test('The echo of our reply', async () => {
    const shop = await mainShop();
    const text = `Hello, does the lamp come with a bulb? ${tag('echo')}`;
    // The agent's reply comes back on the webhook before its send call has returned.
    await tiktok.sending({ echo: 'before' });
    const { conversation, id } = await buyerStarts(shop, text);
    await agentAnswered(conversation);
    // A person's reply comes back after it.
    await tiktok.sending({ echo: 'after' });
    const words = `Yes, a warm white bulb is in the box ${tag('echo')}.`;
    await personReplies(shop, id, words);
    await eventually(() => taken(conversation), list => textsOf(list).includes(words), { timeout: 45_000 });

    // Each echo was delivered, signed, and accepted.
    const ours = (await taken(conversation)).map(entry => entry.message_id);
    expect(ours).toHaveLength(2);
    await eventually(() => tiktok.webhooks(), list => ours.every(messageId => list.some(entry => entry.message_id === messageId && entry.status === 200)));
    // Time for the job, which looks at an echo again every few seconds while its send is in flight.
    await sleep(12_000);

    const messages = await messagesOf(shop.account, id);
    expect(messages.filter(message => message.message_type === INCOMING).map(message => message.content)).toEqual([text]);
    expect(messages.filter(message => message.content_attributes?.external_echo)).toEqual([]);
    const replies = await repliesOf(shop, id);
    expect(replies).toHaveLength(2);
    expect(replies.filter(fromAgent)).toHaveLength(1);
    expect(replies.at(-1).content).toBe(words);
  });

  test('A person answers in Seller Center', async () => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `Hello, can I change the colour? ${tag('seller-center')}`);
    await agentAnswered(conversation);
    expect(await statusOf(shop, id)).toBe('pending');

    const words = `This is the shop's team: yes, until it ships ${tag('seller-center')}.`;
    const delivered = await tiktok.message(conversation.id, { role: 'CUSTOMER_SERVICE', content: { content: words } });
    expect(delivered.status).toBe(200);

    const shown = await eventually(() => messagesOf(shop.account, id), list => list.find(message => message.content === words), { timeout: 45_000 }).then(list =>
      list.find(message => message.content === words)
    );
    expect(shown.message_type).toBe(OUTGOING);
    expect(shown.content_attributes?.external_echo).toBe(true);
    expect(fromAgent(shown)).toBe(false);
    await eventually(() => statusOf(shop, id), status => status === 'open');
    // It is the shop's own message: never sent back to TikTok.
    await sleep(5_000);
    expect(textsOf(await tiktok.sent(conversation.id))).not.toContain(words);
  });
});

// --- A reply leaves within TikTok Shop's message rules ----------------------

test.describe("A reply leaves within TikTok Shop's message rules", () => {
  test('A long reply', async () => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `Hello, tell me everything about the lamp ${tag('long')}`);
    await agentAnswered(conversation);
    const reply = longReply();
    expect(reply).toHaveLength(3_000);

    const posted = await personReplies(shop, id, reply);
    const parts = await eventually(
      () => taken(conversation),
      list => list.filter(entry => entry.sender_role === 'CUSTOMER_SERVICE').length >= 2,
      { timeout: 45_000 }
    ).then(list => list.filter(entry => entry.sender_role === 'CUSTOMER_SERVICE'));

    expect(parts.map(entry => entry.type)).toEqual(['TEXT', 'TEXT']);
    const texts = textsOf(parts);
    expect(texts.every(text => text.length <= 2_000)).toBe(true);
    expect(texts[0]).toMatch(/\.$/);
    expect(texts.join(' ')).toBe(reply);
    // The one message of the dashboard is sent, as its last part.
    const sent = await eventually(() => messageOf(shop, id, posted.id), message => message?.source_id === parts[1].message_id);
    expect(sent.status).toBe('sent');
    expect(sent.content_attributes?.external_error).toBeFalsy();
  });

  test('A refused send', async ({ page }) => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `Hello, is the lamp dimmable? ${tag('refused')}`);
    // The agent's own reply has left: only the next send is refused.
    await agentAnswered(conversation);
    await tiktok.sending({ refuse: { code: 45101006, message: 'The message may contain sensitive content.', count: 1 } });

    const words = `It has three levels of light ${tag('refused')}.`;
    const posted = await personReplies(shop, id, words);
    const failed = await eventually(() => messageOf(shop, id, posted.id), message => message?.status === 'failed', { timeout: 45_000 });
    // TikTok's reason, with its code.
    expect(failed.content_attributes.external_error).toMatch(/^TikTok Shop refused the reply \(.*45101006: The message may contain sensitive content\./);

    await signInAs(page, shop);
    await page.goto(`/app/accounts/${shop.accountId}/conversations/${id}`);
    const bubble = page.locator(`#message${posted.id}`);
    await expect(bubble.getByText('Failed to send')).toBeVisible({ timeout: 45_000 });
    await bubble.locator('button:has(.i-lucide-refresh-ccw)').click();

    await eventually(
      () => tiktok.sent(conversation.id),
      list => list.filter(entry => entry.content?.content === words).map(entry => entry.outcome).join() === 'refused,sent',
      { timeout: 45_000 }
    );
    const sent = await eventually(() => messageOf(shop, id, posted.id), message => message?.status === 'sent' && Boolean(message.source_id));
    expect(sent.content_attributes?.external_error).toBeFalsy();
    await expect(bubble.getByText('Failed to send')).toHaveCount(0, { timeout: 30_000 });
  });
});

// --- The order beside the chat comes from TikTok Shop ------------------------

test.describe('The order beside the chat comes from TikTok Shop and belongs to the buyer', () => {
  test('The buyer sends an order card', async ({ page }) => {
    const shop = await mainShop();
    const buyer = tiktokId('75');
    const conversation = await tiktok.conversation(shop.shopId, { user_id: buyer, nickname: 'E2E buyer' });
    const order = tiktokOrder({ id: tiktokId('576'), buyer, product: shop.product });
    await tiktok.order(shop.shopId, order, tiktokTracking());

    expect((await tiktok.buyerWrites(conversation.id, `Hello, about my order ${tag('card')}`)).status).toBe(200);
    const { id } = await helpdeskConversation(shop, conversation.id);
    expect((await tiktok.message(conversation.id, { type: 'ORDER_CARD', content: { order_id: order.id } })).status).toBe(200);
    await eventually(() => incomingOf(shop, id), list => list.some(message => message.content === `Order card: TikTok order ${order.id}`), { timeout: 45_000 });

    await signInAs(page, shop);
    const section = await openTiktokSection(page, shop, id);
    const card = section.getByTestId('inclamo-tiktok-shop-card-order');
    await expect(card.getByTestId('inclamo-tiktok-shop-order')).toHaveAttribute('data-order-id', order.id);
    await expect(card).toContainText(`Order ${order.id}`);
    await expect(card.getByTestId('inclamo-tiktok-shop-order-status')).toHaveText('In transit');
    const packages = card.getByTestId('inclamo-tiktok-shop-package');
    await expect(packages).toHaveCount(1);
    await expect(packages).toContainText(`Package ${order.packages[0].id}`);
    await expect(packages).toContainText(`Tracking number ${order.tracking_number}`);
    // The carrier's events, newest first.
    const events = card.getByTestId('inclamo-tiktok-shop-tracking-event');
    await expect(events).toHaveCount(2);
    await expect(events.first()).toContainText('Parcel at the local depot');
    await expect(events.last()).toContainText('Parcel collected by the carrier');
    // The buyer's orders list it too, and nothing of the store's orders is offered.
    await expect(section.getByTestId('inclamo-tiktok-shop-orders').locator(`[data-order-id="${order.id}"]`)).toBeVisible();
  });

  test('An order of another buyer', async ({ page }) => {
    const shop = await mainShop();
    const buyer = tiktokId('75');
    const own = tiktokOrder({ id: tiktokId('576'), buyer, product: shop.product });
    const theirs = tiktokOrder({ id: tiktokId('576'), buyer: tiktokId('75'), product: shop.product, title: 'Floor lamp' });
    await tiktok.order(shop.shopId, own, tiktokTracking());
    await tiktok.order(shop.shopId, theirs, tiktokTracking());
    const conversation = await tiktok.conversation(shop.shopId, { user_id: buyer, nickname: 'E2E buyer' });

    expect((await tiktok.buyerWrites(conversation.id, `What about order ${theirs.id}? ${tag('other-buyer')}`)).status).toBe(200);
    const { id } = await helpdeskConversation(shop, conversation.id);

    // The agent asked for it and was answered as for an order that does not exist.
    const lookups = await eventually(() => agentCalls(shop, id, 'tiktok_order'), list => list.length >= 1, { timeout: 60_000 });
    expect(lookups.map(entry => entry.status)).toEqual([404]);
    await agentAnswered(conversation);
    const sent = await tiktok.sent(conversation.id);
    expect(sent.filter(entry => entry.type === 'ORDER_CARD')).toEqual([]);
    expect(sent.some(entry => JSON.stringify(entry.content).includes(theirs.id))).toBe(false);

    // The team is answered the same, and the side panel lists only the buyer's own order.
    expect((await shop.account.get(`/inclamo/tiktok_shop/conversations/${id}/orders/${theirs.id}`)).status).toBe(404);
    const panel = (await shop.account.get(`/inclamo/tiktok_shop/conversations/${id}/panel`)).body;
    expect(panel.state).toBe('ready');
    expect(panel.orders.map(order => order.id)).toEqual([own.id]);
    expect(panel.card_order).toBeNull();

    await signInAs(page, shop);
    const section = await openTiktokSection(page, shop, id);
    await expect(section.locator(`[data-order-id="${own.id}"]`)).toBeVisible();
    await expect(section.locator(`[data-order-id="${theirs.id}"]`)).toHaveCount(0);
    await expect(section).not.toContainText(theirs.id);
  });
});

// --- Products are sent as TikTok product cards ------------------------------

test.describe('Products are sent as TikTok product cards', () => {
  test('A product not listed on TikTok', async () => {
    const shop = await mainShop();
    const hidden = tiktokProduct({ id: tiktokId('172'), title: 'Wall lamp', status: 'SELLER_DEACTIVATED', sku: `WL-${run}` });
    await tiktok.product(shop.shopId, hidden);
    const { conversation, id } = await buyerStarts(shop, `Do you have product ${hidden.id}? ${tag('not-listed')}`);

    const cards = await eventually(() => agentCalls(shop, id, 'tiktok_card_product'), list => list.length >= 1, { timeout: 60_000 });
    expect(cards.map(entry => entry.status)).toEqual([422]);
    await agentAnswered(conversation);
    const sent = await tiktok.sent(conversation.id);
    expect(sent.filter(entry => entry.type === 'PRODUCT_CARD')).toEqual([]);
    expect(JSON.stringify(sent)).not.toMatch(/https?:|www\./);

    // The team's product search offers the live product only, and its card call refuses the other.
    const products = await eventually(
      async () => (await shop.account.get(`/inclamo/tiktok_shop/conversations/${id}/products`)).body?.products || [],
      list => list.some(product => product.product_id === shop.product.id)
    );
    expect(products.map(product => product.product_id)).not.toContain(hidden.id);
    const refused = await shop.account.post(`/inclamo/tiktok_shop/conversations/${id}/cards`, { type: 'product', product_id: hidden.id });
    expect(refused.status).toBe(422);
    expect(refused.body.error).toBe('product_not_live');
  });
});

// --- The agent answers within TikTok Shop's rules ---------------------------

test.describe("The agent answers within TikTok Shop's rules", () => {
  test('Where is my order', async () => {
    const shop = await mainShop();
    const buyer = tiktokId('75');
    const order = tiktokOrder({ id: tiktokId('576'), buyer, product: shop.product, status: 'IN_TRANSIT' });
    await tiktok.order(shop.shopId, order, tiktokTracking());
    const conversation = await tiktok.conversation(shop.shopId, { user_id: buyer, nickname: 'E2E buyer' });
    expect((await tiktok.buyerWrites(conversation.id, `Where is my order? ${tag('where')}`)).status).toBe(200);
    const { id } = await helpdeskConversation(shop, conversation.id);

    const sent = await eventually(() => taken(conversation), list => ['TEXT', 'ORDER_CARD'].every(type => list.some(entry => entry.type === type)), { timeout: 60_000 });
    const [answer] = textsOf(sent);
    expect(answer).toContain(order.id);
    expect(answer).toContain('in transit');
    // The text and the card leave by calls of their own, in either order.
    expect(sent.map(entry => `${entry.type} ${entry.sender_role}`).sort()).toEqual(['ORDER_CARD ROBOT', 'TEXT ROBOT']);
    expect(sent.find(entry => entry.type === 'ORDER_CARD').content).toEqual({ order_id: order.id });
    expect((await agentCalls(shop, id, 'tiktok_orders')).map(entry => entry.status)).toEqual([200]);
    // The store's order tools are not the agent's here.
    const storeOrders = await standIn.orderTool(id, 'context', undefined, undefined, shop.accountId);
    expect(storeOrders).toMatchObject({ status: 409, body: { error: 'tiktok_shop_conversation' } });
  });

  test('A refund request', async () => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `I would like a refund for my lamp ${tag('refund')}`);
    await agentAnswered(conversation);
    const [answer] = textsOf(await taken(conversation));
    expect(answer).toContain('TikTok');
    expect(answer).toMatch(/return or refund/i);
    // No address, email or number to contact outside TikTok.
    expect(answer).not.toMatch(/https?:|www\.|@|\d{6,}/);
    expect(await statusOf(shop, id)).toBe('pending');
  });
});

// --- The buyer sees that the AI answers -------------------------------------

test.describe('The buyer sees that the AI answers', () => {
  test("The agent's first reply", async () => {
    const shop = await mainShop();
    const text = `Hello there ${tag('first')}`;
    const { conversation, id } = await buyerStarts(shop, text);
    await agentAnswered(conversation);
    const [first] = (await taken(conversation)).filter(entry => entry.type === 'TEXT');
    expect(first.sender_role).toBe('ROBOT');
    expect(first.content.content.startsWith(AI_INTRODUCTION)).toBe(true);
    // The buyer's message was marked as read in TikTok right before it.
    const calls = (await tiktok.requests()).filter(entry => entry.method === 'POST' && entry.path.includes(`/conversations/${conversation.id}/messages`));
    expect(calls.slice(0, 2).map(entry => [entry.path.split('/').at(-1), entry.outcome])).toEqual([['read', 'answered'], ['messages', 'sent']]);
    // The agent was told it is a TikTok Shop conversation, in the event and in what it read.
    const created = (await standIn.raw(id)).find(entry => entry.event === 'message_created' && entry.body?.content === text);
    expect(created?.body?.conversation?.custom_attributes?.inclamo_channel).toBe('tiktok_shop');
    const told = (await standIn.log()).filter(entry => entry.kind === 'tiktok_channel' && entry.connection_id === shop.agentConnectionId && entry.conversation_id === id);
    expect(told.map(entry => entry.channel)).toEqual(['tiktok_shop']);

    // The next reply does not introduce the agent again.
    expect((await tiktok.buyerWrites(conversation.id, `Thanks ${tag('first')}`)).status).toBe(200);
    const later = await agentAnswered(conversation, 2);
    const second = later.filter(entry => entry.type === 'TEXT' && entry.sender_role === 'ROBOT')[1];
    expect(second.content.content).not.toContain(AI_INTRODUCTION);
  });

  test('A person takes over', async ({ page }) => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `Hello, I have a question ${tag('take-over')}`);
    await agentAnswered(conversation);
    expect(await statusOf(shop, id)).toBe('pending');

    const words = `Hello, this is the shop's team ${tag('take-over')}.`;
    await signInAs(page, shop);
    await takeOverAndReply(page, shop, id, words);

    const mine = await eventually(() => taken(conversation), list => textsOf(list).includes(words), { timeout: 45_000 }).then(list =>
      list.find(entry => entry.content?.content === words)
    );
    expect(mine.sender_role).toBe('CUSTOMER_SERVICE');
    expect(await statusOf(shop, id)).toBe('open');
  });
});

// --- Tokens are refreshed and a disconnected shop stops ---------------------

test.describe('Tokens are refreshed and a disconnected shop stops', () => {
  test('The seller revokes the app', async ({ page }) => {
    const shop = await mainShop();
    const { conversation, id } = await buyerStarts(shop, `Hello before the end ${tag('revoke')}`);
    await agentAnswered(conversation);
    expect(await statusOf(shop, id)).toBe('pending');

    const revokedAt = new Date().toISOString();
    expect((await tiktok.revoke(shop.shopId)).status).toBe(200);

    const stopped = await eventually(
      async () => (await connectionsOf(shop)).connections.find(entry => entry.shop_id === shop.shopId),
      connection => connection?.status === 'revoked',
      { timeout: 45_000 }
    );
    expect(stopped.reason).toBe('seller_deauthorization');
    // The conversation the agent held is the team's now.
    await eventually(() => statusOf(shop, id), status => status === 'open');

    // Nothing is received any more...
    const late = `Are you still there? ${tag('revoke')}`;
    expect((await tiktok.buyerWrites(conversation.id, late)).status).toBe(200);
    // ...or sent.
    const reply = await personReplies(shop, id, `We are here ${tag('revoke')}.`);
    const failed = await eventually(() => messageOf(shop, id, reply.id), message => message?.status === 'failed', { timeout: 45_000 });
    expect(failed.content_attributes.external_error).toMatch(/^This TikTok Shop is not connected, so the reply was not sent\./);
    await sleep(8_000);
    expect((await incomingOf(shop, id)).map(message => message.content)).not.toContain(late);
    // The only calls after the notification were the check that TikTok no longer lists the shop and,
    // its token refused there, one renewal, refused too.
    const after = (await tiktok.requests()).filter(entry => entry.at > revokedAt);
    expect(after.map(entry => entry.path)).toEqual(['/authorization/202309/shops', '/auth/api/v2/token/refresh']);

    await signInAs(page, shop);
    await openSettings(page, shop);
    const row = page.locator(`[data-testid="inclamo-tiktok-shop-connection"][data-connection-id="${shop.connectionId}"]`);
    await expect(row.getByTestId('inclamo-tiktok-shop-status')).toHaveText('Authorization cancelled or refused by TikTok');
    await expect(row.getByTestId('inclamo-tiktok-shop-stopped')).toHaveText(/^Nothing is received or sent for this shop any more\./);
    await expect(row.getByTestId('inclamo-tiktok-shop-disconnect')).toHaveCount(0);
    await expect(row.getByTestId('inclamo-tiktok-shop-connect-again')).toBeVisible();
    delete made.main;
  });
});
