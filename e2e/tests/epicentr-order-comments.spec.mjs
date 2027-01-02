// Scenarios of behavior contract `epicentr-order-comments`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Epicentr is
// the stand-in of e2e/stand-in-marketplaces, where an operator of the call centre
// comments on orders, the shop answers in its cabinet, and a reply of the helpdesk
// becomes a comment. The AI agent is that of e2e/stand-in-agent. The helpdesk
// reads the stand-in by itself, by the same jobs as anywhere, only more often
// (e2e/marketplaces/compose.yaml). A test waits for what it expects, or for
// readings that have ended; that something does not come is shown by the readings
// after which it is still not there.
//
// Epicentr's documents do not say whether a comment changes the time an order was
// updated, so what is found in the list of orders is tried both ways.
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { standIn } from '../lib/agent.mjs';
import {
  CONNECTIONS, DAY, WAIT, accounts, agentMessages, agentReads, ago, bubbleOf, connectAgent, connected, connectionOf, conversationsIn, disconnectAgent, disconnectAll, epicentr,
  failureOn, field, forgetCalls, form, inLanguage, inRow, inboxName, openMarketplaces, pictureFile, reasonOf, replyOn, rowOf, send, settled,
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
  operatorWrites: "An operator of Epicentr's call centre writes here, not the buyer. The buyer does not see your replies: the operator passes on what is needed.",
  operatorWritesInUkrainian: 'Тут пише оператор кол-центру Епіцентру, а не покупець. Покупець не бачить ваших відповідей: потрібне йому передає оператор.',
  keyPlace:
    'In the Epicentr cabinet: Settings, Company settings, API. Switch tokens on in "Additional settings" first. Only the company\'s administrator can make one.',
  contact: 'Epicentr operator',
  opening: number => `Comments on order ${number}. An operator of Epicentr's call centre is on the other side. The buyer does not see this conversation.`,
  // Over a comment of the shop's: who wrote it, and where.
  writtenThere: name => `${name} · Written on Epicentr`,
  isTheShop: name => `${name} is from our shop`,
  isTheOperator: name => `${name} is the operator`,
  shownAsTheShop: name => `From now on comments by ${name} are shown as the shop's.`,
  onlyText: 'Epicentr takes only text here. Nothing was sent. Send the text without a file.',
};
// The people of the stand-in's Epicentr.
const OPERATOR = 'Olena Operator';
const ADMINISTRATOR = 'Admin Example';
const COLLEAGUE = 'Colleague Example';

test.describe.configure({ timeout: 240_000 });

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
  await epicentr.reset();
  // A list whose last page names itself as the next one is asked for once, and
  // the calls of a minute last for as many readings again.
  await epicentr.settings({ last_next: 'same' });
  for (const api of [first, second]) await disconnectAll(api);
  await disconnectAgent(first);
  await forgetCalls();
});

test.afterAll(async () => {
  await epicentr.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const QUESTION = 'The buyer asks when the parcel leaves.';

// A connected shop, in whose inbox the teammate of these tests works:
// { shop, id, inboxId }.
async function newShop(shop) {
  const made = shop ?? (await epicentr.shop());
  const { id, inbox_id: inboxId } = await connected(first, made, 'epicentr');
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { shop: made, id, inboxId };
}

// Everything in a conversation, the oldest first, also when it is long.
const allOf = async id => (await first.get(`/conversations/${id}/messages?after=0`)).body.payload;
const messagesIn = async id => (await allOf(id)).filter(one => one.message_type !== ACTIVITY);
// What people wrote in a conversation, each as [kind, words].
const written = async id => (await messagesIn(id)).map(one => [one.message_type, one.content]);
const holds = (id, expected, timing = WAIT) => eventually(() => written(id), list => JSON.stringify(list) === JSON.stringify(expected), timing);
const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;

// The conversation about an order, once it is there and `accept` likes it. All of
// them are with the same contact; the first line of each names its order.
async function conversationAbout(inboxId, number, accept = () => true, timing = WAIT) {
  const about = async () => {
    const found = [];
    for (const one of await conversationsIn(first, inboxId)) {
      const [line] = await allOf(one.id);
      if (line?.message_type === ACTIVITY && line.content === SAYS.opening(number)) found.push(one);
    }
    return found;
  };
  const found = await eventually(about, list => list.length > 0 && list.every(accept), timing);
  expect(found, `one conversation about order ${number}`).toHaveLength(1);
  return found[0];
}

// The operator comments on a new order: { thread, number, id }, the order on
// Epicentr and the conversation here.
async function asks({ shop, inboxId }, text = QUESTION, accept) {
  const { thread, number } = await epicentr.thread(shop.id, { messages: [text] });
  const { id } = await conversationAbout(inboxId, number, accept);
  return { thread, number, id };
}

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The teammate has the conversation open.
async function teammateIn(page, id) {
  await signIn(page, users.agent);
  await openConversation(page, id);
}

// The section beside the conversation that says what it is about and who writes
// there, as a person opens it.
async function sectionOn(page) {
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  const section = page.getByTestId('inclamo-marketplace-section');
  await expect(section).toBeVisible(WAIT);
  return section;
}
const authorsIn = section => section.getByTestId('inclamo-marketplace-authors');
const sidesIn = section => authorsIn(section).getByTestId('inclamo-marketplace-author-side');

// An administrator says of an author whose he is; what the helpdesk answered.
async function mark(page, section, words) {
  const answered = page.waitForResponse(response => response.request().method() === 'PUT' && new URL(response.url()).pathname.endsWith('/authors'), WAIT);
  await authorsIn(section).getByRole('button', { name: words, exact: true }).click();
  const response = await answered;
  expect(response.status()).toBe(200);
  return response.json();
}

const headingOf = (page, message) => bubbleOf(page, message).locator('.inclamo-message-heading strong');

// A reply that has left whole: the message as it is now.
async function arrived(message) {
  const now = await settled(first, message);
  expect(now.status, reasonOf(now)).toBe('sent');
  expect(reasonOf(now)).toBeFalsy();
  return now;
}
const shownAsSent = (page, message) => expect(bubbleOf(page, message).locator('.i-lucide-check')).toBeVisible(WAIT);
// What became of each comment the helpdesk made on an order, the oldest first.
const outcomes = async thread => (await epicentr.sent({ thread })).map(({ outcome }) => outcome);

// --- The other side is named ------------------------------------------------------

test.describe('The other side is named', () => {
  test('An administrator connects a shop on Epicentr', async ({ page }, info) => {
    const shop = await epicentr.shop();
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await page.getByTestId('inclamo-marketplaces-connect').click();
    await expect(form(page)).toBeVisible();

    await form(page).getByTestId('inclamo-marketplaces-platform').selectOption({ label: 'Epicentr' });

    await expect(form(page).getByTestId('inclamo-marketplaces-form-counterpart')).toHaveText(SAYS.operatorWrites);
    await expect(form(page).getByTestId('inclamo-marketplaces-key-place')).toHaveText(SAYS.keyPlace);
    // Its tokens do not end, so no day is asked for.
    await expect(field(page, 'credential_expires_on')).toHaveCount(0);
    await page.screenshot({ path: info.outputPath('epicentr-form.png'), animations: 'disabled' });

    const { status, body } = await send(page, { name: shop.name, key: shop.key });

    expect(status, JSON.stringify(body)).toBe(201);
    expect(body).toMatchObject({ platform: 'epicentr', status: 'connected', inbox_name: inboxName(shop.name, 'Epicentr') });
    const row = rowOf(page, body.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'name')).toHaveText(shop.name);
    await expect(inRow(row, 'platform-title')).toHaveText('Epicentr');
    await expect(inRow(row, 'counterpart')).toHaveText(SAYS.operatorWrites);
    const inboxes = (await first.get('/inboxes')).body.payload;
    expect(inboxes.filter(({ id }) => id === body.inbox_id).map(({ name }) => name)).toEqual([inboxName(shop.name, 'Epicentr')]);

    await inLanguage(first, 'uk', async () => {
      await openMarketplaces(page);
      await expect(inRow(rowOf(page, body.id), 'platform-title')).toHaveText('Епіцентр', WAIT);
      await expect(inRow(rowOf(page, body.id), 'counterpart')).toHaveText(SAYS.operatorWritesInUkrainian);
    });
    // It goes on being read, and the token is told to nobody.
    await epicentr.read(shop.id, { times: 2 });
    expect((await connectionOf(first, body.id)).status).toBe('connected');
    expect(JSON.stringify((await first.get(CONNECTIONS)).body)).not.toContain(shop.key);
  });

  test('An operator writes about an order', async ({ page }, info) => {
    const { shop, inboxId } = await newShop();
    const buyer = { first_name: 'Zoryana', last_name: 'Kettle', phone: '+15005550123', email: 'zoryana.kettle@example.test' };
    const note = 'Please call me before noon.';

    const { thread, number } = await epicentr.thread(shop.id, { buyer, note, messages: [QUESTION] });

    const { id, meta } = await conversationAbout(inboxId, number);
    expect(meta.sender).toMatchObject({ name: SAYS.contact, phone_number: null, email: null });
    const [line] = await allOf(id);
    const [comment, ...more] = await messagesIn(id);
    expect(more).toEqual([]);
    expect(comment).toMatchObject({ message_type: INCOMING, content: QUESTION });

    await signIn(page, users.admin);
    await openConversation(page, id);
    // Chatwoot shows the quotes of a message as curly ones.
    await expect(bubbleOf(page, line)).toContainText(new RegExp(SAYS.opening(number).replace("'", '.')), WAIT);
    await expect(bubbleOf(page, comment)).toContainText(QUESTION);
    await expect(headingOf(page, comment)).toHaveText(OPERATOR);
    const section = await sectionOn(page);
    await expect(section.getByTestId('inclamo-marketplace-subject')).toHaveText(`Epicentr: order ${number}`, WAIT);
    await expect(section.getByTestId('inclamo-marketplace-counterpart')).toHaveText(SAYS.operatorWrites);
    await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
    await page.screenshot({ path: info.outputPath('epicentr-conversation.png'), animations: 'disabled' });

    // Of the buyer there is nothing, neither on the page nor in what it is made of.
    const said = [await page.locator('body').innerText()];
    for (const path of [`/conversations/${id}`, `/conversations/${id}/messages`, `/contacts/${meta.sender.id}`, `/inclamo/shopify/conversations/${id}/panel`]) {
      said.push(JSON.stringify((await first.get(path)).body));
    }
    for (const word of [...Object.values(buyer), note]) for (const text of said) expect(text).not.toContain(word);
    for (const word of [buyer.last_name, buyer.phone]) {
      expect((await first.get(`/contacts/search?q=${encodeURIComponent(word)}`)).body.payload).toEqual([]);
    }
    // The order's number leads to the conversation, when somebody has to erase what is in it.
    const { messages } = (await first.get(`/search/messages?q=${number}`)).body.payload;
    expect(messages.map(message => [message.id, message.conversation_id])).toEqual([[line.id, id]]);
    // Reading leaves the order as it was.
    expect(await epicentr.sent()).toEqual([]);
    expect(await epicentr.lines(thread)).toEqual([['operator', QUESTION]]);
  });
});

// --- One order is one conversation, and each comment is filed once ------------------

test.describe('One order is one conversation, and each comment is filed once', () => {
  test('Comments on two orders', async () => {
    for (const updated of ['stays', 'moves']) {
      await epicentr.settings({ updated_at: updated });
      const { shop, inboxId } = await newShop();
      const orders = [];
      for (const note of ['', '', 'Please call me before noon.']) orders.push(await epicentr.thread(shop.id, { note }));
      const [one, other] = orders;
      await epicentr.read(shop.id);

      await epicentr.message(one.thread, { text: QUESTION });
      await epicentr.message(other.thread, { text: 'The buyer wants a gift box.' });
      const { id } = await conversationAbout(inboxId, one.number);
      await epicentr.message(one.thread, { text: 'It has to be there by Friday.' });

      const { id: otherId } = await conversationAbout(inboxId, other.number);
      await holds(id, [[INCOMING, QUESTION], [INCOMING, 'It has to be there by Friday.']]);
      await holds(otherId, [[INCOMING, 'The buyer wants a gift box.']]);
      await epicentr.read(shop.id, { times: 2 });
      const conversations = await conversationsIn(first, inboxId);
      expect(conversations.map(conversation => conversation.id).sort()).toEqual([id, otherId].sort());
      // Both are with the operator, who is one contact.
      expect(new Set(conversations.map(({ meta }) => meta.sender.id)).size).toBe(1);
      expect(await written(id)).toHaveLength(2);
      expect(await written(otherId)).toHaveLength(1);
      await disconnectAll(first);
    }
  });

  test('Two equal comments in one second', async () => {
    const { shop, inboxId } = await newShop();
    const { thread, number } = await epicentr.thread(shop.id);
    const at = ago(5);

    await epicentr.messages([{ thread, text: 'Is it packed?', written_at: at }, { thread, text: 'Is it packed?', written_at: at }]);

    const { id } = await conversationAbout(inboxId, number);
    const expected = [[INCOMING, 'Is it packed?'], [INCOMING, 'Is it packed?']];
    await holds(id, expected);
    // The comments of an order are read again, all of them, when there is one more.
    for (const text of ['The buyer is waiting.', 'Please answer today.', 'Thank you.']) {
      const { length } = await epicentr.looks(thread);
      await epicentr.message(thread, { text });
      expected.push([INCOMING, text]);
      await holds(id, expected);
      expect((await epicentr.looks(thread)).length).toBeGreaterThan(length);
    }
    await epicentr.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual(expected);
  });

  test('More comments than one answer holds', async () => {
    // Epicentr names no order of the comments, so also with the latest first.
    for (const order of ['oldest', 'newest']) {
      await epicentr.settings({ page: 25, comment_order: order });
      const { shop, inboxId } = await newShop();
      const { thread, number } = await epicentr.thread(shop.id);
      await epicentr.read(shop.id);
      const texts = Array.from({ length: 30 }, (_, index) => `Comment ${index + 1} of 30`);

      await epicentr.messages(texts.map((text, index) => ({ thread, text, written_at: ago(60 - 2 * index) })));

      const { id } = await conversationAbout(inboxId, number);
      const expected = texts.map(text => [INCOMING, text]);
      await holds(id, expected);
      expect((await epicentr.requests({ thread, call: 'comments' })).some(({ more }) => more)).toBe(true);
      await epicentr.read(shop.id, { times: 2 });
      expect(await written(id)).toEqual(expected);
      await disconnectAll(first);
    }
  });
});

// --- Comments are found on orders of the last 60 days --------------------------------

test.describe('Comments are found on orders of the last 60 days', () => {
  test('A comment on an order that is not among the newest', async () => {
    test.setTimeout(480_000);
    // Two calls a reading may use up the minute's, and the next one then waits.
    const long = { timeout: 120_000 };
    // How many calls for pages of orders each reading made, the oldest first.
    const pages = calls =>
      calls.filter(({ call }) => call === 'orders').reduce((all, { query }) => (query.cursor && all.length ? [...all.slice(0, -1), all.at(-1) + 1] : [...all, 1]), []);

    for (const updated of ['stays', 'moves']) {
      // A list that ends with an empty page is the longest one.
      await epicentr.settings({ updated_at: updated, last_next: 'empty' });
      const shop = await epicentr.shop();
      const orders = [];
      for (let index = 0; index < 250; index += 1) orders.push(await epicentr.thread(shop.id, { created_at: ago(59 * DAY - index * 20_000) }));
      // One of the newest has a comment from before the shop was connected.
      await epicentr.message(orders.at(-1).thread, { text: 'It was asked long ago.', written_at: ago(3 * DAY) });
      const { inboxId } = await newShop(shop);
      const [{ thread, number }] = orders;
      await epicentr.read(shop.id, long);
      // No reading is under way while the operator writes.
      await epicentr.unread(shop.id);
      await epicentr.message(thread, { text: QUESTION });
      const { length } = await epicentr.requests({ shop: shop.id });

      await epicentr.next();

      const { id } = await conversationAbout(inboxId, number, undefined, long);
      await holds(id, [[INCOMING, QUESTION]]);
      const answered = async () => (await epicentr.requests({ shop: shop.id })).slice(length).filter(({ status }) => status === 200);
      const calls = await answered();
      const found = calls.findIndex(({ call }) => call === 'comments');
      expect(pages(calls.slice(0, found)).length, 'readings until it was found').toBeLessThanOrEqual(3);
      await epicentr.read(shop.id, { ...long, times: 3 });
      const all = await answered();
      expect(Math.max(...pages(all)), 'pages of one reading').toBe(2);
      expect(all.filter(({ call }) => call === 'orders').every(({ query }) => query.limit === '100')).toBe(true);
      // Only the order with one comment more had its comments read.
      expect([...new Set(all.filter(({ call }) => call === 'comments').map(one => one.thread))]).toEqual([thread]);
      expect(await conversationsIn(first, inboxId)).toHaveLength(1);
      expect(await written(id)).toEqual([[INCOMING, QUESTION]]);
      await disconnectAll(first);
    }
  });
});

// --- Who wrote a comment is derived and can be corrected -------------------------------

test.describe('Who wrote a comment is derived and can be corrected', () => {
  test("A comment written under the token's own author", async ({ page }) => {
    // Whether the list shows our comment with the second it was answered with, or the next one.
    for (const shownWith of ['same', 'next']) {
      await epicentr.settings({ comment_second: shownWith });
      const { shop, inboxId } = await newShop();
      const { thread, id } = await asks({ shop, inboxId });
      await teammateIn(page, id);
      const reply = await replyOn(page, { text: 'It leaves today.' });
      await arrived(reply);

      await epicentr.shopWrites(thread, 'The number of the parcel is in the order.');

      const expected = [[INCOMING, QUESTION], [OUTGOING, 'It leaves today.'], [OUTGOING, 'The number of the parcel is in the order.']];
      await holds(id, expected);
      await epicentr.read(shop.id, { times: 2 });
      expect(await written(id)).toEqual(expected);
      expect(await epicentr.sent({ thread })).toHaveLength(1);
      const later = (await messagesIn(id)).at(-1);
      await expect(headingOf(page, later)).toHaveText(SAYS.writtenThere(ADMINISTRATOR), WAIT);
      // The section says of both whose they are, and an agent cannot change it.
      await page.reload();
      const section = await sectionOn(page);
      await expect(sidesIn(section)).toHaveText([SAYS.isTheOperator(OPERATOR), SAYS.isTheShop(ADMINISTRATOR)], WAIT);
      await expect(authorsIn(section).getByRole('button')).toHaveCount(0);
      await disconnectAll(first);
    }
  });

  test('A colleague is taken for the operator', async ({ page }, info) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    const { thread, id } = await asks({ shop, inboxId }, QUESTION, ({ status }) => status === 'pending');
    await epicentr.message(thread, { author: 'colleague', text: 'I am looking for the parcel.' });
    await holds(id, [[INCOMING, QUESTION], [INCOMING, 'I am looking for the parcel.']]);
    expect(await statusOf(id)).toBe('pending');
    const [, taken] = await messagesIn(id);
    // An agent sees whose they are said to be, and has nothing to change it with.
    await teammateIn(page, id);
    await expect(sidesIn(await sectionOn(page))).toHaveText([SAYS.isTheOperator(OPERATOR), SAYS.isTheOperator(COLLEAGUE)], WAIT);
    await expect(authorsIn(page).getByRole('button')).toHaveCount(0);
    expect((await agent.put(`${CONNECTIONS}/${connectionId}/authors`, { message_id: taken.id, shop: true })).status).toBe(403);
    await signIn(page, users.admin);
    await openConversation(page, id);
    const section = await sectionOn(page);

    expect(await mark(page, section, SAYS.isTheShop(COLLEAGUE))).toEqual({ name: COLLEAGUE, shop: true });

    await expect(section.getByTestId('inclamo-marketplace-authors-done')).toHaveText(SAYS.shownAsTheShop(COLLEAGUE));
    await expect(sidesIn(section)).toHaveText([SAYS.isTheOperator(OPERATOR), SAYS.isTheShop(COLLEAGUE)], WAIT);
    await page.screenshot({ path: info.outputPath('epicentr-authors.png'), animations: 'disabled' });
    // What is there already stays as it is, and so does whose the conversation is.
    await epicentr.read(shop.id, { times: 2 });
    expect(await statusOf(id)).toBe('pending');
    await epicentr.message(thread, { author: 'colleague', text: 'It leaves today.' });
    const expected = [[INCOMING, QUESTION], [INCOMING, 'I am looking for the parcel.'], [OUTGOING, 'It leaves today.']];
    await holds(id, expected);
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await expect(headingOf(page, taken)).toHaveText(COLLEAGUE, WAIT);
    await expect(headingOf(page, (await messagesIn(id)).at(-1))).toHaveText(SAYS.writtenThere(COLLEAGUE), WAIT);

    // It holds for the whole shop: on another order a comment of his is the shop's too.
    const other = await asks({ shop, inboxId }, 'The buyer wants a gift box.', ({ status }) => status === 'pending');
    await epicentr.message(other.thread, { author: 'colleague', text: 'We have one.' });
    await holds(other.id, [[INCOMING, 'The buyer wants a gift box.'], [OUTGOING, 'We have one.']]);
    await eventually(() => statusOf(other.id), status => status === 'open', WAIT);

    // And it can be taken back, for what comes from then on.
    expect(await mark(page, section, SAYS.isTheOperator(COLLEAGUE))).toEqual({ name: COLLEAGUE, shop: false });
    await expect(sidesIn(section)).toHaveText([SAYS.isTheOperator(OPERATOR), SAYS.isTheOperator(COLLEAGUE)], WAIT);
    await expect(section.getByTestId('inclamo-marketplace-authors-done')).toHaveCount(0);
    await epicentr.message(thread, { author: 'colleague', text: 'Is it there?' });
    await holds(id, [...expected, [INCOMING, 'Is it there?']]);
  });
});

// --- A reply becomes a comment of the order ----------------------------------------------

test.describe('A reply becomes a comment of the order', () => {
  test('A teammate answers the operator', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'It leaves today.' });

    await arrived(message);
    await shownAsSent(page, message);
    const lines = [['operator', QUESTION], ['shop', 'It leaves today.']];
    expect(await epicentr.lines(thread)).toEqual(lines);
    // Read back, it is still one message here and one comment there.
    await epicentr.read(shop.id, { times: 2 });
    expect(await epicentr.lines(thread)).toEqual(lines);
    expect(await outcomes(thread)).toEqual(['accepted']);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'It leaves today.']]);
    await expect(bubbleOf(page, message)).not.toContainText('Failed to send');
  });

  test('The AI agent answers the operator', async () => {
    const { shop, inboxId } = await newShop();
    const text = 'The parcel leaves today, by evening.';
    await connectAgent(first, [inboxId], { answers: [{ text }] });

    const { thread, number, id } = await asks({ shop, inboxId });

    const [message] = await agentMessages(first, id);
    await arrived(message);
    const read = await agentReads(first, id);
    expect(read).toMatchObject({ channel: 'epicentr', counterpart: 'platform_operator', subject: { type: 'order', id: number, title: null, url: null } });
    expect(read.messages.map(({ role, text: words }) => [role, words])).toEqual([['shopper', QUESTION], ['agent', text]]);
    // Its own reply, read back, is no answer of somebody else's.
    await epicentr.read(shop.id, { times: 3 });
    expect(await epicentr.lines(thread)).toEqual([['operator', QUESTION], ['shop', text]]);
    expect(await outcomes(thread)).toEqual(['accepted']);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('pending');
  });

  test('The same answer twice, one of them uncertain', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);
    const text = 'Yes, today.';
    const certain = await replyOn(page, { text });
    await arrived(certain);
    // The readings of the shop bring nothing: only a look at the order can settle it.
    await epicentr.unread(shop.id, { call: 'add_comment', answer: 'drop_answer' });

    const uncertain = await replyOn(page, { text });

    await arrived(uncertain);
    await shownAsSent(page, uncertain);
    const lines = [['operator', QUESTION], ['shop', text], ['shop', text]];
    expect(await epicentr.lines(thread)).toEqual(lines);
    const [answered, dropped, ...more] = await epicentr.sent({ thread });
    expect([answered.answered, dropped.answered, more]).toEqual([true, false, []]);
    // Nor do the shop's own readings change that.
    await epicentr.next();
    await epicentr.read(shop.id, { times: 3 });
    expect(await epicentr.lines(thread)).toEqual(lines);
    expect(await outcomes(thread)).toEqual(['accepted', 'accepted']);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text], [OUTGOING, text]]);
    for (const message of [certain, uncertain]) await arrived(message);
    await expect(page.locator('.conversation-panel')).not.toContainText('Failed to send');
  });

  test('A reply with a file', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'Here is the box.', files: [pictureFile()] });

    const now = await settled(first, message);
    expect([now.status, reasonOf(now)]).toEqual(['failed', SAYS.onlyText]);
    await failureOn(page, message, SAYS.onlyText);
    await epicentr.read(shop.id, { times: 2 });
    expect(await epicentr.sent()).toEqual([]);
    expect(await epicentr.lines(thread)).toEqual([['operator', QUESTION]]);

    // The text alone goes.
    await arrived(await replyOn(page, { text: 'The box is not damaged.' }));
    expect(await epicentr.lines(thread)).toEqual([['operator', QUESTION], ['shop', 'The box is not damaged.']]);
  });

  test('The inbox has a greeting', async () => {
    const { shop, inboxId } = await newShop();
    const greeting = 'Good day! We answer within an hour.';
    expect((await first.patch(`/inboxes/${inboxId}`, { greeting_enabled: true, greeting_message: greeting })).status).toBe(200);

    const { thread, id } = await asks({ shop, inboxId });
    await epicentr.message(thread, { text: 'Please answer today.' });
    await holds(id, [[INCOMING, QUESTION], [INCOMING, 'Please answer today.']]);

    await epicentr.read(shop.id, { times: 2 });
    expect(await epicentr.sent()).toEqual([]);
    expect(await epicentr.lines(thread)).toEqual([['operator', QUESTION], ['operator', 'Please answer today.']]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [INCOMING, 'Please answer today.']]);
    const all = await allOf(id);
    expect(all.filter(({ status }) => status === 'failed')).toEqual([]);
    expect(JSON.stringify(all)).not.toContain(greeting);
  });
});
