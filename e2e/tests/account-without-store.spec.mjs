// Scenarios of behavior contract `account-without-store`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// Two website accounts are made by the operator's command (e2e/operator), one
// in English and one in Ukrainian; the Ukrainian one loses its website chat on
// the way. The account of a store is the stand-in store app's
// (e2e/stand-in-app), and its store is never connected. The last requirement
// connects the English account to the development store and takes it off again,
// so every other test finds an account without a store.
//
// The rows a browser cannot tell apart are shown by the backend specs: an
// account an operator made in the console, one of a self-hosted installation,
// and which of several website inboxes setup shows
// (custom/spec/lib/inclamo/without_store_spec.rb and
// custom/spec/requests/api/v1/accounts/inclamo/setup_without_store_spec.rb).
import { test, expect } from '@playwright/test';
import { storeApp, websiteAccounts, setPassword, personApi } from '../lib/app.mjs';
import { signIn, openCustomerPane, openOrders, manageTab, openManageSection, withWorkspaceTools, eventually, proxy, bench, users } from '../lib/helpdesk.mjs';
import { conversationWith, writtenOnWebsite } from '../lib/agent.mjs';
import { newWebsiteAccount, agentJoins, agentLeaves } from '../lib/operator.mjs';
import { helpdeskUrl, storeBrowser, waitForWidget, openEditor } from '../lib/website.mjs';
import { register, disconnect } from '../lib/comments.mjs';
import { meta, facebookPost } from '../lib/meta.mjs';
import { card, editor, save } from '../lib/publications.mjs';
import { tiktok, connectThroughCallback, tiktokId, tiktokOrder, tiktokTracking, tiktokProduct } from '../lib/tiktok.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// Unique per worker as well: a worker started again after a failure makes accounts of its own.
const once = Date.now().toString(36);
const tag = name => `${name} ${once}`;

const STEPS_WITH_STORE = ['Shopify', 'Channels and team', 'Staff permissions', 'AI permissions', 'Verify setup'];
const WORDS = {
  en: {
    steps: ['Website', 'Channels and team', 'Verify setup'],
    intro: 'Put the chat on your website, add your channels and invite your team.',
    notServed: 'The AI agent is not connected, so your team answers the messages.',
    noAi: 'The AI agent is not connected yet, so your team answers the messages. It needs a published article to answer from: see Settings, AI agent.',
    notChecked: 'We cannot see whether the code is in place.',
  },
  uk: {
    steps: ['Сайт', 'Канали та команда', 'Перевірка налаштування'],
    intro: 'Додайте чат на свій сайт, підключіть канали й запросіть команду.',
    noAi: 'ШІ-агента ще не підключено, тож на повідомлення відповідає ваша команда. Щоб він відповідав, потрібна хоча б одна опублікована стаття. Дивіться «Налаштування», «ШІ-агент».',
    notChecked: 'Ми не бачимо, чи код уже стоїть на сайті.',
  },
};
const ALWAYS_SHOWN = ['Urgent', 'Handed over by AI', 'Overdue'];
const ABOUT_ORDERS = ['Delivery', 'Cancellation', 'Damage', 'Missing parts', 'Return'];
const STORE_PAGES = ['order-actions', 'preset-rules', 'discount-codes'];
const OTHER_PAGES = ['setup', 'website-widget', 'team-queues', 'sla-policies', 'ai-agent'];

let english;
let ukrainian;
// What the tests make on the way and later ones use.
const made = {};

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async () => {
  // Each run of the command starts the helpdesk's code anew.
  test.setTimeout(420_000);
  await proxy.reset();
  english = await newWebsiteAccount('nostore');
  ukrainian = await newWebsiteAccount('nostore-uk', { language: 'uk' });
});

test.afterAll(async () => {
  await proxy.reset();
  if (made.agentId) await agentLeaves(english, made.agentId);
});

// --- helpers of this file ---------------------------------------------------

const setupOf = async site => (await site.account.get('/inclamo/setup')).body;
const queuesOf = async site => (await site.account.get('/inclamo/team_queues?all=1')).body.queues;
const queueNamed = async (site, name) => (await queuesOf(site)).find(queue => queue.name === name);

// The stack's agent works in the English account too.
const agent = async () => {
  made.agentId ??= await agentJoins(english);
  return users.agent;
};

// A conversation somebody began in the chat of the English account's website.
const websiteConversation = async browser => {
  made.conversationId ??= await writtenOnWebsite(browser, english.account, english.inbox, `Do you ship to Lviv? ${tag('site')}`);
  return made.conversationId;
};

// An account the store app made for a store that is not connected yet.
async function storeAccount() {
  if (made.store) return made.store;
  const name = `nostore-${once}`;
  const admin = { email: `e2e-${run}-${name}-store@example.test`, name: 'E2E Store owner' };
  const password = `Own-${once}-Passw0rd!`;
  const answer = await storeApp.provision(`e2e-${run}-${name}.myshopify.com`, { shop: { name: `Store ${once}` }, admin });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password)).toBe(200);
  const api = await personApi(admin.email, password);
  const accountId = answer.body.account_id;
  const account = api.within(accountId);
  // Chatwoot's first-run form.
  expect((await account.patch('/onboarding', { onboarding_step: 'account_details' })).status).toBe(200);
  await api.fill(accountId, 1, `nostore-${once}`);
  const conversation = await conversationWith(account, `Question 1 of nostore-${once}`);
  made.store = { email: admin.email, password, accountId, account, conversationId: conversation.id };
  return made.store;
}

// The Ukrainian account with nothing left of its website chat.
async function withoutInbox() {
  const inboxes = async () => (await ukrainian.account.get('/inboxes')).body.payload;
  for (const inbox of await inboxes()) expect((await ukrainian.account.delete(`/inboxes/${inbox.id}`)).status).toBe(200);
  await eventually(inboxes, left => left.length === 0, { timeout: 60_000 });
  return ukrainian;
}

const steps = page => page.locator('[data-testid^="setup-step-"]');
const inOrder = names => names.map((name, index) => new RegExp(`${index + 1}\\. ${name}`));

async function openSetup(page, site, step) {
  await page.goto(`/app/accounts/${site.accountId}/settings/setup${step ? `?step=${step}` : ''}`);
  await page.getByTestId('inclamo-setup').waitFor({ timeout: 45_000 });
  await steps(page).first().waitFor({ timeout: 45_000 });
}

// The page as it is on a wide and on a laptop's screen, kept for whoever looks at the run.
async function pictures(page, info, name) {
  await page.screenshot({ path: info.outputPath(`${name}.png`), fullPage: true });
  await page.setViewportSize({ width: 1024, height: 768 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), `${name} fits a laptop's screen`).toBe(true);
  await page.screenshot({ path: info.outputPath(`${name}-laptop.png`), fullPage: true });
  await page.setViewportSize({ width: 1440, height: 900 });
}

const widget = (page, id) => page.locator(`[data-widget-host="conversation-sidebar"] [data-widget="${id}"]`);

async function openConversation(page, site, id) {
  await page.goto(`/app/accounts/${site.accountId}/conversations/${id}`);
  await openCustomerPane(page);
  await widget(page, 'customer-profile').waitFor({ timeout: 45_000 });
}

// Until the helpdesk has answered whether the account has a store the page
// shows what it always did, so this waits for the answer to take effect.
async function expectNothingOfStore(page) {
  for (const id of ['orders', 'purchase-statistics']) await expect(widget(page, id)).toHaveCount(0);
  await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
  await expect(page.locator('.reference-customer-pane')).not.toContainText(/shopify/i);
}

// The widget's page is in the menu twice, on top and among the settings.
const menuLink = (menu, path) => menu.locator(`a[href$="/settings/${path}"]`);

const navigation = page => page.locator('.team-queue-nav .nav-row > span:not(.nav-count)');
async function openWorkspace(page, person, site) {
  await signIn(page, person);
  await page.goto(`/app/accounts/${site.accountId}/dashboard`);
  await navigation(page).first().waitFor({ timeout: 60_000 });
}

// The code and the button that copies it, wherever they are shown.
const code = page => page.getByTestId('chat-code');
const copyButton = page => page.getByTestId('chat-code-copy');

// Connects the English account to the development store while `use` runs.
async function connected(use) {
  const answer = await english.account.post('/inclamo/shopify/connection', bench());
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  try {
    await use();
  } finally {
    await proxy.reset();
    await english.account.delete('/inclamo/shopify/connection');
  }
}

// --- Setup is finished without a store --------------------------------------

test.describe('Setup is finished without a store', () => {
  test('A person finishes setup without a store', async ({ page }, info) => {
    for (const site of [english, ukrainian]) {
      const words = WORDS[site.language];
      await signIn(page, site);
      await openSetup(page, site);
      const setup = page.getByTestId('inclamo-setup');
      await expect(steps(page)).toHaveText(inOrder(words.steps));
      await expect(page.getByText(words.intro, { exact: false })).toBeVisible();
      await expect(page.getByTestId('setup-website')).toBeVisible();
      await expect(page.getByTestId('setup-website-no-ai')).toHaveText(words.noAi);

      for (const step of ['website', 'channels', 'verify']) {
        await page.getByTestId(`setup-step-${step}`).click();
        await expect(page.getByTestId(`setup-step-${step}`)).toHaveAttribute('aria-current', 'step');
        await expect(setup).not.toContainText(/shopify/i);
        await expect(page.getByTestId('setup-connect')).toHaveCount(0);
        await pictures(page, info, `setup-${site.language}-${step}`);
      }

      await expect(page.getByTestId('setup-no-ai')).toHaveText(words.noAi);
      await expect(page.getByTestId('setup-not-checked')).toContainText(words.notChecked);
      await page.getByTestId('setup-finish').click();
      await expect(page.getByTestId('setup-complete')).toBeVisible();
      expect(await setupOf(site)).toMatchObject({ without_store: true, complete: true, ai_connected: false, checks: { channels: true } });
    }
  });

  test('The AI is not served to the account', async ({ page }) => {
    await websiteAccounts.set([english.accountId], { agent: { state: 'off', until: null } });
    try {
      await signIn(page, english);
      // The app is told of a new account within two minutes, and what it said is kept for one.
      await expect(async () => {
        const answered = page.waitForResponse(response => response.url().endsWith('/inclamo/ai/website_agent'));
        await openSetup(page, english);
        expect((await (await answered).json()).status).toBe('off');
      }).toPass({ timeout: 150_000, intervals: [10_000] });

      await expect(page.getByTestId('setup-website-no-ai')).toHaveText(WORDS.en.notServed);
      await page.getByTestId('setup-step-verify').click();
      await expect(page.getByTestId('setup-no-ai')).toHaveText(WORDS.en.notServed);
    } finally {
      await websiteAccounts.set([english.accountId]);
    }
  });

  test('No channel is left', async ({ page }) => {
    const site = await withoutInbox();

    const answer = await site.account.post('/inclamo/setup/complete');

    expect([answer.status, answer.body.error]).toEqual([409, 'setup_incomplete']);
    expect(await setupOf(site)).toMatchObject({ complete: false, ready: false, channels: [], checks: { channels: false } });
    await signIn(page, site);
    await openSetup(page, site, 'verify');
    await expect(page.getByTestId('setup-finish')).toBeDisabled();
    await expect(page.getByTestId('setup-complete')).toHaveCount(0);
    await page.getByTestId('setup-step-channels').click();
    await expect(page.getByTestId('inclamo-setup')).toContainText('Додайте клієнтський канал, перш ніж завершувати початкове налаштування.');
  });

  test('An old link to a step that is not there', async ({ page }) => {
    await signIn(page, english);
    await openSetup(page, english, 'store');

    await expect(page.getByTestId('setup-website')).toBeVisible();
    await expect(page.getByTestId('setup-step-website')).toHaveAttribute('aria-current', 'step');
    await expect(page.getByTestId('setup-step-store')).toHaveCount(0);
  });
});

// --- Setup gives the chat's code for the person's own site ------------------

test.describe("Setup gives the chat's code for the person's own site", () => {
  test('The code is copied', async ({ playwright }) => {
    // A browser gives a page its clipboard over https and on localhost, and the
    // helpdesk under test is on neither: this browser is told to trust it. Only
    // the whole Chromium obeys that, not the headless shell of the other tests.
    // The rest is what every page that carries the chat needs here (storeBrowser).
    const { origin } = new URL(helpdeskUrl());
    const browser = await playwright.chromium.launch({ channel: 'chromium', args: [`--unsafely-treat-insecure-origin-as-secure=${origin}`, ...storeBrowser.launchOptions.args] });
    try {
      const context = await browser.newContext({ baseURL: origin, viewport: { width: 1440, height: 900 } });
      await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin });
      const page = await context.newPage();
      await signIn(page, english);
      await openSetup(page, english, 'website');
      await expect(page.getByTestId('setup-website-code')).toContainText(english.website);
      await expect(page.getByTestId('setup-website-address')).toHaveAttribute('href', new RegExp(`/settings/inboxes/${english.inbox.id}$`));

      await copyButton(page).click();

      await expect(copyButton(page)).toHaveText('Copied');
      const copied = await page.evaluate(() => navigator.clipboard.readText());
      expect(copied).toContain(`websiteToken:"${english.inbox.website_token}"`);
      expect(copied).toBe(await code(page).textContent());

      // The widget's settings page gives the same code.
      await openEditor(page, english.accountId, english.inbox.id);
      await page.getByRole('tab', { name: 'Installation', exact: true }).click();
      await expect(code(page)).toBeVisible();
      expect(await code(page).textContent()).toBe(copied);

      // Pasted into a page, it opens the chat of that inbox there.
      const visitor = await (await browser.newContext({ viewport: { width: 1280, height: 900 } })).newPage();
      await visitor.route(`${origin}/e2e-store`, route =>
        route.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="en"><head><title>Own site</title></head><body><h1>Own site</h1>${copied}</body></html>` })
      );
      await visitor.goto(`${origin}/e2e-store`);
      await waitForWidget(visitor);
      await expect(visitor.locator('#chatwoot_live_chat_widget')).toHaveAttribute('src', new RegExp(`website_token=${english.inbox.website_token}`));
    } finally {
      await browser.close();
    }
  });

  test('The browser refuses to copy', async ({ page }) => {
    await page.addInitScript(() => {
      const refuse = () => Promise.reject(new DOMException('Write permission denied.', 'NotAllowedError'));
      Object.defineProperty(Navigator.prototype, 'clipboard', { configurable: true, get: () => ({ writeText: refuse }) });
    });
    const oneLine = text => text.replace(/\s+/g, ' ').trim();
    const expectRefused = async () => {
      await copyButton(page).click();
      await expect(page.getByTestId('chat-code-refused')).toHaveText('The code was not copied. It is selected, so you can copy it yourself.');
      await expect(copyButton(page)).toHaveText('Copy installation code');
      expect(oneLine(await page.evaluate(() => window.getSelection().toString()))).toBe(oneLine(await code(page).textContent()));
    };
    await signIn(page, english);

    await openSetup(page, english, 'website');
    await expectRefused();

    await openEditor(page, english.accountId, english.inbox.id);
    await page.getByRole('tab', { name: 'Installation', exact: true }).click();
    await expectRefused();
  });

  test('The website inbox was deleted', async ({ page }) => {
    const site = await withoutInbox();
    await signIn(page, site);
    await openSetup(page, site);

    await expect(page.getByTestId('setup-no-website')).toHaveText('В акаунті немає чату для сайту. Додайте його в розділі «Керувати каналами».');
    await expect(code(page)).toHaveCount(0);
    await page.getByTestId('setup-website').getByRole('link', { name: 'Керувати каналами', exact: true }).click();
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${site.accountId}/settings/inboxes/list`));
  });
});

// --- Store-only surfaces are not shown --------------------------------------

test.describe('Store-only surfaces are not shown', () => {
  test('A conversation from the website chat', async ({ browser, page }) => {
    const id = await websiteConversation(browser);
    const { name } = (await english.account.get(`/conversations/${id}`)).body.meta.sender;
    for (const person of [english, await agent()]) {
      await signIn(page, person);
      await openConversation(page, english, id);

      await expectNothingOfStore(page);
      await expect(widget(page, 'customer-profile')).toContainText(name);
      await expect(page.locator('.reference-customer-tags')).toContainText('Conversation Labels');
      const manage = await manageTab(page);
      await expectNothingOfStore(page);
      await openManageSection(page, 'Conversation Actions');
      await expect(manage.getByText('Assigned Agent', { exact: true })).toBeVisible();
      await openManageSection(page, 'Previous Conversations');
    }
  });

  test('A TikTok Shop conversation', async ({ page }) => {
    test.skip((await tiktok.status().catch(() => null)) === null, 'this stack has no stand-in TikTok Shop');
    const person = await agent();
    const shopId = tiktokId('73');
    const buyer = tiktokId('75');
    const product = tiktokProduct({ id: tiktokId('172'), title: 'Desk lamp', sku: `DL-${once}` });
    await tiktok.shop(shopId, `E2E Lamps ${once}`);
    await tiktok.product(shopId, product);
    expect(await connectThroughCallback(english, english.accountId, [shopId])).toBe('connected');
    const { connections } = (await english.account.get('/inclamo/tiktok_shop/connections')).body;
    const inboxId = connections.find(connection => connection.shop_id === shopId).inbox_id;
    expect((await english.account.post('/inbox_members', { inbox_id: inboxId, user_ids: [made.agentId] })).status).toBe(200);
    const order = tiktokOrder({ id: tiktokId('576'), buyer, product });
    await tiktok.order(shopId, order, tiktokTracking());
    const { id: tiktokConversationId } = await tiktok.conversation(shopId, { user_id: buyer, nickname: 'E2E buyer' });
    expect((await tiktok.buyerWrites(tiktokConversationId, `Where is my lamp? ${tag('lamp')}`)).status).toBe(200);
    const conversation = await eventually(
      async () =>
        ((await english.account.get(`/conversations?inbox_id=${inboxId}&status=all&assignee_type=all`)).body?.data?.payload || []).find(
          entry => entry.additional_attributes?.tiktok_conversation_id === tiktokConversationId
        ) || null,
      Boolean,
      { timeout: 45_000 }
    );

    await signIn(page, person);
    await openConversation(page, english, conversation.id);

    const card = widget(page, 'orders');
    const section = card.getByTestId('inclamo-tiktok-shop-section');
    await expect(section).toHaveAttribute('data-state', 'ready', { timeout: 45_000 });
    await expect(section.locator(`[data-order-id="${order.id}"]`).first()).toBeVisible();
    await expect(widget(page, 'purchase-statistics')).toHaveCount(0);
    await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
  });

  test('The settings menu', async ({ page }) => {
    await signIn(page, english);
    await page.goto(`/app/accounts/${english.accountId}/dashboard`);
    await withWorkspaceTools(page, async menu => {
      for (const path of OTHER_PAGES) await expect(menuLink(menu, path).first()).toBeVisible();
      for (const path of STORE_PAGES) await expect(menuLink(menu, path)).toHaveCount(0);
    });

    await page.goto(`/app/accounts/${english.accountId}/settings/ai-agent`);
    await expect(page.getByTestId('inclamo-ai-page')).toBeVisible({ timeout: 45_000 });
    await expect(page.getByTestId('inclamo-ai-policies')).toHaveCount(0);

    // A page that is not in the menu still opens at its address.
    await page.goto(`/app/accounts/${english.accountId}/settings/order-actions`);
    await expect(page.getByTestId('inclamo-roles-page')).toBeVisible({ timeout: 45_000 });
  });

  test("A post of the account's Facebook Page", async ({ page }) => {
    const shop = await meta.page('E2E Lanterns');
    const post = facebookPost({ on: shop, caption: tag('Our lanterns') });
    await meta.publish(post);
    const inbox = await register(english.account, shop, shop.token);
    try {
      await signIn(page, english);
      await page.goto(`/app/accounts/${english.accountId}/posts`);
      const choice = card(page, post).getByTestId('publication-bind');
      await expect(choice).toContainText('Link', { timeout: 60_000 });
      await expect(choice).not.toContainText(/product/i);
      await choice.click();

      await expect(editor(page).getByTestId('publication-url')).toBeVisible();
      await expect(editor(page).getByTestId('publication-kind-product')).toHaveCount(0);
      await expect(editor(page).getByTestId('publication-catalogue-problem')).toHaveCount(0);
      await expect(editor(page)).not.toContainText(/shopify|administrator/i);

      await editor(page).getByTestId('publication-url').fill('https://shop.example.com/lanterns');
      await save(page);
      await expect(editor(page)).toBeHidden();
      await expect(card(page, post)).toHaveAttribute('data-binding', 'link');
      await expect(choice).toContainText('shop.example.com/lanterns');
    } finally {
      await disconnect(english.account, inbox);
    }
  });

  test('Arranging widgets', async ({ browser, page }) => {
    const id = await websiteConversation(browser);
    const layout = async () => (await english.account.get('/inclamo/workspace_layout')).body;
    const places = async placement => (await layout()).layout.placements[placement].map(entry => entry.id);
    expect(await places('conversation-sidebar')).toEqual(['customer-profile', 'purchase-statistics', 'orders']);
    expect(await places('workspace-header')).toEqual(['sla-overview', 'notifications']);
    await signIn(page, english);
    await openConversation(page, english, id);
    await expectNothingOfStore(page);
    try {
      const configure = page.locator('.reference-customer-pane').getByTestId('configure-widgets').first();
      await expect(configure).toBeEnabled();
      await configure.click();
      const editor = page.getByTestId('widget-layout-editor');
      await expect(editor.locator('li')).toHaveText([/Customer/, /SLA overview/, /Notifications/]);
      await expect(editor).not.toContainText(/\bOrders\b|Purchase statistics/);
      // In the sidebar the profile is the last one listed: there is nothing to
      // move it past, though the saved layout has the two others below it.
      const profile = editor.locator('li').filter({ hasText: 'Customer' });
      await expect(profile.getByRole('button', { name: 'Move down', exact: true })).toBeDisabled();
      await expect(profile.getByRole('button', { name: 'Move up', exact: true })).toBeDisabled();
      await profile.getByRole('checkbox', { name: 'Collapsed' }).check();
      // One that has another below it moves past that one.
      await editor.locator('li').filter({ hasText: 'SLA overview' }).getByRole('button', { name: 'Move down', exact: true }).click();
      await expect(editor.locator('li')).toHaveText([/Customer/, /Notifications/, /SLA overview/]);
      await page.getByRole('button', { name: 'Save layout', exact: true }).click();

      await eventually(() => places('workspace-header'), ids => ids[0] === 'notifications');
      expect((await layout()).layout.placements['conversation-sidebar']).toEqual([
        { id: 'customer-profile', collapsed: true },
        { id: 'purchase-statistics', collapsed: false },
        { id: 'orders', collapsed: false },
      ]);
    } finally {
      const { revision } = await layout();
      await english.account.delete(`/inclamo/workspace_layout?revision=${encodeURIComponent(revision ?? '')}`);
    }
  });

  test('The question fails', async ({ browser, page }) => {
    const id = await websiteConversation(browser);
    await signIn(page, english);
    await page.route('**/inclamo/status*', route => route.abort());
    await openConversation(page, english, id);

    await expect(page.getByTestId('inclamo-orders-section')).toHaveAttribute('data-state', 'not_connected');
    await expect(widget(page, 'purchase-statistics')).toBeVisible();
    await withWorkspaceTools(page, async menu => {
      for (const path of STORE_PAGES) await expect(menuLink(menu, path)).toBeVisible();
    });

    await page.unroute('**/inclamo/status*');
    await openConversation(page, english, id);
    await expectNothingOfStore(page);
  });
});

// --- Store queues start hidden ----------------------------------------------

test.describe('Store queues start hidden', () => {
  test('A new website account', async ({ page }) => {
    await openWorkspace(page, english, english);

    await expect(navigation(page)).toHaveText(ALWAYS_SHOWN);
  });

  test('An administrator shows a store queue', async ({ page }) => {
    // The installer cannot be run from a page. That it leaves a shown queue
    // shown and the hidden ones hidden is in custom/spec/lib/inclamo/presets_spec.rb.
    const person = await agent();
    const delivery = await queueNamed(english, 'Delivery');
    try {
      await signIn(page, english);
      await page.goto(`/app/accounts/${english.accountId}/settings/team-queues`);
      await page.getByTestId('inclamo-team-queue-shown-delivery').check({ timeout: 60_000 });
      await eventually(() => queueNamed(english, 'Delivery'), queue => queue.hidden === false);

      for (const who of [english, person]) {
        await openWorkspace(page, who, english);
        await expect(navigation(page)).toHaveText([...ALWAYS_SHOWN, 'Delivery']);
      }
    } finally {
      await english.account.patch(`/inclamo/team_queues/${delivery.id}`, { hidden: true });
    }
  });

  test("A store's account", async ({ page }) => {
    const store = await storeAccount();
    await openWorkspace(page, store, store);

    await expect(navigation(page)).toHaveText([...ALWAYS_SHOWN, ...ABOUT_ORDERS]);
  });
});

// --- What counts as an account without a store ------------------------------

test.describe('What counts as an account without a store', () => {
  test('An account from the Shopify app that is not connected yet', async ({ page }) => {
    const store = await storeAccount();
    expect(await setupOf(store)).toMatchObject({ without_store: false, website: null, store: null, managed_by_app: true });
    await signIn(page, store);

    await openSetup(page, store);
    await expect(steps(page)).toHaveText(inOrder(STEPS_WITH_STORE));
    await expect(page.getByTestId('setup-through-app')).toBeVisible();

    const section = await openOrders(page, store.accountId, store.conversationId);
    await expect(section).toHaveAttribute('data-state', 'not_connected');
    await expect(widget(page, 'purchase-statistics')).toBeVisible();
  });

  test('A website account gets a store', async ({ browser, page }) => {
    const id = await websiteConversation(browser);
    const hidden = async () => (await queuesOf(english)).filter(queue => queue.hidden).map(queue => queue.name);
    expect((await english.account.post('/inclamo/setup/complete')).body.complete).toBe(true);
    expect(await hidden()).toEqual(ABOUT_ORDERS);

    await connected(async () => {
      expect(await setupOf(english)).toMatchObject({
        without_store: false, website: null, complete: false, checks: { store: true, channels: true, staff: false, ai: false },
      });
      await signIn(page, english);
      const section = await openOrders(page, english.accountId, id);
      // The person in the chat left no email or phone to look for in the store.
      await expect(section).toHaveAttribute('data-state', 'no_identifier');
      await expect(widget(page, 'purchase-statistics')).toBeVisible();
      await withWorkspaceTools(page, async menu => {
        for (const path of STORE_PAGES) await expect(menuLink(menu, path)).toBeVisible();
      });

      await openSetup(page, english, 'verify');
      await expect(steps(page)).toHaveText(inOrder(STEPS_WITH_STORE));
      await expect(page.getByTestId('setup-complete')).toHaveCount(0);
      await expect(page.getByTestId('setup-finish')).toBeDisabled();
      for (const step of ['staff', 'ai']) {
        const { review_digests: digests } = await setupOf(english);
        expect((await english.account.patch('/inclamo/setup', { step, digest: digests[step] })).status).toBe(200);
      }
      await page.reload();
      await page.getByTestId('setup-finish').click({ timeout: 45_000 });
      await expect(page.getByTestId('setup-complete')).toBeVisible();
      // A store brings no queue back.
      expect(await hidden()).toEqual(ABOUT_ORDERS);
    });
  });

  test('A store comes while the dashboard is open', async ({ browser, page }) => {
    test.setTimeout(360_000);
    const id = await websiteConversation(browser);
    await signIn(page, english);
    await openConversation(page, english, id);
    await expectNothingOfStore(page);
    await page.evaluate(() => {
      window.e2eNotReloaded = true;
    });

    await connected(async () => {
      // The page looks at the orders of the open conversation once a minute, and
      // passes over an answer that is not a minute old yet.
      await expect(widget(page, 'orders')).toBeVisible({ timeout: 150_000 });
      await expect(widget(page, 'purchase-statistics')).toBeVisible();
      await withWorkspaceTools(page, async menu => {
        for (const path of STORE_PAGES) await expect(menuLink(menu, path)).toBeVisible();
      });
      expect(await page.evaluate(() => window.e2eNotReloaded)).toBe(true);
    });
  });

  test('The store connection breaks', async ({ browser, page }) => {
    const id = await websiteConversation(browser);
    await connected(async () => {
      // The app was uninstalled: the token is refused and no new one is given.
      await proxy.rule({ match: { path: '/admin/api/2026-10/graphql.json' }, effect: 'status', value: { status: 401, body: { errors: '[API] Invalid API key or access token' } } });
      await proxy.rule({ match: { path: '/admin/oauth/access_token' }, effect: 'status', value: { status: 400, contentType: 'text/html', body: '<title>400 - Oauth error app_not_installed</title>' } });
      expect((await english.account.post('/inclamo/shopify/connection/recheck')).body.error).toBe('app_not_installed');

      expect(await setupOf(english)).toMatchObject({ without_store: false, store: { state: 'broken' }, checks: { store: false } });
      await signIn(page, english);
      const section = await openOrders(page, english.accountId, id);
      await expect(section).toHaveAttribute('data-state', 'broken');
      await expect(section.getByTestId('inclamo-reconnect')).toBeVisible();
      await openSetup(page, english);
      await expect(steps(page)).toHaveText(inOrder(STEPS_WITH_STORE));
      await expect(page.getByTestId('inclamo-setup')).toContainText('Connection needs attention');
    });
  });
});
