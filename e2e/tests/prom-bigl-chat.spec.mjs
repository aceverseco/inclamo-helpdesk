// Scenarios of behavior contract `prom-bigl-chat`, grouped by requirement. Each
// test is named after its scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Prom and
// Bigl are the stand-in of e2e/stand-in-marketplaces, whose answers never name
// the site of a dialog, so a request that means the wrong one shows in the wrong
// dialog. The AI agent is that of e2e/stand-in-agent. Both sites are read by the
// same jobs as anywhere, only more often (e2e/marketplaces/compose.yaml). A test
// waits for what it expects, or for readings that have ended; that something does
// not come is shown by the readings after which it is still not there.
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { messagesOf, standIn } from '../lib/agent.mjs';
import {
  BIGL, WAIT, accounts, agentReads, ago, bubbleOf, connectAgent, connected, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent, disconnectAll,
  failureOn, forgetCalls, inLanguage, inRow, listOf, openMarketplaces, pictureFile, pictures, prom, reasonOf, replyOn, retryOn, rowOf, send, settled, shopWithBuyers,
} from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
// Chatwoot's kinds of messages.
const INCOMING = 0;
const OUTGOING = 1;
const ACTIVITY = 2;

// What the pages and the helpdesk's own lines say, as shims/app/javascript/dashboard/inclamo/locale
// and custom/config/locales have it: the image the tests run in holds no source
// of the helpdesk. A time is written as the browser's language does.
const TIME = String.raw`\w{3} \d{1,2}, \d{4}, \d{2}:\d{2}\s[AP]M`;
const SAYS = {
  sites: (promua, bigl) => [`Prom.ua: ${promua}`, `Bigl: ${bigl}`],
  alsoBigl: 'The same key brings dialogs from Bigl, if the shop sells there.',
  notGiven: 'Prom gives no Bigl dialogs for this shop. If it does not sell on Bigl, nothing needs to be done.',
  notGivenUk: 'Prom не віддає розмов Bigl для цього магазину. Якщо він не продає на Bigl, нічого робити не треба.',
  biglSilent: new RegExp(`^Bigl has not answered since ${TIME}\\. We keep trying\\.$`),
  editedOnProm: new RegExp(`^Edited on Prom\\.ua, ${TIME}$`),
  editedOnPromUk: /^Змінено на Prom\.ua, \d{1,2} \S+ \d{4} р\., \d{2}:\d{2}$/,
  noticeWithoutText: '[Service message. See it on Prom.ua.]',
  chatOff: "Chat is switched off in this shop's settings on Prom, so the reply was not sent. Switch it on there and send again.",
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
  await prom.reset();
  for (const api of [first, second]) await disconnectAll(api);
  await disconnectAgent(first);
  await forgetCalls();
});

test.afterAll(async () => {
  await prom.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const QUESTION = 'Is the lamp in stock?';

// A connected shop, whose two earlier dialogs open no conversation:
// { shop, id, inboxId }.
async function newShop(options) {
  const shop = await shopWithBuyers(options);
  return { shop, ...(await connect(shop)) };
}
async function connect(shop) {
  const { id, inbox_id: inboxId } = await connected(first, shop);
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { id, inboxId };
}

// A buyer writes to the shop, on Prom unless `site` says Bigl: { thread, buyer, messages }.
const writes = (shop, name, messages, options = {}) => prom.thread(shop.id, { ...options, buyer: { name, ...options.buyer }, messages: [messages].flat() });

// Both sites were read `times` times from now on.
const readBoth = (shop, times = 1) => Promise.all([prom.read(shop.id, { times }), prom.read(shop.id, { times, site: BIGL })]);

const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
const messagesIn = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY);
// What people wrote in a conversation, the oldest first, each as [kind, words].
const written = async id => (await messagesIn(id)).map(one => [one.message_type, one.content]);
const holds = (id, expected) => eventually(() => written(id), list => JSON.stringify(list) === JSON.stringify(expected), WAIT);
// The same with the lines of the platform's own, in their order. Chatwoot has
// lines there too, such as who was given the conversation.
const withNotices = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY || /^(Prom\.ua: |\[)/.test(one.content)).map(one => [one.message_type, one.content]);
const buyersIn = async inboxId => (await conversationsIn(first, inboxId)).map(one => one.meta.sender.name).sort();
const text = message => message.map(([, words]) => words);

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The section beside the conversation, in the Orders card as a person opens it.
async function sectionBeside(page) {
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  return page.getByTestId('inclamo-marketplace-section');
}

// The row of a shop on the page of the shops, read anew.
async function shopOnPage(page, id) {
  await openMarketplaces(page);
  return rowOf(page, id);
}
const sitesIn = row => row.getByTestId('inclamo-marketplaces-site');
const sitesOf = async id => (await connectionOf(first, id)).sites.map(({ key, state }) => [key, state]);

// --- Bigl dialogs come with the Prom key --------------------------------------

test.describe('Bigl dialogs come with the Prom key', () => {
  test('A buyer writes on Bigl', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${accounts.first}/inbox/${inboxId}`);
    const from = Date.now();

    await writes(shop, 'Marta Example', QUESTION, { site: BIGL });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(Date.now() - from).toBeLessThan(120_000);
    await holds(id, [[INCOMING, QUESTION]]);
    // The list the teammate has open shows it by itself.
    await page.locator('.reference-row-host').filter({ hasText: 'Marta Example' }).click(WAIT);
    const [message] = await messagesIn(id);
    await expect(bubbleOf(page, message)).toContainText(QUESTION, WAIT);
    await expect(await sectionBeside(page)).toHaveText('Bigl', WAIT);
    // A dialog of the other site in the same inbox has the other name.
    await writes(shop, 'Petro Example', { text: 'When does my order leave?', context: { type: 'order', id: 4001 } });
    const his = await conversationWithBuyer(first, inboxId, 'Petro Example');
    await openConversation(page, his.id);
    await expect(await sectionBeside(page)).toHaveText('Prom.ua: order 4001', WAIT);
    await signIn(page, users.admin);
    const row = await shopOnPage(page, connectionId);
    await expect(sitesIn(row)).toHaveText(SAYS.sites('Messages come in', 'Messages come in'));
    await expect(inRow(row, 'problem')).toHaveCount(0);
  });

  test('The same buyer number on both sites', async () => {
    const { shop, inboxId } = await newShop();
    const onProm = await writes(shop, 'Marta Example', QUESTION);
    const onBigl = await writes(shop, 'Petro Example', 'Do you have kettles?', { site: BIGL, buyer: { id: onProm.buyer.id } });
    expect(onBigl.thread).toBe(onProm.thread);

    const hers = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const his = await conversationWithBuyer(first, inboxId, 'Petro Example');
    expect(hers.id).not.toBe(his.id);
    expect(hers.meta.sender.id).not.toBe(his.meta.sender.id);
    await prom.messages([
      { thread: onBigl.thread, shop: shop.id, site: BIGL, text: 'A white one.' },
      { thread: onProm.thread, shop: shop.id, site: 'promua', text: 'I need two of them.' },
    ]);

    await holds(hers.id, [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']]);
    await holds(his.id, [[INCOMING, 'Do you have kettles?'], [INCOMING, 'A white one.']]);
    await readBoth(shop, 2);
    expect([await written(hers.id), await written(his.id)].map(text)).toEqual([[QUESTION, 'I need two of them.'], ['Do you have kettles?', 'A white one.']]);
    expect(await buyersIn(inboxId)).toEqual(['Marta Example', 'Petro Example']);
    // Every question about messages said which site it means.
    const asked = (await prom.requests({ shop: shop.id, call: 'messages_history' })).map(({ query }) => query.project);
    expect([...new Set(asked)].sort()).toEqual([BIGL, 'promua']);
  });

  test('The AI agent reads a Bigl conversation', async () => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    await writes(shop, 'Marta Example', { text: QUESTION, context: { type: 'order', id: 4001 } }, { site: BIGL });

    const { id, status } = await conversationWithBuyer(first, inboxId, 'Marta Example');

    expect(status).toBe('pending');
    const turns = await eventually(() => standIn.turns(id), list => list.length > 0);
    expect(turns.map(({ content }) => content)).toEqual([QUESTION]);
    const read = await agentReads(first, id);
    expect(read).toMatchObject({ channel: 'bigl', counterpart: 'buyer', subject: { type: 'order', id: '4001' }, channel_rules: { text_limit: 2000 } });
    expect(read.messages.map(({ role, text: words }) => [role, words])).toEqual([['shopper', QUESTION]]);
  });
});

// --- A reply goes back to the site the buyer wrote from -----------------------

test.describe('A reply goes back to the site the buyer wrote from', () => {
  test('A teammate answers on Bigl', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const onProm = await writes(shop, 'Petro Example', 'Do you have kettles?');
    const { thread } = await writes(shop, 'Marta Example', QUESTION, { site: BIGL, buyer: { id: onProm.buyer.id } });
    expect(thread).toBe(onProm.thread);
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const other = await conversationWithBuyer(first, inboxId, 'Petro Example');
    await signIn(page, users.agent);
    await openConversation(page, id);
    const picture = pictureFile();

    const message = await settled(first, await replyOn(page, { text: 'Yes, this one.', files: [picture] }));

    expect(message.status, reasonOf(message)).toBe('sent');
    const place = { shop: shop.id, site: BIGL };
    const both = [['buyer', QUESTION], ['shop', 'Yes, this one.'], ['shop', [picture.name]]];
    expect(await prom.lines(thread, place)).toEqual(both);
    await readBoth(shop, 2);
    expect(await prom.lines(thread, place)).toEqual(both);
    expect(await prom.lines(thread, { shop: shop.id, site: 'promua' })).toEqual([['buyer', 'Do you have kettles?']]);
    expect((await prom.sent({ thread })).map(({ site, outcome }) => [site, outcome])).toEqual([[BIGL, 'accepted'], [BIGL, 'accepted']]);
    // Read back, it is still one message here.
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Yes, this one.']]);
    expect(await written(other.id)).toEqual([[INCOMING, 'Do you have kettles?']]);
  });
});

// --- Trouble on Bigl stays on Bigl --------------------------------------------

test.describe('Trouble on Bigl stays on Bigl', () => {
  test('Bigl stops answering', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    const { thread } = await writes(shop, 'Marta Example', QUESTION, { site: BIGL });
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await readBoth(shop);
    await prom.next({ call: '*', site: BIGL, answer: 'refuse', status: 503, times: 'always' });
    const from = Date.now();

    await prom.buyerWrites(thread, 'I need two of them.');
    await writes(shop, 'Petro Example', 'Do you have kettles?');

    const his = await conversationWithBuyer(first, inboxId, 'Petro Example');
    expect(Date.now() - from).toBeLessThan(60_000);
    await holds(his.id, [[INCOMING, 'Do you have kettles?']]);
    await eventually(() => sitesOf(connectionId), sites => JSON.stringify(sites) === JSON.stringify([['prom', 'working'], ['bigl', 'no_answer']]), WAIT);
    await signIn(page, users.admin);
    let row = await shopOnPage(page, connectionId);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.biglSilent);
    await expect(sitesIn(row)).toHaveText(SAYS.sites('Messages come in', 'Does not answer'));
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);

    await prom.next();
    const all = [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']];
    await holds(id, all);
    await readBoth(shop, 2);
    expect(await written(id)).toEqual(all);
    expect(await buyersIn(inboxId)).toEqual(['Marta Example', 'Petro Example']);
    row = await shopOnPage(page, connectionId);
    await expect(sitesIn(row)).toHaveText(SAYS.sites('Messages come in', 'Messages come in'));
    await expect(inRow(row, 'problem')).toHaveCount(0);
  });

  test('A shop that does not sell on Bigl', async ({ page }, info) => {
    const shop = await shopWithBuyers({ name: 'Example Lamps' });
    await prom.next({ call: '*', site: BIGL, answer: 'refuse', status: 400, message: 'No such project', times: 'always' });
    await signIn(page, users.admin);
    const view = await openMarketplaces(page);
    await view.getByTestId('inclamo-marketplaces-connect').click();
    await page.getByTestId('inclamo-marketplaces-platform').selectOption('prom');
    await expect(page.getByTestId('inclamo-marketplaces-key-also')).toHaveText(SAYS.alsoBigl);

    const { status, body } = await send(page, { name: 'Example Lamps', key: shop.key });

    expect([status, body.status]).toEqual([201, 'connected']);
    await writes(shop, 'Marta Example', QUESTION);
    const { id } = await conversationWithBuyer(first, body.inbox_id, 'Marta Example');
    await holds(id, [[INCOMING, QUESTION]]);
    await eventually(() => sitesOf(body.id), sites => JSON.stringify(sites) === JSON.stringify([['prom', 'working'], ['bigl', 'not_given']]), WAIT);
    const row = await shopOnPage(page, body.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'not-given')).toHaveText(SAYS.notGiven);
    await expect(sitesIn(row)).toHaveText(SAYS.sites('Messages come in', 'No dialogs'));
    await expect(inRow(row, 'problem')).toHaveCount(0);
    expect((await listOf(first)).connections.find(one => one.id === body.id)).toMatchObject({ problem: null, problem_site: null });
    await pictures(page, info, 'bigl-not-given');
    await inLanguage(first, 'uk', async () => {
      const inUkrainian = await shopOnPage(page, body.id);
      await expect(inRow(inUkrainian, 'not-given')).toHaveText(SAYS.notGivenUk, WAIT);
      await expect(sitesIn(inUkrainian)).toHaveText(SAYS.sites('Повідомлення надходять', 'Розмов немає'));
    });

    // It begins to sell there: what was written since the connection comes in by itself.
    await writes(shop, 'Petro Example', 'Do you have kettles?', { site: BIGL });
    await prom.next();
    await conversationWithBuyer(first, body.inbox_id, 'Petro Example');
    await expect(inRow(await shopOnPage(page, body.id), 'not-given')).toHaveCount(0);
  });
});

// --- Dialogs with other shops are not customers -------------------------------

test.describe('Dialogs with other shops are not customers', () => {
  // The number of a shop nobody here has.
  const OTHER_SHOP = 900_001;

  test('Our person writes to another shop', async () => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);

    const { thread } = await writes(shop, 'Vasyl Example', { author: 'shop', text: 'Do you sell boxes?' }, { company: OTHER_SHOP });
    await prom.buyerWrites(thread, 'Yes, we do.');
    await writes(shop, 'Marta Example', QUESTION);
    await writes(shop, 'Petro Example', 'Do you have kettles?', { site: BIGL });

    const ids = [];
    for (const name of ['Marta Example', 'Petro Example']) ids.push((await conversationWithBuyer(first, inboxId, name)).id);
    await readBoth(shop, 2);
    await prom.buyerWrites(thread, 'How many do you need?');
    await readBoth(shop, 2);
    expect(await buyersIn(inboxId)).toEqual(['Marta Example', 'Petro Example']);
    // The dialog was not even asked for, and the agent heard of nobody else.
    expect(await prom.looks(thread)).toEqual([]);
    for (const id of ids) await eventually(() => standIn.turns(id), list => list.length === 1);
    const heard = (await standIn.log()).filter(entry => entry.kind === 'turn').map(entry => entry.conversation_id);
    expect(heard.filter(id => !ids.includes(id) && id > Math.min(...ids))).toEqual([]);
  });

  test("Another shop's number was taken first", async () => {
    const shop = await prom.shop();
    for (const name of ['Vasyl Example', 'Halyna Example']) await writes(shop, name, { text: 'Do you sell boxes?', written_at: ago(60) }, { company: OTHER_SHOP });
    const { inboxId } = await connect(shop);
    await readBoth(shop, 2);

    // One after another, each read before the next one writes.
    const said = { 'Marta Example': QUESTION, 'Petro Example': 'Do you have kettles?', 'Olena Example': 'Do you deliver on Saturday?' };
    const threads = [];
    for (const [name, words] of Object.entries(said)) {
      threads.push((await writes(shop, name, words)).thread);
      await prom.read(shop.id);
    }

    for (const [name, words] of Object.entries(said)) await holds((await conversationWithBuyer(first, inboxId, name)).id, [[INCOMING, words]]);
    // The shop has more buyers now than people who wrote to the other one.
    await prom.buyerWrites(threads[0], 'I need two of them.');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await holds(id, [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']]);
    await readBoth(shop, 2);
    for (const [name, words] of Object.entries(said).slice(1)) expect(await written((await conversationWithBuyer(first, inboxId, name)).id)).toEqual([[INCOMING, words]]);
  });

  test('The first dialog of a new shop', async ({ page }) => {
    const shop = await prom.shop();
    const { inboxId } = await connect(shop);
    await readBoth(shop);
    expect(await conversationsIn(first, inboxId)).toEqual([]);

    await writes(shop, 'Marta Example', QUESTION);

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await holds(id, [[INCOMING, QUESTION]]);
    await signIn(page, users.agent);
    await openConversation(page, id);
    const [message] = await messagesIn(id);
    await expect(bubbleOf(page, message)).toContainText(QUESTION, WAIT);
  });
});

// --- A corrected message shows its new text -----------------------------------

test.describe('A corrected message shows its new text', () => {
  const markOf = (page, message) => bubbleOf(page, message).getByTestId('inclamo-message-edited');

  test('A buyer corrects a message', async ({ page }, info) => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId], { answers: [{ text: 'We have size 42.' }] });
    const { messages: [number] } = await writes(shop, 'Marta Example', 'Do you have these boots in size 42?');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const before = await eventually(() => messagesIn(id), list => list.length === 2, WAIT);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(bubbleOf(page, before[0])).toContainText('size 42', WAIT);
    await expect(markOf(page, before[0])).toHaveCount(0);

    await prom.correct(number, 'Do you have these boots in size 43?');

    // On the page that is open, in the same place.
    await expect(bubbleOf(page, before[0])).toContainText('size 43', WAIT);
    await expect(bubbleOf(page, before[0])).not.toContainText('size 42');
    await expect(markOf(page, before[0])).toHaveText(SAYS.editedOnProm);
    await expect(markOf(page, before[1])).toHaveCount(0);
    await readBoth(shop, 3);
    const after = await messagesIn(id);
    expect(after.map(one => [one.id, one.content, one.created_at])).toEqual([[before[0].id, 'Do you have these boots in size 43?', before[0].created_at], [before[1].id, 'We have size 42.', before[1].created_at]]);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('pending');
    // The agent finds the new text at its next turn.
    expect((await agentReads(first, id)).messages.map(({ text: words }) => words)).toEqual(['Do you have these boots in size 43?', 'We have size 42.']);
    await pictures(page, info, 'corrected-message', `#message${before[0].id}`);
    await inLanguage(first, 'uk', async () => {
      await openConversation(page, id);
      await expect(markOf(page, before[0])).toHaveText(SAYS.editedOnPromUk, WAIT);
    });
  });

  test('A correction hours later', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, messages: [number] } = await writes(shop, 'Marta Example', { text: 'Do you have these boots in size 42?', written_at: ago(3 * 3600) });
    // The conversation has it since she wrote again.
    await prom.buyerWrites(thread, 'Are you there?');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const both = [[INCOMING, 'Do you have these boots in size 42?'], [INCOMING, 'Are you there?']];
    await holds(id, both);
    for (const name of ['Petro Example', 'Olena Example']) await writes(shop, name, QUESTION);
    await conversationWithBuyer(first, inboxId, 'Olena Example');
    expect((await first.post(`/conversations/${id}/toggle_status`, { status: 'resolved' })).status).toBe(200);
    const looks = await prom.looks(thread);
    const from = Date.now();

    await prom.correct(number, 'Do you have these boots in size 43?');

    await eventually(() => written(id), list => list[0][1].endsWith('size 43?'), { timeout: 120_000 });
    expect(Date.now() - from).toBeLessThan(15 * 60_000);
    expect(await written(id)).toEqual([[INCOMING, 'Do you have these boots in size 43?'], both[1]]);
    // It came with the readings of the whole shop, and opened nothing.
    expect(await prom.looks(thread)).toEqual(looks);
    expect(await statusOf(id)).toBe('resolved');
    await signIn(page, users.agent);
    await openConversation(page, id);
    const [message] = await messagesIn(id);
    await expect(markOf(page, message)).toHaveText(SAYS.editedOnProm, WAIT);
  });
});

// --- Service messages are the platform's --------------------------------------

test.describe("Service messages are the platform's", () => {
  test('A notice in a dialog the AI agent has', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    const { thread } = await writes(shop, 'Marta Example', QUESTION);
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example', ({ status }) => status === 'pending');
    await eventually(() => standIn.turns(id), list => list.length === 1);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(page.getByRole('button', { name: 'Take over' })).toBeVisible(WAIT);

    await prom.message(thread, { author: 'platform', text: 'The buyer has paid for order 4001.' });
    await prom.message(thread, { author: 'system' });

    const all = [[INCOMING, QUESTION], [ACTIVITY, 'Prom.ua: The buyer has paid for order 4001.'], [ACTIVITY, SAYS.noticeWithoutText]];
    await eventually(() => withNotices(id), list => JSON.stringify(list) === JSON.stringify(all), WAIT);
    await expect(page.getByText('Prom.ua: The buyer has paid for order 4001.')).toBeVisible(WAIT);
    await expect(page.getByText(SAYS.noticeWithoutText)).toBeVisible();
    await readBoth(shop, 2);
    expect(await withNotices(id)).toEqual(all);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('pending');
    await expect(page.getByRole('button', { name: 'Take over' })).toBeVisible();
    // What the buyer writes next is the agent's still.
    await prom.buyerWrites(thread, 'Did you get the money?');
    await eventually(() => standIn.turns(id), list => list.length === 2, WAIT);
  });

  test('A dialog of notices only', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread } = await writes(shop, 'Marta Example', { author: 'system', text: 'The dialog about order 4001 was created.' });
    await readBoth(shop, 3);
    expect(await conversationsIn(first, inboxId)).toEqual([]);

    await prom.buyerWrites(thread, 'When does my order leave?');

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const all = [[ACTIVITY, 'Prom.ua: The dialog about order 4001 was created.'], [INCOMING, 'When does my order leave?']];
    await eventually(() => withNotices(id), list => JSON.stringify(list) === JSON.stringify(all), WAIT);
    await readBoth(shop, 2);
    expect(await withNotices(id)).toEqual(all);
    await signIn(page, users.agent);
    await openConversation(page, id);
    await expect(page.getByText('Prom.ua: The dialog about order 4001 was created.')).toBeVisible(WAIT);
  });
});

// --- A switched-off chat is named ---------------------------------------------

test.describe('A switched-off chat is named', () => {
  test('Chat is switched off in the shop', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread } = await writes(shop, 'Marta Example', QUESTION);
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await signIn(page, users.agent);
    await openConversation(page, id);
    await prom.changeShop(shop.id, { chat: false });

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    const failed = await settled(first, message);
    expect([failed.status, reasonOf(failed)]).toEqual(['failed', SAYS.chatOff]);
    await failureOn(page, message, SAYS.chatOff);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION]]);

    await prom.changeShop(shop.id, { chat: true });
    await retryOn(page, message);

    const sent = await settled(first, message);
    expect([sent.status, reasonOf(sent) ?? null]).toEqual(['sent', null]);
    await prom.shows(thread, [['buyer', QUESTION], ['shop', 'Yes, two are left.']]);
    await readBoth(shop, 2);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', 'Yes, two are left.']]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Yes, two are left.']]);
  });
});
