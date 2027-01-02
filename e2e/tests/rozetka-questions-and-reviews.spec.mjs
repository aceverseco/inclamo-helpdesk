// Scenarios of behavior contract `rozetka-questions-and-reviews`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Rozetka is
// the stand-in of e2e/stand-in-marketplaces, where buyers write what everybody
// reads and the test decides what Rozetka's check says of an answer
// (platforms/rozetka-public.mjs). The helpdesk reads the lists by itself, by the
// same jobs as anywhere, only more often (e2e/marketplaces/compose.yaml). A test
// waits for what it expects; that something does not come is shown by the
// readings after which it is still not there.
//
// Every test starts with no shop connected and makes one of its own. The last one
// needs a helpdesk without the setting for public texts, and e2e/marketplaces/run.sh
// starts one for it.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, signIn, users } from '../lib/helpdesk.mjs';
import { standIn } from '../lib/agent.mjs';
import {
  DAY, WAIT, accounts, ago, connectAgent, connected, connectionOf, conversationWithBuyer, conversationsIn, disconnectAgent, disconnectAll, forgetCalls,
  operatorRuns, pictures, rozetka,
} from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
const TEXTS = '/inclamo/marketplaces/public-texts';
const LAMP = { id: 501, name: 'Desk lamp' };
const QUESTION = 'Is it warm light?';

// What the page says, as shims/app/javascript/dashboard/inclamo/locale has it, and
// the refusals of custom/config/locales: the image the tests run in holds no
// source of the helpdesk.
const SAYS = {
  title: 'Questions and reviews',
  waiting: 'Waiting for an answer',
  notice: title => `Everybody will see this answer on Rozetka, under "${title}". You cannot change or remove it from here. Rozetka checks it first.`,
  reminder: "Rozetka does not allow advertising, contacts, links, people's names or your shop's name.",
  byAgent: 'Example Agent, for the shop',
  inCabinet: 'Shop, in the Rozetka cabinet',
  inReview: 'In review',
  published: 'Published',
  blocked: 'Blocked by Rozetka',
  erased: "Erased at the author's request.",
  unpublished: 'Rozetka has not published it',
  noText: 'This review has no text',
  answered: 'It already has an answer',
  cabinet: 'Change this answer in the Rozetka cabinet.',
  unknown: 'Rozetka did not confirm this answer. We are checking whether it arrived. Do not send it again.',
  noRight: shop => `The key of "${shop}" may not read questions and reviews. Make a key of a role that works with products and reviews.`,
  phone: 'The answer has a phone number, and Rozetka does not allow contacts. Remove it.',
  link: address => `The answer has the web address "${address}", and Rozetka does not allow links. Remove it.`,
  changed: 'This has changed since you opened it. Read it again, and publish your answer if it is still needed.',
  helpdeskSilent: 'The helpdesk did not answer. Press the button again: the same answer is published only once.',
};

test.describe.configure({ timeout: 180_000 });

let context;
let first;
let agent;

test.beforeAll(async ({ playwright }) => {
  context = await playwright.request.newContext({ baseURL: helpdeskUrl });
  first = await apiAs(context, users.admin, accounts.first);
  agent = await apiAs(context, users.agent, accounts.first);
});

test.beforeEach(async () => {
  await rozetka.reset();
  await disconnectAll(first);
  await disconnectAgent(first);
  // The shops of the test before this one are gone from the page too.
  await eventually(() => first.get(TEXTS), ({ status, body }) => status === 404 || body.shops.length === 0, WAIT);
  await forgetCalls();
});

test.afterAll(async () => {
  await rozetka.reset();
  if (first) await disconnectAgent(first);
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

// Connects a shop of the stand-in, with the teammate of these tests in its inbox
// unless told otherwise: { shop, id, inboxId }.
async function connect(shop, { members = [first.userId, agent.userId] } = {}) {
  const { id, inbox_id: inboxId } = await connected(first, shop, 'rozetka');
  expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: members })).status).toBe(200);
  return { shop, id, inboxId };
}
const newShop = async (fields, options) => connect(await rozetka.shop(fields), options);

// The entries of a shop as the helpdesk has them, and one of them by its author,
// once it is there and `accept` likes it.
const entriesOf = async (id, query = '') => (await first.get(`${TEXTS}?shop=${id}${query}`)).body.entries;
async function entryBy(id, author, accept = () => true) {
  const found = await eventually(async () => (await entriesOf(id)).filter(entry => entry.author_name === author), list => list.length > 0 && list.every(accept), WAIT);
  expect(found, `one entry of ${author}`).toHaveLength(1);
  return found[0];
}
// A buyer writes on Rozetka, and the helpdesk has it: { there, here }, the entry
// on either side.
async function buyerWrites({ shop, id }, author, text, fields = {}) {
  const there = await rozetka.entry(shop.id, { author, text, item: LAMP, ...fields });
  return { there, here: await entryBy(id, author) };
}
// What the page would send with an answer: the entry as the teammate is shown it.
const seenOf = async ({ id }) => (await agent.get(`${TEXTS}/${id}`)).body.seen;
const given = async entry => (await rozetka.texts(entry.id)).filter(({ author }) => author === 'shop');

async function openPage(page, user = users.agent) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${accounts.first}/questions-and-reviews`);
  await expect(page.getByTestId('public-texts')).toBeVisible(WAIT);
}
const cards = page => page.getByTestId('public-entry');
const card = (page, { id }) => page.locator(`[data-testid="public-entry"][data-entry="${id}"]`);
const detail = page => page.getByTestId('public-detail');
const inDetail = (page, part) => detail(page).getByTestId(`public-${part}`);
const field = page => detail(page).getByTestId('public-answer');
// The texts of the open entry: [author, words] of each, the oldest first.
const said = page => inDetail(page, 'text').evaluateAll(list => list.map(one => [one.dataset.author, one.querySelector('[data-testid="public-words"]')?.textContent]));

async function openEntry(page, entry) {
  await expect(card(page, entry)).toBeVisible(WAIT);
  await card(page, entry).click();
  await expect(detail(page)).toHaveAttribute('data-entry', String(entry.id));
}
// All entries, also those that wait for nothing.
async function showAll(page) {
  const waiting = page.getByTestId('public-waiting');
  if ((await waiting.getAttribute('aria-pressed')) === 'true') await waiting.click();
  await expect(waiting).toHaveAttribute('aria-pressed', 'false');
}

// The person presses, reads once more what an answer means and confirms: what the
// helpdesk answered, { status, body }.
async function publish(page, text, title = LAMP.name) {
  if (text !== undefined) await field(page).fill(text);
  await inDetail(page, 'publish').click();
  const question = page.getByTestId('comment-confirm');
  await expect(question).toContainText(SAYS.notice(title));
  const answered = page.waitForResponse(response => response.request().method() === 'POST' && response.url().endsWith('/answers'), WAIT);
  await page.getByTestId('comment-confirm-yes').click();
  const response = await answered;
  return { status: response.status(), body: await response.json() };
}

// --- Public texts live beside conversations ---------------------------------------

test.describe('Public texts live beside conversations', () => {
  test('A buyer asks a public question', async ({ page }) => {
    const place = await newShop();
    const { shop, id, inboxId } = place;
    expect((await first.patch(`/inboxes/${inboxId}`, { greeting_enabled: true, greeting_message: 'Good day! We answer within an hour.' })).status).toBe(200);
    await connectAgent(first, [inboxId]);
    await standIn.clear();
    const writtenAt = ago(70);

    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION, { written_at: writtenAt });

    await openPage(page);
    await openEntry(page, here);
    await expect(card(page, here)).toContainText('Marta Example');
    await expect(card(page, here).getByTestId('public-waits')).toBeVisible();
    await expect(inDetail(page, 'title')).toHaveText(LAMP.name);
    await expect(inDetail(page, 'title').locator('a')).toHaveAttribute('href', `https://rozetka.com.ua/ua/${LAMP.id}/p${LAMP.id}/`);
    await expect(inDetail(page, 'author')).toHaveText('Marta Example');
    await expect(inDetail(page, 'text').locator('time')).toHaveAttribute('datetime', writtenAt.replace('.000', ''));
    expect(await said(page)).toEqual([['buyer', QUESTION]]);

    // Nothing of it is a message, for the team, for the AI agent or for Rozetka.
    await rozetka.readPublic(shop.id, 2);
    expect(await conversationsIn(first, inboxId)).toEqual([]);
    expect((await first.get('/contacts/search?q=Marta%20Example')).body.payload.filter(one => one.contact_inboxes.some(({ inbox }) => inbox.id === inboxId))).toEqual([]);
    expect(await standIn.log()).toEqual([]);
    expect(await rozetka.sent({ shop: shop.id })).toEqual([]);
    expect(await given(there)).toEqual([]);
    expect(await entriesOf(id)).toHaveLength(1);
  });

  test('The three kinds side by side', async ({ page }, info) => {
    const place = await newShop();
    const question = (await buyerWrites(place, 'Marta Example', QUESTION)).here;
    const review = (await buyerWrites(place, 'Petro Example', 'I read with it every evening.', { kind: 'review', mark: 4, advantages: 'Bright', shortcomings: 'A short wire', pictures: 2 })).here;
    const ofShop = (await buyerWrites(place, 'Iryna Example', 'All came in time.', { kind: 'shop_review', item: undefined, votes: { opinion: 'like', delivery: 'excellent', manager: 'middle' } })).here;
    await openPage(page);

    await expect(cards(page)).toHaveCount(3, WAIT);
    await expect(page.getByTestId('public-waiting-count')).toHaveText('3');
    await expect(card(page, question)).toContainText('Question');
    await expect(card(page, review)).toContainText('Product review');
    await expect(card(page, ofShop)).toContainText('Shop review');
    await openEntry(page, review);
    await expect(inDetail(page, 'text')).toContainText('Mark: 4 of 5');
    await expect(inDetail(page, 'text')).toContainText('Pictures: 2. See them on Rozetka.');
    await expect(inDetail(page, 'details').locator('dt')).toHaveText(['Advantages', 'Shortcomings']);
    await expect(inDetail(page, 'details').locator('dd')).toHaveText(['Bright', 'A short wire']);
    await pictures(page, info, 'questions-and-reviews', '[data-testid="public-texts"]');
    await openEntry(page, ofShop);
    await expect(inDetail(page, 'title')).toHaveText(place.shop.name);
    await expect(inDetail(page, 'text')).toContainText('Liked the shop');
    await expect(inDetail(page, 'details').locator('dt')).toHaveText(['Service', 'Delivery']);
    await expect(inDetail(page, 'details').locator('dd')).toHaveText(['average', 'excellent']);

    for (const [kind, entry] of [['question', question], ['product_review', review], ['shop_review', ofShop]]) {
      await page.getByTestId(`public-kind-${kind}`).click();
      await expect(cards(page)).toHaveCount(1);
      await expect(card(page, entry)).toBeVisible();
      await expect(page.getByTestId('public-waiting-count')).toHaveText('1');
    }
    await page.getByTestId('public-kind-all').click();
    await expect(cards(page)).toHaveCount(3);
  });

  test('An agent of another inbox', async ({ page }) => {
    const mine = await newShop();
    const other = await newShop({}, { members: [first.userId] });
    const { here: seen } = await buyerWrites(mine, 'Marta Example', QUESTION);
    const { here: hidden } = await buyerWrites(other, 'Petro Example', 'Is it in stock?');

    await openPage(page);

    await expect(card(page, seen)).toBeVisible(WAIT);
    await showAll(page);
    await expect(cards(page)).toHaveCount(1);
    await expect(page.getByTestId('public-shop')).toHaveCount(0);
    await expect(page.getByTestId('public-texts')).not.toContainText('Petro Example');
    // Its address says what that of a question that never was says.
    const nowhere = await agent.get(`${TEXTS}/999999999`);
    expect(nowhere.status).toBe(404);
    expect(await agent.get(`${TEXTS}/${hidden.id}`)).toEqual(nowhere);
    expect(await agent.post(`${TEXTS}/${hidden.id}/answers`, { text: 'Yes, it is.', operation_id: 'e2e-not-mine', seen: '' })).toEqual(nowhere);
    expect((await agent.get(`${TEXTS}?shop=${other.id}`)).status).toBe(404);
    expect((await agent.get(TEXTS)).body.shops.map(shop => shop.id)).toEqual([mine.id]);
    // An administrator sees it, as a member of the inbox or not.
    expect((await first.get(`${TEXTS}/${hidden.id}`)).body.author_name).toBe('Petro Example');
    expect(await rozetka.sent({ shop: other.shop.id })).toEqual([]);
  });
});

// --- The page shows what waits for an answer -----------------------------------------

test.describe('The page shows what waits for an answer', () => {
  test('A shop with earlier questions is connected', async ({ page }) => {
    const shop = await rozetka.shop();
    await rozetka.entry(shop.id, { author: 'Marta Example', text: QUESTION, item: LAMP, written_at: ago(7 * DAY) });
    const answered = await rozetka.entry(shop.id, { author: 'Petro Example', text: 'How long is the wire?', item: LAMP, written_at: ago(8 * DAY) });
    await rozetka.comment(answered.id, 'Two metres.', { author: 'shop', written_at: ago(7.5 * DAY) });
    await rozetka.entry(shop.id, { author: 'Iryna Example', text: 'Is it made of glass?', item: LAMP, written_at: ago(60 * DAY) });

    const { id } = await connect(shop);

    const waits = await entryBy(id, 'Marta Example');
    const doesNot = await entryBy(id, 'Petro Example');
    await rozetka.readPublic(shop.id, 2);
    await openPage(page);
    await expect(card(page, waits).getByTestId('public-waits')).toBeVisible(WAIT);
    await expect(cards(page)).toHaveCount(1);
    await showAll(page);
    await expect(cards(page)).toHaveCount(2);
    await expect(page.getByTestId('public-texts')).not.toContainText('Iryna Example');
    await expect(card(page, doesNot).getByTestId('public-waits')).toHaveCount(0);
    await expect(card(page, doesNot).getByTestId('public-state')).toHaveText(SAYS.published);
    await openEntry(page, doesNot);
    await expect(inDetail(page, 'detail-waits')).toHaveCount(0);
    expect(await said(page)).toEqual([['buyer', 'How long is the wire?'], ['shop', 'Two metres.']]);
    await expect(inDetail(page, 'author').last()).toHaveText(SAYS.inCabinet);
  });

  test('The buyer writes again', async ({ page }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION, { written_at: ago(600) });
    await rozetka.comment(there.id, 'Yes, 2700 K.', { author: 'shop', written_at: ago(300) });
    await entryBy(place.id, 'Marta Example', entry => !entry.waits);
    await openPage(page);
    await expect(page.getByTestId('public-empty')).toBeVisible(WAIT);
    await showAll(page);
    await openEntry(page, here);
    await expect(inDetail(page, 'detail-waits')).toHaveCount(0);

    await rozetka.comment(there.id, 'And can it be dimmed?', { name: 'Marta Example' });

    // It comes by itself, also to a page that is open.
    await expect(inDetail(page, 'detail-waits')).toHaveText(SAYS.waiting, WAIT);
    await expect(card(page, here).getByTestId('public-waits')).toBeVisible(WAIT);
    expect(await said(page)).toEqual([['buyer', QUESTION], ['shop', 'Yes, 2700 K.'], ['buyer', 'And can it be dimmed?']]);
    await expect(page.getByTestId('public-waiting-count')).toHaveText('1');
  });

  test('A text that cannot be answered', async ({ page }) => {
    const place = await newShop();
    const { here: silent } = await buyerWrites(place, 'Marta Example', '', { kind: 'shop_review', item: undefined, votes: { opinion: 'like' } });
    const reviewed = await rozetka.entry(place.shop.id, { kind: 'shop_review', author: 'Petro Example', text: 'All came in time.' });
    await rozetka.comment(reviewed.id, 'Thank you!', { author: 'shop' });
    const answered = await entryBy(place.id, 'Petro Example', entry => entry.answer_state === 'published');
    const { here: hidden } = await buyerWrites(place, 'Iryna Example', QUESTION, { status: 'unapproved' });
    await openPage(page);
    await expect(page.getByTestId('public-waiting-count')).toHaveText('0', WAIT);
    await expect(cards(page)).toHaveCount(0);
    await showAll(page);
    await expect(cards(page)).toHaveCount(3);

    for (const [entry, why, code] of [[silent, SAYS.noText, 'no_text'], [answered, SAYS.answered, 'answered'], [hidden, SAYS.unpublished, 'unpublished']]) {
      await openEntry(page, entry);
      await expect(inDetail(page, 'not-answerable')).toHaveText(why);
      await expect(field(page)).toHaveCount(0);
      await expect(inDetail(page, 'publish')).toHaveCount(0);
      await expect(inDetail(page, 'detail-waits')).toHaveCount(0);
      // Nor does the helpdesk take one past the page.
      const { status, body } = await agent.post(`${TEXTS}/${entry.id}/answers`, { text: 'Thank you.', operation_id: `e2e-${entry.id}`, seen: await seenOf(entry) });
      expect([status, body.error]).toEqual([409, code]);
    }
    expect(await rozetka.sent({ shop: place.shop.id })).toEqual([]);
  });
});

// --- Only what the page needs is kept --------------------------------------------------

test.describe('Only what the page needs is kept', () => {
  test('Contacts stay out', async ({ page }) => {
    const place = await newShop();
    const answers = [];
    page.on('response', response => {
      if (response.url().includes(TEXTS)) answers.push(response.text().catch(() => ''));
    });
    const question = await buyerWrites(place, 'Marta Example', QUESTION);
    const review = await buyerWrites(place, 'Petro Example', 'All came in time.', { kind: 'shop_review', item: undefined });
    await openPage(page);

    let shown = '';
    for (const { here } of [question, review]) {
      await openEntry(page, here);
      await expect(inDetail(page, 'text')).toBeVisible();
      shown += await page.content();
    }

    const bodies = (await Promise.all(answers)).join('\n');
    expect(bodies).toContain('Marta Example');
    expect(bodies).toContain('Petro Example');
    // The stand-in has given all of these along with the texts.
    for (const { email, phone, order } of [question.there, review.there]) {
      for (const secret of [email, phone, phone.replace('+', ''), String(order)]) {
        expect(shown).not.toContain(secret);
        expect(bodies).not.toContain(secret);
      }
    }
  });

  test('An author asks to be erased', async ({ page }) => {
    // Each command starts the helpdesk's code anew.
    test.setTimeout(300_000);
    const place = await newShop();
    const mine = await buyerWrites(place, 'Marta Example', 'My number is in my profile.');
    const others = await buyerWrites(place, 'Petro Example', QUESTION, { written_at: ago(600) });
    await rozetka.comment(others.there.id, 'I have one, it is warm.', { name: 'Marta Example', written_at: ago(300) });
    await eventually(async () => (await first.get(`${TEXTS}/${others.here.id}`)).body.texts, texts => texts.length === 2, WAIT);
    const author = { CONNECTION: place.id, NAME: 'Marta Example' };

    // Without the last word the command only tells what it would erase.
    const { status, said: listed } = await operatorRuns('inclamo:erasure:marketplace_author', author);
    expect(status, listed).toBe(0);
    expect(listed).toContain(`ENTRY=${mine.here.id} question, Marta Example, 1 text(s)`);
    expect(listed).toContain(`ENTRY=${others.here.id} question, Marta Example, 1 text(s)`);
    expect(await entriesOf(place.id)).toHaveLength(2);
    const erased = await operatorRuns('inclamo:erasure:marketplace_author', { ...author, CONFIRM: 'yes' });
    expect(erased.said).toContain('Erased: 2 question(s) or review(s).');

    // Rozetka shows them still, and the shop is read again.
    await rozetka.readPublic(place.shop.id, 2);
    await openPage(page);
    await showAll(page);
    await openEntry(page, others.here);
    await expect(cards(page)).toHaveCount(1);
    await expect(inDetail(page, 'text')).toHaveCount(2);
    await expect(inDetail(page, 'text').first()).toContainText(QUESTION);
    await expect(inDetail(page, 'author').first()).toHaveText('Petro Example');
    await expect(inDetail(page, 'text').last()).toContainText(SAYS.erased);
    await expect(page.getByTestId('public-texts')).not.toContainText('Marta Example');
    const kept = JSON.stringify([await entriesOf(place.id), (await first.get(`${TEXTS}/${others.here.id}`)).body]);
    for (const gone of ['Marta Example', 'My number', 'it is warm.']) expect(kept).not.toContain(gone);
    expect((await first.get(`${TEXTS}/${mine.here.id}`)).status).toBe(404);
  });
});

// --- A person answers and knows that it is public ------------------------------------------

test.describe('A person answers and knows that it is public', () => {
  test('A teammate answers a question', async ({ page }, info) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION);
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${accounts.first}/dashboard`);
    await page.getByTestId('inclamo-nav-public-texts').click(WAIT);
    await expect(page.getByTestId('public-texts')).toContainText(SAYS.title, WAIT);
    await openEntry(page, here);
    await expect(inDetail(page, 'notice')).toHaveText(SAYS.notice(LAMP.name));
    await expect(inDetail(page, 'reminder')).toHaveText(SAYS.reminder);
    await field(page).fill('Yes, 2700 K.');
    // Whoever thinks again has sent nothing and lost nothing.
    await inDetail(page, 'publish').click();
    await page.getByTestId('comment-confirm-no').click();
    await expect(field(page)).toHaveValue('Yes, 2700 K.');
    expect(await rozetka.sent({ shop: place.shop.id })).toEqual([]);

    expect((await publish(page)).status).toBe(201);

    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.inReview);
    await expect(inDetail(page, 'author').last()).toHaveText(SAYS.byAgent);
    await expect(inDetail(page, 'detail-waits')).toHaveCount(0);
    await expect(field(page)).toHaveValue('');
    const [answer, ...more] = await given(there);
    expect([answer.text, more]).toEqual(['Yes, 2700 K.', []]);
    await pictures(page, info, 'answer-in-review', '[data-testid="public-texts"]');

    await rozetka.verdict(answer.id, 'publishes');

    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.published, WAIT);
    await expect(inDetail(page, 'author').last()).toHaveText(SAYS.byAgent);
    await rozetka.readPublic(place.shop.id, 2);
    expect(await given(there)).toHaveLength(1);
    expect(await rozetka.sent({ shop: place.shop.id })).toHaveLength(1);
    expect(await entriesOf(place.id, '&waiting=true')).toEqual([]);
    expect((await first.get(`${TEXTS}/${here.id}`)).body.texts).toHaveLength(2);
    expect(await conversationsIn(first, place.inboxId)).toEqual([]);
  });

  test('An answer with a phone or a link', async ({ page }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION);
    await openPage(page);
    await openEntry(page, here);

    const refusals = [
      ['Yes. Call us: +1 (500) 555-0123.', 'text_phone', SAYS.phone],
      ['Yes, see https://lamps.example.com/desk for more.', 'text_link', SAYS.link('https://lamps.example.com/desk')],
    ];
    for (const [text, code, words] of refusals) {
      const { status, body } = await publish(page, text);
      expect([status, body.error]).toEqual([422, code]);
      await expect(inDetail(page, 'problem')).toHaveText(words);
      await expect(field(page)).toHaveValue(text);
    }

    expect(await rozetka.sent({ shop: place.shop.id })).toEqual([]);
    expect(await given(there)).toEqual([]);
    await expect(inDetail(page, 'detail-waits')).toBeVisible();
    // Without them the same field sends it.
    expect((await publish(page, 'Yes, 2700 K.')).status).toBe(201);
    expect((await given(there)).map(({ text }) => text)).toEqual(['Yes, 2700 K.']);
  });

  test('Two teammates answer at once', async ({ page, browser }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION);
    const another = await (await browser.newContext()).newPage();
    try {
      await openPage(page);
      await openEntry(page, here);
      await openPage(another, users.admin);
      await openEntry(another, here);
      await expect(field(another)).toBeVisible();
      // The second page learns nothing by itself from here on.
      await another.route(`**${TEXTS}**`, route => (route.request().method() === 'GET' ? route.abort() : route.fallback()));
      expect((await publish(page, 'Yes, 2700 K.')).status).toBe(201);

      const { status, body } = await publish(another, 'It is, and it can be dimmed.');

      expect([status, body.error]).toEqual([409, 'changed']);
      expect((await given(there)).map(({ text }) => text)).toEqual(['Yes, 2700 K.']);
      await expect(inDetail(another, 'problem')).toHaveText(SAYS.changed);
      expect(await said(another)).toEqual([['buyer', QUESTION], ['shop', 'Yes, 2700 K.']]);
      await expect(inDetail(another, 'author').last()).toHaveText(SAYS.byAgent);
      await expect(field(another)).toHaveValue('It is, and it can be dimmed.');
      // Seen now, and still wanted.
      expect((await publish(another)).status).toBe(201);
      expect((await given(there)).map(({ text }) => text)).toEqual(['Yes, 2700 K.', 'It is, and it can be dimmed.']);
    } finally {
      await another.context().close();
    }
  });
});

// --- The fate of an answer is shown --------------------------------------------------------

test.describe('The fate of an answer is shown', () => {
  test('Rozetka blocks an answer', async ({ page }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION);
    await openPage(page);
    await openEntry(page, here);
    expect((await publish(page, 'Yes, the best light in town.')).status).toBe(201);
    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.inReview);
    const [answer] = await given(there);

    await rozetka.verdict(answer.id, 'blocks');

    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.blocked, WAIT);
    await expect(inDetail(page, 'detail-waits')).toBeVisible();
    await expect(card(page, here).getByTestId('public-waits')).toBeVisible(WAIT);
    expect((await publish(page, 'Yes, 2700 K.')).status).toBe(201);
    await expect(inDetail(page, 'text-state')).toHaveText([SAYS.blocked, SAYS.inReview]);
    expect((await given(there)).map(({ text }) => text)).toEqual(['Yes, the best light in town.', 'Yes, 2700 K.']);
  });

  test('A blocked answer to a review of the shop', async ({ page }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Iryna Example', 'All came in time.', { kind: 'shop_review', item: undefined });
    await openPage(page);
    await openEntry(page, here);
    await expect(inDetail(page, 'notice')).toHaveText(SAYS.notice(place.shop.name));
    expect((await publish(page, 'Thank you, Iryna!', place.shop.name)).status).toBe(201);
    await expect(inDetail(page, 'not-answerable')).toHaveText(SAYS.answered);
    const [answer] = await given(there);

    await rozetka.verdict(answer.id, 'blocks', 'Names of people are not allowed');

    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.blocked, WAIT);
    await expect(inDetail(page, 'text').last()).toContainText('Rozetka says: Names of people are not allowed');
    await expect(inDetail(page, 'not-answerable')).toHaveText(SAYS.cabinet);
    await expect(field(page)).toHaveCount(0);
    await expect(inDetail(page, 'detail-waits')).toBeVisible();
    expect((await agent.post(`${TEXTS}/${here.id}/answers`, { text: 'Thank you!', operation_id: 'e2e-again', seen: await seenOf(here) })).body.error).toBe('cabinet');
    expect(await given(there)).toHaveLength(1);
  });

  test('Rozetka takes an answer and does not say so', async ({ page }) => {
    const place = await newShop();
    const { there, here } = await buyerWrites(place, 'Marta Example', QUESTION);
    await openPage(page);
    await openEntry(page, here);
    // The look before the answer is met as ever, and nothing after it shows what
    // has become of the answer, until the test lets it.
    await rozetka.next(
      { call: 'create_comment', shop: place.shop.id, answer: 'drop_answer' },
      { call: 'item_comments', shop: place.shop.id, thread: String(there.id), answer: 'hold', ms: 0 },
      { call: 'item_comments', shop: place.shop.id, answer: 'refuse', status: 503, times: 'always' }
    );
    // Nor does the helpdesk's own answer reach the person, who presses again.
    const presses = [];
    await page.route(`**${TEXTS}/**`, async route => {
      if (route.request().method() === 'POST') presses.push(route.request().postDataJSON().operation_id);
      if (presses.length === 2) return route.fallback();
      if (route.request().method() === 'POST') await route.fetch();
      return route.abort();
    });
    await field(page).fill('Yes, 2700 K.');
    await inDetail(page, 'publish').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect(inDetail(page, 'problem')).toHaveText(SAYS.helpdeskSilent, WAIT);
    await expect(field(page)).toHaveValue('Yes, 2700 K.');

    expect((await publish(page)).status).toBe(201);

    expect(presses).toEqual([expect.any(String), presses[0]]);
    await expect(inDetail(page, 'not-answerable')).toHaveText(SAYS.unknown);
    await expect(field(page)).toHaveCount(0);
    expect((await given(there)).map(({ text }) => text)).toEqual(['Yes, 2700 K.']);

    await rozetka.next();

    await expect(inDetail(page, 'text-state')).toHaveText(SAYS.inReview, WAIT);
    await expect(inDetail(page, 'author').last()).toHaveText(SAYS.byAgent);
    await rozetka.readPublic(place.shop.id, 2);
    expect(await given(there)).toHaveLength(1);
    expect(await rozetka.sent({ shop: place.shop.id })).toHaveLength(1);
    expect((await first.get(`${TEXTS}/${here.id}`)).body.texts).toHaveLength(2);
  });
});

// --- Public texts do not disturb chats ---------------------------------------------------------

test.describe('Public texts do not disturb chats', () => {
  test('The key may not read reviews', async ({ page }) => {
    const { shop, id, inboxId } = await newShop({ public_rights: 'none' });
    await rozetka.entry(shop.id, { author: 'Petro Example', text: QUESTION, item: LAMP });
    await rozetka.readPublic(shop.id);

    await rozetka.thread(shop.id, { buyer: { name: 'Marta Example' }, order: {}, messages: ['When does my order leave?'] });

    await conversationWithBuyer(first, inboxId, 'Marta Example');
    expect(await connectionOf(first, id)).toMatchObject({ status: 'connected', problem: null });
    await openPage(page, users.admin);
    const problem = page.getByTestId('public-shop-problem');
    await expect(problem).toContainText(SAYS.noRight(shop.name), WAIT);
    await expect(problem).toHaveAttribute('data-problem', 'right_missing');
    await expect(cards(page)).toHaveCount(0);

    // A key of a role that may is all that was missing.
    await rozetka.changeShop(shop.id, { public_rights: 'write' });
    await entryBy(id, 'Petro Example');
    await expect(problem).toHaveCount(0, WAIT);
    await expect(cards(page)).toHaveCount(1, WAIT);
  });

  test('Public texts are not switched on', { tag: '@without-public-texts' }, async ({ page }) => {
    const { shop, id, inboxId } = await newShop();
    const question = await rozetka.entry(shop.id, { author: 'Petro Example', text: QUESTION, item: LAMP });
    await rozetka.thread(shop.id, { buyer: { name: 'Marta Example' }, order: {}, messages: ['When does my order leave?'] });

    // The chats of the shop come in as ever.
    await conversationWithBuyer(first, inboxId, 'Marta Example');
    await rozetka.read(shop.id, { times: 3 });
    expect(await connectionOf(first, id)).toMatchObject({ status: 'connected', problem: null });
    expect(await rozetka.publicSearches(shop.id)).toEqual([]);
    for (const user of [users.agent, users.admin]) {
      await signIn(page, user);
      await page.goto(`/app/accounts/${accounts.first}/dashboard`);
      await expect(page.getByTestId('inclamo-queue-me')).toBeVisible(WAIT);
      await expect(page.getByTestId('inclamo-nav-public-texts')).toHaveCount(0);
    }
    // Nor does the helpdesk show or answer anything when it is asked.
    expect((await first.get('/inclamo/status')).body.marketplace_public_texts).toBe(false);
    expect((await first.get(TEXTS)).status).toBe(404);
    expect((await first.post(`${TEXTS}/1/answers`, { text: 'Yes.', operation_id: 'e2e-off', seen: '' })).status).toBe(404);
    expect(await given(question)).toEqual([]);
    expect(await rozetka.publicSearches(shop.id)).toEqual([]);
  });
});
