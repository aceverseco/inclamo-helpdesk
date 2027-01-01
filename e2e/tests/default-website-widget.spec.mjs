// Scenarios of behavior contract `default-website-widget`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The accounts are those of invented stores the stand-in store app
// (e2e/stand-in-app) provisions in this run, and a shopper meets their chat on
// the stand-in's storefront page. The words of a new inbox are the tests' own:
// e2e/fixtures/website_inbox_texts.json stands in the helpdesk's place for the
// approved ones, in Ukrainian alone, so a store in another language is one
// without words (dev/docker-compose.e2e.yaml).
//
// The operator's list of accounts that may offer voice is read when the
// helpdesk starts, and the tests cannot restart it. The stack runs a second
// helpdesk process on the same database that was given no list, so one account
// is looked at through the process that does not name it and through the one
// that does. The account from before the upgrade is made by e2e/setup.rb.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test, expect } from '@playwright/test';
import { storeApp, storefrontUrl, unprovisionedUrl, setPassword, personApi } from '../lib/app.mjs';
import { apiAs, signIn, eventually, users } from '../lib/helpdesk.mjs';
import { helpdeskUrl, storeBrowser, waitForWidget, widgetConfig, toHome, openEditor, saveEditor, conversationCreated, messagesOf, accountNamed, within } from '../lib/website.mjs';

test.use(storeBrowser);

const here = dirname(fileURLToPath(import.meta.url));
const WORDS = JSON.parse(readFileSync(join(here, '..', 'fixtures', 'website_inbox_texts.json'), 'utf8')).uk;
const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const store = name => `e2e-${run}-widget-${name}.myshopify.com`;
const person = name => ({ email: `e2e-${run}-widget-${name}@example.test`, name: `E2E Widget ${name}` });
const password = name => `Own-${name}-Passw0rd!`;
const OLDER_STORE = 'e2e-older-store.myshopify.com';

// #1F2937, and the colour Chatwoot gives an inbox nobody chose one for (#1f93ff).
const DARK = 'rgb(31, 41, 55)';
const CHATWOOT_BLUE = 'rgb(31, 147, 255)';
const VOICE_SWITCH = 'Show the “Talk to us” button';
const NOT_ANSWERED = 'The AI agent does not answer in this website, so visitors do not see the button. Choose this website on the AI agent page.';
// What the widget is told of its look: everything but the words, the language and voice.
const LOOK = {
  position: 'right', type: 'standard', launcher_title: '', icon: 'chat', offset_x: 20, offset_y: 20, theme: 'light', language_mode: 'fixed',
  visibility: { mode: 'all', rules: [] }, links: [],
};

// What the tests learn on the way and later ones use.
const made = {};

// Several of these open the editor and the storefront page more than once.
test.describe.configure({ mode: 'serial', timeout: 150_000 });

// --- helpers of this file ---------------------------------------------------

// A new store whose administrator has set a password, with the storefront
// inbox the account was created with, as the app learns it.
async function newStore(name, shop = {}) {
  const admin = person(name);
  const asked = { shop: { name: `Widget store ${name} ${run}`, ...shop }, admin };
  const answer = await storeApp.provision(store(name), asked);
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(name))).toBe(200);
  const chat = await storeApp.storefrontChat(store(name));
  expect([chat.status, chat.body.outcome]).toEqual([200, 'existed']);
  const api = await personApi(admin.email, password(name));
  const accountId = answer.body.account_id;
  return { name, domain: store(name), admin, asked, accountId, account: api.within(accountId), inboxId: chat.body.inbox_id, token: chat.body.website_token };
}

// Both requests of the app, as it sends them again for a store it knows.
async function appAsksAgain(shop) {
  const answers = [await storeApp.provision(shop.domain, shop.asked), await storeApp.storefrontChat(shop.domain)];
  expect(answers.map(answer => [answer.status, answer.body.outcome])).toEqual([[200, 'existed'], [200, 'existed']]);
}

// The store's AI agent is connected by the app and answers in the storefront inbox.
async function connectAgent(shop) {
  const answer = await storeApp.agent(shop.domain);
  expect([answer.status, answer.body.inbox_ids], JSON.stringify(answer.body)).toEqual([201, [shop.inboxId]]);
}

// The store's administrator with the widget editor open, past Chatwoot's own
// first-run form, which is finished the way that form finishes it.
async function editorOf(page, shop) {
  expect((await shop.account.patch('/onboarding', { onboarding_step: 'account_details' })).status).toBe(200);
  await signIn(page, { email: shop.admin.email, password: password(shop.name) });
  await openEditor(page, shop.accountId, shop.inboxId);
}
const homeTab = page => page.getByRole('tab', { name: 'Home screen', exact: true }).click();
const voiceSwitch = page => page.getByRole('checkbox', { name: VOICE_SWITCH });

// A new shopper on the store's storefront page. `channel` is what the helpdesk
// told the widget.
async function shopperOn(browser, domain) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  const page = await context.newPage();
  await page.goto(storefrontUrl(domain));
  await waitForWidget(page);
  const widget = page.frameLocator('#chatwoot_live_chat_widget');
  return {
    page,
    widget,
    channel: await widget.locator('body').evaluate(() => window.chatwootWebChannel),
    launcher: page.locator('#cw-bubble-holder .woot-widget-bubble:not(.woot--close)'),
    starters: widget.locator('.inclamo-home-actions button'),
    talk: widget.getByRole('button', { name: 'Talk to us', exact: true }),
    close: () => context.close(),
  };
}

const conversationsOf = async shop => (await shop.account.get(`/conversations?inbox_id=${shop.inboxId}&status=all&assignee_type=all`)).body?.data?.payload || [];
const incomingOf = async (shop, id) => (await messagesOf(shop.account, id)).filter(message => message.message_type === 0).map(message => message.content);

// --- the scenarios ----------------------------------------------------------

test.describe("A new hosted account's website inbox starts ready", () => {
  test('A store gets its helpdesk', async ({ page, browser }) => {
    const shop = await newStore('ready');
    made.ready = shop;

    const shopper = await shopperOn(browser, shop.domain);
    await expect(shopper.launcher).toHaveCSS('background-color', DARK);
    await expect(shopper.launcher).toHaveCSS('right', '20px');
    await expect(shopper.launcher).toHaveCSS('bottom', '20px');
    expect(await shopper.page.evaluate(() => ({ position: window.$chatwoot.position, type: window.$chatwoot.type, title: window.$chatwoot.launcherTitle, theme: window.$chatwoot.darkMode, locale: window.$chatwoot.locale })))
      .toEqual({ position: 'right', type: 'standard', title: '', theme: 'light', locale: 'en' });
    expect(shopper.channel).toMatchObject({ widgetColor: '#1F2937', avatarUrl: '', portal: null, preChatFormEnabled: false, csatSurveyEnabled: false, replyTime: 'in_a_day' });
    expect(shopper.channel.inclamoWidget).toMatchObject({ ...LOOK, locale: 'en' });
    await shopper.close();

    await editorOf(page, shop);
    await expect(page.getByLabel('Choose brand color', { exact: true })).toHaveValue('#1f2937');
    for (const [name, value] of [[/^Chat icon/, 'chat'], [/^Button style/, 'standard'], [/^Position/, 'right'], [/^Appearance/, 'light']]) {
      await expect(page.getByRole('combobox', { name })).toHaveValue(value);
    }
    for (const name of [/^Side offset/, /^Bottom offset/]) await expect(page.getByRole('spinbutton', { name })).toHaveValue('20');
  });

  test('Voice is on from the start', async ({ page }) => {
    await editorOf(page, made.ready);
    await homeTab(page);

    await expect(voiceSwitch(page)).toBeChecked();
    expect((await widgetConfig(made.ready.account, made.ready.inboxId)).settings.voice).toBe(true);
  });
});

test.describe("The greeting and the starters are neutral and in the account's language", () => {
  test('A Ukrainian account', async ({ browser }) => {
    const shop = await newStore('ukrainian', { locale: 'uk' });
    made.ukrainian = shop;

    const shopper = await shopperOn(browser, shop.domain);
    expect(shopper.channel).toMatchObject({ locale: 'uk', widgetColor: '#1F2937', welcomeTitle: WORDS.title, welcomeTagline: WORDS.tagline });
    await shopper.launcher.click();
    await expect(shopper.widget.getByText(WORDS.title, { exact: true })).toBeVisible();
    await expect(shopper.widget.getByText(WORDS.tagline, { exact: true })).toBeVisible();
    // The words for an account with a store, in their order, and no others.
    await expect(shopper.starters).toHaveCount(WORDS.store.length);
    expect((await shopper.starters.allInnerTexts()).map(text => text.trim())).toEqual(WORDS.store.map(entry => entry.label));
    await shopper.close();
  });

  test('A language without texts', async ({ browser }) => {
    const shop = await newStore('german', { locale: 'de' });

    const shopper = await shopperOn(browser, shop.domain);
    expect(shopper.channel).toMatchObject({ locale: 'de', widgetColor: '#1F2937', welcomeTitle: null, welcomeTagline: null });
    expect(shopper.channel.inclamoWidget).toMatchObject({ ...LOOK, starters: [] });
    await expect(shopper.launcher).toHaveCSS('background-color', DARK);
    await shopper.launcher.click();
    await expect(shopper.widget.getByRole('button', { name: 'Unterhaltung beginnen', exact: true })).toBeVisible();
    await expect(shopper.starters).toHaveCount(0);
    expect((await widgetConfig(shop.account, shop.inboxId)).settings.voice).toBe(true);
    await shopper.close();
  });

  test('A shopper presses a starter', async ({ browser }) => {
    const shop = made.ukrainian;
    const [, second] = WORDS.store;
    const shopper = await shopperOn(browser, shop.domain);
    await shopper.launcher.click();

    const created = conversationCreated(shopper.page);
    await shopper.widget.getByRole('button', { name: second.label }).click();
    expect((await created).status()).toBe(200);

    await expect(shopper.widget.getByText(second.message, { exact: true })).toBeVisible();
    const [conversation, ...others] = await eventually(() => conversationsOf(shop), list => list.length > 0);
    expect(others).toEqual([]);
    expect(conversation).toMatchObject({ inbox_id: shop.inboxId, status: 'open' });
    expect(await incomingOf(shop, conversation.id)).toEqual([second.message]);
    await shopper.close();
  });
});

test.describe('The merchant can change or switch off everything', () => {
  test('The merchant turns voice off', async ({ page, browser }) => {
    const shop = made.ready;
    await connectAgent(shop);
    const before = await shopperOn(browser, shop.domain);
    await before.launcher.click();
    await expect(before.talk).toBeVisible();
    await before.close();

    await editorOf(page, shop);
    await homeTab(page);
    await voiceSwitch(page).uncheck();
    await saveEditor(page);
    await appAsksAgain(shop);

    await openEditor(page, shop.accountId, shop.inboxId);
    await homeTab(page);
    await expect(voiceSwitch(page)).toBeVisible();
    await expect(voiceSwitch(page)).not.toBeChecked();
    const after = await shopperOn(browser, shop.domain);
    await after.launcher.click();
    await toHome(after);
    await expect(after.talk).toHaveCount(0);
    await after.close();
  });

  test('The merchant changes the look and the texts', async ({ page, browser }) => {
    const shop = made.ukrainian;
    // The administrator works in English; the words of the inbox stay as they were written.
    expect((await shop.account.patch('', { locale: 'en' })).status).toBe(200);
    await editorOf(page, shop);
    await page.getByLabel('Choose brand color', { exact: true }).fill('#7c3aed');
    await homeTab(page);
    await expect(page.getByLabel('Welcome heading', { exact: true })).toHaveValue(WORDS.title);
    await page.getByLabel('Welcome heading', { exact: true }).fill('');
    await page.getByLabel('Welcome message').fill('');
    const entries = page.locator('article.widget-entry').filter({ has: page.getByLabel('Message to send') });
    await expect(entries).toHaveCount(WORDS.store.length);
    for (let index = 0; index < WORDS.store.length; index += 1) await entries.nth(index).getByRole('checkbox', { name: 'Enabled' }).uncheck();
    await saveEditor(page);
    await appAsksAgain(shop);

    const shopper = await shopperOn(browser, shop.domain);
    await expect(shopper.launcher).toHaveCSS('background-color', 'rgb(124, 58, 237)');
    expect(shopper.channel).toMatchObject({ widgetColor: '#7c3aed', welcomeTitle: '', welcomeTagline: '' });
    await shopper.launcher.click();
    await expect(shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true })).toBeVisible();
    await expect(shopper.starters).toHaveCount(0);
    await expect(shopper.widget.getByText(WORDS.title, { exact: true })).toHaveCount(0);
    await shopper.close();
  });
});

test.describe('What exists stays as it is', () => {
  let everywhere;

  // apiAs keeps what it makes for the test files after this one, so its request must not end with a test.
  test.beforeAll(async ({ playwright }) => {
    everywhere = await apiAs(await playwright.request.newContext({ baseURL: helpdeskUrl() }), users.admin);
  });

  test('An account from before', async ({ browser }) => {
    const older = within(everywhere, await accountNamed(everywhere, 'E2E Older Store'));
    const chat = await storeApp.storefrontChat(OLDER_STORE);
    expect([chat.status, chat.body.outcome]).toEqual([200, 'existed']);

    // The operator's run gave the chat its settings, and none of the look, the words or voice.
    const inbox = (await older.get(`/inboxes/${chat.body.inbox_id}`)).body;
    expect(inbox).toMatchObject({ reply_time: 'in_a_day', widget_color: '#1f93ff', welcome_title: null, welcome_tagline: null });
    expect((await widgetConfig(older, inbox.id)).settings).toMatchObject({ voice: false, starters: [] });
    const shopper = await shopperOn(browser, OLDER_STORE);
    await expect(shopper.launcher).toHaveCSS('background-color', CHATWOOT_BLUE);
    expect(shopper.channel.inclamoWidget).toEqual({});
    await shopper.close();
  });

  test('An inbox made by hand', async () => {
    const shop = made.ready;

    // The request of the dashboard's own form for a new website.
    const answer = await shop.account.post('/inboxes', { name: 'Our other site', channel: { type: 'web_widget', website_url: `https://by-hand-${run}.example` } });

    expect(answer.status, JSON.stringify(answer.body)).toBe(200);
    expect(answer.body).toMatchObject({ widget_color: '#1f93ff', welcome_title: null, welcome_tagline: null, reply_time: 'in_a_few_minutes' });
    expect((await widgetConfig(shop.account, answer.body.id)).settings).toMatchObject({ ...LOOK, voice: false, starters: [] });
  });
});

test.describe('Voice on does not promise a button', () => {
  // The widget as the helpdesk process at `base` serves it, on its home screen,
  // on a site: a chat that no page frames offers no voice.
  async function widgetFrom(browser, base, shop) {
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const page = await context.newPage();
    const code = `<script src="${base}/packs/js/sdk.js"></script><script>chatwootSDK.run(${JSON.stringify({ baseUrl: base, websiteToken: shop.token })});</script>`;
    await page.route(`${base}/e2e-site`, route => route.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="en"><body><h1>Site</h1>${code}</body></html>` }));
    await page.goto(`${base}/e2e-site`);
    await waitForWidget(page);
    await page.evaluate(() => window.$chatwoot.toggle('open'));
    const widget = page.frameLocator('#chatwoot_live_chat_widget');
    await expect(widget.getByRole('button', { name: 'Start Conversation', exact: true })).toBeVisible({ timeout: 45_000 });
    return {
      talk: widget.getByRole('button', { name: 'Talk to us', exact: true }),
      voice: await widget.locator('body').evaluate(() => window.chatwootWebChannel.inclamoWidget.voice),
      close: () => context.close(),
    };
  }

  test('No agent yet', async ({ page, browser }) => {
    const shop = await newStore('waiting');
    made.waiting = shop;
    expect((await widgetConfig(shop.account, shop.inboxId)).settings.voice).toBe(true);

    const shopper = await shopperOn(browser, shop.domain);
    await shopper.launcher.click();
    await toHome(shopper);
    await expect(shopper.talk).toHaveCount(0);
    const text = `Is the blue one in stock? ${run}`;
    await shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true }).click();
    await shopper.widget.locator('#chat-input').fill(text);
    await shopper.widget.locator('#chat-input').press('Enter');
    await expect(shopper.widget.getByText(text, { exact: true })).toBeVisible();
    const [conversation] = await eventually(() => conversationsOf(shop), list => list.length === 1);
    expect(await incomingOf(shop, conversation.id)).toEqual([text]);
    await shopper.close();

    await editorOf(page, shop);
    await homeTab(page);
    await expect(voiceSwitch(page)).toBeChecked();
    await expect(page.getByText(NOT_ANSWERED)).toBeVisible();
  });

  test('The account is not on the list', async ({ browser }) => {
    const shop = made.waiting;
    await connectAgent(shop);

    const widget = await widgetFrom(browser, unprovisionedUrl(), shop);

    expect(widget.voice).toBe(false);
    await expect(widget.talk).toHaveCount(0);
    await widget.close();
  });

  test('The operator adds the account', async ({ browser }) => {
    const shop = made.waiting;
    const saved = await widgetConfig(shop.account, shop.inboxId);

    const widget = await widgetFrom(browser, (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, ''), shop);
    expect(widget.voice).toBe(true);
    await expect(widget.talk).toBeVisible();
    await widget.close();
    const shopper = await shopperOn(browser, shop.domain);
    await shopper.launcher.click();
    await expect(shopper.talk).toBeVisible();
    await shopper.close();

    // Nobody saved anything in between: the inbox is as it was made.
    expect(saved.settings.voice).toBe(true);
    expect((await widgetConfig(shop.account, shop.inboxId)).revision).toBe(saved.revision);
  });
});
