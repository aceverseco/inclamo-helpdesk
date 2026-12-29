// Scenarios of behavior contract `olx-chat`, grouped by requirement. Each test
// is named after its scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, where OLX is the stand-in of
// e2e/stand-in-marketplaces: buyers write there about adverts, the seller
// answers in the app, and it takes a reply as OLX does, fetching the files from
// the addresses it is given. The helpdesk reads it by itself, by the same jobs
// as anywhere, only more often (e2e/marketplaces/compose.yaml). A test waits for
// what it expects, or for readings that have ended; that something does not come
// is shown by the readings after which it is still not there.
//
// Every test starts with no shop connected and makes an OLX account of its own,
// with an inbox of its own, so each can also run alone and the stack can be used
// again. The tests of the block come last: it stops every OLX account of the
// installation for a while.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, openCustomerPane, signIn, users } from '../lib/helpdesk.mjs';
import { messagesOf, standIn } from '../lib/agent.mjs';
import {
  DAY, WAIT, accounts, agentMessages, ago, bubbleOf, connectAgent, connectedAtOlx, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent, disconnectAll,
  failureOn, forgetCalls, inLanguage, inRow, listOf, messageNow, olx, openMarketplaces, pace, pictureFile, pictures, reasonOf, replyOn, retryOn, rowOf, sellerSignsIn, settled,
} from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
// Chatwoot's kinds of messages.
const INCOMING = 0;
const OUTGOING = 1;
const ACTIVITY = 2;

// What the pages say and why a reply did not arrive, as
// shims/app/javascript/dashboard/inclamo/locale and custom/config/locales have
// it: the image the tests run in holds no source of the helpdesk.
const SAYS = {
  advert: title => `OLX: advert "${title}"`,
  advertInUkrainian: title => `OLX: оголошення «${title}»`,
  writtenOnOlx: 'Written on OLX',
  textRequired: 'OLX takes a file only together with a text. Add a few words and send it again.',
  accessEnded: 'OLX no longer lets us in: the access ran out or was taken back. New messages do not come in.',
  reconnected: 'The OLX account is connected again, with its earlier inbox.',
  applicationRefused: 'OLX does not accept the application of this installation. Its operator has to check it. You do not need to sign in again.',
  blocked: time => `OLX takes no requests from this server until ${time}. The accounts stay connected, and the messages will come in afterwards.`,
  // Nobody told this account's time zone, so the clock is named.
  blockedReply: /^OLX takes no requests from this server until (\d{2}:\d{2}) UTC\. The reply was not sent\. Send it again after that\.$/,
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
  await olx.reset();
  for (const api of [first, second]) await disconnectAll(api);
  await disconnectAgent(first);
  await forgetCalls();
});

test.afterAll(async () => {
  await olx.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const QUESTION = 'Is the lamp in stock?';

// Connects an OLX account of the stand-in, in whose inbox the teammate of these
// tests works: { seller, id, inboxId }.
async function connect(seller) {
  const { id, inbox_id: inboxId } = await connectedAtOlx(context, first, seller);
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { seller, id, inboxId };
}
const newAccount = async () => connect(await olx.shop());

// A buyer writes about an advert for the first time: { thread, advert, id }, the
// chat on OLX, what it is about, and the conversation here.
async function asks({ seller, inboxId }, name = 'Marta Example', message = QUESTION) {
  const { thread, advert } = await olx.thread(seller.id, { buyer: { name }, messages: [message] });
  const { id } = await conversationWithBuyer(first, inboxId, name);
  return { thread, advert, id };
}

const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
// What people wrote in a conversation, each as [kind, words].
const messagesIn = async (id, api = first) => (await messagesOf(api, id)).filter(one => one.message_type !== ACTIVITY);
const written = async (id, api) => (await messagesIn(id, api)).map(one => [one.message_type, one.content]);
const holds = (id, expected) => eventually(() => written(id), list => JSON.stringify(list) === JSON.stringify(expected), WAIT);
// What became of each message the helpdesk sent to a chat, the oldest first.
const outcomes = async thread => (await olx.sent({ thread })).map(({ outcome }) => outcome);

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The teammate has the conversation open.
async function teammateIn(page, id) {
  await signIn(page, users.agent);
  await openConversation(page, id);
}

// What the section beside the open conversation says it is about.
async function subjectOn(page) {
  await openCustomerPane(page);
  const card = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading', { hasText: 'Orders' }).first();
  await expect(card).toBeEnabled(WAIT);
  if ((await card.getAttribute('aria-expanded')) === 'false') await card.click();
  return page.getByTestId('inclamo-marketplace-section').getByTestId('inclamo-marketplace-subject');
}

// The page of the shops, read anew, and the row of one.
async function accountOnPage(page, id) {
  await openMarketplaces(page);
  return rowOf(page, id);
}

// A reply that has left whole: the message as it is now.
async function arrived(message) {
  const now = await settled(first, message);
  expect(now.status, reasonOf(now)).toBe('sent');
  expect(reasonOf(now)).toBeFalsy();
  return now;
}
async function failed(message, reason) {
  const now = await settled(first, message);
  expect([now.status, reasonOf(now)]).toEqual(['failed', reason]);
  return now;
}

const shownAsSent = (page, message) => expect(bubbleOf(page, message).locator('.i-lucide-check')).toBeVisible(WAIT);
const headingOf = (page, message) => bubbleOf(page, message).locator('.inclamo-message-heading strong');
const takeOver = page => page.getByRole('button', { name: 'Take over' });

// --- Changes are found by the number of messages --------------------------------

test.describe('Changes are found by the number of messages', () => {
  test('A buyer writes about an advert', async ({ page }) => {
    const { seller, inboxId } = await newAccount();
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/inbox/${inboxId}`);
    const title = 'Desk lamp "Luna", white';
    const from = Date.now();

    const { thread, advert } = await olx.thread(seller.id, { buyer: { name: 'Marta Example' }, advert: { title }, messages: [QUESTION] });

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    // Read here every few seconds, and once a minute elsewhere.
    expect(Date.now() - from).toBeLessThan(60_000);
    await holds(id, [[INCOMING, QUESTION]]);
    const [message] = await messagesIn(id);
    // The list a person has open shows it by itself.
    await page.locator('.reference-row-host').filter({ hasText: 'Marta Example' }).click(WAIT);
    await expect(bubbleOf(page, message)).toContainText(QUESTION, WAIT);
    await expect(headingOf(page, message)).toHaveText('Marta Example');
    const subject = await subjectOn(page);
    await expect(subject).toHaveText(SAYS.advert(title), WAIT);
    await expect(subject).toHaveAttribute('href', advert.url);
    await inLanguage(first, 'uk', async () => {
      await page.reload();
      await expect(subject).toHaveText(SAYS.advertInUkrainian(title), WAIT);
    });
    // The seller still sees at OLX that nobody has read it there.
    await olx.read(seller.id, { times: 2 });
    expect((await olx.dialog(thread)).map(({ read }) => read)).toEqual([false]);
    expect((await olx.requests({ shop: seller.id })).filter(({ method, call }) => method !== 'GET' && call !== 'exchange')).toEqual([]);
  });

  test('A chat far down the list', async () => {
    const seller = await olx.shop();
    // OLX gives fifty at once, here the latest chat first, whoever wrote last.
    await olx.settings({ thread_order: 'created' });
    const [asked, answered] = [ago(3 * DAY), ago(2 * DAY)];
    const chats = [];
    for (let index = 0; index < 60; index += 1) {
      const messages = [{ text: `Question ${index}`, written_at: asked }, { author: 'shop', text: 'Yes, it is.', written_at: answered }];
      chats.push(await olx.thread(seller.id, { buyer: { name: `Buyer ${index} Example` }, messages }));
    }
    const { inboxId } = await connect(seller);
    // Until there is no further page: all the chats are known then.
    const pages = () => olx.requests({ shop: seller.id, call: 'threads' });
    await eventually(pages, list => list.some(({ query }) => query.offset === '60'), WAIT);
    expect(await conversationsIn(first, inboxId)).toEqual([]);

    await olx.buyerWrites(chats[0].thread, 'Then I take two of them.');

    const { id } = await conversationWithBuyer(first, inboxId, 'Buyer 0 Example');
    const all = [[INCOMING, 'Question 0'], [OUTGOING, 'Yes, it is.'], [INCOMING, 'Then I take two of them.']];
    await holds(id, all);
    // Each further page has its turn more than once.
    await olx.read(seller.id, { times: 4 });
    expect(await written(id)).toEqual(all);
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([id]);
  });

  test('A buyer writes while the account is being connected', async () => {
    const seller = await olx.shop();
    for (const name of ['Petro Example', 'Iryna Example', 'Olena Example']) {
      await olx.thread(seller.id, { buyer: { name }, messages: [{ text: 'Is it still for sale?', written_at: ago(3 * DAY) }] });
    }
    const messages = [{ text: QUESTION, written_at: ago(3 * DAY) }, { text: 'I need two of them.', written_at: ago(60) }];
    await olx.thread(seller.id, { buyer: { name: 'Marta Example' }, messages });

    const { inboxId } = await connect(seller);

    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    const both = [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']];
    await holds(id, both);
    const readings = await olx.read(seller.id, { times: 3 });
    expect(readings.map(({ status }) => status)).toEqual(readings.map(() => 200));
    expect((await conversationsIn(first, inboxId)).map(one => one.id)).toEqual([id]);
    expect(await written(id)).toEqual(both);
    expect((await messagesIn(id)).at(-1).created_at).toBe(Date.parse(messages[1].written_at) / 1000);
  });

  test('The seller answers in the OLX app', async ({ page }) => {
    const place = await newAccount();
    await connectAgent(first, [place.inboxId]);
    const { thread, id } = await asks(place, 'Marta Example', { text: QUESTION, written_at: ago(20) });
    expect(await statusOf(id)).toBe('pending');
    await eventually(() => standIn.turns(id), list => list.length === 1);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(takeOver(page)).toBeVisible(WAIT);

    await olx.shopWrites(thread, 'Yes, two are left.');

    await holds(id, [[INCOMING, QUESTION], [OUTGOING, 'Yes, two are left.']]);
    const answer = (await messagesIn(id)).at(-1);
    await expect(headingOf(page, answer)).toHaveText(SAYS.writtenOnOlx, WAIT);
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await expect(takeOver(page)).toHaveCount(0, WAIT);
    // What the buyer writes next is the team's too.
    await olx.buyerWrites(thread, 'I take both.');
    await eventually(() => written(id), list => list.length === 3, WAIT);
    await olx.read(place.seller.id);
    expect(await standIn.turns(id)).toHaveLength(1);
    expect(await statusOf(id)).toBe('open');
  });
});

// --- One chat is one buyer and one advert ------------------------------------------

test.describe('One chat is one buyer and one advert', () => {
  test('One buyer asks about two adverts', async ({ page }) => {
    const { seller, inboxId } = await newAccount();
    const lamp = await olx.thread(seller.id, { buyer: { name: 'Marta Example' }, advert: { title: 'Desk lamp' }, messages: [QUESTION] });
    const kettle = await olx.thread(seller.id, { buyer: lamp.buyer, advert: { title: 'Steel kettle' }, messages: ['Is the kettle new?'] });

    const conversations = await eventually(() => conversationsIn(first, inboxId), list => list.length === 2, WAIT);

    const [contact, ...others] = new Set(conversations.map(({ meta }) => meta.sender.id));
    expect(others).toEqual([]);
    expect(conversations.map(({ meta }) => meta.sender.name)).toEqual(['Marta Example', 'Marta Example']);
    const ids = conversations.map(({ id }) => id).sort();
    expect((await first.get(`/contacts/${contact}/conversations`)).body.payload.map(({ id }) => id).sort()).toEqual(ids);
    const about = async question => {
      for (const id of ids) if ((await written(id)).some(([, words]) => words === question)) return id;
      throw new Error(`no conversation holds "${question}"`);
    };
    const [aboutLamp, aboutKettle] = [await about(QUESTION), await about('Is the kettle new?')];
    await teammateIn(page, aboutKettle);
    await expect(await subjectOn(page)).toHaveText(SAYS.advert('Steel kettle'), WAIT);
    await openConversation(page, aboutLamp);
    await expect(await subjectOn(page)).toHaveText(SAYS.advert('Desk lamp'), WAIT);

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    await arrived(message);
    await olx.shows(lamp.thread, [['buyer', QUESTION], ['shop', 'Yes, two are left.']]);
    await olx.read(seller.id, { times: 2 });
    expect(await olx.lines(kettle.thread)).toEqual([['buyer', 'Is the kettle new?']]);
    expect((await olx.sent()).map(({ thread }) => thread)).toEqual([lamp.thread]);
    expect(await written(aboutLamp)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Yes, two are left.']]);
    expect(await written(aboutKettle)).toEqual([[INCOMING, 'Is the kettle new?']]);
  });

  test("The seller writes about somebody else's advert", async () => {
    const { seller, inboxId } = await newAccount();
    // A chat that is there at the first reading, and read, is not looked into.
    await olx.read(seller.id);
    const { thread } = await olx.thread(seller.id, {
      buyer: { name: 'Petro Example' },
      advert: { title: 'Used shelves', own: false },
      messages: [{ author: 'shop', text: 'Are the shelves still there?', written_at: ago(30) }],
    });
    // The helpdesk has looked into it before the answer comes.
    await eventually(() => olx.requests({ thread, call: 'messages' }), list => list.length > 0, WAIT);
    await olx.read(seller.id);

    await olx.buyerWrites(thread, 'Yes, they are.');

    await eventually(() => olx.requests({ thread, call: 'messages' }), list => list.length > 1, WAIT);
    await olx.read(seller.id, { times: 2 });
    expect(await conversationsIn(first, inboxId)).toEqual([]);
    // The same readings do bring a buyer.
    await asks({ seller, inboxId });
    expect(await conversationsIn(first, inboxId)).toHaveLength(1);
  });
});

// --- A message to OLX always has a text ----------------------------------------------

test.describe('A message to OLX always has a text', () => {
  test('A reply with a text and two pictures', async ({ page }) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    const files = [pictureFile(), pictureFile('box-side.png', 'side')];

    const message = await replyOn(page, { text: 'Here it is, from two sides.', files });

    await arrived(message);
    await shownAsSent(page, message);
    const dialog = [['buyer', QUESTION], ['shop', 'Here it is, from two sides.', ['box-front.png', 'box-side.png']]];
    await olx.shows(thread, dialog);
    const [sent, ...more] = await olx.sent({ thread });
    expect(more).toEqual([]);
    expect(sent).toMatchObject({ call: 'send_message', text: 'Here it is, from two sides.', outcome: 'accepted' });
    // OLX fetched both whole.
    expect(sent.files.map(({ name, content_type, size }) => [name, content_type, size])).toEqual(files.map(({ name, content_type, bytes }) => [name, content_type, bytes.length]));
    // One message here too, also after it was read back.
    await olx.read(place.seller.id, { times: 2 });
    expect(await olx.lines(thread)).toEqual(dialog);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Here it is, from two sides.']]);
    expect((await messageNow(first, message)).attachments).toHaveLength(2);
    // Chatwoot tells the open page of it before the files are stored.
    await page.reload();
    await expect(bubbleOf(page, message).locator('img.skip-context-menu')).toHaveCount(2, WAIT);
  });

  test('A picture without a text', async ({ page }) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);

    const message = await replyOn(page, { files: [pictureFile()] });

    await failed(message, SAYS.textRequired);
    await failureOn(page, message, SAYS.textRequired);
    await olx.read(place.seller.id, { times: 2 });
    expect(await olx.sent()).toEqual([]);
    expect(await olx.lines(thread)).toEqual([['buyer', QUESTION]]);
  });

  test('Somebody changes the address of a file', async ({ page, request }) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    const picture = pictureFile();
    await arrived(await replyOn(page, { text: 'Here it is.', files: [picture] }));
    const [{ files: [{ url: address }] }] = await olx.sent({ thread });
    // `request` has no cookie of the helpdesk, and no redirect is followed.
    const open = url => request.get(url, { maxRedirects: 0, failOnStatusCode: false });

    const given = await open(address);

    expect([given.status(), given.headers()['content-type']]).toEqual([200, 'image/png']);
    expect(Buffer.compare(await given.body(), picture.bytes)).toBe(0);
    // The signature stands after two hyphens, before the file's name.
    const [, before, signature, after] = address.match(/^(.+--)([0-9a-f]{40,})(\/[^/]+)$/);
    for (const index of [0, signature.length - 1]) {
      const other = signature[index] === '0' ? '1' : '0';
      const changed = await open(`${before}${signature.slice(0, index)}${other}${signature.slice(index + 1)}${after}`);
      expect(changed.status()).toBe(404);
      expect((await changed.body()).includes(picture.bytes.subarray(0, 64))).toBe(false);
    }
  });

  test('OLX does not name the message it took', async ({ page }) => {
    const place = await newAccount();
    const text = 'Yes, two are left.';
    await connectAgent(first, [place.inboxId], { answers: [{ text }] });
    await olx.settings({ sent_answer: 'empty' });

    const { thread, id } = await asks(place);

    const [message] = await agentMessages(first, id);
    await arrived(message);
    await olx.shows(thread, [['buyer', QUESTION], ['shop', text]]);
    await olx.read(place.seller.id, { times: 3 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
    expect(await outcomes(thread)).toEqual(['accepted']);
    expect(await statusOf(id)).toBe('pending');
    expect(await standIn.turns(id)).toHaveLength(1);
    // It is known by the name the chat shows, which the answer did not tell.
    const [, own] = await olx.dialog(thread);
    expect(await messageNow(first, message)).toMatchObject({ status: 'sent', source_id: own.id });
    await signIn(page, users.admin);
    await openConversation(page, id);
    await shownAsSent(page, message);
    await expect(takeOver(page)).toBeVisible(WAIT);
  });
});

// --- Access is kept without the seller -------------------------------------------------

test.describe('Access is kept without the seller', () => {
  test('The access runs out', async ({ page }) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    // All in the moment the teammate presses Send.
    await page.route(/\/conversations\/\d+\/messages$/, async route => {
      if (route.request().method() !== 'POST') return route.fallback();
      await olx.next({ call: 'renew', answer: 'hold' });
      await olx.access(place.seller.id, { expires_in: 0 });
      await olx.buyerWrites(thread, 'I need two of them.');
      return route.continue();
    });

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    // OLX keeps the new access back until the reading and the reply have both
    // been refused with the old one.
    const refused = async () => (await olx.requests({ shop: place.seller.id })).filter(({ status }) => status === 401).map(({ call }) => call);
    await eventually(refused, calls => ['threads', 'send_message'].every(call => calls.includes(call)), { ...WAIT, every: 250 });
    expect((await olx.requests({ call: 'renew' })).map(({ outcome }) => outcome)).toEqual(['held']);
    await olx.next();
    await arrived(message);
    await eventually(() => messagesIn(id), list => list.length === 3, WAIT);
    await olx.read(place.seller.id, { times: 3 });
    const messages = await written(id);
    expect(messages).toEqual(expect.arrayContaining([[INCOMING, QUESTION], [INCOMING, 'I need two of them.'], [OUTGOING, 'Yes, two are left.']]));
    expect(messages).toHaveLength(3);
    expect(await outcomes(thread)).toEqual(['refused', 'accepted']);
    expect(await olx.lines(thread)).toEqual([['buyer', QUESTION], ['buyer', 'I need two of them.'], ['shop', 'Yes, two are left.']]);
    expect((await olx.requests({ call: 'renew' })).map(({ status }) => status)).toEqual([200]);
    expect(await connectionOf(first, place.id)).toMatchObject({ status: 'connected', problem: null });
  });

  test('The seller takes the access back at OLX', async ({ page }, info) => {
    const place = await newAccount();
    await connectAgent(first, [place.inboxId]);
    const { thread, id } = await asks(place);
    expect(await statusOf(id)).toBe('pending');
    await signIn(page, users.admin);

    await olx.access(place.seller.id, { removed: true });
    await olx.buyerWrites(thread, 'I need two of them.');

    // The AI agent cannot answer there any more.
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    const row = await accountOnPage(page, place.id);
    await expect(row).toHaveAttribute('data-status', 'refused');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.accessEnded);
    await pictures(page, info, 'access-ended');
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);

    await sellerSignsIn(page, place.seller.id);
    await inRow(row, 'sign-in-again').click();
    await page.getByTestId('inclamo-marketplaces-sign-in-go').click();

    await expect(page.getByTestId('inclamo-marketplaces-done')).toHaveText(SAYS.reconnected, WAIT);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
    const both = [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']];
    await holds(id, both);
    await olx.read(place.seller.id, { times: 2 });
    expect(await written(id)).toEqual(both);
    expect((await conversationsIn(first, place.inboxId)).map(one => one.id)).toEqual([id]);
    expect(await connectionOf(first, place.id)).toMatchObject({ status: 'connected', inbox_id: place.inboxId });
  });

  test("OLX refuses the installation's application", async ({ page }, info) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await signIn(page, users.admin);

    // An access that was given already works until it ends.
    await olx.application('inactive');
    await olx.access(place.seller.id, { expires_in: 0 });
    await olx.buyerWrites(thread, 'I need two of them.');

    await eventually(() => connectionOf(first, place.id), ({ problem }) => problem === 'application_refused', WAIT);
    let row = await accountOnPage(page, place.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveText(SAYS.applicationRefused);
    await pictures(page, info, 'application-refused');
    // It is tried again and again.
    const renewals = await eventually(() => olx.requests({ call: 'renew' }), list => list.length > 2, WAIT);
    expect(renewals.map(({ status }) => status)).toEqual(renewals.map(() => 401));
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);

    await olx.application('active');

    const both = [[INCOMING, QUESTION], [INCOMING, 'I need two of them.']];
    await holds(id, both);
    await olx.read(place.seller.id, { times: 2 });
    expect(await written(id)).toEqual(both);
    row = await accountOnPage(page, place.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
    // Nobody signed in but the one who connected the account.
    expect(await olx.requests({ call: 'exchange' })).toHaveLength(1);
  });
});

// --- The limit of the server's address is shared ------------------------------------------

test.describe("The limit of the server's address is shared", () => {
  const PAUSE = pace.olxPause * 1000;
  const UNTIL_OVER = { timeout: PAUSE + WAIT.timeout };
  // A call that was on its way already when OLX shut the address out.
  const ON_ITS_WAY = 1000;
  const clock = time => new Date(time).toISOString().slice(11, 16);

  // OLX answers the account's next call with its page about a blocked address,
  // and nothing else that way: when that was, and until when the page says that
  // the helpdesk waits.
  async function shutOut({ seller, id }) {
    await olx.next({ call: '*', shop: seller.id, answer: 'refuse', error: 'blocked' });
    const { problem_until: until } = await eventually(() => connectionOf(first, id), ({ problem }) => problem === 'address_blocked', { ...WAIT, every: 250 });
    const [{ at }, ...more] = (await olx.requests()).filter(({ status }) => status === 403);
    expect(more).toEqual([]);
    return { at: Date.parse(at), until };
  }

  // The tests after these need OLX again, also when one of these has failed.
  test.afterEach(async () => {
    await olx.next();
    await eventually(() => listOf(first), ({ connections }) => connections.every(({ problem }) => problem !== 'address_blocked'), UNTIL_OVER);
  });

  test("OLX blocks the server's address", async ({ page }, info) => {
    const hers = await newAccount();
    // Of another account of the installation, behind the same address.
    const seller = await olx.shop();
    const { id: other, inbox_id: otherInbox } = await connectedAtOlx(context, second, seller);
    for (const shop of [hers.seller.id, seller.id]) await olx.read(shop);
    await signIn(page, users.admin);

    const { at, until } = await shutOut(hers);
    await olx.thread(hers.seller.id, { buyer: { name: 'Marta Example' }, messages: [QUESTION] });
    await olx.thread(seller.id, { buyer: { name: 'Petro Example' }, messages: ['Do you have kettles?'] });

    // In whole minutes, and not before the wait is over.
    expect(Date.parse(until) - (at + PAUSE)).toBeGreaterThanOrEqual(0);
    expect(Date.parse(until) - (at + PAUSE)).toBeLessThan(62_000);
    let row = await accountOnPage(page, hers.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    const time = await page.evaluate(value => new Date(value).toLocaleString('en-US', { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }), until);
    await expect(inRow(row, 'problem')).toHaveText(SAYS.blocked(time));
    await pictures(page, info, 'blocked');
    expect(await connectionOf(second, other)).toMatchObject({ status: 'connected', problem: 'address_blocked', problem_until: until });
    expect(await conversationsIn(first, hers.inboxId)).toEqual([]);
    expect(await conversationsIn(second, otherInbox)).toEqual([]);

    const { id } = await conversationWithBuyer(first, hers.inboxId, 'Marta Example', undefined, UNTIL_OVER);
    const { id: his } = await conversationWithBuyer(second, otherInbox, 'Petro Example', undefined, UNTIL_OVER);
    const later = (await olx.requests()).map(call => Date.parse(call.at) - at).filter(after => after > ON_ITS_WAY);
    expect(Math.min(...later)).toBeGreaterThanOrEqual(PAUSE);
    for (const shop of [hers.seller.id, seller.id]) await olx.read(shop, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);
    expect(await written(his, second)).toEqual([[INCOMING, 'Do you have kettles?']]);
    expect(await conversationsIn(first, hers.inboxId)).toHaveLength(1);
    expect(await conversationsIn(second, otherInbox)).toHaveLength(1);
    row = await accountOnPage(page, hers.id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'problem')).toHaveCount(0);
  });

  test('A reply during the wait', async ({ page }) => {
    const place = await newAccount();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    const { until } = await shutOut(place);

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    const now = await settled(first, message);
    expect(now.status).toBe('failed');
    expect(reasonOf(now)).toMatch(SAYS.blockedReply);
    // What is left of the wait is told in whole seconds, so it may end a minute later.
    const [, told] = reasonOf(now).match(SAYS.blockedReply);
    expect([clock(until), clock(Date.parse(until) + 60_000)]).toContain(told);
    await failureOn(page, message, reasonOf(now));
    expect(await olx.sent()).toEqual([]);

    // The wait is over and the account is read: the reply still waits for a person.
    await olx.read(place.seller.id, { times: 2, ...UNTIL_OVER });
    expect(await olx.sent()).toEqual([]);
    expect((await messageNow(first, message)).status).toBe('failed');
    await retryOn(page, message);
    await arrived(message);
    const dialog = [['buyer', QUESTION], ['shop', 'Yes, two are left.']];
    await olx.shows(thread, dialog);
    await shownAsSent(page, message);
    await olx.read(place.seller.id, { times: 2 });
    expect(await olx.lines(thread)).toEqual(dialog);
    expect(await outcomes(thread)).toEqual(['accepted']);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Yes, two are left.']]);
  });
});
