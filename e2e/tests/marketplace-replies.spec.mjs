// Scenarios of behavior contract `marketplace-replies`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Prom is
// the stand-in of e2e/stand-in-marketplaces, which tells what the helpdesk sent
// and what the buyer has before him, and refuses, loses or delays a message when
// it is told to. Rozetka is there too, for the platform that checks a reply after
// it took it: the check waits until the test decides. The AI agent is that of e2e/stand-in-agent, and says what the
// test gives it. A teammate answers on the page. A message reads "sent" from the
// start, as every message of Chatwoot does while a channel works, so a test
// waits until its reply has come to an end; what is looked for after 15, 45 and
// 120 seconds elsewhere is looked for every two seconds here
// (e2e/marketplaces/compose.yaml).
//
// Every test starts with no shop connected and makes one of its own, with an
// inbox of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, signIn, users } from '../lib/helpdesk.mjs';
import { messagesOf, standIn } from '../lib/agent.mjs';
import {
  CONNECTIONS, WAIT, accounts, agentHolds, agentMessages, agentReads, agentSpeaks, ago, asSent, bubbleOf, connectAgent, connected, conversationWithBuyer, disconnectAgent,
  disconnectAll, failureOn, forgetCalls, messageNow, pdfFile, pictureFile, prom, reasonOf, replyAs, replyOn, retryOn, rozetka, settled, shopWithBuyers,
} from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
// Chatwoot's kinds of messages.
const INCOMING = 0;
const OUTGOING = 1;
const ACTIVITY = 2;
const TEMPLATE = 3;

// Why a reply did not arrive, as custom/config/locales/en.yml has it: the image
// the tests run in holds no source of the helpdesk.
const SAYS = {
  file: 'Prom.ua does not take the file "price.txt": only JPG, PNG, PDF up to 10 MB. Nothing was sent.',
  notArrived: 'The reply is not in the dialog on Prom.ua. You can send it again.',
  unknown: 'We could not check whether Prom.ua took the reply. Look there before sending again.',
  refused: words => `Prom.ua refused the reply: ${words}`,
  oneOfTwo: reason => `${reason}. 1 of 2 parts were sent. Sending again sends the rest.`,
  answeredAlready: "The shop has already answered on Prom.ua, so the AI agent's reply was not sent.",
  notRead: "We could not read the dialog on Prom.ua, so the AI agent's reply was not sent.",
  notConnected: 'The shop is not connected, so the reply was not sent. An administrator can connect it in Settings, Marketplaces.',
  noRight: 'The key may not send messages. Open "Chat: read and write" in the Prom.ua cabinet.',
  slowDown: 'Prom.ua asks us to slow down, so the reply was not sent. Send it again in a minute.',
  blockedAutomatically: 'Rozetka blocked this reply: the automatic check did not let it through. Write a new text.',
  blockedByModerator: 'Rozetka blocked this reply: a moderator did not let it through. Write a new text.',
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

// A connected shop, in whose inbox the teammate of these tests works:
// { shop, id, inboxId }.
async function newShop() {
  const shop = await shopWithBuyers();
  const { id, inbox_id: inboxId } = await connected(first, shop);
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
  return { shop, id, inboxId };
}

// A buyer the shop knows and who has written nothing yet, so that a test can say
// first how the replies in this dialog are met: its name on Prom.
const dialogOf = async (shop, name) => (await prom.thread(shop.id, { buyer: { name } })).thread;

// A buyer asks: { thread, id }, the dialog on Prom and the conversation here.
async function asks({ shop, inboxId }, name = 'Marta Example', text = QUESTION) {
  const thread = await dialogOf(shop, name);
  await prom.buyerWrites(thread, text);
  const { id } = await conversationWithBuyer(first, inboxId, name);
  return { thread, id };
}

const statusOf = async id => (await first.get(`/conversations/${id}`)).body.status;
const messagesIn = async id => (await messagesOf(first, id)).filter(one => one.message_type !== ACTIVITY);
// What people wrote in a conversation, each as [kind, words].
const written = async id => (await messagesIn(id)).map(one => [one.message_type, one.content]);
// What became of each message the helpdesk sent in a dialog, the oldest first.
const outcomes = async thread => (await prom.sent({ thread })).map(({ outcome }) => outcome);
const textsSent = async thread => (await prom.sent({ thread })).map(({ text }) => text);

async function openConversation(page, id) {
  await page.goto(`/app/accounts/${accounts.first}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible(WAIT);
}

// The teammate has the conversation open.
async function teammateIn(page, id) {
  await signIn(page, users.agent);
  await openConversation(page, id);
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
const takeOver = page => page.getByRole('button', { name: 'Take over' });

// --- A reply reaches the dialog it answers ------------------------------------

test.describe('A reply reaches the dialog it answers', () => {
  test('A teammate answers a buyer', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    const other = await asks(place, 'Petro Example', 'Do you have kettles?');
    await teammateIn(page, id);
    // The marks of bold are the reply box's; signs that only look like marks are
    // the teammate's own.
    const text = 'Yes, two are left: 60*20 cm, white, item lamp_60_w.';

    const message = await replyOn(page, { text: text.replace('white', '**white**') });

    await arrived(message);
    await shownAsSent(page, message);
    await expect(bubbleOf(page, message).locator('strong', { hasText: 'white' })).toBeVisible();
    const dialog = [['buyer', QUESTION], ['shop', text]];
    await prom.shows(thread, dialog);
    expect(await prom.sent({ thread })).toEqual([expect.objectContaining({ call: 'send_message', text, outcome: 'accepted' })]);
    // Nothing more leaves for it, and nothing for anybody else.
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.lines(thread)).toEqual(dialog);
    expect(await prom.lines(other.thread)).toEqual([['buyer', 'Do you have kettles?']]);
    expect(await prom.sent()).toHaveLength(1);
    expect((await messageNow(first, message)).status).toBe('sent');
  });

  test('A reply with a text and a picture', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    const picture = pictureFile();

    const message = await replyOn(page, { text: 'Here it is.', files: [picture] });

    await arrived(message);
    const dialog = [['buyer', QUESTION], ['shop', 'Here it is.'], ['shop', ['box-front.png']]];
    await prom.shows(thread, dialog);
    const [words, file, ...more] = await prom.sent({ thread });
    expect(more).toEqual([]);
    expect(words).toMatchObject({ call: 'send_message', text: 'Here it is.', files: [] });
    // The picture as it was attached, to the last byte.
    expect(file).toMatchObject({ call: 'send_attachments', text: null, attachments_type: 'IMAGE', files: [asSent(picture)] });
    // One message with both. Chatwoot tells the open page of it before the file is
    // stored, and may not show the picture there until the page is opened anew.
    await page.reload();
    await expect(bubbleOf(page, message)).toContainText('Here it is.', WAIT);
    await expect(bubbleOf(page, message).locator('img.skip-context-menu')).toBeVisible(WAIT);
    await prom.read(place.shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Here it is.']]);

    // Several files and no text: in the order they were attached in.
    const files = [pdfFile(), pictureFile('box-side.png', 'side')];
    await arrived(await replyOn(page, { files }));
    await prom.shows(thread, [...dialog, ['shop', ['invoice.pdf']], ['shop', ['box-side.png']]]);
    const sent = (await prom.sent({ thread })).slice(2);
    expect(sent.map(one => [one.attachments_type, one.files])).toEqual([['FILE', [asSent(files[0])]], ['IMAGE', [asSent(files[1])]]]);
    await prom.read(place.shop.id, { times: 2 });
    expect(await messagesIn(id)).toHaveLength(3);
  });

  test('A private note', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);

    const note = await replyOn(page, { text: 'I look in the storeroom.', note: true });

    expect(note.private).toBe(true);
    // A reply after it leaves, and the note has not left before it.
    await arrived(await replyOn(page, { text: 'Yes, two are left.' }));
    await prom.read(place.shop.id, { times: 2 });
    expect(await textsSent(thread)).toEqual(['Yes, two are left.']);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', 'Yes, two are left.']]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'I look in the storeroom.'], [OUTGOING, 'Yes, two are left.']]);
  });

  test('Our own reply is read back', async ({ page }) => {
    const place = await newShop();
    const text = 'Yes, two are left.';
    await connectAgent(first, [place.inboxId], { answers: [{ text }] });
    // Prom's pages disagree on where the number of a sent message stands, and do
    // not say that the dialog shows it under that number.
    const answers = [
      ['Marta Example', { message_id: 'data' }],
      ['Petro Example', { message_id: 'top' }],
      ['Iryna Example', { message_id: 'none' }],
      ['Olena Example', { own_id: 'other', message_id: 'data' }],
    ];
    const conversations = [];
    for (const [name, settings] of answers) {
      await prom.settings(settings);
      const { thread, id } = await asks(place, name);
      const [message] = await agentMessages(first, id);
      await arrived(message);
      conversations.push({ thread, id, message });
    }

    const readings = await prom.read(place.shop.id, { times: 3 });

    expect(readings.map(({ status }) => status)).toEqual(readings.map(() => 200));
    for (const { thread, id, message } of conversations) {
      expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', text]]);
      expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
      expect(await statusOf(id)).toBe('pending');
      expect(await standIn.turns(id)).toHaveLength(1);
      // It is known by the number the dialog shows, whatever the answer named.
      const [, own] = await prom.dialog(thread);
      expect(await messageNow(first, message)).toMatchObject({ status: 'sent', source_id: String(own.id) });
    }
    await signIn(page, users.admin);
    await openConversation(page, conversations[0].id);
    await expect(takeOver(page)).toBeVisible(WAIT);
  });

  test('A buyer writes just before our reply', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    await prom.unread(place.shop.id);
    const at = ago(2);

    await prom.buyerWrites(thread, 'I need two of them.', { written_at: at });
    const message = await replyOn(page, { text: 'Yes, it is.' });

    await arrived(message);
    expect((await written(id)).map(([, words]) => words)).not.toContain('I need two of them.');
    await prom.next();
    await eventually(() => messagesIn(id), list => list.length === 3, WAIT);
    await prom.read(place.shop.id, { times: 2 });
    const messages = await messagesIn(id);
    expect(messages.map(one => [one.message_type, one.content])).toEqual(expect.arrayContaining([[INCOMING, QUESTION], [INCOMING, 'I need two of them.'], [OUTGOING, 'Yes, it is.']]));
    expect(messages).toHaveLength(3);
    expect(messages.find(one => one.content === 'I need two of them.').created_at).toBe(Date.parse(at) / 1000);
    await expect(page.locator('[id^="message"]').filter({ hasText: 'I need two of them.' })).toHaveCount(1, WAIT);
  });
});

// --- The platform's rules are checked before anything leaves --------------------

test.describe("The platform's rules are checked before anything leaves", () => {
  test('A long reply', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    const sentences = Array.from({ length: 37 }, (_, index) => `Point ${index + 10}: the lamp leaves on the next working day and comes in a box of its own.`);
    const text = ['Hi!', ...sentences].join(' ');
    expect(text).toHaveLength(3000);

    const message = await replyOn(page, { text });

    await arrived(message);
    const parts = await textsSent(thread);
    expect(parts).toHaveLength(2);
    for (const part of parts) {
      expect(part.length).toBeLessThanOrEqual(2000);
      expect(part).toMatch(/^(?:Hi! )?Point .*\.$/);
    }
    expect(parts.join(' ')).toBe(text);
    await prom.shows(thread, [['buyer', QUESTION], ...parts.map(part => ['shop', part])]);
    await prom.read(place.shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
  });

  test('A file the platform does not take', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'Here are the prices.', files: [{ name: 'price.txt', content_type: 'text/plain', bytes: Buffer.from('Lamp: 100\n') }] });

    await failed(message, SAYS.file);
    await failureOn(page, message, SAYS.file);
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.sent()).toEqual([]);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION]]);
  });

  test('The AI agent writes with markup', async () => {
    const place = await newShop();
    const text = '## Delivery\n\nYes, **two are left**.\n\n- by post\n- by courier\n\nSee *you* soon.';
    await connectAgent(first, [place.inboxId], { answers: [{ text }] });

    const { thread, id } = await asks(place);

    const [message] = await agentMessages(first, id);
    await arrived(message);
    const [, [author, words]] = await prom.lines(thread);
    expect(author).toBe('shop');
    expect(words.split(/\s+/).filter(word => /\w/.test(word)).join(' ')).toBe('Delivery Yes, two are left. by post by courier See you soon.');
    expect(words).not.toMatch(/[#*]/);
    // Each on a line of its own, as it was.
    expect(words.split(/\n+/)).toHaveLength(5);
    expect(await statusOf(id)).toBe('pending');
  });
});

// --- An uncertain send is settled by reading the dialog --------------------------

test.describe('An uncertain send is settled by reading the dialog', () => {
  test('The platform took the reply and did not answer', async ({ page }) => {
    const place = await newShop();
    // Taken, each in its own way: the connection breaks at once; the message
    // turns up only after the first look; the answer comes too late; a gateway
    // answers in place of Prom.
    const ways = [
      ['Marta Example', { answer: 'drop_answer' }],
      ['Petro Example', { answer: 'drop_answer', perform: 'late', ms: 3000 }],
      ['Iryna Example', { answer: 'hold' }],
      ['Olena Example', { answer: 'refuse', status: 504, perform: true }],
    ];
    const dialogs = [];
    for (const [name] of ways) dialogs.push(await asks(place, name));
    await teammateIn(page, dialogs[0].id);
    // The readings of the shop bring nothing: only a look can settle it.
    await prom.unread(place.shop.id, ...ways.map(([, how], index) => ({ call: 'send_message', thread: dialogs[index].thread, ...how })));

    const text = 'Yes, two are left.';
    const messages = [await replyOn(page, { text })];
    for (const { id } of dialogs.slice(1)) messages.push(await replyAs(agent, id, { text }));

    for (const message of messages) await arrived(message);
    await shownAsSent(page, messages[0]);
    const once = [['buyer', QUESTION], ['shop', text]];
    for (const { thread } of dialogs) expect(await prom.lines(thread)).toEqual(once);
    // Neither the shop's own readings nor what comes late changes that.
    await prom.next();
    await prom.read(place.shop.id, { times: 3 });
    for (const [index, { thread, id }] of dialogs.entries()) {
      expect(await prom.lines(thread)).toEqual(once);
      expect(await outcomes(thread)).toEqual(['accepted']);
      expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);
      expect((await messageNow(first, messages[index])).status).toBe('sent');
    }
    await expect(bubbleOf(page, messages[0])).not.toContainText('Failed to send');
  });

  test('The reply did not arrive', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    const unsure = await asks(place, 'Petro Example');
    await teammateIn(page, id);
    await prom.next({ call: 'send_message', thread, answer: 'drop_answer', perform: false });
    const text = 'Yes, two are left.';

    const message = await replyOn(page, { text });

    await failed(message, SAYS.notArrived);
    await failureOn(page, message, SAYS.notArrived);
    // It was looked for, more than once, and not sent again meanwhile.
    expect(await outcomes(thread)).toEqual(['lost']);
    const [lost] = await prom.sent({ thread });
    expect((await prom.looks(thread)).filter(({ at }) => at > lost.at).length).toBeGreaterThanOrEqual(3);
    await retryOn(page, message);
    await arrived(message);
    const once = [['buyer', QUESTION], ['shop', text]];
    await prom.shows(thread, once);
    await shownAsSent(page, message);
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.lines(thread)).toEqual(once);
    expect(await outcomes(thread)).toEqual(['lost', 'accepted']);
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, text]]);

    // One that did arrive while nobody could look: Retry finds it there.
    await openConversation(page, unsure.id);
    await prom.unread(
      place.shop.id,
      { call: 'send_message', thread: unsure.thread, answer: 'drop_answer' },
      { call: 'messages_history', thread: unsure.thread, answer: 'refuse', status: 503, times: 'always' }
    );
    const doubted = await replyOn(page, { text });
    await failed(doubted, SAYS.unknown);
    await failureOn(page, doubted, SAYS.unknown);
    await prom.unread(place.shop.id);
    await retryOn(page, doubted);
    await arrived(doubted);
    expect(await outcomes(unsure.thread)).toEqual(['accepted']);
    expect(await prom.lines(unsure.thread)).toEqual(once);
  });

  test('The picture was refused after the text left', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    await prom.next({ call: 'send_attachments', thread, answer: 'refuse', message: 'Files are not taken now' });
    const picture = pictureFile();

    const message = await replyOn(page, { text: 'Here it is.', files: [picture] });

    const reason = SAYS.oneOfTwo(SAYS.refused('Files are not taken now'));
    await failed(message, reason);
    await failureOn(page, message, reason);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', 'Here it is.']]);
    await retryOn(page, message);
    await arrived(message);
    await prom.shows(thread, [['buyer', QUESTION], ['shop', 'Here it is.'], ['shop', ['box-front.png']]]);
    expect((await prom.sent({ thread })).map(({ call, outcome }) => [call, outcome])).toEqual([
      ['send_message', 'accepted'],
      ['send_attachments', 'refused'],
      ['send_attachments', 'accepted'],
    ]);
    await prom.read(place.shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Here it is.']]);
  });
});

// --- The AI agent answers first and stops in time ----------------------------------

test.describe('The AI agent answers first and stops in time', () => {
  test('The AI agent answers in a ticked inbox', async ({ page }) => {
    const place = await newShop();
    const text = 'Yes, two are left.';
    const ordinary = await first.inbox([first.userId]);
    await connectAgent(first, [ordinary.id], { answers: [{ text }] });
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/settings/ai-agent`);
    const view = page.getByTestId('inclamo-ai-page');
    await view.getByTestId(`inclamo-ai-inbox-${place.inboxId}`).locator('input').check(WAIT);
    await view.getByTestId('inclamo-ai-save').click();
    await expect(view.getByTestId(`inclamo-ai-connected-${place.inboxId}`)).toBeVisible(WAIT);

    const { thread, id } = await asks(place);

    const [message] = await agentMessages(first, id);
    await arrived(message);
    await prom.shows(thread, [['buyer', QUESTION], ['shop', text]]);
    await openConversation(page, id);
    await expect(takeOver(page)).toBeVisible(WAIT);
    await expect(bubbleOf(page, message)).toContainText(text);
    await prom.read(place.shop.id, { times: 2 });
    expect(await statusOf(id)).toBe('pending');
    expect(await outcomes(thread)).toEqual(['accepted']);
  });

  test('An inbox that is not ticked', async ({ page }) => {
    const place = await newShop();
    const ordinary = await first.inbox([first.userId]);
    // This agent answers whatever it is asked.
    await connectAgent(first, [ordinary.id], { quiet: false });

    const { thread, id } = await asks(place);

    expect(await statusOf(id)).toBe('open');
    // It is at work meanwhile: the same question in its own inbox is answered.
    const own = await first.conversation(ordinary, { name: 'Customer Example', email: `customer-${Date.now()}@example.test`, message: QUESTION });
    await agentMessages(first, own.id);
    await prom.read(place.shop.id, { times: 2 });
    expect(await standIn.turns(id)).toEqual([]);
    expect(await written(id)).toEqual([[INCOMING, QUESTION]]);
    expect(await statusOf(id)).toBe('open');
    expect(await prom.sent()).toEqual([]);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION]]);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(page.getByRole('button', { name: 'Resolve', exact: true }).first()).toBeVisible(WAIT);
    await expect(takeOver(page)).toHaveCount(0);
  });

  test('The shop answered first', async ({ page }) => {
    const place = await newShop();
    await connectAgent(first, [place.inboxId], { answers: [{ text: 'Yes, two are left.', hold: true }] });
    const { thread, id } = await asks(place);
    const closed = await asks(place, 'Petro Example');
    await agentHolds(id);
    await agentHolds(closed.id);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await expect(takeOver(page)).toBeVisible(WAIT);
    // The helpdesk learns of the shop's answer only by looking before the reply.
    // Of the other dialog it learns nothing at all.
    await prom.unread(place.shop.id, { call: 'messages_history', thread: closed.thread, answer: 'refuse', status: 503, times: 'always' });
    await prom.shopWrites(thread, 'One is left, shall I keep it for you?');

    expect(await agentSpeaks(id)).toBe(201);

    const [message] = await agentMessages(first, id);
    await failed(message, SAYS.answeredAlready);
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await failureOn(page, message, SAYS.answeredAlready);
    await expect(takeOver(page)).toHaveCount(0);
    const [unread] = await agentMessages(first, closed.id);
    await failed(unread, SAYS.notRead);
    await eventually(() => statusOf(closed.id), status => status === 'open', WAIT);
    expect(await prom.sent()).toEqual([]);
    await prom.next();
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.sent()).toEqual([]);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', 'One is left, shall I keep it for you?']]);
    expect((await written(id)).filter(([, words]) => words === 'One is left, shall I keep it for you?')).toHaveLength(1);
    expect((await messageNow(first, message)).status).toBe('failed');
  });

  test("The AI agent's reply is refused", async ({ page }) => {
    const place = await newShop();
    const thread = await dialogOf(place.shop, 'Marta Example');
    await connectAgent(first, [place.inboxId], { answers: [{ text: 'Yes, two are left.' }] });
    await prom.next({ call: 'send_message', thread, answer: 'refuse', message: 'The room is banned' });

    await prom.buyerWrites(thread, QUESTION);

    const { id } = await conversationWithBuyer(first, place.inboxId, 'Marta Example');
    const [message] = await agentMessages(first, id);
    await failed(message, SAYS.refused('The room is banned'));
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await failureOn(page, message, SAYS.refused('The room is banned'));
    await expect(takeOver(page)).toHaveCount(0);
    await prom.read(place.shop.id, { times: 2 });
    expect(await outcomes(thread)).toEqual(['refused']);
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION]]);
    // The next question is the team's.
    await prom.buyerWrites(thread, 'Are you there?');
    await eventually(() => written(id), list => list.length === 3, WAIT);
    await prom.read(place.shop.id);
    expect(await standIn.turns(id)).toHaveLength(1);
  });
});

// --- Automatic texts leave only where the platform allows them ------------------------

test.describe('Automatic texts leave only where the platform allows them', () => {
  test('A greeting on Prom', async () => {
    const place = await newShop();
    const greeting = 'Good day! We answer within an hour.';
    expect((await first.patch(`/inboxes/${place.inboxId}`, { greeting_enabled: true, greeting_message: greeting })).status).toBe(200);

    const { thread, id } = await asks(place);

    await prom.shows(thread, [['buyer', QUESTION], ['shop', greeting]]);
    await prom.buyerWrites(thread, 'I need two of them.');
    await eventually(() => written(id), list => list.some(([, words]) => words === 'I need two of them.'), WAIT);
    await prom.buyerWrites(thread, 'By Friday, please.');
    await eventually(() => written(id), list => list.some(([, words]) => words === 'By Friday, please.'), WAIT);
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.lines(thread)).toEqual([['buyer', QUESTION], ['shop', greeting], ['buyer', 'I need two of them.'], ['buyer', 'By Friday, please.']]);
    expect(await outcomes(thread)).toEqual(['accepted']);
    const greetings = (await messagesIn(id)).filter(one => one.content === greeting);
    expect(greetings.map(one => [one.message_type, one.status])).toEqual([[TEMPLATE, 'sent']]);
  });

  test('A survey is switched on', async ({ page }) => {
    const place = await newShop();
    const ordinary = await first.inbox([first.userId]);
    const surveys = async (inboxId, on) => expect((await first.patch(`/inboxes/${inboxId}`, { csat_survey_enabled: on })).status).toBe(200);
    await surveys(place.inboxId, true);
    await surveys(ordinary.id, true);
    try {
      const { thread, id } = await asks(place);
      const own = await first.conversation(ordinary, { name: 'Customer Example', email: `customer-${Date.now()}@example.test`, message: QUESTION });
      await teammateIn(page, id);

      await page.getByRole('button', { name: 'Resolve', exact: true }).first().click();

      await eventually(() => statusOf(id), status => status === 'resolved', WAIT);
      // The same in an ordinary inbox brings a survey, by the same jobs.
      expect((await first.post(`/conversations/${own.id}/toggle_status`, { status: 'resolved' })).status).toBe(200);
      const isSurvey = one => one.content_type === 'input_csat';
      await eventually(() => messagesOf(first, own.id), list => list.some(isSurvey), WAIT);
      await prom.read(place.shop.id, { times: 2 });
      expect(await written(id)).toEqual([[INCOMING, QUESTION]]);
      expect((await messagesOf(first, id)).filter(one => isSurvey(one) || one.status === 'failed')).toEqual([]);
      expect(await prom.sent()).toEqual([]);
      expect(await prom.lines(thread)).toEqual([['buyer', QUESTION]]);
    } finally {
      await surveys(ordinary.id, false);
    }
  });
});

// --- A reply that cannot leave says why ------------------------------------------------

test.describe('A reply that cannot leave says why', () => {
  test('The shop is disconnected', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    expect((await first.delete(`${CONNECTIONS}/${place.id}`)).status).toBe(204);

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    await failed(message, SAYS.notConnected);
    await failureOn(page, message, SAYS.notConnected);
    expect(await prom.sent()).toEqual([]);
    // Connected again, the shop is read, and the reply still waits for a person.
    expect((await first.put(`${CONNECTIONS}/${place.id}/credentials`, { credentials: { token: place.shop.key } })).status).toBe(200);
    await prom.read(place.shop.id, { times: 2 });
    expect(await prom.sent()).toEqual([]);
    expect((await messageNow(first, message)).status).toBe('failed');
    await retryOn(page, message);
    await arrived(message);
    await prom.shows(thread, [['buyer', QUESTION], ['shop', 'Yes, two are left.']]);
  });

  test('The key may only read', async ({ page }) => {
    const place = await newShop();
    const { thread, id } = await asks(place);
    await teammateIn(page, id);
    await prom.setRights(place.shop.id, 'read');

    const message = await replyOn(page, { text: 'Yes, two are left.' });

    await failed(message, SAYS.noRight);
    await failureOn(page, message, SAYS.noRight);
    // Reading goes on, and the shop stays connected.
    await prom.buyerWrites(thread, 'Are you there?');
    await eventually(() => written(id), list => list.length === 3, WAIT);
    await prom.setRights(place.shop.id, 'write');
    await prom.read(place.shop.id, { times: 2 });
    expect(await outcomes(thread)).toEqual(['refused']);
    // Prom asks to wait: nothing leaves by itself after that time either.
    await prom.next({ call: 'send_message', thread, answer: 'throttle', retry_after: 2 });
    await retryOn(page, message);
    await failed(message, SAYS.slowDown);
    await failureOn(page, message, SAYS.slowDown);
    await prom.read(place.shop.id, { times: 2 });
    expect(await outcomes(thread)).toEqual(['refused', 'refused']);
    await retryOn(page, message);
    await arrived(message);
    await prom.shows(thread, [['buyer', QUESTION], ['buyer', 'Are you there?'], ['shop', 'Yes, two are left.']]);
  });
});

// --- A reply blocked after it was taken is shown as not delivered ---------------------

test.describe('A reply blocked after it was taken is shown as not delivered', () => {
  test.beforeEach(async () => {
    await rozetka.reset();
    await rozetka.settings({ moderation: 'waits' });
  });
  test.afterAll(() => rozetka.reset());

  // A shop on Rozetka, in whose inbox the teammate works: { shop, id, inboxId }.
  async function shopOnRozetka() {
    const shop = await rozetka.shop();
    const { id, inbox_id: inboxId } = await connected(first, shop, 'rozetka');
    expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [first.userId, agent.userId] })).status).toBe(200);
    return { shop, id, inboxId };
  }
  // A buyer asks there about an order: { thread, id }.
  async function asksOnRozetka({ shop, inboxId }) {
    const { thread } = await rozetka.thread(shop.id, { buyer: { name: 'Marta Example' }, order: {}, messages: [QUESTION] });
    const { id } = await conversationWithBuyer(first, inboxId, 'Marta Example');
    return { thread, id };
  }
  // Rozetka has taken the reply, and its check goes on: the number it has there.
  async function taken(message) {
    const now = await arrived(message);
    return Number(now.source_id);
  }
  const becomes = (message, status) => eventually(() => messageNow(first, message), now => now.status === status, WAIT);

  test('The platform lets a reply through', async ({ page }) => {
    const { thread, id } = await asksOnRozetka(await shopOnRozetka());
    await teammateIn(page, id);

    const message = await replyOn(page, { text: 'Two are left.' });
    const number = await taken(message);
    await shownAsSent(page, message);
    // Rozetka is asked, says that it has not decided, and nothing changes.
    const { length } = await rozetka.looks(thread);
    await eventually(() => rozetka.looks(thread), looks => looks.length > length, WAIT);
    expect((await messageNow(first, message)).status).toBe('sent');

    await rozetka.decide(number, 'passes');

    const now = await becomes(message, 'delivered');
    expect(reasonOf(now)).toBeFalsy();
    await expect(bubbleOf(page, message).locator('.i-lucide-check-check')).toBeVisible(WAIT);
    expect(await rozetka.sent({ thread })).toHaveLength(1);
  });

  test('The platform blocks a reply it took', async ({ page }) => {
    const place = await shopOnRozetka();
    const { thread, id } = await asksOnRozetka(place);
    await teammateIn(page, id);
    const message = await replyOn(page, { text: 'Two are left.' });

    await rozetka.decide(await taken(message), 'moderator_blocks');

    expect(reasonOf(await becomes(message, 'failed'))).toBe(SAYS.blockedByModerator);
    await failureOn(page, message, SAYS.blockedByModerator);
    // Rozetka goes on showing it in the chat, as blocked.
    await rozetka.read(place.shop.id, { times: 2 });
    expect(await written(id)).toEqual([[INCOMING, QUESTION], [OUTGOING, 'Two are left.']]);
    expect(await rozetka.sent({ thread })).toHaveLength(1);
  });

  test("The AI agent's reply is blocked", async ({ page }) => {
    const place = await shopOnRozetka();
    await connectAgent(first, [place.inboxId], { answers: [{ text: 'Yes, two are left.' }] });
    const { thread, id } = await asksOnRozetka(place);
    const [message] = await agentMessages(first, id);
    const number = await taken(message);
    expect(await statusOf(id)).toBe('pending');

    await rozetka.decide(number, 'blocks');

    expect(reasonOf(await becomes(message, 'failed'))).toBe(SAYS.blockedAutomatically);
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    await signIn(page, users.admin);
    await openConversation(page, id);
    await failureOn(page, message, SAYS.blockedAutomatically);
    await expect(takeOver(page)).toHaveCount(0);
    expect(await rozetka.sent({ thread })).toHaveLength(1);
  });

  test('Retry of a blocked reply', async ({ page }) => {
    const { thread, id } = await asksOnRozetka(await shopOnRozetka());
    await teammateIn(page, id);
    const message = await replyOn(page, { text: 'Two are left.' });
    await rozetka.decide(await taken(message), 'moderator_blocks');
    await becomes(message, 'failed');
    await failureOn(page, message, SAYS.blockedByModerator);

    await retryOn(page, message);

    expect(reasonOf(await becomes(message, 'failed'))).toBe(SAYS.blockedByModerator);
    await failureOn(page, message, SAYS.blockedByModerator);
    expect((await rozetka.requests({ thread })).filter(({ call }) => call === 'create')).toHaveLength(1);
    // A new text leaves.
    await rozetka.settings({ moderation: 'passes' });
    await becomes(await replyOn(page, { text: 'We have two of them.' }), 'delivered');
    expect((await rozetka.sent({ thread })).map(({ text }) => text)).toEqual(['Two are left.', 'We have two of them.']);
  });

  test('A reply blocked after the conversation was resolved', async ({ page }) => {
    const { id } = await asksOnRozetka(await shopOnRozetka());
    expect((await first.post(`/conversations/${id}/assignments`, { assignee_id: agent.userId })).status).toBe(200);
    await teammateIn(page, id);
    const message = await replyOn(page, { text: 'Two are left.' });
    const number = await taken(message);
    await page.getByRole('button', { name: 'Resolve', exact: true }).first().click();
    await eventually(() => statusOf(id), status => status === 'resolved', WAIT);

    await rozetka.decide(number, 'blocks');

    expect(reasonOf(await becomes(message, 'failed'))).toBe(SAYS.blockedAutomatically);
    await eventually(() => statusOf(id), status => status === 'open', WAIT);
    expect((await first.get(`/conversations/${id}`)).body.meta.assignee.id).toBe(agent.userId);
    await expect(page.getByRole('button', { name: 'Resolve', exact: true }).first()).toBeVisible(WAIT);
    await failureOn(page, message, SAYS.blockedAutomatically);
  });

  test('The AI agent reads a conversation with a blocked reply', async () => {
    const place = await shopOnRozetka();
    await connectAgent(first, [place.inboxId]);
    const { id } = await asksOnRozetka(place);
    const blocked = await replyAs(agent, id, { text: 'Two are left.' });
    await rozetka.decide(await taken(blocked), 'moderator_blocks');
    await becomes(blocked, 'failed');
    await rozetka.settings({ moderation: 'passes' });
    await becomes(await replyAs(agent, id, { text: 'We have two of them.' }), 'delivered');

    expect((await first.post(`/conversations/${id}/toggle_status`, { status: 'pending' })).status).toBe(200);

    const { status, messages } = await agentReads(first, id);
    expect(status).toBe('pending');
    expect(messages.map(({ role, text, undelivered }) => [role, text, undelivered])).toEqual([
      ['shopper', QUESTION, undefined],
      ['team', 'Two are left.', true],
      ['team', 'We have two of them.', undefined],
    ]);
  });
});
