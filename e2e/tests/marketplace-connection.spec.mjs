// Scenarios of behavior contract `marketplace-connection`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// They run against the stack of e2e/marketplaces, which has no store: Prom is
// the stand-in of e2e/stand-in-marketplaces, the AI agent that of
// e2e/stand-in-agent, and `helpdesk-unlisted` is the same installation as a
// process whose operator offers no marketplace. What a person does goes through
// the page; what the helpdesk then holds is read through its API, and what the
// marketplace was asked through the stand-in.
//
// Every test starts with no shop connected on the installation and makes a shop
// of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, eventually, signIn, users, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { messagesOf, standIn } from '../lib/agent.mjs';
import { accounts, forgetCalls, prom, shopWithBuyers, signInToBoth, unlisted, unlistedUrl } from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
const profileUrl = `${helpdeskUrl}/api/v1/profile`;
const CONNECTIONS = '/inclamo/marketplaces/connections';
const MENU_ENTRY = 'a[href$="/settings/marketplaces"]';
const WAIT = { timeout: 45_000 };
// Longer than the helpdesk waits for a platform (10 seconds).
const NO_ANSWER = 30_000;

// What the page says, as shims/app/javascript/dashboard/inclamo/locale has it:
// the image the tests run in holds no source of the helpdesk.
const SAYS = {
  buyers: 'Buyers write here.',
  keyRefused: 'Prom.ua does not accept this key. It is wrong or out of date.',
  rightMissing: 'The key works but may not read chats. Open "Chat: read and write" for it in the cabinet.',
  noAnswer: 'Prom.ua does not answer. Try again in a few minutes.',
  elsewhere: 'This shop is already connected on this installation.',
  anotherShop: 'This key belongs to another shop. The earlier key stays in use. To add that shop, press "Connect a shop".',
  notOffered: 'This marketplace cannot be connected on this helpdesk.',
  noneOffered: 'No new shop can be connected: this helpdesk offers no marketplace. Its operator can add one.',
  endsSoon: 'The key ends in 5 days. Enter a new key or a new date.',
  leaving: 'Messages will stop coming. The conversations stay.',
  administratorsOnly: 'Only an administrator can see and change the connected marketplace shops.',
};
const IN_UKRAINIAN = { title: 'Маркетплейси', connect: 'Підключити магазин', connected: 'Підключено', buyers: 'Тут пишуть покупці.', name: 'Назва магазину' };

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
  await prom.next();
  // Whether the menu has the page depends on the shops of every account.
  for (const api of [first, second]) await disconnectAll(api);
  await forgetCalls();
});

test.afterAll(async () => {
  await prom.next();
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const inboxName = shopName => `Prom.ua · ${shopName}`;
const listOf = async api => (await api.get(CONNECTIONS)).body;
const connectionOf = async (api, id) => (await listOf(api)).connections.find(connection => connection.id === id);
const connectionsNamed = async (api, name) => (await listOf(api)).connections.filter(connection => connection.name === name);
const inboxesNamed = async (api, shopName) => ((await api.get('/inboxes')).body.payload || []).filter(inbox => inbox.name === inboxName(shopName));

// The shops of earlier tests: disconnected at once, and gone with their inboxes
// a moment later, which no test waits for.
async function disconnectAll(api) {
  for (const { id, inbox_id: inboxId } of (await listOf(api)).connections) {
    // 404: its inbox was being deleted already.
    expect([204, 404]).toContain((await api.delete(`${CONNECTIONS}/${id}`)).status);
    if (inboxId) await api.delete(`/inboxes/${inboxId}`);
  }
}

// Asks the API to connect a shop of the stand-in: { status, body }.
const ask = (api, { name, key }, path = CONNECTIONS) => api.post(path, { platform: 'prom', name, credentials: { token: key } });

// A shop connected before the test's own steps begin.
async function connected(api, shop) {
  const answer = await ask(api, shop);
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(answer.body.status).toBe('connected');
  return answer.body;
}

async function nothingMade(api, shopName) {
  expect(await connectionsNamed(api, shopName)).toEqual([]);
  expect(await inboxesNamed(api, shopName)).toEqual([]);
}

async function openMarketplaces(page, { account = accounts.first, origin = '' } = {}) {
  await page.goto(`${origin}/app/accounts/${account}/settings/marketplaces`);
  const view = page.getByTestId('inclamo-marketplaces-page');
  await expect(view).toBeVisible(WAIT);
  return view;
}

const rowOf = (page, id) => page.locator(`[data-testid="inclamo-marketplaces-connection"][data-connection-id="${id}"]`);
const inRow = (row, part) => row.getByTestId(`inclamo-marketplaces-${part}`);
const form = page => page.getByTestId('inclamo-marketplaces-dialog');
const field = (page, name) => form(page).getByTestId(`inclamo-marketplaces-field-${name}`);
const formError = page => form(page).getByTestId('inclamo-marketplaces-error');
const done = page => page.getByTestId('inclamo-marketplaces-done');

async function openNewShop(page) {
  await page.getByTestId('inclamo-marketplaces-connect').click();
  await expect(form(page)).toBeVisible();
}

async function openKeyOf(page, row) {
  await inRow(row, 'key').click();
  await expect(form(page)).toBeVisible();
}

// Fills the open form and sends it; what the helpdesk answered: { status, body }.
async function send(page, { name, key, until } = {}, timeout = 20_000) {
  if (name !== undefined) await field(page, 'name').fill(name);
  if (key !== undefined) await field(page, 'token').fill(key);
  if (until !== undefined) await field(page, 'credential_expires_on').fill(until);
  const answered = page.waitForResponse(
    response => new URL(response.url()).pathname.includes(CONNECTIONS) && ['POST', 'PUT'].includes(response.request().method()),
    { timeout }
  );
  await form(page).getByTestId('inclamo-marketplaces-submit').click();
  const response = await answered;
  return { status: response.status(), body: await response.json() };
}

// A new shop through the page, from the button to its row in the list.
async function connectOnPage(page, shop, until) {
  await openNewShop(page);
  const { status, body } = await send(page, { name: shop.name, key: shop.key, until });
  expect(status, JSON.stringify(body)).toBe(201);
  await expect(form(page)).toHaveCount(0);
  await expect(done(page)).toHaveText(`${shop.name} is connected.`);
  await expect(rowOf(page, body.id)).toHaveAttribute('data-status', 'connected');
  return body;
}

// A buyer's conversation in the shop's inbox. Messages are not read from the
// marketplace in these tests, so it is written through the API.
async function conversationIn(api, inboxId, shopName) {
  const text = `Is the lamp in stock at ${shopName}?`;
  const { id, contactId } = await api.conversation({ id: inboxId }, { name: 'Example Buyer', message: text });
  const message = (await messagesOf(api, id)).find(one => one.content === text);
  expect(message, "the conversation holds the buyer's message").toBeTruthy();
  return { id, contactId, text, messageId: message.id };
}

// "2027-01-02", so many days ahead. The tests' browser lives in UTC
// (playwright.marketplaces.config.mjs), and the page counts by its calendar.
const daysAhead = days => new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10);
const inWords = day => new Date(`${day}T00:00:00Z`).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' });

// No eight characters of the key in a row, which nothing else would hold by chance.
function holdsNothingOf(key, text, where) {
  const secret = key.split('-').at(-1);
  const pieces = Array.from({ length: secret.length - 7 }, (_, index) => secret.slice(index, index + 8));
  expect(pieces.length).toBeGreaterThan(8);
  expect(pieces.filter(piece => text.includes(piece)), `${where} holds a part of the key`).toEqual([]);
}

// The interface in Ukrainian for what `use` does, by the administrator's own choice.
async function inUkrainian(page, use) {
  const settings = (await first.get(profileUrl)).body.ui_settings || {};
  const choose = async chosen => expect((await first.put(profileUrl, { profile: { ui_settings: chosen } })).status).toBe(200);
  await choose({ ...settings, locale: 'uk' });
  try {
    await openMarketplaces(page);
    await expect(page.getByRole('heading', { level: 1, name: IN_UKRAINIAN.title, exact: true })).toBeVisible(WAIT);
    await use();
  } finally {
    await choose(settings);
  }
}

// The page as a person sees it, kept with the run's results: wide, and in a
// window of 1024 pixels, where nothing may stick out.
async function pictures(page, info, name) {
  const size = page.viewportSize();
  for (const [width, height] of [[size.width, size.height], [1024, 768]]) {
    await page.setViewportSize({ width, height });
    await page.evaluate(() => document.fonts.ready.then(() => null));
    const settings = page.locator('.inclamo-settings-page');
    await expect.poll(() => settings.evaluate(element => element.scrollWidth - element.clientWidth), { message: `the page fits in ${width} pixels` }).toBeLessThanOrEqual(1);
    await page.screenshot({ path: info.outputPath(`${name}-${width}.png`), animations: 'disabled' });
  }
  await page.setViewportSize(size);
}

// --- Only platforms the operator lists are offered ----------------------------

test.describe('Only platforms the operator lists are offered', () => {
  test('A platform that is not listed', async ({ page }) => {
    const shop = await shopWithBuyers();

    const answer = await ask(first, shop, unlisted(CONNECTIONS));

    expect(answer).toEqual({ status: 422, body: { error: 'platform_not_offered', message: SAYS.notOffered } });
    await nothingMade(first, shop.name);
    expect(await prom.requests({ shop: shop.id })).toEqual([]);
    // With no shop connected either, the settings menu there has no such page.
    await signInToBoth(page, users.admin);
    await page.goto(`${unlistedUrl()}/app/accounts/${accounts.first}/dashboard`);
    await withWorkspaceTools(page, async menu => {
      await expect(menu.locator('a[href$="/settings/ai-agent"]')).toBeVisible(WAIT);
      await expect(menu.locator(MENU_ENTRY)).toHaveCount(0);
    });
  });

  test('A platform taken off the list keeps its shops', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id } = await connected(first, shop);

    await signInToBoth(page, users.admin);
    await page.goto(`${unlistedUrl()}/app/accounts/${accounts.first}/dashboard`);
    await withWorkspaceTools(page, menu => menu.locator(MENU_ENTRY).click());

    await expect(page.getByTestId('inclamo-marketplaces-not-offered')).toHaveText(SAYS.noneOffered, WAIT);
    await expect(page.getByTestId('inclamo-marketplaces-connect')).toHaveCount(0);
    const row = rowOf(page, id);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'name')).toHaveText(shop.name);

    // It can be given a new key.
    const another = await prom.shop({ id: shop.id });
    await openKeyOf(page, row);
    expect((await send(page, { key: another.key })).status).toBe(200);
    await expect(done(page)).toHaveText(`The changes to ${shop.name} are saved.`);
    await expect(row).toHaveAttribute('data-status', 'connected');

    // And be disconnected.
    await inRow(row, 'disconnect').click();
    await page.getByTestId('inclamo-marketplaces-confirm-yes').click();
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    expect((await connectionOf(first, id)).status).toBe('disconnected');
  });
});

// --- Only administrators manage connections -----------------------------------

test.describe('Only administrators manage connections', () => {
  test('An agent looks for the page', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id } = await connected(first, shop);
    const before = await connectionOf(first, id);

    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${accounts.first}/dashboard`);
    await withWorkspaceTools(page, async menu => {
      await expect(menu.locator('a[href$="/settings/canned-response/list"]')).toBeVisible(WAIT);
      await expect(menu.locator(MENU_ENTRY)).toHaveCount(0);
    });
    // The address leads an agent to the conversations.
    await page.goto(`/app/accounts/${accounts.first}/settings/marketplaces`);
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${accounts.first}/dashboard`), WAIT);
    await expect(page.getByTestId('inclamo-marketplaces-page')).toHaveCount(0);

    const other = await shopWithBuyers();
    const answers = [
      await agent.get(CONNECTIONS),
      await ask(agent, other),
      await agent.put(`${CONNECTIONS}/${id}/credentials`, { credentials: { token: other.key } }),
      await agent.delete(`${CONNECTIONS}/${id}`),
    ];
    for (const answer of answers) expect(answer).toEqual({ status: 403, body: { error: 'forbidden', message: SAYS.administratorsOnly } });
    expect(await connectionOf(first, id)).toEqual(before);
    expect(await prom.requests({ shop: other.id })).toEqual([]);
  });
});

// --- A shop is connected with a key the platform accepted ----------------------

test.describe('A shop is connected with a key the platform accepted', () => {
  test('An administrator connects a shop', async ({ page }, info) => {
    const shop = await shopWithBuyers({ name: `Example Lighting ${Date.now().toString(36)}` });
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/dashboard`);
    await withWorkspaceTools(page, menu => menu.locator(MENU_ENTRY).click());
    await expect(page.getByTestId('inclamo-marketplaces-page')).toBeVisible(WAIT);

    // The form says who is on the other side before the shop is connected.
    await openNewShop(page);
    await expect(form(page).getByTestId('inclamo-marketplaces-platform-name')).toHaveText('Prom.ua');
    await expect(form(page).getByTestId('inclamo-marketplaces-form-counterpart')).toHaveText(SAYS.buyers);
    await pictures(page, info, 'form-en');
    await form(page).getByTestId('inclamo-marketplaces-cancel').click();
    await expect(form(page)).toHaveCount(0);

    const { id, inbox_id: inboxId } = await connectOnPage(page, shop, daysAhead(90));

    const row = rowOf(page, id);
    await expect(inRow(row, 'name')).toHaveText(shop.name);
    await expect(inRow(row, 'platform-title')).toHaveText('Prom.ua');
    await expect(inRow(row, 'status')).toHaveText('Connected');
    await expect(inRow(row, 'counterpart')).toHaveText(SAYS.buyers);
    await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(shop.name)}`);
    await expect(inRow(row, 'ends')).toHaveCount(0);
    expect((await inboxesNamed(first, shop.name)).map(inbox => [inbox.id, inbox.channel_type])).toEqual([[inboxId, 'Channel::Api']]);
    // The key was tried on the shop's dialogs.
    expect((await prom.requests({ shop: shop.id }))[0]).toMatchObject({ call: 'rooms', status: 200 });
    await pictures(page, info, 'shops-en');

    await inUkrainian(page, async () => {
      await expect(inRow(row, 'status')).toHaveText(IN_UKRAINIAN.connected);
      await expect(inRow(row, 'counterpart')).toHaveText(IN_UKRAINIAN.buyers);
      await expect(page.getByTestId('inclamo-marketplaces-connect')).toHaveText(IN_UKRAINIAN.connect);
      await pictures(page, info, 'shops-uk');
      await openNewShop(page);
      await expect(form(page).getByLabel(IN_UKRAINIAN.name, { exact: true })).toBeVisible();
      await pictures(page, info, 'form-uk');
    });
  });

  test('The platform does not know the key', async ({ page }) => {
    const name = `Unknown key ${Date.now().toString(36)}`;
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);

    const { status, body } = await send(page, { name, key: prom.newKey() });

    expect([status, body.error]).toEqual([422, 'key_refused']);
    await expect(formError(page)).toHaveText(SAYS.keyRefused);
    await expect(field(page, 'name')).toHaveValue(name);
    await nothingMade(first, name);
  });

  test('The key may not read dialogs', async ({ page }) => {
    const shop = await shopWithBuyers({ rights: 'none' });
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);

    const { status, body } = await send(page, shop);

    expect([status, body.error, body.right]).toEqual([422, 'right_missing', 'Chat: read and write']);
    await expect(formError(page)).toHaveText(SAYS.rightMissing);
    await nothingMade(first, shop.name);
  });

  test('The platform does not answer', async ({ page }) => {
    const shop = await shopWithBuyers();
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);
    await prom.next({ call: 'rooms', answer: 'hold', shop: shop.id });

    const { status, body } = await send(page, shop, NO_ANSWER);

    expect([status, body.error]).toEqual([502, 'no_answer']);
    await expect(formError(page)).toHaveText(SAYS.noAnswer);
    await nothingMade(first, shop.name);

    // Prom answers again: the form still holds what was typed, and one press is enough.
    await prom.next();
    const again = await send(page);
    expect(again.status, JSON.stringify(again.body)).toBe(201);
    await expect(rowOf(page, again.body.id)).toHaveAttribute('data-status', 'connected');
  });

  test('The same key in another account', async ({ page }) => {
    // No dialogs yet, so Prom does not tell whose key it is: the key itself is known.
    const shop = await prom.shop();
    const { id } = await connected(first, shop);
    const name = `Second account ${shop.id}`;
    await signIn(page, users.secondAdmin);
    await openMarketplaces(page, { account: accounts.second });
    await openNewShop(page);

    const { status, body } = await send(page, { name, key: shop.key });

    // The whole answer: nothing in it says where.
    expect({ status, body }).toEqual({ status: 422, body: { error: 'connected_elsewhere', message: SAYS.elsewhere } });
    await expect(formError(page)).toHaveText(SAYS.elsewhere);
    const { name: firstAccount } = (await first.get(`${helpdeskUrl}/api/v1/accounts/${accounts.first}`)).body;
    expect(firstAccount).toBeTruthy();
    const shown = await page.locator('body').innerText();
    expect([firstAccount, shop.name].filter(word => shown.includes(word))).toEqual([]);
    await nothingMade(second, name);
    expect((await connectionOf(first, id)).status).toBe('connected');
  });

  test('Another key of a connected shop', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id, inbox_id: inboxId } = await connected(first, shop);
    const another = await prom.shop({ id: shop.id });
    expect(another.key).not.toBe(shop.key);
    const name = `Once more ${shop.id}`;
    await signIn(page, users.admin);
    await openMarketplaces(page);
    await openNewShop(page);

    const { status, body } = await send(page, { name, key: another.key });

    expect([status, body.error]).toEqual([422, 'connected_elsewhere']);
    await expect(formError(page)).toHaveText(SAYS.elsewhere);
    await nothingMade(first, name);
    expect(await connectionOf(first, id)).toMatchObject({ status: 'connected', inbox_id: inboxId });
  });
});

// --- The key is a secret --------------------------------------------------------

test.describe('The key is a secret', () => {
  test('The key is not shown again', async ({ page }) => {
    const shop = await shopWithBuyers();
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const connection = await connectOnPage(page, shop);
    holdsNothingOf(shop.key, JSON.stringify(connection), 'the answer to connecting');

    // Opened anew: nothing typed before is left in the page.
    await openMarketplaces(page);
    const row = rowOf(page, connection.id);
    await expect(row).toBeVisible();
    await openKeyOf(page, row);
    await expect(field(page, 'token')).toHaveValue('');
    await expect(field(page, 'token')).toHaveAttribute('type', 'password');
    holdsNothingOf(shop.key, await page.content(), 'the page');

    const list = await listOf(first);
    expect(list.connections.some(({ id }) => id === connection.id)).toBe(true);
    holdsNothingOf(shop.key, JSON.stringify(list), 'the list of connections');
    const inbox = await first.get(`/inboxes/${connection.inbox_id}`);
    expect([inbox.status, inbox.body.name]).toEqual([200, inboxName(shop.name)]);
    holdsNothingOf(shop.key, JSON.stringify(inbox.body), 'the inbox');
  });
});

// --- The new inbox is the team's -------------------------------------------------

test.describe("The new inbox is the team's", () => {
  test('A new inbox in an account with an AI agent', async ({ page }) => {
    const answering = await first.inbox([first.userId]);
    // Left by a run that was broken off.
    if ((await first.get('/inclamo/ai/connection')).body.connected) await first.delete('/inclamo/ai/connection');
    const paired = await first.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [answering.id] });
    expect(paired.status, JSON.stringify(paired.body)).toBe(201);
    try {
      const shop = await shopWithBuyers();
      await signIn(page, users.admin);
      await openMarketplaces(page);
      const { inbox_id: inboxId } = await connectOnPage(page, shop);

      // The page and its form, in both languages, do not bring the AI up.
      const settings = page.locator('.inclamo-settings-page');
      await expect(settings).toContainText(shop.name);
      await openNewShop(page);
      const inEnglish = [await settings.innerText(), await form(page).innerText()].join('\n');
      expect(inEnglish).toContain(SAYS.buyers);
      expect(inEnglish).not.toMatch(/\bAI\b|artificial|\bagent|\bbot\b/i);
      await inUkrainian(page, async () => {
        await expect(settings).toContainText(shop.name);
        await openNewShop(page);
        const words = [await settings.innerText(), await form(page).innerText()].join('\n');
        expect(words).toContain(IN_UKRAINIAN.buyers);
        expect(words).not.toMatch(/ШІ|\bAI\b|штучн|агент|(?<!\p{L})бот/iu);
      });

      await page.goto(`/app/accounts/${accounts.first}/settings/ai-agent`);
      const choice = id => page.getByTestId(`inclamo-ai-inbox-${id}`);
      await expect(choice(inboxId)).toContainText(inboxName(shop.name), WAIT);
      await expect(choice(inboxId).getByRole('checkbox')).not.toBeChecked();
      await expect(choice(inboxId).getByRole('checkbox')).toBeEnabled();
      await expect(choice(answering.id).getByRole('checkbox')).toBeChecked();
      // Neither the helpdesk nor the AI service has it among the agent's inboxes.
      expect((await first.get('/inclamo/ai/connection')).body.connection.inbox_ids).toEqual([answering.id]);
      expect((await standIn.connection(accounts.first)).inbox_ids).toEqual([answering.id]);
    } finally {
      await first.delete('/inclamo/ai/connection');
    }
  });
});

// --- The key can be replaced --------------------------------------------------------

test.describe('The key can be replaced', () => {
  test('A new key for the same shop', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id, inbox_id: inboxId } = await connected(first, shop);
    const another = await prom.shop({ id: shop.id });
    const until = daysAhead(60);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, id);
    await expect(inRow(row, 'valid-until')).toHaveCount(0);

    await openKeyOf(page, row);
    const { status, body } = await send(page, { key: another.key, until });

    expect(status, JSON.stringify(body)).toBe(200);
    expect(body).toMatchObject({ id, inbox_id: inboxId, status: 'connected', credential_expires_on: until });
    await expect(done(page)).toHaveText(`The changes to ${shop.name} are saved.`);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'valid-until')).toHaveText(`The key is valid until ${inWords(until)}`);
    await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(shop.name)}`);
    expect((await inboxesNamed(first, shop.name)).map(inbox => inbox.id)).toEqual([inboxId]);

    const name = `Once more ${shop.id}`;
    await openNewShop(page);
    expect((await send(page, { name, key: another.key })).status).toBe(422);
    await expect(formError(page)).toHaveText(SAYS.elsewhere);
    await nothingMade(first, name);
  });

  test('The new key is refused', async ({ page }) => {
    // No dialogs, so only the key itself tells that this shop is connected.
    const shop = await prom.shop();
    const connection = await connected(first, shop);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, connection.id);

    await openKeyOf(page, row);
    const { status, body } = await send(page, { key: prom.newKey() });

    expect([status, body.error]).toEqual([422, 'key_refused']);
    await expect(formError(page)).toHaveText(SAYS.keyRefused);
    await form(page).getByTestId('inclamo-marketplaces-cancel').click();
    await expect(row).toHaveAttribute('data-status', 'connected');
    expect(await connectionOf(first, connection.id)).toEqual(connection);
    // The old key is still the shop's: nobody can connect it anew.
    const again = await ask(second, { name: `Second account ${shop.id}`, key: shop.key });
    expect([again.status, again.body.error]).toEqual([422, 'connected_elsewhere']);
  });

  test('The new key belongs to another shop', async ({ page }) => {
    const shop = await shopWithBuyers();
    const other = await shopWithBuyers();
    const connection = await connected(first, shop);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, connection.id);

    await openKeyOf(page, row);
    const { status, body } = await send(page, { key: other.key });

    expect([status, body.error]).toEqual([422, 'another_shop']);
    await expect(formError(page)).toHaveText(SAYS.anotherShop);
    await form(page).getByTestId('inclamo-marketplaces-cancel').click();
    await expect(row).toHaveAttribute('data-status', 'connected');
    expect(await connectionOf(first, connection.id)).toEqual(connection);
    // The old key is still in use, and the other shop's was not taken: that
    // shop can be connected as one of its own.
    const again = await ask(second, { name: `Second account ${shop.id}`, key: shop.key });
    expect([again.status, again.body.error]).toEqual([422, 'connected_elsewhere']);
    expect((await connected(first, other)).inbox_id).not.toBe(connection.inbox_id);
  });
});

// --- The end of the key is announced ---------------------------------------------------

test.describe('The end of the key is announced', () => {
  test('The key ends in five days', async ({ page }, info) => {
    const shop = await shopWithBuyers();
    await signIn(page, users.admin);
    await openMarketplaces(page);

    const { id } = await connectOnPage(page, shop, daysAhead(5));

    const row = rowOf(page, id);
    await expect(inRow(row, 'ends')).toHaveText(SAYS.endsSoon);
    await expect(inRow(row, 'key')).toHaveText('New key or date');
    await pictures(page, info, 'key-ends');

    // A new date is enough, and Prom is not asked for it: it would not answer now.
    await prom.next({ call: '*', answer: 'hold', times: 'always' });
    await openKeyOf(page, row);
    await expect(field(page, 'credential_expires_on')).toHaveValue(daysAhead(5));
    const { status, body } = await send(page, { until: daysAhead(60) });
    expect([status, body.credential_expires_on]).toEqual([200, daysAhead(60)]);
    await expect(inRow(row, 'ends')).toHaveCount(0);
    await expect(inRow(row, 'valid-until')).toHaveText(`The key is valid until ${inWords(daysAhead(60))}`);
  });
});

// --- A shop can be disconnected and connected again ---------------------------------------

test.describe('A shop can be disconnected and connected again', () => {
  test('An administrator disconnects a shop', async ({ page }) => {
    const shop = await shopWithBuyers();
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const { id, inbox_id: inboxId } = await connectOnPage(page, shop, daysAhead(60));
    const conversation = await conversationIn(first, inboxId, shop.name);
    const row = rowOf(page, id);

    await inRow(row, 'disconnect').click();
    const confirm = page.getByTestId('inclamo-marketplaces-confirm');
    await expect(confirm).toContainText(`Disconnect ${shop.name}?`);
    await expect(confirm).toContainText(SAYS.leaving);
    // Nothing happens before it is confirmed.
    expect((await connectionOf(first, id)).status).toBe('connected');
    await confirm.getByTestId('inclamo-marketplaces-confirm-yes').click();

    await expect(done(page)).toHaveText(`${shop.name} is disconnected.`);
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    await expect(inRow(row, 'status')).toHaveText('Disconnected');
    await forgetCalls();
    // The day the key ends went with the key.
    expect(await connectionOf(first, id)).toMatchObject({ status: 'disconnected', inbox_id: inboxId, credential_expires_on: null });

    // The inbox and its conversations are still there, for the team to read.
    await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(shop.name)}`);
    expect((await inboxesNamed(first, shop.name)).map(inbox => inbox.id)).toEqual([inboxId]);
    await page.goto(`/app/accounts/${accounts.first}/conversations/${conversation.id}`);
    await expect(page.locator(`#message${conversation.messageId}`)).toContainText(conversation.text, WAIT);
    // Nobody came to Prom with that key meanwhile.
    expect(await prom.requests({ shop: shop.id })).toEqual([]);
    // The shop is free for the rest of the installation.
    await connected(second, shop);
  });

  test('A disconnected shop is connected again', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id, inbox_id: inboxId } = await connected(first, shop);
    const conversation = await conversationIn(first, inboxId, shop.name);
    // Asked twice, it is disconnected all the same.
    for (let time = 0; time < 2; time += 1) expect((await first.delete(`${CONNECTIONS}/${id}`)).status).toBe(204);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, id);
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    await expect(inRow(row, 'key')).toHaveText('Connect again');

    await openKeyOf(page, row);
    const { status, body } = await send(page, { key: shop.key });

    expect(status, JSON.stringify(body)).toBe(200);
    expect(body).toMatchObject({ id, inbox_id: inboxId, status: 'connected' });
    await expect(done(page)).toHaveText(`${shop.name} is connected.`);
    await expect(row).toHaveAttribute('data-status', 'connected');
    await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(shop.name)}`);
    expect((await inboxesNamed(first, shop.name)).map(inbox => inbox.id)).toEqual([inboxId]);
    expect((await first.get(`/conversations/${conversation.id}`)).body.inbox_id).toBe(inboxId);
  });

  test('The inbox is deleted', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { id, inbox_id: inboxId } = await connected(first, shop);
    const name = inboxName(shop.name);
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${accounts.first}/settings/inboxes/list`);
    // Chatwoot's list of inboxes: a row's buttons have icons and no names.
    const entry = page.locator('.divide-y > div').filter({ has: page.locator(`span[title="${name}"]`) });
    await entry.locator('button:has(.i-woot-bin)').click(WAIT);
    await page.getByPlaceholder(`Please type ${name} to confirm`).fill(name);
    await page.getByRole('button', { name: /^Yes, Delete/ }).click();

    // The helpdesk deletes an inbox in the background.
    await eventually(() => connectionOf(first, id), connection => !connection);
    await openMarketplaces(page);
    await expect(rowOf(page, id)).toHaveCount(0);
    const { inbox_id: newInboxId } = await connectOnPage(page, shop);
    expect(newInboxId).not.toBe(inboxId);
  });
});

// --- Nobody writes first from the helpdesk ---------------------------------------------------

test.describe('Nobody writes first from the helpdesk', () => {
  test('Starting a conversation with a contact', async ({ page }) => {
    const shop = await shopWithBuyers();
    const { inbox_id: inboxId } = await connected(first, shop);
    // The agent works in both inboxes, and the contact is a buyer of the shop:
    // nothing but the channel keeps its inbox out.
    const ordinary = await first.inbox([agent.userId]);
    expect((await first.post('/inbox_members', { inbox_id: inboxId, user_ids: [agent.userId] })).status).toBe(200);
    expect(((await agent.get('/inboxes')).body.payload || []).map(inbox => inbox.id)).toEqual(expect.arrayContaining([ordinary.id, inboxId]));
    const { contactId } = await conversationIn(first, inboxId, shop.name);

    await signIn(page, users.agent);
    // Until this answer the page knows only the inboxes the contact wrote to.
    const offered = page.waitForResponse(response => new URL(response.url()).pathname.endsWith(`/contacts/${contactId}/contactable_inboxes`), WAIT);
    await page.goto(`/app/accounts/${accounts.first}/contacts/${contactId}`);
    const ids = (await (await offered).json()).payload.map(({ inbox }) => inbox.id);
    expect(ids).toContain(ordinary.id);
    expect(ids).not.toContain(inboxId);
    await page.getByRole('button', { name: 'Send message', exact: true }).click(WAIT);
    const compose = page.locator('[data-popover-content]');
    await compose.getByRole('button', { name: 'Show inboxes', exact: true }).click();

    await expect(compose.getByRole('button', { name: ordinary.name, exact: true })).toBeVisible();
    await expect(compose.getByRole('button', { name: inboxName(shop.name) })).toHaveCount(0);
  });
});
