// Scenarios of behavior contract `widget-voice-availability`: the "Talk to us"
// button of the website widget while the AI service can take no calls. Each
// describe is a requirement, each test one of its scenarios;
// scripts/check-e2e-coverage.mjs relies on the names.
//
// The account "E2E Voice" (e2e/setup.rb) is this file's own: what the AI service
// says of its voice, and a refusal at a press, hide the button in the whole
// account. Its two websites have the address the store page is served from. The
// AI service is the stand-in agent, which says what a test has it say
// (docs/ai-connector.md §1.5, §5.9).
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test, expect } from '@playwright/test';
import { signIn, apiAs, users } from '../lib/helpdesk.mjs';
import { accountNamed, baseline, helpdeskUrl, openEditor, published, storeBrowser, websiteInbox, widgetConfig, within } from '../lib/website.mjs';
import { standIn, againstAiService } from '../lib/agent.mjs';
import { UNAVAILABLE, press, voiceVisitor } from '../lib/voice.mjs';

test.use(storeBrowser);
test.describe.configure({ timeout: 150_000 });

let account;
let admin;
let neighbour; // another account, with an AI agent connection of its own
let shop;
let outlet;

test.beforeAll(async ({ playwright }) => {
  if (againstAiService) return;
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  const everywhere = await apiAs(request, users.admin);
  account = await accountNamed(everywhere, 'E2E Voice');
  admin = within(everywhere, account);
  shop = await websiteInbox(admin, 'E2E Voice Shop', { website_url: helpdeskUrl() });
  outlet = await websiteInbox(admin, 'E2E Voice Outlet', { website_url: helpdeskUrl() });
  for (const inbox of [shop, outlet]) await published(admin, inbox.id, baseline({ voice: true }));
  await connect(admin, [shop, outlet]);

  const neighbourId = await accountNamed(everywhere, 'E2E Voice Neighbour');
  neighbour = { id: neighbourId, admin: within(everywhere, neighbourId) };
  await connect(neighbour.admin, [await websiteInbox(neighbour.admin, 'E2E Voice Neighbour')]);
});

// Every test starts with voice available and the AI service giving sessions.
test.beforeEach(async () => {
  test.skip(againstAiService, 'only the stand-in agent says what a test has it say of its voice');
  await standIn.voiceSwitch(null);
  expect(await tell({ available: true })).toEqual({ status: 200, body: { available: true } });
});

test.afterAll(async () => {
  if (againstAiService) return;
  await standIn.voiceSwitch(null).catch(() => {});
  for (const api of [admin, neighbour?.admin]) await api?.delete('/inclamo/ai/connection');
});

// --- helpers of this file ---------------------------------------------------

async function connect(api, inboxes) {
  if ((await api.get('/inclamo/ai/connection')).body.connected) await api.delete('/inclamo/ai/connection');
  const answer = await api.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: inboxes.map(inbox => inbox.id) });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
}

// What the AI service says of the account's voice; answers what the helpdesk said.
const tell = (message, options) => standIn.voiceState(account, message, options);

// A moment as the calls write it, without fractions of a second.
const moment = time => new Date(time).toISOString().replace(/\.\d+Z$/, 'Z');
const nextMonth = () => {
  const now = new Date();
  return moment(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));
};
const used = until => ({ available: false, until, reason: 'allowance_used' });

// What the editor is told of voice; without `off` while it is available.
const voiceOf = async inbox => (await widgetConfig(admin, inbox.id)).voice;
const VOICE = { rollout: true, connected: true };

// Waits until a moment some seconds ahead has passed.
const passed = until => new Promise(resolve => setTimeout(resolve, Math.max(0, Date.parse(until) - Date.now()) + 1_000));

// A page loaded now has the button, or has none and asks for nothing of voice.
async function expectButton(browser, inbox, shown) {
  const shopper = await voiceVisitor(browser, inbox);
  await expect(shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first()).toBeVisible();
  if (shown) await expect(shopper.talk).toBeVisible();
  else await expect(shopper.talk).toHaveCount(0);
  expect(shopper.fetched).toEqual([]);
  await shopper.close();
}

async function expectChat(shopper) {
  await shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first().click();
  await expect(shopper.widget.locator('#chat-input')).toBeVisible();
}

// --- requirements -----------------------------------------------------------

test.describe('The AI service can say that voice is off', () => {
  test("The month's minutes are used", async ({ browser }) => {
    const until = nextMonth();
    expect(await tell(used(until))).toEqual({ status: 200, body: used(until) });

    // In every website of the account, and the chat goes on.
    await expectButton(browser, outlet, false);
    const shopper = await voiceVisitor(browser, shop);
    await expect(shopper.talk).toHaveCount(0);
    await expectChat(shopper);
    expect(shopper.fetched).toEqual([]);
    await shopper.close();
  });

  // The moment is some seconds ahead here; the moment itself is under test with a
  // moved clock (custom/spec/requests/api/v1/accounts/inclamo/ai_voice_spec.rb).
  test('The next month begins', async ({ browser }) => {
    const until = moment(Date.now() + 10_000);
    expect((await tell(used(until))).body).toEqual(used(until));
    expect(await voiceOf(shop)).toEqual({ ...VOICE, off: { until, reason: 'allowance_used' } });

    await passed(until);
    expect(await voiceOf(shop)).toEqual(VOICE);
    await expectButton(browser, shop, true);
  });

  test('The merchant moves to a paid plan', async ({ browser }) => {
    await tell(used(nextMonth()));
    await expectButton(browser, shop, false);

    expect(await tell({ available: true })).toEqual({ status: 200, body: { available: true } });
    await expectButton(browser, shop, true);
  });

  test('A page opened before', async ({ browser }) => {
    const shopper = await voiceVisitor(browser, shop);
    await expect(shopper.talk).toBeVisible();
    await tell(used(nextMonth()));
    const before = (await standIn.voiceSessions(shop.id)).length;

    const answer = await press(shopper);
    expect(answer.status()).toBe(403);
    expect((await answer.json()).error).toBe('voice_off');
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    expect(await standIn.voiceSessions(shop.id)).toHaveLength(before);
    await expectChat(shopper);
    await shopper.close();
  });

  test("Another account's credential", async ({ browser }) => {
    const stranger = { as: neighbour.id };
    expect((await tell(used(nextMonth()), stranger)).status).toBe(401);
    expect(await voiceOf(shop)).toEqual(VOICE);
    await expectButton(browser, shop, true);

    // Nor does it bring the button back.
    await tell({ available: false, reason: 'paused' });
    expect((await tell({ available: true }, stranger)).status).toBe(401);
    await expectButton(browser, shop, false);
  });

  test('The account is connected again', async ({ browser }) => {
    await tell({ available: false, reason: 'paused' });
    await expectButton(browser, shop, false);

    expect((await admin.delete('/inclamo/ai/connection')).status).toBe(200);
    await connect(admin, [shop, outlet]);
    await expectButton(browser, shop, true);
  });
});

test.describe('A refusal at the press hides the button for an hour at most', () => {
  test('A refusal at the press', async ({ browser }) => {
    await standIn.voiceSwitch({ mode: 'not_now', available_at: nextMonth() });
    const shopper = await voiceVisitor(browser, shop);
    const answer = await press(shopper);
    expect(answer.status()).toBe(503);
    expect((await answer.json()).error).toBe('voice_unavailable');
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    await shopper.close();

    const { off } = await voiceOf(shop);
    expect(off.reason).toBe('refused');
    const minutes = (Date.parse(off.until) - Date.now()) / 60_000;
    expect(minutes).toBeGreaterThan(0);
    expect(minutes).toBeLessThanOrEqual(60);
    await expectButton(browser, shop, false);
    await expectButton(browser, outlet, false);

    // A sooner moment of the AI service's is kept as it is.
    await tell({ available: true });
    const sooner = moment(Date.now() + 10 * 60_000);
    await standIn.voiceSwitch({ mode: 'not_now', available_at: sooner });
    const next = await voiceVisitor(browser, shop);
    expect((await press(next)).status()).toBe(503);
    expect((await voiceOf(shop)).off.until).toBe(sooner);
    await next.close();
  });

  // The stand-in tells the helpdesk before it answers the press it was asked for.
  test("The AI service's message overtakes the refusal", async ({ browser }) => {
    const until = nextMonth();
    await standIn.voiceSwitch({ mode: 'not_now', available_at: until, meanwhile: used(until) });
    const shopper = await voiceVisitor(browser, shop);
    expect((await press(shopper)).status()).toBe(503);
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    await shopper.close();

    expect(await voiceOf(shop)).toEqual({ ...VOICE, off: { until, reason: 'allowance_used' } });
    await expectButton(browser, shop, false);
  });

  test('Voice becomes available during a press', async ({ browser }) => {
    const until = moment(Date.now() + 3_000);
    await tell(used(until));
    await passed(until);
    await standIn.voiceSwitch({ mode: 'not_now', available_at: nextMonth(), meanwhile: { available: true } });
    const shopper = await voiceVisitor(browser, shop);
    expect((await press(shopper)).status()).toBe(503);
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    await shopper.close();

    expect(await voiceOf(shop)).toEqual(VOICE);
    await expectButton(browser, shop, true);
  });

  test('The AI service does not answer', async ({ browser }) => {
    await standIn.voiceSwitch({ mode: 'silent' });
    const shopper = await voiceVisitor(browser, shop);
    const answer = await press(shopper);
    expect(answer.status()).toBe(503);
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    await shopper.close();

    expect(await voiceOf(shop)).toEqual(VOICE);
    await expectButton(browser, shop, true);
  });
});

test.describe('The merchant sees why the button is hidden', () => {
  // The editor's words, from the language file of this source revision. A line
  // it holds no words for is not shown (docs/website-widget.md).
  const dictionary = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'shims', 'app', 'javascript', 'dashboard', 'inclamo', 'locale', 'en.json');
  const words = key => JSON.parse(readFileSync(dictionary, 'utf8')).WEBSITE_WIDGET[key];

  // The editor of the shop, its switch on, with the line of `key` under it.
  async function expectReason(page, key, values = {}) {
    await signIn(page, users.admin);
    await openEditor(page, account, shop.id);
    await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
    await expect(page.getByRole('checkbox', { name: 'Show the “Talk to us” button' })).toBeChecked();
    const line = page.locator('.widget-voice-switch + .widget-empty');
    const text = words(key);
    if (text) await expect(line).toHaveText(text.replace('{date}', values.date));
    else await expect(line).toHaveCount(0);
  }

  test('The minutes are used', async ({ page }) => {
    const until = nextMonth();
    await tell(used(until));
    expect(await voiceOf(shop)).toEqual({ ...VOICE, off: { until, reason: 'allowance_used' } });
    const date = new Date(until).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' });
    await expectReason(page, 'VOICE_MINUTES_USED', { date });
    expect((await widgetConfig(admin, shop.id)).settings.voice).toBe(true);
  });

  test('Another reason', async ({ page }) => {
    await tell({ available: false, reason: 'paused' });
    expect(await voiceOf(shop)).toEqual({ ...VOICE, off: { until: null, reason: 'paused' } });
    await expectReason(page, 'VOICE_NOT_AVAILABLE');
    expect((await widgetConfig(admin, shop.id)).settings.voice).toBe(true);
  });
});
