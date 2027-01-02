// Scenarios of behavior contract `rozetka-chat`, grouped by requirement. Each
// test is named after its scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Rozetka is
// the stand-in of e2e/stand-in-marketplaces, where buyers write and the shop
// answers in its cabinet, and which refuses and blocks as the pages of Rozetka's
// API say. The AI agent is that of e2e/stand-in-agent. The helpdesk reads the
// stand-in by itself, by the same jobs as anywhere, only more often
// (e2e/marketplaces/compose.yaml). A test waits for what it expects, or for
// readings that have ended; that something does not come is shown by the readings
// after which it is still not there.
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { messagesOf, photoBytes, standIn } from '../lib/agent.mjs';
import {
  DAY, WAIT, accounts, agentMessages, ago, bubbleOf, connectAgent, connected, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent, disconnectAll,
  failureOn, forgetCalls, form, inRow, inboxName, listOf, openKeyOf, openMarketplaces, photo, pictureFile, reasonOf, replyOn, retryOn, rowOf, rozetka, send, settled,
} from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
// Chatwoot's kinds of messages.
const INCOMING = 0;
const OUTGOING = 1;
const ACTIVITY = 2;

// What the pages and the messages say, as shims/app/javascript/dashboard/inclamo/locale
// and custom/config/locales have it: the image the tests run in holds no source
// of the helpdesk.
const SAYS = {
  keyPlace:
    'In the Rozetka seller cabinet: Settings, API security, Generate API token. Choose a role that answers buyers, for example the one for processing orders. Paste the key the same day: Rozetka switches off a key nobody has used for 24 hours.',
  roleNotEnough: 'The key works, but its role may not read messages with buyers. Make a key with another role, for example "Administrator".',
  keyRefused:
    'Rozetka no longer accepts the key. It switches off a key nobody has used for 24 hours; a key can also be deleted in the cabinet. New messages do not come in. Enter a new key.',
  connectedElsewhere: 'This shop is already connected on this installation, so messages do not come in here.',
  writtenOnRozetka: 'Written on Rozetka',
  refused: words => `Rozetka refused the reply: ${words}`,
  blockedAutomatically: 'Rozetka blocked this reply: the automatic check did not let it through. Write a new text.',
  notAllowed: fragment => `Rozetka does not allow "${fragment}". Change the text and send it again.`,
  noFiles: 'Files cannot be sent to Rozetka from the helpdesk yet. Nothing was sent. Send the text without the file, or answer on Rozetka.',
};

test.describe.configure({ timeout: 180_000 });

let context;
let first;
let agent;
let second;

test.beforeAll(async ({ playwright }) => {
  context = await playwright.request.newContext({ baseURL: helpdeskUrl });
  first = await apiAs(context, users.admin, accounts.first);
  agent = await apiAs(context, users.agent, accounts.first);
  second = await apiAs(context, users.secondAdmin, accounts.second);
});

test.beforeEach(async () => {
  await rozetka.reset();
  for (const api of [first, second]) await disconnectAll(api);
  await disconnectAgent(first);
  await forgetCalls();
});

test.afterAll(async () => {
  await rozetka.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const QUESTION = 'When does my order leave?';

// A connected shop, in whose inbox the teammate of these tests works:
// { shop, id, inboxId }.
async function newShop() {
  const shop = await rozetka.shop();
  const { id, inbox_id: inboxId } = await connected(first, shop, 'rozetka');
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { shop, id, inboxId };
}

// An order and its chat, which a buyer of that name writes in:
// { thread, buyer, order, messages }.
const orderChat = (shop, name, ...messages) => rozetka.thread(shop.id, { buyer: { name }, order: {}, messages });

// A buyer asks about an order: { thread, id }, the chat on Rozetka and the
// conversation here.
async function asks({ shop, inboxId }, name = 'Marta Example', text = QUESTION) {
  const { thread } = await orderChat(shop, name, text);
  const { id } = await conversationWithBuyer(first, inboxId, name);
  return { thread, id };
}

// The customers of that name whom an inbox has brought.
// The search gives a page at a time, and customers of this name from other shops
// of the suite may fill the first ones.
async function customersIn(inboxId, name) {
  const found = [];
  for (let page = 1; ; page += 1) {
    const { payload } = (await first.get(`/contacts/search?q=${encodeURIComponent(name)}&page=${page}`)).body;
    if (!payload.length) return found.filter(one => one.contact_inboxes.some(({ inbox }) => inbox.id === inboxId));
    found.push(...payload);
  }
}
const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
const seconds = time => Date.parse(time) / 1000;
// What people wrote in a conversation, the oldest first: whole messages, or each
// as [kind, words].
const messagesIn = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY);
const written = async id => (await messagesIn(id)).map(one => [one.message_type, one.content]);
const holds = (id, expected) => eventually(() => written(id), list => JSON.stringify(list) === JSON.stringify(expected), WAIT);

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The teammate has the conversation open.
async function teammateIn(page, id) {
  await signIn(page, users.agent);
  await openConversation(page, id);
}

// The section beside the conversation that names what it is about, as a person
// opens it.
async function subjectOn(page) {
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  return page.getByTestId('inclamo-marketplace-section').getByTestId('inclamo-marketplace-subject');
}

// The form for a new shop, with Rozetka chosen in it.
async function openNewShop(page) {
  await page.getByTestId('inclamo-marketplaces-connect').click();
  await expect(form(page)).toBeVisible();
  await form(page).getByTestId('inclamo-marketplaces-platform').selectOption('rozetka');
}

// A reply that Rozetka has: the message as it is now. It reads "delivered" once
// Rozetka's check has let it through.
async function arrived(message) {
  const now = await settled(first, message);
  expect(['sent', 'delivered'], reasonOf(now)).toContain(now.status);
  expect(reasonOf(now)).toBeFalsy();
  return now;
}

// A reply that nothing left of: the message says why, on the page too, and the
// chat is as the buyer left it.
async function heldBack(page, shop, thread, message, reason) {
  const now = await settled(first, message);
  expect([now.status, reasonOf(now)]).toEqual(['failed', reason]);
  await failureOn(page, message, reason);
  await rozetka.read(shop.id, { times: 2 });
  expect(await rozetka.sent()).toEqual([]);
  expect(await rozetka.lines(thread)).toEqual([...LINES_OF_AN_ORDER, ['buyer', QUESTION]]);
}

// The two lines Rozetka writes into the chat of every order by itself.
const LINES_OF_AN_ORDER = [['system', expect.any(String)], ['platform', expect.any(String)]];

// --- The key belongs to a role --------------------------------------------------

test.describe('The key belongs to a role', () => {
  test('A key of a role without messages', async ({ page }) => {
    const shop = await rozetka.shop({ rights: 'none' });
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);
    await expect(form(page).getByTestId('inclamo-marketplaces-key-place')).toHaveText(SAYS.keyPlace);

    const { status, body } = await send(page, { name: shop.name, key: shop.key });

    expect([status, body.error]).toEqual([422, 'right_missing']);
    await expect(form(page).getByTestId('inclamo-marketplaces-error')).toHaveText(SAYS.roleNotEnough);
    // A role that sees the chats about orders alone is not enough either.
    const half = await rozetka.shop({ id: shop.id, rights: 'orders' });
    expect((await send(page, { key: half.key })).body.error).toBe('right_missing');
    await expect(form(page).getByTestId('inclamo-marketplaces-error')).toHaveText(SAYS.roleNotEnough);
    expect((await listOf(first)).connections).toEqual([]);
    expect(((await first.get('/inboxes')).body.payload || []).filter(inbox => inbox.name === inboxName(shop.name, 'Rozetka'))).toEqual([]);

    // A key of another role, in the same form, is what was needed.
    const enough = await rozetka.shop({ id: shop.id });
    expect((await send(page, { key: enough.key })).body).toMatchObject({ platform: 'rozetka', status: 'connected', inbox_name: inboxName(shop.name, 'Rozetka') });
  });

  test('A second key of the same Rozetka shop', async ({ page }) => {
    const { shop, id, inboxId } = await newShop();
    const { thread } = await asks({ shop, inboxId });
    const another = await rozetka.shop({ id: shop.id });
    await signIn(page, users.secondAdmin);
    await openMarketplaces(page, { account: accounts.second });
    await openNewShop(page);

    const { status, body } = await send(page, { name: 'The same shop', key: another.key });

    expect(status, JSON.stringify(body)).toBe(201);
    await eventually(() => connectionOf(second, body.id), connection => connection.status === 'refused', WAIT);
    await openMarketplaces(page, { account: accounts.second });
    const row = rowOf(page, body.id);
    await expect(row).toHaveAttribute('data-status', 'refused');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.connectedElsewhere);
    // The question is of this minute, so any other shop would have it by now.
    expect(await conversationsIn(second, body.inbox_id)).toEqual([]);

    // The first goes on, and alone.
    await rozetka.buyerWrites(thread, 'I need it by Friday.');
    const { id: conversation } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await holds(conversation, [[INCOMING, QUESTION], [INCOMING, 'I need it by Friday.']]);
    expect((await connectionOf(first, id)).status).toBe('connected');
    expect(await conversationsIn(second, body.inbox_id)).toEqual([]);
  });

  test('The key of another connected shop is entered by mistake', async ({ page }) => {
    // The one connected first gets the wrong key: that it is the older one must
    // not cost the other its messages.
    const mine = await newShop();
    const other = await newShop();
    const marta = await asks(mine);
    const petro = await asks(other, 'Petro Example', 'Is it warm light?');
    const wrong = await rozetka.shop({ id: other.shop.id });
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openKeyOf(page, rowOf(page, mine.id));

    expect((await send(page, { key: wrong.key })).status).toBe(200);

    await eventually(() => connectionOf(first, mine.id), connection => connection.status === 'refused', WAIT);
    await rozetka.buyerWrites(marta.thread, 'I need it by Friday.');
    await rozetka.buyerWrites(petro.thread, 'And in blue?');
    await holds(petro.id, [[INCOMING, 'Is it warm light?'], [INCOMING, 'And in blue?']]);
    await openMarketplaces(page);
    const row = rowOf(page, mine.id);
    await expect(row).toHaveAttribute('data-status', 'refused');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.connectedElsewhere);
    await expect(rowOf(page, other.id)).toHaveAttribute('data-status', 'connected');
    expect(await written(marta.id)).toEqual([[INCOMING, QUESTION]]);

    await openKeyOf(page, row);
    expect((await send(page, { key: mine.shop.key })).status).toBe(200);

    await expect(row).toHaveAttribute('data-status', 'connected');
    await holds(marta.id, [[INCOMING, QUESTION], [INCOMING, 'I need it by Friday.']]);
    // A buyer the wrong key has shown there writes again to his own shop.
    await rozetka.buyerWrites(petro.thread, 'Thank you.');
    await holds(petro.id, [[INCOMING, 'Is it warm light?'], [INCOMING, 'And in blue?'], [INCOMING, 'Thank you.']]);
    for (const { shop } of [mine, other]) await rozetka.read(shop.id, { times: 2 });
    for (const { id, inboxId } of [mine, other]) {
      expect((await connectionOf(first, id)).status).toBe('connected');
      expect(await conversationsIn(first, inboxId)).toHaveLength(1);
    }
    expect(await written(marta.id)).toEqual([[INCOMING, QUESTION], [INCOMING, 'I need it by Friday.']]);
  });

  test('The key was not used for a day', async ({ page }) => {
    const { shop, id, inboxId } = await newShop();
    const { thread, id: conversation } = await asks({ shop, inboxId });

    await rozetka.changeShop(shop.id, { used_at: ago(DAY + 3600) });

    await eventually(() => connectionOf(first, id), connection => connection.status === 'refused', WAIT);
    await rozetka.buyerWrites(thread, 'I need it by Friday.');
    await rozetka.buyerWrites(thread, 'Are you there?');
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, id);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.keyRefused);
    expect(await written(conversation)).toEqual([[INCOMING, QUESTION]]);

    const { key } = await rozetka.shop({ id: shop.id });
    await openKeyOf(page, row);
    expect((await send(page, { key })).status).toBe(200);

    await expect(row).toHaveAttribute('data-status', 'connected');
    const all = [QUESTION, 'I need it by Friday.', 'Are you there?'].map(text => [INCOMING, text]);
    await holds(conversation, all);
    await rozetka.read(shop.id, { times: 2 });
    expect(await written(conversation)).toEqual(all);
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
  });
});

// --- Every kind of private chat comes in ------------------------------------------

test.describe('Every kind of private chat comes in', () => {
  test('A question about an order', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const writtenAt = ago(70);
    const from = Date.now();

    const { order } = await orderChat(shop, 'Marta Example', { text: QUESTION, written_at: writtenAt });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(Date.now() - from).toBeLessThan(120_000);
    const [message, ...more] = await messagesIn(id);
    expect(more).toEqual([]);
    expect(message).toMatchObject({ message_type: INCOMING, content: QUESTION, created_at: seconds(writtenAt) });
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(bubbleOf(page, message)).toContainText(QUESTION, WAIT);
    await expect(bubbleOf(page, message).locator('.inclamo-message-heading strong')).toHaveText('Marta Example');
    const subject = await subjectOn(page);
    await expect(subject).toHaveText(`Rozetka: order ${order.id}`, WAIT);
    // Rozetka names no address of an order.
    await expect(subject).not.toHaveAttribute('href');
    await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
  });

  test('A question about a product', async ({ page }) => {
    const { shop, inboxId } = await newShop();

    const { item } = await rozetka.thread(shop.id, { buyer: { name: 'Petro Example' }, item: { name: 'Desk lamp' }, messages: ['Is it warm light?'] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Petro Example');
    await holds(id, [[INCOMING, 'Is it warm light?']]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    const subject = await subjectOn(page);
    await expect(subject).toHaveText('Rozetka: product Desk lamp', WAIT);
    await expect(subject).toHaveAttribute('href', item.url);
  });

  test('A question to the shop', async ({ page }) => {
    const { shop, inboxId } = await newShop();

    await rozetka.thread(shop.id, { buyer: { name: 'Iryna Example' }, messages: ['Are you open on Sunday?'] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Iryna Example');
    await holds(id, [[INCOMING, 'Are you open on Sunday?']]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    const subject = await subjectOn(page);
    await expect(subject).toHaveText('Rozetka', WAIT);
    await expect(subject).not.toHaveAttribute('href');
    expect((await first.panel(id)).marketplace).toMatchObject({ platform: 'rozetka', subject: null });
  });

  test('One buyer in two chats', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread: order, buyer } = await orderChat(shop, 'Marta Example', QUESTION);
    const { thread: product } = await rozetka.thread(shop.id, { buyer, item: { name: 'Desk lamp' }, messages: ['Is it warm light?'] });

    const conversations = await eventually(() => conversationsIn(first, inboxId), list => list.length === 2, WAIT);

    expect(new Set(conversations.map(one => one.meta.sender.id)).size).toBe(1);
    expect(conversations.map(one => one.meta.sender.name)).toEqual(['Marta Example', 'Marta Example']);
    const byQuestion = {};
    for (const { id } of conversations) byQuestion[(await messagesIn(id))[0].content] = id;
    await signIn(page, users.agent);
    for (const [question, answer, thread] of [[QUESTION, 'It leaves today.', order], ['Is it warm light?', 'Yes, it is warm.', product]]) {
      await openConversation(page, byQuestion[question]);
      await arrived(await replyOn(page, { text: answer }));
      expect(await rozetka.sent({ thread })).toEqual([expect.objectContaining({ call: 'create', text: answer, outcome: 'accepted' })]);
    }
    await rozetka.read(shop.id, { times: 2 });
    expect(await rozetka.lines(order)).toEqual([...LINES_OF_AN_ORDER, ['buyer', QUESTION], ['shop', 'It leaves today.']]);
    expect(await rozetka.lines(product)).toEqual([['buyer', 'Is it warm light?'], ['shop', 'Yes, it is warm.']]);
    expect(await written(byQuestion[QUESTION])).toEqual([[INCOMING, QUESTION], [OUTGOING, 'It leaves today.']]);
    expect(await written(byQuestion['Is it warm light?'])).toEqual([[INCOMING, 'Is it warm light?'], [OUTGOING, 'Yes, it is warm.']]);
    expect(await rozetka.sent()).toHaveLength(2);
  });
});

// --- Reading leaves the chat unread on Rozetka --------------------------------------

test.describe('Reading leaves the chat unread on Rozetka', () => {
  test('A filed message stays unread in the cabinet', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    const read = async () => (await rozetka.dialog(thread)).filter(({ author }) => author === 'buyer').map(one => one.read);
    // Also while somebody of the team looks at it here.
    await teammateIn(page, id);
    const [message] = await messagesIn(id);
    await expect(bubbleOf(page, message)).toBeVisible(WAIT);

    await rozetka.read(place.shop.id, { times: 3 });

    expect(await read()).toEqual([false]);
    // Chats are searched for, and none is opened or changed. What everybody reads
    // of the shop is in lists of its own (rozetka-questions-and-reviews.spec.mjs).
    const calls = (await rozetka.requests({ shop: place.shop.id })).map(({ call }) => call);
    expect([...new Set(calls)].filter(call => !['item_comments', 'market_reviews'].includes(call))).toEqual(['search']);
    // The seller opening it in the cabinet is what marks it as read.
    await rozetka.open(thread);
    expect(await read()).toEqual([true]);
  });
});

// --- A Rozetka conversation starts with the buyer -------------------------------------

test.describe('A Rozetka conversation starts with the buyer', () => {
  test('The shop wrote first', async () => {
    const { shop, inboxId } = await newShop();
    // Rozetka's own lines come along too, as its pages say they may.
    await rozetka.settings({ system_messages: 'shown' });

    await orderChat(shop, 'Marta Example', { author: 'shop', text: 'Your order is packed.' });
    // A chat of the same reading, so that this one was read as well.
    await orderChat(shop, 'Petro Example', 'Do you have kettles?');

    await conversationWithBuyer(first, inboxId, 'Petro Example');
    await rozetka.read(shop.id, { times: 2 });
    expect((await conversationsIn(first, inboxId)).map(one => one.meta.sender.name)).toEqual(['Petro Example']);
    // Nor is there a customer for it, as there is for the other one.
    expect(await customersIn(inboxId, 'Petro Example')).toHaveLength(1);
    expect(await customersIn(inboxId, 'Marta Example')).toEqual([]);
    expect((await listOf(first)).connections.map(({ status, problem }) => [status, problem])).toEqual([['connected', null]]);
  });

  test('The buyer answers what the shop wrote', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const [shopWroteAt, buyerWroteAt] = [ago(90), ago(5)];
    const { thread } = await orderChat(shop, 'Marta Example', { author: 'shop', text: 'Your order is packed.', written_at: shopWroteAt });
    await rozetka.read(shop.id);
    expect(await conversationsIn(first, inboxId)).toEqual([]);

    await rozetka.buyerWrites(thread, 'Thank you! When does it leave?', { written_at: buyerWroteAt });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await holds(id, [[OUTGOING, 'Your order is packed.'], [INCOMING, 'Thank you! When does it leave?']]);
    const [fromShop, fromBuyer] = await messagesIn(id);
    expect([fromShop.created_at, fromBuyer.created_at]).toEqual([seconds(shopWroteAt), seconds(buyerWroteAt)]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    const heading = bubbleOf(page, fromShop).locator('.inclamo-message-heading');
    await expect(heading.locator('strong')).toHaveText(SAYS.writtenOnRozetka, WAIT);
    await expect(heading.locator('time')).toHaveAttribute('datetime', new Date(shopWroteAt).toISOString());
    // The list on the page shows them in this order.
    const bubbles = page.locator('[id^="message"]').filter({ hasText: /Your order is packed\.|When does it leave/ });
    await expect(bubbles).toContainText(['Your order is packed.', 'When does it leave'], WAIT);
    // Nothing of it goes back to the buyer.
    await rozetka.read(shop.id);
    expect(await rozetka.sent()).toEqual([]);
  });
});

// --- A refusal inside a successful answer is a refusal ----------------------------------

test.describe('A refusal inside a successful answer is a refusal', () => {
  test('Rozetka refuses a reply with a successful code', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    await rozetka.next({ call: 'create', answer: 'refuse', error: 'check_correctness_of_data' });

    const message = await replyOn(page, { text: 'It leaves today.' });

    const reason = SAYS.refused('Перевірте правильність введених даних');
    const now = await settled(first, message);
    expect([now.status, reasonOf(now)]).toEqual(['failed', reason]);
    await failureOn(page, message, reason);
    const [call] = (await rozetka.requests({ thread })).filter(one => one.call === 'create');
    expect(call.status).toBe(200);
    expect(await rozetka.lines(thread)).toEqual([...LINES_OF_AN_ORDER, ['buyer', QUESTION]]);

    // Retry sends it, and it is there once.
    await retryOn(page, message);
    await rozetka.shows(thread, (await rozetka.lines(thread)).slice(0, 2).concat([['buyer', QUESTION], ['shop', 'It leaves today.']]));
    await arrived(message);
  });

  test('Rozetka blocks a reply at once', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    await rozetka.settings({ moderation: 'blocks_at_once' });

    const message = await replyOn(page, { text: 'It leaves today.' });

    const now = await settled(first, message);
    expect([now.status, reasonOf(now)]).toEqual(['failed', SAYS.blockedAutomatically]);
    await failureOn(page, message, SAYS.blockedAutomatically);
    // Rozetka keeps it in the chat as blocked: reading it back changes nothing.
    await rozetka.read(place.shop.id, { times: 2 });
    expect((await rozetka.dialog(thread)).filter(one => one.author === 'shop').map(one => [one.text, one.status])).toEqual([['It leaves today.', 4]]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'It leaves today.']]);
    expect((await settled(first, message)).status).toBe('failed');

    // A new text goes through.
    await rozetka.settings({ moderation: 'passes' });
    await arrived(await replyOn(page, { text: 'We send it today.' }));
    expect(await rozetka.sent({ thread })).toHaveLength(2);
  });
});

// --- Rozetka's bans hold before a reply leaves ---------------------------------------------

test.describe("Rozetka's bans hold before a reply leaves", () => {
  test('A teammate writes a phone number', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'It leaves today. Call us: 067 123 45 67.' });

    await heldBack(page, shop, thread, message, SAYS.notAllowed('067 123 45 67'));
  });

  test('A teammate writes a forbidden character', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'The lamp + the shade leave today.' });

    await heldBack(page, shop, thread, message, SAYS.notAllowed('+'));
  });

  test('The AI agent writes a link and a phone number', async () => {
    const { shop, inboxId } = await newShop();
    const text = 'Your order leaves today. Follow it at https://example.com/parcels or call 067 123 45 67. Thank you for waiting.';
    await connectAgent(first, [inboxId], { answers: [{ text }] });

    const { thread, id } = await asks({ shop, inboxId });

    const [message] = await agentMessages(first, id);
    await arrived(message);
    const [author, words] = (await rozetka.lines(thread)).at(-1);
    expect(author).toBe('shop');
    expect(words).toMatch(/^Your order leaves today\. Follow it at or call\. Thank you for waiting\.$/);
    // The stand-in blocks a text with either: this one has passed.
    expect((await rozetka.dialog(thread)).at(-1).status).toBe(5);
    expect(await rozetka.sent({ thread })).toHaveLength(1);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('pending');
  });

  test('A parcel number stays', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);
    const text = 'It has left. The number of the parcel is 20450123456789.';

    const message = await replyOn(page, { text });

    await arrived(message);
    expect((await rozetka.dialog(thread)).at(-1)).toMatchObject({ author: 'shop', text, status: 5 });
    // Its check has let the reply through, which the helpdesk sees when it looks.
    await eventually(() => settled(first, message), now => now.status === 'delivered', WAIT);
    await rozetka.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
    expect(await rozetka.sent()).toHaveLength(1);
  });
});

// --- Files come in and do not go out -----------------------------------------------------------

test.describe('Files come in and do not go out', () => {
  test('A buyer sends a picture on Rozetka', async ({ page }) => {
    const { shop, inboxId } = await newShop();

    await orderChat(shop, 'Marta Example', { text: 'This is the lamp I got.', files: [photo()] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const messages = await messagesIn(id);
    expect(messages[0]).toMatchObject({ message_type: INCOMING, content: 'This is the lamp I got.' });
    const holder = messages.find(one => one.attachments?.length);
    expect(holder.message_type).toBe(INCOMING);
    expect(holder.attachments).toEqual([expect.objectContaining({ file_type: 'image' })]);
    // The helpdesk has the file itself: it gives the bytes the buyer sent.
    const { data_url: address } = holder.attachments[0];
    expect(new URL(address).origin).toBe(new URL(helpdeskUrl).origin);
    const file = await context.get(address);
    expect(file.status()).toBe(200);
    expect(Buffer.compare(await file.body(), photoBytes('front'))).toBe(0);

    await signIn(page, users.admin);
    await openConversation(page, id);
    const image = bubbleOf(page, holder).locator('img.skip-context-menu');
    await expect(image).toBeVisible(WAIT);
    // Beside the buttons that lie over it.
    await image.click({ position: { x: 5, y: 5 } });
    const opened = page.locator('.modal-mask img[src*="box-front.png"]');
    await expect(opened).toBeVisible();
    await expect.poll(() => opened.evaluate(element => element.naturalWidth)).toBeGreaterThan(0);
  });

  test('A teammate attaches a file for Rozetka', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'Here it is.', files: [pictureFile()] });

    await heldBack(page, shop, thread, message, SAYS.noFiles);
  });
});
