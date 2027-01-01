// Scenarios of behavior contract `marketplace-inbound`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Prom is
// the stand-in of e2e/stand-in-marketplaces, where buyers write and the shop
// answers in its cabinet, and the AI agent is that of e2e/stand-in-agent. The
// helpdesk reads the stand-in by itself, by the same jobs as anywhere, only more
// often (e2e/marketplaces/compose.yaml). A test waits for what it expects, or
// for readings that have ended; that something does not come is shown by the
// readings after which it is still not there.
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { fromAgent, messagesOf, photoBytes, standIn } from '../lib/agent.mjs';
import {
  DAY, WAIT, accounts, agentReads, ago, connectAgent, connected, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent, disconnectAll, forgetCalls,
  inLanguage, inRow, later, openKeyOf, openMarketplaces, pace, photo, prom, reportOf, rowOf, send, shopWithBuyers,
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
  writtenOnProm: 'Written on Prom.ua',
  unknownKind: '[A message the helpdesk cannot show. See it on Prom.ua.]',
  passedOver: '[One message could not be read. See it on Prom.ua.]',
  notCopied: name => `[File "${name}" could not be copied. See it on Prom.ua.]`,
  noAnswerSince: new RegExp(`^Prom\\.ua has not answered since ${TIME}\\. We keep trying\\.$`),
  dialogUnreadable: new RegExp(`^Since ${TIME} one conversation on Prom\\.ua cannot be read\\. We keep trying\\. The other conversations are not affected\\.$`),
  messageLeftOut: new RegExp(`^One message could not be read, so it was left out \\(${TIME}\\)\\. See it on Prom\\.ua\\.$`),
  keyRefused: 'Prom.ua no longer accepts the key. New messages do not come in. Enter a new key.',
};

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

// A connected shop, whose two earlier dialogs open no conversation:
// { shop, id, inboxId }.
async function newShop(options) {
  const shop = await shopWithBuyers(options);
  const { id, inbox_id: inboxId } = await connected(first, shop);
  return { shop, id, inboxId };
}

// A buyer writes to the shop for the first time: the dialog, by its name on Prom.
const dialogOf = async (shop, name, ...messages) => (await prom.thread(shop.id, { buyer: { name }, messages })).thread;

const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
const seconds = time => Date.parse(time) / 1000;

// What people wrote in a conversation, the oldest first: whole messages, or
// each as [kind, words].
const messagesIn = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY);
const written = async id => (await messagesIn(id)).map(one => [one.message_type, one.content]);
// The lines the helpdesk puts between them for what it cannot show. Chatwoot
// has lines there too, such as who was given the conversation.
const linesBetween = async id => (await messagesOf(first, id)).filter(one => one.message_type === ACTIVITY && one.content.startsWith('[')).map(one => one.content);
const holds = (id, expected) => eventually(() => written(id), list => JSON.stringify(list) === JSON.stringify(expected), WAIT);

// A conversation in the list a person has open, or all there are.
const rowIn = (page, name) => page.locator('.reference-row-host').filter({ hasText: name ?? '' });
const bubble = (page, message) => page.locator(`#message${message.id}`);
const headingOf = (page, message) => bubble(page, message).locator('.inclamo-message-heading');

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The Orders card of the conversation's sidebar, as a person opens it.
async function openOrdersCard(page) {
  const pane = await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  return pane;
}

// The page of the shops, read anew, and the row of one.
async function shopOnPage(page, id) {
  await openMarketplaces(page);
  return rowOf(page, id);
}

// --- Every message is filed once, in order ------------------------------------

test.describe('Every message is filed once, in order', () => {
  test('A buyer writes', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/inbox/${inboxId}`);
    const text = 'Good day!\nIs the lamp in stock?\n\nI need two of them.';
    // Not of this minute, so that the time of the reading would show.
    const writtenAt = ago(70);
    const from = Date.now();

    await dialogOf(shop, 'Marta Example', { text, written_at: writtenAt });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(Date.now() - from).toBeLessThan(60_000);
    const [message, ...more] = await messagesIn(id);
    expect(more).toEqual([]);
    expect(message).toMatchObject({ message_type: INCOMING, content: text, created_at: seconds(writtenAt) });
    // The list a person has open shows it by itself.
    await rowIn(page, 'Marta Example').click(WAIT);
    await expect(bubble(page, message)).toBeVisible(WAIT);
    expect(await bubble(page, message).innerText()).toMatch(/Good day!\n+Is the lamp in stock\?\n+I need two of them\./);
    await expect(headingOf(page, message).locator('strong')).toHaveText('Marta Example');
    await expect(headingOf(page, message).locator('time')).toHaveAttribute('datetime', new Date(writtenAt).toISOString());
  });

  test('Several messages between two readings', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const marta = await dialogOf(shop, 'Marta Example');
    const petro = await dialogOf(shop, 'Petro Example');
    // The list is open while they come, and the page is not loaded again.
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/inbox/${inboxId}`);
    await expect(rowIn(page)).toHaveCount(0);

    // All of one second, which is as exact as Prom's times are.
    const written_at = ago(1);
    await prom.messages([
      { thread: marta, text: 'Good day!', written_at },
      { thread: petro, text: 'Do you have kettles?', written_at },
      { thread: marta, text: 'Is the lamp in stock?', written_at },
      { thread: marta, text: 'I need it by Friday.', written_at },
    ]);

    const [hers, his] = [await conversationWithBuyer(first, inboxId, 'Marta Example'), await conversationWithBuyer(first, inboxId, 'Petro Example')];
    const words = ['Good day!', 'Is the lamp in stock?', 'I need it by Friday.'];
    await holds(hers.id, words.map(text => [INCOMING, text]));
    await holds(his.id, [[INCOMING, 'Do you have kettles?']]);
    await expect(rowIn(page, 'Marta Example')).toContainText(words.at(-1), WAIT);
    await rowIn(page, 'Marta Example').click();
    const [late, note] = ['A white one.', 'I look in the storeroom.'];
    const bubbles = page.locator('[id^="message"]').filter({ hasText: new RegExp([...words, late, note].map(text => text.replace(/[.?]/g, '\\$&')).join('|')) });
    await expect(bubbles).toContainText(words, WAIT);
    await expect(bubbles).toHaveCount(words.length);
    // What she wrote before a teammate's note and the helpdesk read after it is
    // there too, in its place, also when the page is opened anew.
    expect((await first.post(`/conversations/${hers.id}/messages`, { content: note, private: true })).status).toBe(200);
    await prom.buyerWrites(marta, late, { written_at: ago(1) });
    await holds(hers.id, [...words, late].map(text => [INCOMING, text]).concat([[OUTGOING, note]]));
    await expect(bubbles).toContainText([...words, late, note], WAIT);
    await openConversation(page, hers.id);
    await expect(bubbles).toContainText([...words, late, note], WAIT);
    for (const message of await messagesIn(hers.id)) await expect(bubble(page, message)).toContainText(message.content, WAIT);
  });

  test('The platform shows a message again', async () => {
    const { shop, inboxId } = await newShop();
    // Chatwoot would give the conversation to somebody at a moment of its own.
    expect((await first.patch(`/inboxes/${inboxId}`, { enable_auto_assignment: false })).status).toBe(200);
    const writtenAt = ago(5);
    const thread = await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: writtenAt });
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const whole = async () => ({ conversation: (await first.get(`/conversations/${id}`)).body, messages: await messagesOf(first, id) });
    // The reading that brought it is over, and so is what followed from it.
    await prom.read(shop.id);
    const before = await whole();
    expect(before.messages).toHaveLength(1);

    const readings = await prom.read(shop.id, { times: 3 });

    // Each of them was answered with everything since before the message.
    for (const { status, query } of readings) {
      expect(status).toBe(200);
      expect(seconds(`${query.date_from}Z`)).toBeLessThan(seconds(writtenAt));
    }
    expect(await whole()).toEqual(before);
    // Nor does it come in again with the next one, of which it is part.
    await prom.buyerWrites(thread, 'I need two of them.');
    const both = [[INCOMING, 'Is the lamp in stock?'], [INCOMING, 'I need two of them.']];
    await holds(id, both);
    await prom.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual(both);
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
  });

  test('A buyer writes after the conversation was resolved', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
    const thread = await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');
    const { id, status } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(status).toBe('open');
    await signIn(page, users.agent);
    await openConversation(page, id);
    await page.getByRole('button', { name: 'Resolve', exact: true }).first().click();
    await eventually(() => statusOf(id), now => now === 'resolved');

    await prom.buyerWrites(thread, 'Then I take two of them.');

    await holds(id, [[INCOMING, 'Is the lamp in stock?'], [INCOMING, 'Then I take two of them.']]);
    expect(await statusOf(id)).toBe('open');
    const answer = (await messagesOf(first, id)).findLast(one => one.message_type === INCOMING);
    // It comes to the page the teammate has open.
    await expect(bubble(page, answer)).toContainText('Then I take two of them.', WAIT);
    await expect(page.getByRole('button', { name: 'Resolve', exact: true }).first()).toBeVisible();
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([id]);
  });
});

// --- Dialogs from before the connection stay quiet -----------------------------

test.describe('Dialogs from before the connection stay quiet', () => {
  test('A shop with old dialogs is connected', async ({ page }) => {
    const shop = await prom.shop();
    await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: ago(3 * DAY) }, { author: 'shop', text: 'Yes, it is.', written_at: ago(3 * DAY - 600) });
    await dialogOf(shop, 'Petro Example', { text: 'Do you have kettles?', written_at: ago(DAY) });
    // Of today, and still before the connection.
    await dialogOf(shop, 'Iryna Example', { text: 'When does it leave?', written_at: ago(600) });
    const { inbox_id: inboxId } = await connected(first, shop);

    const readings = await prom.read(shop.id, { times: 3 });

    expect(readings.map(({ status }) => status)).toEqual(readings.map(() => 200));
    expect(await conversationsIn(first, inboxId)).toEqual([]);
    await signIn(page, users.admin);
    const listed = page.waitForResponse(response => /\/conversations\?/.test(response.url()) && response.url().includes(`inbox_id=${inboxId}`), WAIT);
    await page.goto(`/app/accounts/${accounts.first}/inbox/${inboxId}`);
    await listed;
    await expect(rowIn(page)).toHaveCount(0);
    // The same readings do bring what is new, and only that.
    await dialogOf(shop, 'Olena Example', 'Do you deliver on Saturday?');
    await conversationWithBuyer(first, inboxId, 'Olena Example');
    await expect(rowIn(page, 'Olena Example')).toBeVisible(WAIT);
    await expect(rowIn(page)).toHaveCount(1);
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
  });

  test('A buyer writes again in an old dialog', async ({ page }) => {
    const shop = await prom.shop();
    const asked = ago(3 * DAY);
    const answered = later(asked, 600);
    const thread = await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: asked }, { author: 'shop', text: 'Yes, it is.', written_at: answered });
    const { inbox_id: inboxId } = await connected(first, shop);
    await connectAgent(first, [inboxId]);
    await prom.read(shop.id);
    const again = ago(1);

    await prom.buyerWrites(thread, 'Then I take two of them.', { written_at: again });

    const { id, status } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(status).toBe('pending');
    const messages = await messagesIn(id);
    expect(messages.map(one => [one.message_type, one.content, one.created_at])).toEqual([
      [INCOMING, 'Is the lamp in stock?', seconds(asked)],
      [OUTGOING, 'Yes, it is.', seconds(answered)],
      [INCOMING, 'Then I take two of them.', seconds(again)],
    ]);
    const turns = await eventually(() => standIn.turns(id), list => list.length > 0);
    expect(turns.map(turn => turn.content)).toEqual(['Then I take two of them.']);
    await prom.read(shop.id, { times: 2 });
    expect(await standIn.turns(id)).toHaveLength(1);
    // The earlier ones are not even told to it: it reads them at its turn.
    const told = await standIn.deliveries(id, entry => entry.event === 'message_created');
    expect(told.map(entry => entry.content)).toEqual(['Then I take two of them.']);
    await signIn(page, users.admin);
    await openConversation(page, id);
    for (const message of messages) await expect(headingOf(page, message).locator('time')).toHaveAttribute('datetime', new Date(message.created_at * 1000).toISOString(), WAIT);
  });
});

// --- The author of a message is kept --------------------------------------------

test.describe('The author of a message is kept', () => {
  test("The shop answers in the platform's cabinet", async ({ page }) => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    const asked = ago(40);
    const thread = await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: asked });
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example', ({ status }) => status === 'pending');
    await eventually(() => standIn.turns(id), list => list.length === 1);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(page.getByRole('button', { name: 'Take over' })).toBeVisible(WAIT);

    await prom.shopWrites(thread, 'Yes, two are left.');

    await holds(id, [[INCOMING, 'Is the lamp in stock?'], [OUTGOING, 'Yes, two are left.']]);
    expect(await statusOf(id)).toBe('open');
    const answer = (await messagesOf(first, id)).find(one => one.message_type === OUTGOING);
    await expect(headingOf(page, answer).locator('strong')).toHaveText(SAYS.writtenOnProm, WAIT);
    await expect(page.getByRole('button', { name: 'Take over' })).toHaveCount(0);
    // What the buyer writes next is the team's too.
    await prom.buyerWrites(thread, 'I take both.');
    await eventually(() => written(id), list => list.length === 3, WAIT);
    await prom.read(shop.id);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('open');
    // The team was given the conversation after the answer, when it was read:
    // the report counts from the buyer's message all the same.
    const report = await eventually(() => reportOf(first, inboxId), ({ avg_first_response_time: time }) => time !== null && Number(time) !== 0);
    expect(Number(report.avg_first_response_time)).toBe(answer.created_at - seconds(asked));
  });

  test('The shop answered before the helpdesk read', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    // This agent would answer, had it a turn.
    await connectAgent(first, [inboxId], { quiet: false });
    const asked = ago(40);
    const answered = later(asked, 20);

    await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: asked }, { author: 'shop', text: 'Yes, two are left.', written_at: answered });

    const { id, status } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(status).toBe('open');
    await prom.read(shop.id, { times: 3 });
    const messages = await messagesIn(id);
    expect(messages.map(one => [one.message_type, one.content, one.created_at])).toEqual([
      [INCOMING, 'Is the lamp in stock?', seconds(asked)],
      [OUTGOING, 'Yes, two are left.', seconds(answered)],
    ]);
    expect(messages.filter(fromAgent)).toEqual([]);
    expect(await standIn.turns(id)).toEqual([]);
    expect(await statusOf(id)).toBe('open');
    const report = await eventually(() => reportOf(first, inboxId), ({ avg_first_response_time: time }) => Number(time) > 0);
    expect(Number(report.avg_first_response_time)).toBe(20);
    // As the inbox's report has it.
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/reports/inboxes/${inboxId}`);
    await expect(page.getByText('First Response Time').first()).toBeVisible(WAIT);
    await expect(page.locator('body')).toContainText(/First Response Time\s*20 Sec/i, WAIT);
  });

  test('A message of an unknown kind', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    const thread = await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await eventually(() => standIn.turns(id), list => list.length === 1);

    await prom.message(thread, { type: 'sticker' });

    await eventually(() => linesBetween(id), list => list.includes(SAYS.unknownKind), WAIT);
    // A dialog with nothing but such a line, and one of Prom's own, opens nothing.
    await dialogOf(shop, 'Petro Example', { type: 'sticker' }, { author: 'system', text: 'The dialog was created.' });
    await prom.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, 'Is the lamp in stock?']]);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([id]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(page.getByText(SAYS.unknownKind)).toBeVisible(WAIT);
  });
});

// --- Files and subjects come along -----------------------------------------------

test.describe('Files and subjects come along', () => {
  test('A buyer sends a picture', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const thread = await dialogOf(shop, 'Marta Example');

    await prom.message(thread, { text: 'This is the lamp I have.', files: [photo()] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const [text, picture] = await eventually(() => messagesIn(id), list => list.length === 2, WAIT);
    expect([text.message_type, text.content]).toEqual([INCOMING, 'This is the lamp I have.']);
    expect(picture.message_type).toBe(INCOMING);
    expect(picture.attachments).toEqual([expect.objectContaining({ file_type: 'image' })]);
    // The helpdesk has the file itself: it gives the bytes the buyer sent.
    const { data_url: address } = picture.attachments[0];
    expect(new URL(address).origin).toBe(new URL(helpdeskUrl).origin);
    const file = await context.get(address);
    expect(file.status()).toBe(200);
    expect(Buffer.compare(await file.body(), photoBytes('front'))).toBe(0);

    await signIn(page, users.admin);
    await openConversation(page, id);
    const image = bubble(page, picture).locator('img.skip-context-menu');
    await expect(image).toBeVisible(WAIT);
    expect(await image.evaluate(element => element.naturalWidth)).toBeGreaterThan(0);
    // Beside the buttons that lie over it.
    await image.click({ position: { x: 5, y: 5 } });
    const opened = page.locator('.modal-mask img[src*="box-front.png"]');
    await expect(opened).toBeVisible();
    expect(await opened.evaluate(element => element.naturalWidth)).toBeGreaterThan(0);
  });

  test('A file cannot be fetched', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const thread = await dialogOf(shop, 'Marta Example');

    await prom.message(thread, { text: 'Here is my receipt.', files: [{ name: 'receipt.pdf', content_type: 'application/pdf', missing: true }] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const expected = [[INCOMING, 'Here is my receipt.'], [INCOMING, SAYS.notCopied('receipt.pdf')]];
    await holds(id, expected);
    await prom.buyerWrites(thread, 'Did it arrive?');
    await holds(id, [...expected, [INCOMING, 'Did it arrive?']]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    const line = (await messagesIn(id)).find(({ content }) => content === SAYS.notCopied('receipt.pdf'));
    // Chatwoot shows the quotes of a message as curly ones.
    await expect(bubble(page, line)).toContainText(/\[File .receipt\.pdf. could not be copied\. See it on Prom\.ua\.\]/, WAIT);
  });

  test('A dialog about an order', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const thread = await dialogOf(shop, 'Marta Example');

    await prom.buyerWrites(thread, 'When does my order leave?', { context: { type: 'order', id: 4001 } });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    // The card of the order is no message of anybody's.
    await holds(id, [[INCOMING, 'When does my order leave?']]);
    expect(await linesBetween(id)).toEqual([]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await openOrdersCard(page);
    const subject = page.getByTestId('inclamo-marketplace-section').getByTestId('inclamo-marketplace-subject');
    await expect(subject).toHaveText('Prom.ua: order 4001', WAIT);
    await expect(subject).toHaveAttribute('href', 'https://my.prom.ua/cms/order/edit/4001');
    await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
    expect((await first.panel(id)).state).toBe('marketplace');
    await inLanguage(first, 'uk', async () => {
      await page.reload();
      await expect(subject).toHaveText('Prom.ua: замовлення 4001', WAIT);
    });

    // A product has a number and no address on Prom, so there is nothing to open.
    const other = await dialogOf(shop, 'Petro Example', { text: 'Is it warm light?', context: { type: 'product', id: 77 } });
    expect(other).toBeTruthy();
    const { id: about } = await conversationWithBuyer(first, inboxId, 'Petro Example');
    await openConversation(page, about);
    await openOrdersCard(page);
    await expect(subject).toHaveText('Prom.ua: product 77', WAIT);
    await expect(subject).not.toHaveAttribute('href');
  });
});

// --- A buyer is a contact of their own ----------------------------------------------

test.describe('A buyer is a contact of their own', () => {
  test("Another contact has the buyer's phone", async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const phone = `+1500555${String(Date.now()).slice(-4)}`;
    const ordinary = await first.inbox([first.userId]);
    const { contactId } = await first.conversation(ordinary, { name: 'Customer Example', phone, message: 'Where is my parcel?' });
    const contact = async () => ({ contact: (await first.get(`/contacts/${contactId}`)).body.payload, conversations: (await first.get(`/contacts/${contactId}/conversations`)).body.payload.map(one => one.id) });
    const before = await contact();
    expect(before.contact.phone_number).toBe(phone);

    await prom.thread(shop.id, { buyer: { name: 'Marta Example', phone }, messages: ['Is the lamp in stock?'] });

    const { id, meta } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await holds(id, [[INCOMING, 'Is the lamp in stock?']]);
    expect(meta.sender.id).not.toBe(contactId);
    expect(meta.sender.phone_number).toBeFalsy();
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/contacts/${meta.sender.id}`);
    await expect(page.locator('body')).toContainText('Phone on the marketplace', WAIT);
    await expect(page.locator('body')).toContainText(phone);
    await prom.read(shop.id, { times: 2 });
    expect(await contact()).toEqual(before);
  });
});

// --- One trouble does not stop the rest -----------------------------------------------

test.describe('One trouble does not stop the rest', () => {
  test('One message cannot be read', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    const thread = await dialogOf(shop, 'Marta Example');

    // The first of a new dialog, so nothing before it tells when it was written.
    await prom.messages([
      { thread, text: 'Is the lamp in stock?', raw: { date_sent: 'yesterday' } },
      { thread, text: 'I need two of them.' },
      { thread, text: 'By Friday, please.' },
    ]);

    // The others do not wait for it to be given up.
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const others = [[INCOMING, 'I need two of them.'], [INCOMING, 'By Friday, please.']];
    expect(await written(id)).toEqual(others);
    expect(await linesBetween(id)).toEqual([]);
    await eventually(() => linesBetween(id), list => list.includes(SAYS.passedOver), WAIT);
    await signIn(page, users.admin);
    const row = await shopOnPage(page, connectionId);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.messageLeftOut);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await inRow(row, 'problem-conversation').click();
    await expect(page.getByText(SAYS.passedOver)).toBeVisible(WAIT);
    // The line is said once, and later messages come in.
    await prom.buyerWrites(thread, 'Thank you!');
    await holds(id, [...others, [INCOMING, 'Thank you!']]);
    expect(await linesBetween(id)).toEqual([SAYS.passedOver]);
  });

  test('One dialog cannot be read', async ({ page }) => {
    const shop = await prom.shop();
    const thread = await dialogOf(shop, 'Marta Example', { text: 'Is the lamp in stock?', written_at: ago(3 * DAY) }, { author: 'shop', text: 'Yes, it is.', written_at: ago(3 * DAY - 600) });
    const { id: connectionId, inbox_id: inboxId } = await connected(first, shop);
    await prom.read(shop.id);
    await prom.next({ call: 'messages_history', thread, answer: 'refuse', status: 500, times: 'always' });

    await prom.buyerWrites(thread, 'Then I take two of them.');
    const refused = () => prom.requests({ shop: shop.id, thread });
    await eventually(refused, list => list.length > 0, WAIT);
    await dialogOf(shop, 'Petro Example', 'Do you have kettles?');

    const his = await conversationWithBuyer(first, inboxId, 'Petro Example');
    await holds(his.id, [[INCOMING, 'Do you have kettles?']]);
    // It is asked for again and again, and nothing of it is given up.
    expect((await eventually(refused, list => list.length >= 4, WAIT)).map(({ status }) => status)).not.toContain(200);
    await signIn(page, users.admin);
    let row = await shopOnPage(page, connectionId);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.dialogUnreadable);
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([his.id]);

    await prom.next();
    const hers = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const all = [[INCOMING, 'Is the lamp in stock?'], [OUTGOING, 'Yes, it is.'], [INCOMING, 'Then I take two of them.']];
    await holds(hers.id, all);
    await prom.read(shop.id, { times: 2 });
    expect(await written(hers.id)).toEqual(all);
    expect(await linesBetween(hers.id)).toEqual([]);
    row = await shopOnPage(page, connectionId);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
  });

  test('The platform is down for a while', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    await prom.read(shop.id);
    await prom.next({ call: '*', shop: shop.id, answer: 'refuse', status: 503, times: 'always' });
    const failed = async () => (await prom.readings(shop.id)).filter(({ status }) => status === 503);
    await eventually(failed, list => list.length > 0, WAIT);

    await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');

    const readings = await eventually(failed, list => list.length >= 4, WAIT);
    expect(await conversationsIn(first, inboxId)).toEqual([]);
    const { problem_at: since } = await connectionOf(first, connectionId);
    expect(Date.parse(since)).toBeLessThan(Date.parse(readings[1].at));
    await signIn(page, users.admin);
    let row = await shopOnPage(page, connectionId);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.noAnswerSince);
    await expect(row).toHaveAttribute('data-status', 'connected');

    await prom.next();
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await prom.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, 'Is the lamp in stock?']]);
    row = await shopOnPage(page, connectionId);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
  });

  test('The platform asks to slow down', async () => {
    const { shop, inboxId } = await newShop();
    await prom.read(shop.id);
    // Several times as long as the shop is left alone otherwise.
    const wait = 12;
    expect(wait).toBeGreaterThan(4 * Math.max(pace.poll, pace.wait));
    await prom.next({ call: 'messages_history', shop: shop.id, answer: 'throttle', retry_after: wait });
    const since = async () => {
      const calls = await prom.requests({ shop: shop.id });
      return calls.slice(calls.findIndex(({ behaviour }) => behaviour === 'throttle'));
    };
    await eventually(since, ([{ behaviour } = {}]) => behaviour === 'throttle', WAIT);

    await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const [throttled, next] = await since();
    expect(throttled.status).toBe(429);
    expect(Date.parse(next.at) - Date.parse(throttled.at)).toBeGreaterThanOrEqual(wait * 1000);
    await holds(id, [[INCOMING, 'Is the lamp in stock?']]);
    await prom.read(shop.id, { times: 2 });
  });
});

// --- A refused key is shown and repaired -------------------------------------------------

test.describe('A refused key is shown and repaired', () => {
  test('The key stops working', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    const { shop: other } = await newShop();
    await connectAgent(first, [inboxId]);
    await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example', ({ status }) => status === 'pending');
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(page.getByRole('button', { name: 'Take over' })).toBeVisible(WAIT);

    await prom.setRights(shop.id, 'revoked');

    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await expect(page.getByRole('button', { name: 'Take over' })).toHaveCount(0, WAIT);
    const row = await shopOnPage(page, connectionId);
    await expect(row).toHaveAttribute('data-status', 'refused');
    await expect(inRow(row, 'status')).toHaveText('Stopped');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.keyRefused);
    await expect(inRow(row, 'key')).toHaveText('New key');
    // Prom is not asked any more with a key it has refused, while another shop
    // is read again and again.
    await forgetCalls();
    await prom.read(other.id, { times: 5 });
    expect(await prom.requests({ shop: shop.id })).toEqual([]);
  });

  test('A new key continues where the old one stopped', async ({ page }) => {
    const { shop, id: connectionId, inboxId } = await newShop();
    const thread = await dialogOf(shop, 'Marta Example', 'Is the lamp in stock?');
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await prom.setRights(shop.id, 'revoked');
    await eventually(() => connectionOf(first, connectionId), ({ status }) => status === 'refused', WAIT);
    await prom.buyerWrites(thread, 'I need two of them.');
    const { key } = await prom.shop({ id: shop.id });
    await signIn(page, users.admin);
    const row = await shopOnPage(page, connectionId);
    await openKeyOf(page, row);

    const { status, body } = await send(page, { key });

    expect(status, JSON.stringify(body)).toBe(200);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
    const both = [[INCOMING, 'Is the lamp in stock?'], [INCOMING, 'I need two of them.']];
    await holds(id, both);
    await prom.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual(both);
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([id]);
  });
});

// --- The AI agent is told where it is --------------------------------------------------------

test.describe('The AI agent is told where it is', () => {
  test('The AI agent reads a Prom conversation', async () => {
    const { shop, inboxId } = await newShop();
    await connectAgent(first, [inboxId]);
    await dialogOf(shop, 'Marta Example', { text: 'When does my order leave?', context: { type: 'order', id: 4001 } });
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    await eventually(() => standIn.turns(id), list => list.length === 1);

    const read = await agentReads(first, id);

    expect(read).toMatchObject({
      channel: 'prom',
      counterpart: 'buyer',
      subject: { type: 'order', id: '4001', title: null, url: 'https://my.prom.ua/cms/order/edit/4001' },
    });
    expect(read.messages.map(({ role, text }) => [role, text])).toEqual([['shopper', 'When does my order leave?']]);
  });
});
