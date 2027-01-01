// What a visitor of the merchant's site gets from the configured website
// widget: launcher, suggested intents, the native conversation rules, help
// links, page visibility, language, small screens, native transport, voice,
// the persona a starter opens the conversation in and who is said to be here.
// The tests use a website inbox of their own and a Help Center of the test
// account.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, users, eventually } from '../lib/helpdesk.mjs';
import {
  websiteInbox, widgetConfig, publish, published, baseline, starter, counts, messagesOf, visitor,
  conversationCreated, messageSent, countCreates, openEditor, saveEditor, pngBytes, asUpload, helpdeskUrl, storeBrowser, toHome, toConversation, navigateWithin,
} from '../lib/website.mjs';
import { standIn, againstAiService } from '../lib/agent.mjs';
import { SESSIONS, UNAVAILABLE, press, voiceVisitor } from '../lib/voice.mjs';

test.use(storeBrowser);

const account = process.env.E2E_ACCOUNT_ID || '1';
let admin;
let inbox;
let plain;
let portal;
let article;
let draftArticle;

const order = starter('order', 'Where is my order?', 'Please help me track my order.');
const returns = starter('return', 'Start a return', 'I would like help with a return.');
const hidden = starter('hidden', 'Hidden starter', 'This one is switched off.', false);
const back = shopper => shopper.widget.locator('header button').first().click();
const preChat = {
  pre_chat_form_enabled: true,
  pre_chat_form_options: {
    pre_chat_message: 'Tell us how to reach you.',
    pre_chat_fields: [{ name: 'emailAddress', type: 'email', label: 'Email address', placeholder: 'you@example.test', enabled: true, required: true }],
  },
};

test.beforeAll(async ({ playwright }) => {
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  admin = await apiAs(request, users.admin, account);
  inbox = await websiteInbox(admin, 'E2E Widget Experience');
  plain = await websiteInbox(admin, 'E2E Widget Plain');
  await admin.post('/inbox_members', { inbox_id: inbox.id, user_ids: [admin.userId] });

  // A Help Center with one published and one draft article.
  const slug = 'e2e-widget-help';
  portal = ((await admin.get('/portals')).body.payload || []).find(entry => entry.slug === slug);
  if (!portal) portal = (await admin.post('/portals', { portal: { name: 'E2E Widget Help', slug, config: { allowed_locales: ['en'], default_locale: 'en' } } })).body;
  const articles = (await admin.get(`/portals/${slug}/articles?locale=en`)).body.payload || [];
  const write = async (title, status) =>
    articles.find(entry => entry.title === title) ||
    (await admin.post(`/portals/${slug}/articles`, { article: { title, content: `${title}: you can request a return within 30 days.`, description: title, status, locale: 'en', author_id: admin.userId } })).body.payload;
  article = await write('Returns and exchanges', 'published');
  draftArticle = await write('Unfinished policy', 'draft');
  expect(article.id).toBeTruthy();
});

// Every test starts from the same published settings and native options.
test.beforeEach(async () => {
  await admin.patch(`/inboxes/${inbox.id}`, { allow_messages_after_resolved: true, channel: { pre_chat_form_enabled: false } });
  await admin.post(`/inboxes/${inbox.id}/set_agent_bot`, { agent_bot: null });
  await published(admin, inbox.id, value => {
    baseline({
      starters: [order, returns, hidden],
      links: [
        { id: 'policy', label: 'Returns policy', kind: 'article', article_id: article.id, enabled: true },
        { id: 'site', label: 'Visit our website', kind: 'url', url: 'https://example.test/returns', enabled: true },
      ],
    })(value);
    value.native.portal_id = portal.id;
    value.native.welcome_title = "Let's find your answer";
  }, { remove_icon: true, remove_avatar: true });
});

test('Merchant publishes a custom launcher', async ({ browser }) => {
  const saved = await published(admin, inbox.id, value => { value.settings.icon = 'custom'; }, { icon_image: asUpload(pngBytes('box-front')), avatar_image: asUpload(pngBytes('box-side')) });
  expect(saved.icon_url).toBeTruthy();
  expect(saved.avatar_url).toBeTruthy();

  const shopper = await visitor(browser, inbox);
  const image = shopper.page.locator('.inclamo-launcher-image');
  await expect(image).toHaveJSProperty('complete', true);
  expect(await image.evaluate(node => node.naturalWidth)).toBeGreaterThan(0);
  expect(await image.getAttribute('src')).toContain(saved.icon_url.split('?')[0]);

  // It opens and closes the chat; the header keeps the merchant's own logo.
  await shopper.launcher.click();
  await expect(shopper.holder).toBeVisible();
  const header = shopper.widget.locator('header img').first();
  await expect(header).toHaveJSProperty('complete', true);
  expect(await header.getAttribute('src')).not.toContain(saved.icon_url.split('?')[0]);
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  const conversation = await (await created).json();
  await shopper.page.locator('#cw-bubble-holder .woot--close').click();
  await expect(shopper.holder).not.toBeVisible();
  await expect(image).toBeVisible();
  // The widget counts what arrives after the second the visitor last looked.
  await shopper.page.waitForTimeout(1_500);

  // A reply while it is closed marks the launcher unread, its image staying.
  await admin.post(`/conversations/${conversation.id}/messages`, { content: 'Your parcel is on its way.', message_type: 'outgoing' });
  // The native unread view then shows the reply above the launcher.
  await expect(shopper.launcher).toHaveClass(/unread-notification/);
  await expect(shopper.holder).toHaveClass(/has-unread-view/);
  await expect(shopper.widget.getByText('Your parcel is on its way.', { exact: true })).toBeVisible();
  await expect(image).toHaveCount(1);
  expect(await image.evaluate(node => node.naturalWidth)).toBeGreaterThan(0);
  await shopper.close();
});

test('Launcher image is unavailable', async ({ browser }) => {
  await published(admin, inbox.id, value => { value.settings.icon = 'custom'; }, { icon_image: asUpload(pngBytes('box-front')) });
  const shopper = await visitor(browser, inbox, {
    beforeLoad: page => page.route(/\/(rails\/active_storage|inclamo\/widget-images)\//, route => route.abort()),
  });
  await expect(shopper.page.locator('.inclamo-launcher-image')).toHaveCount(0);
  await expect(shopper.launcher.locator('svg')).toBeVisible();
  await shopper.launcher.click();
  await expect(shopper.holder).toBeVisible();
  await expect(shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true })).toBeVisible();
  await shopper.close();
});

test('Visitor chooses an intent', async ({ browser }) => {
  const shopper = await visitor(browser, inbox);
  const seen = countCreates(shopper.page);
  await shopper.open();
  await expect(shopper.widget.getByRole('button', { name: /Hidden starter/ })).toHaveCount(0);
  const actions = shopper.widget.locator('.inclamo-home-actions button');
  await actions.first().waitFor();
  const buttons = await actions.allInnerTexts();
  expect(buttons.slice(0, 2).map(text => text.trim())).toEqual(['Where is my order?', 'Start a return']);

  // A quick double click is one request.
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).evaluate(button => {
    button.click();
    button.click();
  });
  const conversation = await (await created).json();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  expect(seen.creates).toBe(1);

  // The operator gets it as the visitor's message, once.
  const received = (await messagesOf(admin, conversation.id)).filter(message => message.content === 'Please help me track my order.');
  expect(received).toHaveLength(1);
  expect(received[0].message_type).toBe(0);
  await shopper.close();
});

test('No intents are configured', async ({ browser }) => {
  await published(admin, plain.id, baseline());
  const shopper = await visitor(browser, plain);
  await shopper.open();
  await expect(shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true })).toBeVisible();
  await expect(shopper.widget.locator('.inclamo-home-actions')).toHaveCount(0);
  await shopper.close();
});

test('A fourth intent is enabled', async ({ page, browser }) => {
  const exchange = starter('exchange', 'Exchange an item', 'I would like to exchange an item.');
  await published(admin, inbox.id, baseline({ starters: [order, returns, exchange, hidden] }));

  // The helpdesk refuses a fourth enabled intent sent to it.
  const refused = await publish(admin, inbox.id, value => {
    value.settings.starters[3].enabled = true;
  });
  expect([refused.status, refused.body?.error]).toEqual([422, 'Enable at most three starters']);

  // The editor offers no way to enable it or to add one.
  await signIn(page, users.admin);
  await openEditor(page, account, inbox.id);
  await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
  const entries = page.locator('article.widget-entry').filter({ has: page.getByLabel('Message to send') });
  await expect(entries.nth(3).getByRole('checkbox', { name: 'Enabled' })).toBeDisabled();
  await expect(entries.nth(2).getByRole('checkbox', { name: 'Enabled' })).toBeEnabled();
  await expect(page.getByRole('button', { name: 'Add button', exact: true })).toBeDisabled();

  const shopper = await visitor(browser, inbox);
  await shopper.open();
  const actions = shopper.widget.locator('.inclamo-home-actions button');
  await actions.first().waitFor();
  const buttons = await actions.allInnerTexts();
  expect(buttons.slice(0, 3).map(text => text.trim())).toEqual(['Where is my order?', 'Start a return', 'Exchange an item']);
  await expect(shopper.widget.getByRole('button', { name: /Hidden starter/ })).toHaveCount(0);
  await shopper.close();
});

test('Pre-chat form is required', async ({ browser }) => {
  await admin.patch(`/inboxes/${inbox.id}`, { channel: preChat });
  const shopper = await visitor(browser, inbox);
  const seen = countCreates(shopper.page);
  await shopper.open();
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  const message = shopper.widget.locator('textarea');
  await expect(message).toHaveValue('Please help me track my order.');

  // Nothing is sent before the form is valid.
  await shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true }).click();
  await expect(shopper.widget.getByText(/required/i).first()).toBeVisible();
  expect(seen.creates).toBe(0);

  await shopper.widget.getByLabel('Email address', { exact: false }).fill(`prechat-${Date.now()}@example.test`);
  await message.fill('Where is order 1001, please?');
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true }).click();
  const conversation = await (await created).json();
  await expect(shopper.widget.getByText('Where is order 1001, please?', { exact: true })).toBeVisible();
  expect(seen.creates).toBe(1);
  const incoming = (await messagesOf(admin, conversation.id)).filter(entry => entry.message_type === 0);
  expect(incoming.map(entry => entry.content)).toEqual(['Where is order 1001, please?']);
  await shopper.close();
});

test('Visitor cancels the form', async ({ browser }) => {
  await admin.patch(`/inboxes/${inbox.id}`, { channel: preChat });
  const before = await counts(admin, inbox.id);
  const shopper = await visitor(browser, inbox);
  const seen = countCreates(shopper.page);
  await shopper.open();
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  await expect(shopper.widget.locator('textarea')).toHaveValue('Please help me track my order.');
  await back(shopper);

  // Back on the home screen nothing was sent, and the starter is gone.
  await expect(shopper.widget.getByRole('button', { name: /Where is my order\?/ })).toBeVisible();
  expect(seen.creates).toBe(0);
  await shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true }).click();
  await expect(shopper.widget.locator('textarea')).toHaveValue('');
  expect(seen.creates).toBe(0);
  expect((await counts(admin, inbox.id)).conversations).toBe(before.conversations);
  await shopper.close();
});

test('Existing conversation or bot is present', async ({ browser }) => {
  // An existing conversation continues; it is not a second one.
  const shopper = await visitor(browser, inbox);
  const seen = countCreates(shopper.page);
  await shopper.open();
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  const conversation = await (await created).json();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  await shopper.reload();
  await shopper.open();
  await toHome(shopper);
  await shopper.widget.getByRole('button', { name: /Start a return/ }).click();
  await expect(shopper.widget.getByText('I would like help with a return.', { exact: true })).toBeVisible();
  expect(seen.creates).toBe(1);
  expect((await messagesOf(admin, conversation.id)).map(message => message.content)).toEqual(expect.arrayContaining(['Please help me track my order.', 'I would like help with a return.']));

  // A resolved conversation that takes no more messages offers a new one instead.
  await admin.patch(`/inboxes/${inbox.id}`, { allow_messages_after_resolved: false });
  await admin.post(`/conversations/${conversation.id}/toggle_status`, { status: 'resolved' });
  await shopper.reload();
  await shopper.open();
  await toHome(shopper);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  await expect(shopper.widget.getByRole('button', { name: 'Start a new conversation', exact: true })).toBeVisible();
  expect(seen.creates).toBe(1);
  await shopper.close();

  // With a bot on the inbox, a starter goes to the bot, which hands over to the team.
  let bot = ((await admin.get('/agent_bots')).body || []).find(entry => entry.name === 'E2E Widget bot');
  if (!bot) bot = (await admin.post('/agent_bots', { name: 'E2E Widget bot', outgoing_url: '' })).body;
  const details = (await admin.get(`/agent_bots/${bot.id}`)).body;
  const token = typeof details.access_token === 'string' ? details.access_token : details.access_token?.token;
  expect(token).toBeTruthy();
  try {
    await admin.post(`/inboxes/${inbox.id}/set_agent_bot`, { agent_bot: bot.id });
    const other = await visitor(browser, inbox);
    await other.open();
    const botCreated = conversationCreated(other.page);
    await other.widget.getByRole('button', { name: /Where is my order\?/ }).click();
    const routed = await (await botCreated).json();
    expect(routed.status).toBe('pending');
    const asBot = (path, data) => fetch(`${helpdeskUrl()}/api/v1/accounts/${account}${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json', api_access_token: token }, body: JSON.stringify(data) });
    expect((await asBot(`/conversations/${routed.id}/messages`, { content: 'The assistant will connect you to our team.', message_type: 'outgoing' })).ok).toBe(true);
    await expect(other.widget.getByText('The assistant will connect you to our team.', { exact: true })).toBeVisible();
    expect((await asBot(`/conversations/${routed.id}/toggle_status`, { status: 'open' })).ok).toBe(true);
    await admin.post(`/conversations/${routed.id}/messages`, { content: 'An operator is here to help.', message_type: 'outgoing' });
    await expect(other.widget.getByText('An operator is here to help.', { exact: true })).toBeVisible();
    expect((await admin.get(`/conversations/${routed.id}`)).body.status).toBe('open');
    await other.close();
  } finally {
    await admin.post(`/inboxes/${inbox.id}/set_agent_bot`, { agent_bot: null });
  }
});

test('Visitor reads a help article', async ({ browser }) => {
  const before = await counts(admin, inbox.id);
  const shopper = await visitor(browser, inbox);
  await shopper.open();
  await shopper.widget.getByRole('button', { name: /Returns policy/ }).click();
  await expect(shopper.widget.frameLocator('iframe').getByText(/request a return within 30 days/).first()).toBeVisible();
  await back(shopper);
  await expect(shopper.widget.getByRole('button', { name: /Where is my order\?/ })).toBeVisible();
  expect((await counts(admin, inbox.id)).conversations).toBe(before.conversations);
  await shopper.close();
});

test('Invalid link is configured', async ({ page }) => {
  const before = await widgetConfig(admin, inbox.id);
  await signIn(page, users.admin);
  await openEditor(page, account, inbox.id);
  await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
  const alert = page.locator('p[role="alert"].widget-error');
  for (const [label, address] of [['Script link', 'javascript:alert(1)'], ['Plain web link', 'http://example.test/returns']]) {
    await page.getByRole('button', { name: 'Add link', exact: true }).click();
    await page.getByLabel('Link label', { exact: true }).last().fill(label);
    await page.getByLabel('HTTPS address', { exact: true }).last().fill(address);
    await page.getByRole('button', { name: 'Save changes', exact: true }).click();
    await expect(alert).toContainText('HTTPS');
    // The input stays for correction; nothing was published.
    await expect(page.getByLabel('HTTPS address', { exact: true }).last()).toHaveValue(address);
    expect((await widgetConfig(admin, inbox.id)).revision).toBe(before.revision);
    page.once('dialog', dialog => dialog.accept());
    await page.getByRole('button', { name: 'Reload saved settings' }).click();
    await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
    await expect(page.getByLabel('Link label', { exact: true })).toHaveCount(2);
  }
  // An article that is not published in the connected Help Center is refused too.
  const answer = await publish(admin, inbox.id, value => {
    value.settings.links.push({ id: 'draft', label: 'Unfinished policy', kind: 'article', article_id: draftArticle.id, enabled: true });
  });
  expect(answer.status).toBe(422);
  expect(answer.body.error).toMatch(/published article/);
  const after = await widgetConfig(admin, inbox.id);
  expect(after.revision).toBe(before.revision);
  expect(after.settings.links.map(link => link.label)).toEqual(['Returns policy', 'Visit our website']);
});

test('Visitor navigates to an excluded page', async ({ browser }) => {
  await published(admin, inbox.id, value => { value.settings.visibility = { mode: 'exclude', rules: [{ path: '/checkout', match: 'prefix' }] }; });
  const shopper = await visitor(browser, inbox);
  await shopper.open();
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  const conversation = await (await created).json();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();

  // To the checkout without a reload: the chat closes and the launcher hides.
  await navigateWithin(shopper.page, '/checkout/payment?step=2#card');
  await expect(shopper.holder).not.toBeVisible();
  await expect(shopper.page.locator('#cw-bubble-holder')).toHaveClass(/inclamo-page-hidden/);
  // A reply there does not pop the chat open.
  await admin.post(`/conversations/${conversation.id}/messages`, { content: 'Message while the page is excluded.', message_type: 'outgoing' });
  await expect(shopper.widget.getByText('Message while the page is excluded.', { exact: true })).toHaveCount(1);
  await shopper.page.waitForTimeout(2_000);
  await expect(shopper.holder).not.toBeVisible();
  await expect(shopper.page.locator('#cw-bubble-holder')).toHaveClass(/inclamo-page-hidden/);

  // Back on an included page the history is all there.
  await navigateWithin(shopper.page, '/e2e-store?from=checkout');
  await expect(shopper.page.locator('#cw-bubble-holder')).not.toHaveClass(/inclamo-page-hidden/);
  await shopper.launcher.click();
  await expect(shopper.holder).toBeVisible();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  await expect(shopper.widget.getByText('Message while the page is excluded.', { exact: true })).toBeVisible();
  await shopper.close();
});

test('Browser language is unsupported', async ({ browser }) => {
  const merchant = starter('order', 'Wo ist meine Bestellung?', 'Bitte helfen Sie mir, meine Bestellung zu verfolgen.');
  await published(admin, inbox.id, value => { value.settings.language_mode = 'browser'; value.settings.starters = [merchant]; });
  const shopper = await visitor(browser, inbox, { locale: 'zz-ZZ' });
  expect(await shopper.page.evaluate(() => window.$chatwoot.locale)).toBe('en');
  await shopper.open();
  // Native text in the account's language, the merchant's words as written.
  await expect(shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true })).toBeVisible();
  await expect(shopper.widget.getByRole('button', { name: /Wo ist meine Bestellung\?/ })).toBeVisible();
  await shopper.widget.getByRole('button', { name: /Wo ist meine Bestellung\?/ }).click();
  await expect(shopper.widget.getByText('Bitte helfen Sie mir, meine Bestellung zu verfolgen.', { exact: true })).toBeVisible();
  await shopper.close();
});

test('Mobile viewport with large offsets', async ({ browser }) => {
  await published(admin, inbox.id, value => {
    Object.assign(value.settings, { offset_x: 160, offset_y: 160, position: 'left', type: 'expanded_bubble', launcher_title: 'A very long launcher label for a narrow screen', locale: 'ar' });
  });
  const shopper = await visitor(browser, inbox, { viewport: { width: 320, height: 640 } });
  const noSideways = async () => {
    expect(await shopper.page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  };
  await expect(shopper.launcher).toBeInViewport();
  await noSideways();
  await shopper.launcher.click();
  await expect(shopper.holder).toBeVisible();
  await expect(shopper.widget.locator('html')).toHaveAttribute('dir', 'rtl');
  expect(await shopper.widget.locator('html').evaluate(node => node.scrollWidth <= node.clientWidth)).toBe(true);

  // Read, send and close.
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  await shopper.widget.locator('#chat-input').fill('Written on a 320 px screen');
  await shopper.widget.locator('#chat-input').press('Enter');
  await expect(shopper.widget.getByText('Written on a 320 px screen', { exact: true })).toBeVisible();
  expect(await shopper.widget.locator('html').evaluate(node => node.scrollWidth <= node.clientWidth)).toBe(true);
  const close = shopper.widget.locator('.close-button');
  await expect(close).toHaveAttribute('aria-label', /.+/);
  await expect(close).toBeInViewport();
  await close.click();
  await expect(shopper.holder).not.toBeVisible();
  await expect(shopper.launcher).toBeInViewport();
  await noSideways();
  await shopper.close();
});

// The requests and connections of an idle widget, after its UI rerendered.
async function idleTraffic(browser, target) {
  const sockets = [];
  const requests = [];
  const shopper = await visitor(browser, target, {
    beforeLoad: page => {
      page.on('websocket', socket => sockets.push(new URL(socket.url()).pathname));
      page.on('request', request => requests.push({ at: Date.now(), path: new URL(request.url()).pathname }));
    },
  });
  await shopper.open();
  await expect(shopper.holder).toBeVisible();
  await shopper.page.waitForTimeout(2_000);
  const idleSince = Date.now();
  // Rerender: close, resize, open again, then stay idle.
  await shopper.page.evaluate(() => window.$chatwoot.toggle('close'));
  await expect(shopper.holder).not.toBeVisible();
  await shopper.page.setViewportSize({ width: 900, height: 700 });
  await shopper.open();
  await expect(shopper.holder).toBeVisible();
  await shopper.page.waitForTimeout(12_000);
  const idle = requests.filter(request => request.at >= idleSince).map(request => request.path);
  await shopper.close();
  return { sockets, idle };
}

test('Customized widget is idle', async ({ browser }) => {
  await published(admin, plain.id, baseline());
  await published(admin, inbox.id, value => { value.settings.icon = 'custom'; value.settings.theme = 'dark'; }, { icon_image: asUpload(pngBytes('box-front')) });
  const native = await idleTraffic(browser, plain);
  const customized = await idleTraffic(browser, inbox);
  // One messaging connection, and no configuration asked for again while idle.
  expect(customized.sockets.filter(path => path === '/cable')).toHaveLength(1);
  expect(customized.sockets.length).toBe(native.sockets.length);
  const configuration = path => /\/widget$|\/website_widgets|\/widget\/config|\/inbox_settings/.test(path);
  expect(customized.idle.filter(configuration)).toEqual([]);
  expect(customized.idle.filter(path => path.startsWith('/api/')).sort()).toEqual(native.idle.filter(path => path.startsWith('/api/')).sort());
});

test('Visitor returns to the site', async ({ browser }) => {
  // An anonymous visitor finds the conversation again after a reload.
  const shopper = await visitor(browser, inbox);
  const seen = countCreates(shopper.page);
  await shopper.open();
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Where is my order\?/ }).click();
  const conversation = await (await created).json();
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  await shopper.reload();
  await shopper.open();
  await toHome(shopper);
  await expect(shopper.widget.getByRole('button', { name: /Start a return/ })).toBeVisible();
  await expect(shopper.widget.getByText("Let's find your answer", { exact: true })).toBeVisible();
  await toConversation(shopper);
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();

  // Identified by the site, the visitor keeps the same conversation after a reload.
  const identifier = `e2e-visitor-${Date.now()}`;
  const email = `${identifier}@example.test`;
  await shopper.page.evaluate(([id, address]) => window.$chatwoot.setUser(id, { email: address, name: 'Returning Visitor' }), [identifier, email]);
  await expect.poll(async () => ((await admin.get(`/contacts/search?q=${encodeURIComponent(email)}`)).body.payload || [])[0]?.identifier).toBe(identifier);
  const contact = ((await admin.get(`/contacts/search?q=${encodeURIComponent(email)}`)).body.payload || [])[0];
  expect((await admin.get(`/conversations/${conversation.id}`)).body.meta.sender.id).toBe(contact.id);
  await shopper.reload();
  await shopper.open();
  await toConversation(shopper);
  await expect(shopper.widget.getByText('Please help me track my order.', { exact: true })).toBeVisible();
  expect(seen.creates).toBe(1);
  await shopper.close();
});

// --- Voice from the home screen ------------------------------------------------
// The test installation offers voice to every account. The AI agent of the
// test account answers in two inboxes of these tests: one whose website is the
// address the store page is served from, and one of another site. A third,
// on the same address, is not the agent's. The AI service is the stand-in
// agent: it answers a session with a media address of its own that serves no
// media, so a test sees the widget ask for the session and try to join it, and
// then tell the visitor voice is not available.

const NOT_ANSWERED = 'The AI agent does not answer in this website, so visitors do not see the button. Choose this website on the AI agent page.';
const voice = {};

// The inboxes of the voice tests, in the AI agent's list until the file ends;
// the list is given back as it was found.
async function voiceReady() {
  test.skip(againstAiService, 'only the stand-in agent answers a request for a voice session');
  if (voice.restore) return;
  voice.inbox = await websiteInbox(admin, 'E2E Widget Voice', { website_url: helpdeskUrl() });
  voice.elsewhere = await websiteInbox(admin, 'E2E Widget Voice Elsewhere');
  voice.unanswered = await websiteInbox(admin, 'E2E Widget Voice Unanswered', { website_url: helpdeskUrl() });
  const wanted = [voice.inbox.id, voice.elsewhere.id];
  const current = (await admin.get('/inclamo/ai/connection')).body;
  if (current.connected) {
    const before = current.connection.inbox_ids;
    const answer = await admin.patch('/inclamo/ai/connection', { inbox_ids: [...new Set([...before, ...wanted])] });
    expect(answer.status, JSON.stringify(answer.body)).toBe(200);
    voice.restore = () => admin.patch('/inclamo/ai/connection', { inbox_ids: before });
  } else {
    const answer = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.code(), inbox_ids: wanted });
    expect(answer.status, JSON.stringify(answer.body)).toBe(201);
    voice.restore = () => admin.delete('/inclamo/ai/connection');
  }
}

test.afterAll(async () => {
  await standIn.voiceSwitch(null).catch(() => {});
  if (voice.restore) await voice.restore();
});

const voiceSetting = (target, on = true) => published(admin, target.id, value => {
  baseline()(value);
  value.settings.voice = on;
});

test('Visitor talks to the agent by voice', async ({ browser }) => {
  await voiceReady();
  await voiceSetting(voice.inbox);
  const before = (await standIn.voiceSessions(voice.inbox.id)).length;
  // A zone with one name: Chromium reports Europe/Kyiv by its older name, Europe/Kiev.
  const shopper = await voiceVisitor(browser, voice.inbox, { timezoneId: 'America/New_York' });
  await expect(shopper.talk).toBeVisible();
  // Nothing of voice before the press, the voice part included.
  expect(shopper.fetched).toEqual([]);

  const answer = await press(shopper);
  expect(answer.status()).toBe(201);
  const session = await answer.json();
  expect(Object.keys(session).sort()).toEqual(['participant_token', 'room', 'server_url']);
  expect(shopper.fetched.some(url => /VoicePanel|livekit/i.test(url))).toBe(true);
  const asked = await standIn.voiceSessions(voice.inbox.id);
  expect(asked).toHaveLength(before + 1);
  expect(asked.at(-1)).toMatchObject({ outcome: 'session', room: session.room, time_zone: 'America/New_York', ip_given: true });
  // The widget joins the session's media server, which serves no media here.
  await expect.poll(() => shopper.sockets.some(url => url.startsWith(session.server_url))).toBe(true);
  await expect(shopper.said).toHaveText(UNAVAILABLE, { timeout: 30_000 });
  await expect(shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first()).toBeVisible();
  await shopper.close();
});

test('Voice is not offered', async ({ browser }) => {
  await voiceReady();
  // The switch off where the AI agent answers, and on where it does not.
  for (const [target, on] of [[voice.inbox, false], [voice.unanswered, true]]) {
    await voiceSetting(target, on);
    const shopper = await voiceVisitor(browser, target);
    await expect(shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first()).toBeVisible();
    await expect(shopper.talk).toHaveCount(0);
    expect(shopper.fetched).toEqual([]);
    await shopper.close();
  }
});

test('Visitor presses on another website', async ({ browser }) => {
  await voiceReady();
  await voiceSetting(voice.elsewhere);
  const before = (await standIn.voiceSessions(voice.elsewhere.id)).length;
  // The store page is served from the helpdesk's address, not the inbox's site.
  const shopper = await voiceVisitor(browser, voice.elsewhere);
  const answer = await press(shopper);
  expect(answer.status()).toBe(403);
  expect((await answer.json()).error).toBe('foreign_site');
  await expect(shopper.said).toHaveText(UNAVAILABLE);
  expect(await standIn.voiceSessions(voice.elsewhere.id)).toHaveLength(before);
  await shopper.close();
});

test('Too many calls', async ({ browser }) => {
  await voiceReady();
  await voiceSetting(voice.inbox);
  await standIn.voiceSwitch({ mode: 'capped', retry_after: 90 });
  try {
    const shopper = await voiceVisitor(browser, voice.inbox);
    const answer = await press(shopper);
    expect(answer.status()).toBe(429);
    expect(answer.headers()['retry-after']).toBe('90');
    await expect(shopper.said).toHaveText('Too many calls right now. Try again in 90 s.');
    expect(shopper.fetched.filter(url => !/VoicePanel|livekit/i.test(url))).toHaveLength(1);
    expect(shopper.sockets.filter(url => !url.includes('/cable'))).toEqual([]);
    await expect(shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first()).toBeVisible();
    await shopper.close();
  } finally {
    await standIn.voiceSwitch(null);
  }
});

test('The AI service has no voice', async ({ browser }) => {
  await voiceReady();
  await voiceSetting(voice.inbox);
  await standIn.voiceSwitch({ mode: 'unknown' });
  try {
    const shopper = await voiceVisitor(browser, voice.inbox);
    const answer = await press(shopper);
    expect(answer.status()).toBe(503);
    expect((await answer.json()).error).toBe('voice_unavailable');
    await expect(shopper.said).toHaveText(UNAVAILABLE);
    // The chat still works.
    await shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first().click();
    await expect(shopper.widget.locator('#chat-input')).toBeVisible();
    await shopper.close();
  } finally {
    await standIn.voiceSwitch(null);
  }
});

test('Visitor ends a call being set up and calls again', async ({ browser }) => {
  await voiceReady();
  await voiceSetting(voice.inbox);
  const shopper = await voiceVisitor(browser, voice.inbox);
  // The first call's session is held back until the second call is under way.
  let release;
  const held = new Promise(resolve => { release = resolve; });
  const answers = [];
  await shopper.page.route(url => url.pathname === SESSIONS, async route => {
    const first = answers.push(null) === 1;
    const response = await route.fetch();
    answers[first ? 0 : 1] = await response.json();
    if (first) await held;
    await route.fulfill({ response });
  });
  const joining = answer => shopper.sockets.filter(url => url.includes(answer.participant_token));

  await shopper.talk.click();
  await expect.poll(() => answers[0]).toBeTruthy();
  await shopper.widget.getByRole('button', { name: 'End call' }).click();
  await expect(shopper.said).toHaveText('The call has ended.');
  await shopper.widget.getByRole('button', { name: 'Call again' }).click();
  await expect.poll(() => answers[1] && joining(answers[1]).length > 0).toBe(true);
  release();
  // The stand-in's media address serves no media, so the second call is refused in words.
  await expect(shopper.said).toHaveText(UNAVAILABLE, { timeout: 30_000 });
  expect(joining(answers[0])).toEqual([]);
  await shopper.close();
});

test('Administrator turns voice on', async ({ page, browser }) => {
  await voiceReady();
  await voiceSetting(voice.inbox, false);
  await signIn(page, users.admin);
  await openEditor(page, account, voice.inbox.id);
  await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
  const control = page.getByRole('checkbox', { name: 'Show the “Talk to us” button' });
  await expect(control).not.toBeChecked();
  await expect(page.getByText(NOT_ANSWERED)).toHaveCount(0);
  await control.check();
  await saveEditor(page);
  expect((await widgetConfig(admin, voice.inbox.id)).settings.voice).toBe(true);

  const shopper = await voiceVisitor(browser, voice.inbox);
  await expect(shopper.talk).toBeVisible();
  expect(shopper.fetched).toEqual([]);
  await shopper.close();

  // Where the AI agent does not answer, the editor says why no button shows.
  await openEditor(page, account, voice.unanswered.id);
  await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
  await expect(page.getByRole('checkbox', { name: 'Show the “Talk to us” button' })).toBeVisible();
  await expect(page.getByText(NOT_ANSWERED)).toBeVisible();
});

// --- A starter's persona ---------------------------------------------------------
// The intents of these tests name a persona of the stand-in agent's chat agent
// (docs/ai-connector.md §1.6: Order status, Returns and Handoff, all on at the
// start of each test). They use the first inbox of the voice tests, which the
// AI agent answers in.

async function agentInbox() {
  test.skip(againstAiService, "the tests know only the stand-in agent's personas");
  await voiceReady();
  await standIn.resetPersonas();
  return voice.inbox;
}
const withPersona = (entry, persona) => ({ ...entry, persona });
const intentEntries = page => page.locator('article.widget-entry').filter({ has: page.getByLabel('Message to send') });
const PERSONA = 'Persona that answers first';

test('Administrator gives an intent a persona', async ({ page }) => {
  const target = await agentInbox();
  await published(admin, target.id, baseline({ starters: [order, returns] }));
  await signIn(page, users.admin);
  await openEditor(page, account, target.id);
  await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
  const choice = intentEntries(page).nth(1).getByLabel(PERSONA);
  await expect(choice.locator('option')).toHaveText(['The agent decides', 'Order status', 'Returns']);
  await choice.selectOption('returns');
  await saveEditor(page);

  const saved = await widgetConfig(admin, target.id);
  expect(saved.settings.starters.map(entry => entry.persona ?? null)).toEqual([null, 'returns']);
  expect(saved.public.starters.map(entry => entry.persona ?? null)).toEqual([null, 'returns']);
});

test('Visitor chooses an intent with a persona', async ({ browser }) => {
  const target = await agentInbox();
  await published(admin, target.id, baseline({ starters: [withPersona(returns, 'returns'), order] }));
  const shopper = await visitor(browser, target);
  await shopper.open();
  const created = conversationCreated(shopper.page);
  await shopper.widget.getByRole('button', { name: /Start a return/ }).click();
  const conversation = await (await created).json();
  expect(conversation.custom_attributes).toMatchObject({ inclamo_persona: 'returns' });
  await expect(shopper.widget.getByText('I would like help with a return.', { exact: true })).toBeVisible();

  // The team's conversation carries it, and the AI service got it with the first message.
  expect((await admin.get(`/conversations/${conversation.id}`)).body.custom_attributes).toMatchObject({ inclamo_persona: 'returns' });
  const first = await eventually(
    () => standIn.deliveries(conversation.id, entry => entry.event === 'message_created' && entry.message_type === 'incoming'),
    list => list.length > 0
  );
  expect(first[0].persona).toBe('returns');
  await shopper.close();
});

test('Intent with a persona behind the pre-chat form', async ({ browser }) => {
  const target = await agentInbox();
  await published(admin, target.id, baseline({ starters: [withPersona(returns, 'returns'), order] }));
  await admin.patch(`/inboxes/${target.id}`, { channel: preChat });
  try {
    const shopper = await visitor(browser, target);
    await shopper.open();
    await shopper.widget.getByRole('button', { name: /Start a return/ }).click();
    await expect(shopper.widget.locator('textarea')).toHaveValue('I would like help with a return.');
    await shopper.widget.getByLabel('Email address', { exact: false }).fill(`persona-${Date.now()}@example.test`);
    const created = conversationCreated(shopper.page);
    await shopper.widget.getByRole('button', { name: 'Start Conversation', exact: true }).click();
    const conversation = await (await created).json();
    expect(conversation.custom_attributes).toMatchObject({ inclamo_persona: 'returns' });
    expect((await admin.get(`/conversations/${conversation.id}`)).body.custom_attributes).toMatchObject({ inclamo_persona: 'returns' });
    await shopper.close();
  } finally {
    await admin.patch(`/inboxes/${target.id}`, { channel: { pre_chat_form_enabled: false } });
  }
});

test("The intent's persona is switched off", async ({ page }) => {
  const target = await agentInbox();
  await published(admin, target.id, baseline({ starters: [withPersona(returns, 'returns'), order] }));
  const chat = (await admin.get('/inclamo/ai/connection/personas')).body.agents.find(agent => agent.channel === 'chat');
  const off = await admin.put('/inclamo/ai/connection/personas', { agent_id: chat.agent_id, enabled: { returns: false } });
  expect(off.status, JSON.stringify(off.body)).toBe(200);
  try {
    await signIn(page, users.admin);
    await openEditor(page, account, target.id);
    await page.getByRole('tab', { name: 'Home screen', exact: true }).click();
    const entries = intentEntries(page);
    const kept = entries.nth(0).getByLabel(PERSONA);
    await expect(kept).toHaveValue('returns');
    await expect(kept.locator('option:checked')).toHaveText('Returns (switched off)');
    await expect(entries.nth(0)).toContainText('A persona that is switched off or gone does not answer first');
    await expect(entries.nth(1).getByLabel(PERSONA).locator('option')).toHaveText(['The agent decides', 'Order status']);
  } finally {
    await standIn.resetPersonas();
  }
});

// --- Online while the AI agent answers ---------------------------------------------
// Two inboxes of the voice tests, one the AI agent answers in and one it does
// not, both closed on every day of the week.

const UNAVAILABLE_MESSAGE = 'We answer Monday to Friday.';
const closedWeek = [0, 1, 2, 3, 4, 5, 6].map(day => ({ day_of_week: day, closed_all_day: true, open_all_day: false }));

// Closes the inbox and answers what gives it its settings back.
async function closed(target, changes = {}) {
  await published(admin, target.id, baseline());
  const before = (await admin.get(`/inboxes/${target.id}`)).body;
  const answer = await admin.patch(`/inboxes/${target.id}`, { working_hours_enabled: true, working_hours: closedWeek, channel: { reply_time: 'in_a_day' }, ...changes });
  expect(answer.status, JSON.stringify(answer.body)).toBe(200);
  return () => admin.patch(`/inboxes/${target.id}`, {
    working_hours_enabled: before.working_hours_enabled, working_hours: before.working_hours, enable_email_collect: before.enable_email_collect,
    out_of_office_message: before.out_of_office_message, channel: { reply_time: before.reply_time },
  });
}

test('Closed, and the AI agent answers', async ({ browser }) => {
  await voiceReady();
  const open = await closed(voice.inbox);
  try {
    const shopper = await visitor(browser, voice.inbox);
    await shopper.open();
    await toHome(shopper);
    await expect(shopper.widget.getByText('We are online', { exact: true })).toBeVisible();
    await expect(shopper.widget.getByText('Typically replies in a day', { exact: true }).first()).toBeVisible();
    await expect(shopper.widget.getByText(/We will be back/)).toHaveCount(0);
    await shopper.close();
  } finally {
    await open();
  }
});

test('Closed, and no AI agent answers', async ({ browser }) => {
  await voiceReady();
  const open = await closed(voice.unanswered);
  try {
    const shopper = await visitor(browser, voice.unanswered);
    await shopper.open();
    await toHome(shopper);
    await expect(shopper.widget.getByText('We are away at the moment', { exact: true })).toBeVisible();
    await expect(shopper.widget.getByText('We are online', { exact: true })).toHaveCount(0);
    await shopper.close();
  } finally {
    await open();
  }
});

async function write(shopper, text) {
  await shopper.widget.locator('#chat-input').fill(text);
  await shopper.widget.locator('#chat-input').press('Enter');
  await expect(shopper.widget.getByText(text, { exact: true })).toBeVisible();
}

// A visitor begins a conversation: them and its id.
async function visitorWrites(browser, target, text) {
  const shopper = await visitor(browser, target);
  await shopper.open();
  await toHome(shopper);
  await shopper.widget.getByRole('button', { name: /^Start Conversation/i }).first().click();
  const sent = messageSent(shopper.page);
  await write(shopper, text);
  return { shopper, id: (await (await sent).json()).conversation_id };
}

// With the request for an email, as an inbox has it from the start.
const UNAVAILABLE_AND_EMAIL = { out_of_office_message: UNAVAILABLE_MESSAGE, enable_email_collect: true };
const statusOf = async id => (await admin.get(`/conversations/${id}`)).body.status;
const unavailableMessages = async id => (await messagesOf(admin, id)).filter(message => message.content === UNAVAILABLE_MESSAGE).length;

// The conversation of a visitor whom the stand-in agent has answered.
async function answeredVisitor(browser) {
  const written = await visitorWrites(browser, voice.inbox, 'Do you ship to Canada?');
  await expect(written.shopper.widget.getByText('Hello, I am the AI agent. How can I help?', { exact: true })).toBeVisible();
  await expect(written.shopper.widget.getByPlaceholder(/email/i)).toBeVisible();
  expect([await statusOf(written.id), await unavailableMessages(written.id)]).toEqual(['pending', 0]);
  return written;
}

test('The unavailable message waits for the hand-over', async ({ browser }) => {
  await voiceReady();
  const open = await closed(voice.inbox, UNAVAILABLE_AND_EMAIL);
  try {
    const { shopper, id } = await answeredVisitor(browser);

    // The stand-in agent hands it over with a note for the team and no reply.
    await write(shopper, 'I would like a person to look at my order.');
    await expect(shopper.widget.getByText(UNAVAILABLE_MESSAGE, { exact: true })).toBeVisible();
    expect(await statusOf(id)).toBe('open');

    await write(shopper, 'Is anybody there?');
    expect(await unavailableMessages(id)).toBe(1);
    await shopper.close();
  } finally {
    await open();
  }
});

test("The service goes down after the agent's answer", async ({ browser }) => {
  await voiceReady();
  const open = await closed(voice.inbox, UNAVAILABLE_AND_EMAIL);
  try {
    const { shopper, id } = await answeredVisitor(browser);
    // The AI service is told of its answer, and that the visitor has read it,
    // before it goes down.
    let told = -1;
    await expect.poll(async () => told === (told = (await standIn.deliveries(id)).length), { intervals: [3000] }).toBe(true);
    await standIn.failWith(503);

    await write(shopper, 'And how long does it take?');
    await expect(shopper.widget.getByText(UNAVAILABLE_MESSAGE, { exact: true })).toBeVisible();
    expect(await statusOf(id)).toBe('open');

    await write(shopper, 'Is anybody there?');
    expect(await unavailableMessages(id)).toBe(1);
    await shopper.close();
  } finally {
    await standIn.failWith(null);
    await open();
  }
});

test('The AI service is down outside business hours', async ({ browser }) => {
  await voiceReady();
  const open = await closed(voice.inbox, UNAVAILABLE_AND_EMAIL);
  const saysOnOpening = async words => {
    const other = await visitor(browser, voice.inbox);
    await other.open();
    await toHome(other);
    await expect(other.widget.getByText(words, { exact: true })).toBeVisible();
    await other.close();
  };
  const connectionIs = state => eventually(async () => (await admin.get('/inclamo/ai/connection')).body.connection?.state, now => now === state);
  await standIn.failWith(503);
  try {
    const { shopper, id } = await visitorWrites(browser, voice.inbox, 'Hello?');

    await expect(shopper.widget.getByText(UNAVAILABLE_MESSAGE, { exact: true })).toBeVisible();
    expect(await statusOf(id)).toBe('open');
    await connectionIs('failing');
    await saysOnOpening('We are away at the moment');

    // Every message is sent to the AI service, a conversation of the team's too.
    await standIn.failWith(null);
    await write(shopper, 'Is anybody there?');
    await connectionIs('connected');
    await saysOnOpening('We are online');
    expect(await unavailableMessages(id)).toBe(1);
    await shopper.close();
  } finally {
    await standIn.failWith(null);
    await open();
  }
});
