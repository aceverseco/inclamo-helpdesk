// Scenarios of behavior contract `monomarket-support`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies on
// that.
//
// They run against the stack of e2e/marketplaces, which has no store: monomarket
// is the stand-in of e2e/stand-in-marketplaces, where its support opens requests,
// writes in them and closes them, and which counts the calls of each kind as
// monomarket's documents do. The AI agent is that of e2e/stand-in-agent. The
// helpdesk reads the stand-in by itself, by the same jobs as anywhere, only more
// often (e2e/marketplaces/compose.yaml). A test waits for what it expects, or for
// readings that have ended; that something does not come is shown by the readings
// after which it is still not there.
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { messagesOf, photoBytes, standIn } from '../lib/agent.mjs';
import {
  DAY, WAIT, accounts, agentMessages, agentReads, ago, bubbleOf, connectAgent, connected, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent,
  disconnectAll, failureOn, field, forgetCalls, form, inRow, inboxName, later, listOf, monomarket, openKeyOf, openMarketplaces, pdfFile, photo, pictureFile, pictures,
  reasonOf, replyOn, rowOf, send, settled,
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
  otherSide: "monomarket's support writes here, not the buyer. The buyer does not see your replies.",
  wholeKey: 'This key can also approve returns and cancel orders. Inclamo Helpdesk uses it only for support requests.',
  sevenDays: 'A new key stops the earlier one after 7 days. If another system uses that key, give it the new one too.',
  dayMissing: 'Fill in "Key ends on".',
  dayImpossible: 'Enter a day after today. A key lives 180 days at most.',
  contact: 'monomarket support',
  opening: "A request in monomarket's support. Its employee writes here, and the buyer does not see this conversation.",
  closed: 'monomarket closed this request.',
  noReplyToClosed: 'This request is closed. It can be reopened only in the monomarket cabinet, within 14 days.',
  endsInFiveDays: 'The monomarket key ends in 5 days. An administrator should replace it.',
  keyRefused: 'monomarket no longer accepts the key. Messages do not come in and replies do not leave until an administrator enters a new one.',
  textNeeded: 'monomarket needs a text beside a file. Nothing was sent.',
  noVideo: 'monomarket does not take the file "unboxing.mp4": only PNG, JPG, WEBP, PDF up to 5 MB. Nothing was sent.',
};

// The calls of each kind monomarket takes from a shop in a minute, by its documents.
const LIMITS = { list: 60, request: 60, messages: 120, send_message: 30 };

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
  await monomarket.reset();
  for (const api of [first, second]) await disconnectAll(api);
  await disconnectAgent(first);
  await forgetCalls();
});

test.afterAll(async () => {
  await monomarket.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const QUESTION = 'When will this order leave?';

// "2027-01-02", so many days ahead by the calendar of Ukraine, which a key of
// monomarket goes by; and the same day in words.
const daysAhead = days => {
  const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Kyiv' }).format(Date.now());
  return new Date(Date.parse(`${today}T00:00:00Z`) + days * DAY * 1000).toISOString().slice(0, 10);
};
const inWords = day => new Date(`${day}T00:00:00Z`).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' });

// A connected shop, in whose inbox the teammate of these tests works:
// { shop, id, inboxId }.
async function newShop({ until = daysAhead(90), shop = null } = {}) {
  const own = shop ?? (await monomarket.shop());
  const { id, inbox_id: inboxId } = await connected(first, { ...own, until }, 'monomarket');
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { shop: own, id, inboxId };
}

// Support opens a request: { thread, id }, the request on monomarket and the
// conversation here. `about` is what the request has besides its messages.
async function asks({ shop, inboxId }, text = QUESTION, about = {}) {
  const { thread } = await monomarket.thread(shop.id, { ...about, messages: [text] });
  const { id } = await conversationWithBuyer(first, inboxId, SAYS.contact);
  return { thread, id };
}

const seconds = time => Date.parse(time) / 1000;
const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
const wordsOf = messages => messages.map(one => [one.message_type, one.content]);
// What people wrote in a conversation, the oldest first: whole messages, or each
// as [kind, words]; and the same with the lines about monomarket between them.
// Chatwoot has lines of its own there, such as who was assigned.
const messagesIn = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY);
const written = async id => wordsOf(await messagesIn(id));
const everyLine = async id => wordsOf((await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY || [SAYS.opening, SAYS.closed].includes(one.content)));
const comes = (read, expected) => eventually(read, list => JSON.stringify(list) === JSON.stringify(expected), WAIT);

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The teammate has the conversation open.
async function teammateIn(page, id) {
  await signIn(page, users.agent);
  await openConversation(page, id);
}

// The section beside the open conversation, as a person opens it, and a part of
// it: subject, request, counterpart or key.
async function sectionOn(page) {
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  return page.getByTestId('inclamo-marketplace-section');
}
const inSection = (section, part) => section.getByTestId(`inclamo-marketplace-${part}`);

// The form for a new shop, with monomarket chosen in it.
async function openNewShop(page) {
  await page.getByTestId('inclamo-marketplaces-connect').click();
  await expect(form(page)).toBeVisible();
  await form(page).getByTestId('inclamo-marketplaces-platform').selectOption('monomarket');
}
const formError = page => form(page).getByTestId('inclamo-marketplaces-error');

// A reply that monomarket has: the message as it is now.
async function arrived(message) {
  const now = await settled(first, message);
  expect(now.status, reasonOf(now)).toBe('sent');
  expect(reasonOf(now)).toBeFalsy();
  return now;
}

// A reply that did not leave: the message says why, on the page too.
async function failed(page, message, reason) {
  const now = await settled(first, message);
  expect([now.status, reasonOf(now)]).toEqual(['failed', reason]);
  await failureOn(page, message, reason);
}

// The most calls of one kind that monomarket got within any 60 seconds.
const busiestMinute = calls => {
  const times = calls.map(({ at }) => Date.parse(at));
  return Math.max(0, ...times.map(begin => times.filter(time => time >= begin && time < begin + 60_000).length));
};

// --- A shop is connected with a key and its last day ----------------------------

test.describe('A shop is connected with a key and its last day', () => {
  test('An administrator connects a shop on monomarket', async ({ page }, info) => {
    const shop = await monomarket.shop();
    const until = daysAhead(90);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);
    await expect(form(page).getByTestId('inclamo-marketplaces-form-counterpart')).toHaveText(SAYS.otherSide);
    await expect(form(page).getByTestId('inclamo-marketplaces-key-place')).toHaveText(`${SAYS.wholeKey} ${SAYS.sevenDays}`);
    // The day is asked for by the words of monomarket's own cabinet.
    await expect(form(page).getByLabel(/Key ends on\s+\(the cabinet shows "Активний до"\)/)).toBeVisible();
    await pictures(page, info, 'monomarket-form');
    expect(await monomarket.requests({ shop: shop.id })).toEqual([]);

    const { status, body } = await send(page, { name: shop.name, key: shop.key, until });

    expect(status, JSON.stringify(body)).toBe(201);
    expect(body).toMatchObject({ platform: 'monomarket', status: 'connected', credential_expires_on: until, inbox_name: inboxName(shop.name, 'monomarket') });
    await expect(form(page)).toHaveCount(0);
    const row = rowOf(page, body.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'valid-until')).toHaveText(`The key is valid until ${inWords(until)}`);
    await expect(inRow(row, 'counterpart')).toHaveText(SAYS.otherSide);
    await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(shop.name, 'monomarket')}`);
    const inboxes = (await first.get('/inboxes')).body.payload.filter(inbox => inbox.name === inboxName(shop.name, 'monomarket'));
    expect(inboxes.map(inbox => inbox.id)).toEqual([body.inbox_id]);
    // It is read from now on.
    await monomarket.read(shop.id);
    expect(await connectionOf(first, body.id)).toMatchObject({ status: 'connected', problem: null });
  });

  test('The last day is missing or impossible', async ({ page }) => {
    const shop = await monomarket.shop();
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);
    await field(page, 'name').fill(shop.name);
    await field(page, 'token').fill(shop.key);

    await form(page).getByTestId('inclamo-marketplaces-submit').click();

    await expect(formError(page)).toHaveText(SAYS.dayMissing);
    await expect(field(page, 'credential_expires_on')).toBeFocused();

    const { status, body } = await send(page, { until: daysAhead(200) });

    expect([status, body.error]).toEqual([422, 'day_impossible']);
    await expect(formError(page)).toHaveText(SAYS.dayImpossible);
    // Past the page, the helpdesk asks for the day as well.
    const past = await first.post('/inclamo/marketplaces/connections', { platform: 'monomarket', name: shop.name, credentials: { token: shop.key } });
    expect([past.status, past.body]).toEqual([422, expect.objectContaining({ error: 'field_missing', field: 'credential_expires_on' })]);
    expect((await listOf(first)).connections).toEqual([]);
    expect(((await first.get('/inboxes')).body.payload || []).filter(inbox => inbox.name === inboxName(shop.name, 'monomarket'))).toEqual([]);
    expect(await monomarket.requests({ shop: shop.id })).toEqual([]);

    // A day a key can have is all it wanted.
    expect((await send(page, { until: daysAhead(30) })).status).toBe(201);
  });
});

// --- The end of the key is announced in the helpdesk ---------------------------------

test.describe('The end of the key is announced in the helpdesk', () => {
  test('An agent sees that the key ends soon', async ({ page }, info) => {
    const soon = await newShop({ until: daysAhead(5) });
    const inAMonth = await newShop({ until: daysAhead(30) });
    const { id } = await asks(soon);
    const { id: other } = await asks(inAMonth);

    await teammateIn(page, id);
    let section = await sectionOn(page);
    await expect(inSection(section, 'key')).toHaveText(SAYS.endsInFiveDays, WAIT);
    await page.screenshot({ path: info.outputPath('monomarket-key-ends.png'), animations: 'disabled' });

    await openConversation(page, other);
    section = await sectionOn(page);
    await expect(inSection(section, 'counterpart')).toHaveText(SAYS.otherSide, WAIT);
    await expect(inSection(section, 'key')).toHaveCount(0);

    // An administrator sees it with the shop too, counted by the same calendar.
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await expect(inRow(rowOf(page, soon.id), 'ends')).toHaveText('The key ends in 5 days. Enter a new key or a new date.');
    await expect(inRow(rowOf(page, inAMonth.id), 'ends')).toHaveCount(0);
  });

  test('The key has ended and is replaced', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);

    await monomarket.setRights(place.shop.id, 'revoked');
    await eventually(() => connectionOf(first, place.id), connection => connection.status === 'refused', WAIT);
    await monomarket.buyerWrites(thread, 'We need an answer today.');

    await teammateIn(page, id);
    let section = await sectionOn(page);
    await expect(inSection(section, 'key')).toHaveText(SAYS.keyRefused, WAIT);
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);

    const another = await monomarket.shop({ id: place.shop.id });
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, place.id);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.keyRefused);
    await openKeyOf(page, row);
    expect((await send(page, { key: another.key, until: daysAhead(180) })).status).toBe(200);

    await expect(row).toHaveAttribute('data-status', 'connected');
    const both = [[INCOMING, QUESTION], [INCOMING, 'We need an answer today.']];
    await comes(() => written(id), both);
    await monomarket.read(place.shop.id, { times: 2 });
    expect(await written(id)).toEqual(both);
    expect(await conversationsIn(first, place.inboxId)).toHaveLength(1);
    await openConversation(page, id);
    section = await sectionOn(page);
    await expect(inSection(section, 'counterpart')).toBeVisible(WAIT);
    await expect(inSection(section, 'key')).toHaveCount(0);
  });
});

// --- One support request is one conversation --------------------------------------------

test.describe('One support request is one conversation', () => {
  test('Support opens a request about an order', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const [askedAt, shownAt] = [ago(60), ago(30)];

    await monomarket.thread(shop.id, {
      title: 'The buyer has no parcel yet',
      order: '88120045',
      messages: [
        { text: QUESTION, author_name: 'Alex Example', written_at: askedAt },
        { text: 'This is what the buyer sees.', author_name: 'Alex Example', files: [photo()], written_at: shownAt },
      ],
    });

    const { id } = await conversationWithBuyer(first, inboxId, SAYS.contact);
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
    await comes(() => everyLine(id), [[ACTIVITY, SAYS.opening], [INCOMING, QUESTION], [INCOMING, 'This is what the buyer sees.']]);
    const [asked, shown] = await messagesIn(id);
    expect([asked.created_at, shown.created_at]).toEqual([seconds(askedAt), seconds(shownAt)]);
    // The helpdesk has the file itself: it gives the bytes support sent.
    expect(shown.attachments).toEqual([expect.objectContaining({ file_type: 'image' })]);
    const file = await context.get(shown.attachments[0].data_url);
    expect(file.status()).toBe(200);
    expect(Buffer.compare(await file.body(), photoBytes('front'))).toBe(0);

    await teammateIn(page, id);
    await expect(page.getByText(SAYS.opening, { exact: true })).toBeVisible(WAIT);
    await expect(bubbleOf(page, asked).locator('.inclamo-message-heading strong')).toHaveText('Alex Example');
    await expect(bubbleOf(page, shown).locator('img.skip-context-menu')).toBeVisible(WAIT);
    const section = await sectionOn(page);
    await expect(inSection(section, 'subject')).toHaveText('monomarket: order 88120045', WAIT);
    await expect(inSection(section, 'request')).toHaveText('The buyer has no parcel yet');
    await expect(inSection(section, 'counterpart')).toHaveText(SAYS.otherSide);
  });

  test('Two requests about one order', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread: parcel } = await monomarket.thread(shop.id, { title: 'No parcel yet', order: '88120045', messages: [QUESTION] });
    const { thread: invoice } = await monomarket.thread(shop.id, { title: 'No invoice', order: '88120045', messages: ['The buyer asks for an invoice.'] });

    const conversations = await eventually(() => conversationsIn(first, inboxId), list => list.length === 2, WAIT);

    expect(conversations.map(one => one.meta.sender.name)).toEqual([SAYS.contact, SAYS.contact]);
    expect(new Set(conversations.map(one => one.meta.sender.id)).size).toBe(1);
    const about = {};
    for (const { id } of conversations) about[(await first.panel(id)).marketplace.subject.title] = id;
    await teammateIn(page, about['No parcel yet']);
    await arrived(await replyOn(page, { text: 'It leaves today.' }));

    await monomarket.read(shop.id, { times: 2 });
    expect(await monomarket.lines(parcel)).toEqual([['support', QUESTION], ['shop', 'It leaves today.']]);
    expect(await monomarket.lines(invoice)).toEqual([['support', 'The buyer asks for an invoice.']]);
    expect(await written(about['No parcel yet'])).toEqual([[INCOMING, QUESTION], [OUTGOING, 'It leaves today.']]);
    expect(await written(about['No invoice'])).toEqual([[INCOMING, 'The buyer asks for an invoice.']]);
  });

  test('A request with a long history', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    await monomarket.settings({ messages_order: 'mixed' });
    const { thread, id } = await asks({ shop, inboxId }, { text: QUESTION, written_at: ago(118) });
    // One in each second, so that the time alone says their order. Every third is
    // the shop's own from the cabinet, and the last is of support.
    const begun = ago(117);
    const history = Array.from({ length: 130 }, (_, index) => ({
      thread, author: index % 3 === 1 ? 'shop' : 'support', text: `Line ${index + 1} of 130.`, written_at: later(begun, index),
    }));

    await monomarket.messages(history);

    // The helpdesk gives the last twenty and then those before them.
    const all = async () => {
      const list = await messagesOf(first, id);
      for (let earlier = list; earlier.length; list.unshift(...earlier)) earlier = (await first.get(`/conversations/${id}/messages?before=${list[0].id}`)).body.payload;
      return wordsOf(list.filter(one => one.message_type !== ACTIVITY));
    };
    const expected = [[INCOMING, QUESTION], ...history.map(({ author, text }) => [author === 'shop' ? OUTGOING : INCOMING, text])];
    await eventually(all, list => list.length >= expected.length, WAIT);
    expect(await all()).toEqual(expected);
    await monomarket.read(shop.id, { times: 2 });
    expect(await all()).toEqual(expected);
    await teammateIn(page, id);
    await expect(bubbleOf(page, (await messagesIn(id)).at(-1))).toContainText('Line 130 of 130.', WAIT);
  });

  test('More open requests than one page', async () => {
    test.setTimeout(300_000);
    const shop = await monomarket.shop();
    // The list stands by when a request was made, so that the oldest one stays on
    // its second page whatever is written in it.
    await monomarket.settings({ list_order: 'created' });
    const threads = [];
    for (let index = 0; index < 120; index += 1) {
      const time = ago(10 * DAY - index * 60);
      threads.push((await monomarket.thread(shop.id, { created_at: time, messages: [{ text: `Request ${index + 1}`, written_at: time }] })).thread);
    }
    const { inboxId } = await newShop({ shop });
    await monomarket.read(shop.id);
    expect(await conversationsIn(first, inboxId)).toEqual([]);

    await monomarket.buyerWrites(threads[0], 'We still wait for an answer.');
    await monomarket.read(shop.id);

    const [conversation, ...others] = await conversationsIn(first, inboxId);
    expect(others).toEqual([]);
    // It begins with what was written before the shop was connected.
    expect(await written(conversation.id)).toEqual([[INCOMING, 'Request 1'], [INCOMING, 'We still wait for an answer.']]);
    // The reading goes on for longer than a minute, as often as it may.
    await monomarket.read(shop.id, { times: 20, timeout: 180_000 });
    const calls = await monomarket.requests({ shop: shop.id });
    expect(calls.filter(({ status }) => status !== null && status !== 200)).toEqual([]);
    expect(Date.parse(calls.at(-1).at) - Date.parse(calls[0].at)).toBeGreaterThan(60_000);
    for (const [call, limit] of Object.entries(LIMITS)) expect(busiestMinute(calls.filter(one => one.call === call)), call).toBeLessThanOrEqual(limit);
    expect(calls.some(({ call, query }) => call === 'list' && query.cursor)).toBe(true);
  });

  test('A colleague has answered in the cabinet', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    // This agent would answer, had it a turn.
    await connectAgent(first, [inboxId], { quiet: false });
    const [askedAt, answeredAt] = [ago(40), ago(20)];

    await monomarket.thread(shop.id, {
      messages: [{ text: QUESTION, written_at: askedAt }, { author: 'shop', author_name: 'Kim Example', text: 'It leaves today.', written_at: answeredAt }],
    });

    const { id, status } = await conversationWithBuyer(first, inboxId, SAYS.contact);
    expect(status).toBe('open');
    await monomarket.read(shop.id, { times: 3 });
    const messages = await messagesIn(id);
    expect(messages.map(one => [one.message_type, one.content, one.created_at])).toEqual([
      [INCOMING, QUESTION, seconds(askedAt)],
      [OUTGOING, 'It leaves today.', seconds(answeredAt)],
    ]);
    expect(await standIn.turns(id)).toEqual([]);
    expect(await monomarket.sent()).toEqual([]);
    expect(await statusOf(id)).toBe('open');
    await teammateIn(page, id);
    await expect(bubbleOf(page, messages[1]).locator('.inclamo-message-heading strong')).toHaveText('Kim Example · Written on monomarket', WAIT);
  });
});

// --- A closed request takes no reply -----------------------------------------------------

test.describe('A closed request takes no reply', () => {
  test('Support answers and closes between two readings', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });

    await monomarket.unread(shop.id);
    await monomarket.buyerWrites(thread, 'Thank you, all is clear.');
    await monomarket.close(thread);
    await monomarket.next();

    const lines = [[ACTIVITY, SAYS.opening], [INCOMING, QUESTION], [INCOMING, 'Thank you, all is clear.'], [ACTIVITY, SAYS.closed]];
    await comes(() => everyLine(id), lines);
    await teammateIn(page, id);
    await expect(page.getByText(SAYS.closed, { exact: true })).toBeVisible(WAIT);
    // It says so once, and leaves the conversation to the team.
    await monomarket.read(shop.id, { times: 6 });
    expect(await everyLine(id)).toEqual(lines);
    expect(await statusOf(id)).toBe('open');
  });

  test('A reply to a closed request', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await monomarket.close(thread);
    await comes(() => everyLine(id), [[ACTIVITY, SAYS.opening], [INCOMING, QUESTION], [ACTIVITY, SAYS.closed]]);
    await teammateIn(page, id);

    await failed(page, await replyOn(page, { text: 'It leaves today.' }), SAYS.noReplyToClosed);

    // The helpdesk knew that one was closed, and does not know it of the next.
    expect(await monomarket.sent()).toEqual([]);
    const next = await newShop();
    const open = await asks(next, 'Is the invoice ready?');
    await openConversation(page, open.id);
    await monomarket.unread(next.shop.id);
    await monomarket.close(open.thread);

    await failed(page, await replyOn(page, { text: 'It is on its way.' }), SAYS.noReplyToClosed);

    expect((await monomarket.sent()).filter(({ outcome }) => outcome !== 'refused')).toEqual([]);
    expect(await monomarket.lines(thread)).toEqual([['support', QUESTION]]);
    expect(await monomarket.lines(open.thread)).toEqual([['support', 'Is the invoice ready?']]);
  });

  test('A request is reopened in the cabinet', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await monomarket.close(thread);
    await comes(() => everyLine(id), [[ACTIVITY, SAYS.opening], [INCOMING, QUESTION], [ACTIVITY, SAYS.closed]]);
    // monomarket's times are whole seconds: what follows is of a later one than
    // the line that says it was closed.
    await monomarket.read(shop.id, { times: 2 });

    await monomarket.reopen(thread, 'The parcel came back.');
    await monomarket.buyerWrites(thread, 'We look into it.');

    const lines = [[ACTIVITY, SAYS.opening], [INCOMING, QUESTION], [ACTIVITY, SAYS.closed], [OUTGOING, 'The parcel came back.'], [INCOMING, 'We look into it.']];
    await comes(() => everyLine(id), lines);
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
    await teammateIn(page, id);
    await arrived(await replyOn(page, { text: 'Thank you.' }));
    expect((await monomarket.lines(thread)).at(-1)).toEqual(['shop', 'Thank you.']);
    await monomarket.read(shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'The parcel came back.'], [INCOMING, 'We look into it.'], [OUTGOING, 'Thank you.']]);
  });
});

// --- A reply goes into the same request ----------------------------------------------------

test.describe('A reply goes into the same request', () => {
  test('The AI agent answers support', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const text = 'It leaves today.';
    await connectAgent(first, [inboxId], { answers: [{ text }] });

    const { thread, id } = await asks({ shop, inboxId }, QUESTION, { title: 'No parcel yet', order: '88120045' });

    const [message] = await agentMessages(first, id);
    await arrived(message);
    const read = await agentReads(first, id);
    expect(read).toMatchObject({ channel: 'monomarket', counterpart: 'platform_support', subject: { type: 'order', id: '88120045', title: 'No parcel yet' } });
    await monomarket.read(shop.id, { times: 2 });
    expect(await monomarket.lines(thread)).toEqual([['support', QUESTION], ['shop', text]]);
    expect(await monomarket.sent()).toHaveLength(1);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
    expect(await statusOf(id)).toBe('pending');
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(bubbleOf(page, message)).toContainText(text, WAIT);
  });

  test('A reply with two files', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);
    const files = [pdfFile(), pictureFile()];

    const message = await replyOn(page, { text: 'The invoice and the parcel.', files });

    await arrived(message);
    expect(await monomarket.sent({ thread })).toEqual([
      expect.objectContaining({
        call: 'send_message', outcome: 'accepted', text: 'The invoice and the parcel.',
        files: files.map(({ name, content_type, bytes }) => ({ name, content_type, size: bytes.length })),
      }),
    ]);
    await monomarket.read(shop.id, { times: 2 });
    expect(await monomarket.lines(thread)).toEqual([['support', QUESTION], ['shop', 'The invoice and the parcel.', ['invoice.pdf', 'box-front.png']]]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'The invoice and the parcel.']]);
  });

  test('A file without a text', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);

    await failed(page, await replyOn(page, { files: [pictureFile()] }), SAYS.textNeeded);
    const video = { name: 'unboxing.mp4', content_type: 'video/mp4', bytes: Buffer.from('\0\0\0\x18ftypmp42\0\0\0\0mp42isom', 'latin1') };
    await failed(page, await replyOn(page, { text: 'This is how it was packed.', files: [video] }), SAYS.noVideo);

    await monomarket.read(shop.id, { times: 2 });
    expect(await monomarket.sent()).toEqual([]);
    expect(await monomarket.lines(thread)).toEqual([['support', QUESTION]]);
  });

  test('A long reply', async ({ page }) => {
    const { shop, inboxId } = await newShop();
    const { thread, id } = await asks({ shop, inboxId });
    await teammateIn(page, id);
    const sentences = Array.from({ length: 30 }, (_, index) => `Point ${index + 10}: the parcel leaves on the next working day and comes in a box of its own.`);
    const text = ['Hello all.', ...sentences].join(' ');
    expect(text).toHaveLength(2500);

    const message = await replyOn(page, { text });

    await arrived(message);
    const parts = (await monomarket.sent({ thread })).map(one => one.text);
    expect(parts).toHaveLength(3);
    for (const part of parts) expect(part.length).toBeLessThanOrEqual(1000);
    expect(parts.join(' ')).toBe(text);
    await monomarket.read(shop.id, { times: 2 });
    expect(await monomarket.lines(thread)).toEqual([['support', QUESTION], ...parts.map(part => ['shop', part])]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
  });
});

// --- The key is used for support requests only ------------------------------------------------

test.describe('The key is used for support requests only', () => {
  test('What monomarket is asked for', async ({ page }) => {
    const place = await newShop();
    // Another shop stays connected: its readings go on after this one's end.
    const other = await newShop();
    const { thread, id } = await asks(place, QUESTION, { order: '88120045', product: '5512' });
    await signIn(page, users.admin);
    await openConversation(page, id);
    await arrived(await replyOn(page, { text: 'It leaves today.', files: [pictureFile()] }));
    await monomarket.close(thread);
    await comes(() => everyLine(id).then(lines => lines.at(-1)), [ACTIVITY, SAYS.closed]);

    await openMarketplaces(page);
    const row = rowOf(page, place.id);
    await inRow(row, 'disconnect').click();
    await page.getByTestId('inclamo-marketplaces-confirm').getByTestId('inclamo-marketplaces-confirm-yes').click();
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    await monomarket.read(other.shop.id, { times: 2 });

    // With its key, and with a key monomarket would not know.
    const calls = (await monomarket.requests()).filter(({ shop }) => shop === null || shop === place.shop.id);
    const kinds = new Set(calls.map(({ method, path }) => `${method} ${path.replaceAll(thread, '{id}')}`));
    expect([...kinds].sort()).toEqual([
      'GET /v1/support-requests',
      'GET /v1/support-requests/{id}',
      'GET /v1/support-requests/{id}/messages',
      'POST /v1/support-requests/{id}/messages',
    ]);
  });
});
