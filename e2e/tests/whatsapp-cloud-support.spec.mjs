// Scenarios of behavior contract `whatsapp-cloud-support`: a store's own number
// of WhatsApp's Cloud API, from the setup to the answer. Each describe is a
// requirement, each test one of its scenarios; scripts/check-e2e-coverage.mjs
// relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: it knows the numbers, the tokens
// and the templates, checks the address for incoming messages and takes what is
// sent. The events it would send are signed and sent from here
// (e2e/lib/whatsapp.mjs). Every test connects a number of its own in the account
// "E2E WhatsApp" of e2e/setup.rb and removes it afterwards; the two numbers that
// have to be there before come from the same file.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, bench, eventually, openOrders, proxy, runTag, users, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { accountNamed, helpdeskUrl, pngBytes, within } from '../lib/website.mjs';
import { unprovisionedUrl } from '../lib/app.mjs';
import { fromAgent, messagesOf, standIn } from '../lib/agent.mjs';
import { openStore } from '../lib/store.mjs';
import { whatsapp, BOOTS, SOCKS, customer, deliver, digest, message, status, text } from '../lib/whatsapp.mjs';

const TEMPLATES = '/inclamo/whatsapp_templates';
const INCOMING = 0;
const OUTGOING = 1;
const SENDS = { health_status: { can_send_message: 'AVAILABLE', entities: [] } };
const ORDER_SHIPPED = { name: 'order_shipped', components: [{ type: 'BODY', text: 'Hello {{1}}, your order {{2}} is on its way.', example: { body_text: [['Maya', '1001']] } }] };

let account;
let main; // the administrator in the account of the other files, whose API takes whole addresses too
let admin;
let person; // the agent's API, which takes whole addresses too
let agent;
const connected = []; // [api, inbox id] of this test

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async ({ playwright }) => {
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  main = await apiAs(request, users.admin);
  account = await accountNamed(main, 'E2E WhatsApp');
  admin = within(main, account);
  person = await apiAs(request, users.agent);
  agent = within(person, account);
  await whatsapp.start();
  // What a run that broke off left on a stack that was kept.
  await admin.delete('/inclamo/ai/connection');
  for (const inbox of await inboxes()) {
    const kept = [BOOTS, SOCKS].find(shop => shop.phone === inbox.phone_number);
    if (kept) kept.inbox = inbox.id;
    else await admin.delete(`/inboxes/${inbox.id}`);
  }
});

test.beforeEach(() => whatsapp.forget());

test.afterEach(async () => {
  const numbers = connected.splice(0);
  for (const [api, inbox] of numbers) await api.delete(`/inboxes/${inbox}`);
  // A number is removed in the background, and Meta is told of it then: left
  // to itself, that call would stand in the next test's record. Chatwoot has no
  // list, but a 500, for the moment in which the inbox outlives its channel.
  for (const [api, inbox] of numbers) await eventually(() => inboxes(api), all => all?.every(one => one.id !== inbox), { timeout: 45_000 });
});

// --- helpers of this file ---------------------------------------------------

const inboxes = async (api = admin) => (await api.get('/inboxes')).body.payload;
const inboxOf = async (shop, api = admin) => (await inboxes(api)).find(inbox => inbox.phone_number === shop.phone);
const details = shop => ({ waba_id: shop.business, phone_number_id: shop.id, access_token: shop.token, app_secret: shop.app.secret, inbox_name: shop.name });

// A number connected through the same call as the setup's last button.
async function connect(name, { api = admin, facts = {}, ...given } = {}) {
  const shop = await whatsapp.shop(name, facts);
  const made = await api.post('/whatsapp/manual/connect', { ...details(shop), ...given });
  expect(made, JSON.stringify(made.body)).toMatchObject({ status: 201, body: { webhook_setup: true } });
  shop.inbox = made.body.id;
  connected.push([api, shop.inbox]);
  await api.post('/inbox_members', { inbox_id: shop.inbox, user_ids: [agent.userId] });
  return shop;
}

const conversationsOf = async (shop, api = admin) => (await api.get(`/conversations?inbox_id=${shop.inbox}&status=all&assignee_type=all`)).body.data.payload;
const statusOf = async (id, api = admin) => (await api.get(`/conversations/${id}`)).body.status;
const templatesOf = async shop => (await admin.get(`/inboxes/${shop.inbox}/message_templates`)).body.payload;
const refreshTemplates = shop => admin.post(`${TEMPLATES}/refresh`, { inbox_id: shop.inbox });

// `from` writes to the shop; answers the conversation the helpdesk made of it.
async function writes(from, shop, body, api = admin) {
  expect(await deliver(shop, { from: [from], messages: [text(from, body)] })).toBe(200);
  const holds = async conversation => (await messagesOf(api, conversation.id)).some(one => one.content === body);
  let found;
  await eventually(async () => {
    for (const conversation of await conversationsOf(shop, api)) if (await holds(conversation)) found = conversation;
    return found;
  }, Boolean, { timeout: 45_000 });
  return found.id;
}

const sentMessages = async (id, api = admin) => (await messagesOf(api, id)).filter(one => one.message_type === OUTGOING && !one.private);
const reasonOf = one => one.content_attributes?.external_error;
// The outgoing message of this text once WhatsApp took or refused it.
const settled = (id, content, api = admin) =>
  eventually(async () => (await sentMessages(id, api)).find(one => one.content === content), one => one && (one.source_id || one.status === 'failed'), { timeout: 45_000 });

const bubble = (page, one) => page.locator(`#message${one.id}`);
const editor = page => page.locator('.reply-box .ProseMirror').first();
async function openConversation(page, id, user = users.agent) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${account}/conversations/${id}`);
  await expect(page.locator('.reply-box')).toBeVisible({ timeout: 45_000 });
}
async function replyOnScreen(page, content) {
  await expect(editor(page)).toBeEditable();
  await editor(page).fill(content);
  await page.locator('.reply-box').getByRole('button', { name: /^Send/ }).click();
}

const openSetup = page => page.goto(`/app/accounts/${account}/settings/inboxes/new/whatsapp`);
const secretField = page => page.getByTestId('whatsapp-app-secret').locator('input');
// The setup up to the step where the access is entered.
async function setupToAccess(page, shop) {
  await openSetup(page);
  await page.getByTestId('whatsapp-provider-cloud').click({ timeout: 45_000 });
  await page.getByRole('button', { name: 'My Meta app is ready' }).click();
  await page.getByPlaceholder('Enter Phone Number ID').fill(shop.id);
  await page.getByPlaceholder('Enter WABA ID').fill(shop.business);
  await page.getByRole('button', { name: 'Next', exact: true }).click();
  await page.getByPlaceholder('Paste access token').fill(shop.token);
}
const verifyDetails = page => page.getByRole('button', { name: 'Verify details' }).click();

const openSettings = (page, shop, tab) => page.goto(`/app/accounts/${account}/settings/inboxes/${shop.inbox}/${tab}`);
const openTemplates = async page => {
  await page.goto(`/app/accounts/${account}/settings/templates`);
  await expect(page.getByTestId('whatsapp-create-template')).toBeVisible({ timeout: 45_000 });
};
// A template of one number; others may have one of the same name.
const templateRow = (page, shop, name) => page.locator(`[data-testid="whatsapp-template"][data-template="${name}"]`).filter({ hasText: shop.name });
const templateButton = page => page.getByRole('button', { name: 'Whatsapp Templates' });
const picker = page => page.locator('.modal-content');

// Everything the browser is told, to look for what it must not be told.
function overhear(page) {
  const said = [];
  page.on('response', response => ['xhr', 'fetch', 'document'].includes(response.request().resourceType()) && said.push(response.text().catch(() => '')));
  return async () => (await Promise.all(said)).join('\n');
}
const expectNoSecrets = (said, shop) => {
  for (const secret of [shop.token, shop.app.secret]) expect(said.includes(secret), 'neither the token nor the App secret is told').toBe(false);
};

// The page as people see it: light, dark and on a phone, nothing wider than the
// window. `at` is what has to be in sight.
async function looks(page, info, name, at = null) {
  const shoot = async kind => {
    await at?.scrollIntoViewIfNeeded();
    await page.screenshot({ path: info.outputPath(`${name}-${kind}.png`), animations: 'disabled' });
  };
  const paint = async scheme => {
    await page.emulateMedia({ colorScheme: scheme });
    await expect(page.locator('body')).toHaveClass(scheme === 'dark' ? /\bdark\b/ : /^(?!.*\bdark\b)/);
  };
  await shoot('light');
  await paint('dark');
  await shoot('dark');
  await page.setViewportSize({ width: 390, height: 844 });
  await page.waitForTimeout(500);
  await shoot('phone-dark');
  await paint('light');
  await shoot('phone');
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  await page.setViewportSize({ width: 1440, height: 900 });
}

// --- An administrator can connect a merchant Cloud API number ---------------

test.describe('An administrator can connect a merchant Cloud API number', () => {
  test('Healthy connection', async ({ page }, info) => {
    const shop = await whatsapp.shop('Healthy', SENDS);
    const told = overhear(page);
    await signIn(page, users.admin);

    // The way there says who pays Meta, and that no number of a phone app is taken.
    await openSetup(page);
    await expect(page.getByTestId('whatsapp-provider-choice')).toBeVisible({ timeout: 45_000 });
    await looks(page, info, 'whatsapp-choice');
    await setupToAccess(page, shop);
    const notice = page.getByTestId('whatsapp-setup-notice');
    await expect(notice).toContainText('Meta bills your business directly for WhatsApp messages');
    await expect(notice.getByRole('link')).toHaveAttribute('href', /^https:\/\/business\.facebook\.com\//);
    await expect(notice).toContainText('not used in the WhatsApp Business app');
    await secretField(page).fill(shop.app.secret);
    await looks(page, info, 'whatsapp-setup', notice);
    await looks(page, info, 'whatsapp-setup-access', page.getByTestId('whatsapp-app-secret'));
    await verifyDetails(page);
    await expect(page.getByText('Your Meta number and access token are valid.')).toBeVisible();
    await expect(page.getByText(shop.phone, { exact: true })).toBeVisible();
    await page.screenshot({ path: info.outputPath('whatsapp-setup-review.png') });
    await page.getByRole('button', { name: 'Create inbox' }).click();
    await expect(page.getByText('Your WhatsApp number is connected and ready for agent assignment.')).toBeVisible({ timeout: 45_000 });
    await page.screenshot({ path: info.outputPath('whatsapp-setup-connected.png') });

    const { id } = await inboxOf(shop);
    shop.inbox = id;
    connected.push([admin, id]);
    await page.getByRole('button', { name: 'Continue to add agents' }).click();
    await page.getByTestId('agent-selector').locator('input').click();
    await page.getByRole('button', { name: 'E2E Agent' }).click();
    await page.getByRole('button', { name: 'Add agents' }).click();
    await expect(page.getByTestId('whatsapp-ready')).toBeVisible({ timeout: 45_000 });
    await page.screenshot({ path: info.outputPath('whatsapp-ready.png') });

    // Meta was given the address by the helpdesk, checked it, and is asked for messages alone.
    expect(await whatsapp.receiving(shop)).toEqual({ callback: `${helpdeskUrl()}/webhooks/whatsapp/${shop.phone}`, fields: ['messages'] });

    // A new buyer writes; Meta sends the same event again.
    const maya = customer('Maya');
    const event = { from: [maya], messages: [text(maya, 'Do you have the lamp in green?')] };
    expect(await deliver(shop, event)).toBe(200);
    const [conversation] = await eventually(() => conversationsOf(shop), all => all.length > 0, { timeout: 45_000 });
    expect(await deliver(shop, event)).toBe(200);
    expect(conversation.meta.sender).toMatchObject({ name: 'Maya', phone_number: `+${maya.phone}` });

    await openSettings(page, shop, 'whatsapp-health');
    await expect(page.getByTestId('whatsapp-health')).toHaveAttribute('data-sending', 'AVAILABLE', { timeout: 45_000 });
    await expect(page.getByTestId('whatsapp-health')).toContainText('This number can send messages.');
    await expect(page.getByTestId('whatsapp-access-notice')).toHaveCount(0);
    expectNoSecrets(await told(), shop);

    await openConversation(page, conversation.id);
    await expect(page.getByText('Do you have the lamp in green?', { exact: true }).last()).toBeVisible();
    await replyOnScreen(page, 'Yes, two are left.');
    const reply = await settled(conversation.id, 'Yes, two are left.');
    await expect(bubble(page, reply)).toBeVisible();
    expect((await whatsapp.sent(shop)).map(call => [call.outcome, call.body.to, call.body.text.body])).toEqual([['answered', maya.phone, 'Yes, two are left.']]);
    expect(await deliver(shop, { statuses: [status(reply.source_id, maya, 'delivered')] })).toBe(200);
    await eventually(async () => (await sentMessages(conversation.id))[0].status, value => value === 'delivered');

    expect(await conversationsOf(shop)).toHaveLength(1);
    expect((await messagesOf(admin, conversation.id)).filter(one => one.message_type === INCOMING)).toHaveLength(1);
    // Nothing was asked of Meta that the stand-in does not know.
    expect((await whatsapp.requests()).filter(call => call.outcome === 'unknown')).toEqual([]);
  });

  test('Delivery failure', async ({ page }, info) => {
    const shop = await connect('Failure');
    const maya = customer('Maya');
    const id = await writes(maya, shop, 'Is my parcel sent?');
    // Meta's words, with a token in them at worst.
    await whatsapp.answers(shop.id, 'messages', 'locked', `(#131031) Business Account locked, access_token=${shop.token}`);

    const told = overhear(page);
    await openConversation(page, id);
    await replyOnScreen(page, 'It left this morning.');
    const failed = await settled(id, 'It left this morning.');

    expect(failed).toMatchObject({ status: 'failed', source_id: null });
    expect(reasonOf(failed)).toContain('Business Account locked');
    await expect(bubble(page, failed)).toContainText('Failed to send');
    await bubble(page, failed).locator('.i-lucide-alert-triangle').hover();
    await expect(bubble(page, failed).getByText('Business Account locked')).toBeVisible();
    await page.screenshot({ path: info.outputPath('whatsapp-refused.png'), animations: 'disabled' });
    expectNoSecrets(await told(), shop);
    expectNoSecrets(JSON.stringify(failed), shop);
    // Meta said no once and was not asked again.
    await new Promise(resolve => setTimeout(resolve, 10_000));
    expect((await whatsapp.sent(shop)).map(call => call.code)).toEqual([131031]);

    // The account works again, and a person sends the message once more.
    await whatsapp.answers(shop.id, 'messages', null);
    await bubble(page, failed).locator('button', { has: page.locator('.i-lucide-refresh-ccw') }).click();
    const sent = await eventually(async () => (await sentMessages(id)).at(-1), one => one.status === 'sent' && one.source_id, { timeout: 45_000 });
    expect(sent.content).toBe('It left this morning.');
    expect(reasonOf(sent)).toBeFalsy();
  });

  test('Wrong App secret', async ({ page }, info) => {
    const shop = await whatsapp.shop('Secret');
    await signIn(page, users.admin);
    await setupToAccess(page, shop);
    const field = page.getByTestId('whatsapp-app-secret');

    await verifyDetails(page);
    await expect(field.getByRole('alert')).toContainText('Enter the App secret of the Meta app that issued the access token');
    await expect(secretField(page)).toBeFocused();
    await secretField(page).fill('e2e-secret-of-another-app');
    await verifyDetails(page);
    await expect(field.getByRole('alert')).toContainText('does not belong to the Meta app that issued the access token');
    await page.screenshot({ path: info.outputPath('whatsapp-wrong-secret.png') });

    // The last button does not go around the check either.
    for (const [given, error] of [['', 'app_secret_required'], ['e2e-secret-of-another-app', 'app_secret_mismatch']]) {
      expect(await admin.post('/whatsapp/manual/connect', { ...details(shop), app_secret: given })).toMatchObject({ status: 422, body: { error } });
    }
    expect(await inboxOf(shop)).toBeUndefined();

    await secretField(page).fill(shop.app.secret);
    await verifyDetails(page);
    await expect(page.getByText('Your Meta number and access token are valid.')).toBeVisible();
  });
});

// --- WhatsApp support respects the buyer window -----------------------------

test.describe('WhatsApp support respects the buyer window', () => {
  test('Two-day-old message', async ({ page }, info) => {
    await whatsapp.setTemplates(BOOTS, [ORDER_SHIPPED, { name: 'spring_sale', status: 'REJECTED', rejected_reason: 'INCORRECT_CATEGORY', category: 'MARKETING' }]);
    expect((await refreshTemplates(BOOTS)).status).toBe(200);
    const [{ id }] = await conversationsOf(BOOTS);
    await whatsapp.forget();

    await openConversation(page, id);
    await expect(page.getByText('You can only reply to this conversation using a template message')).toBeVisible();
    await expect(editor(page)).toHaveAttribute('contenteditable', 'false');
    await looks(page, info, 'whatsapp-window-closed');

    // Whoever goes around the screen is stopped too, a person and the AI agent.
    const byPerson = `From a person ${Date.now()}`;
    expect((await agent.post(`/conversations/${id}/messages`, { content: byPerson })).status).toBe(200);
    expect(reasonOf(await settled(id, byPerson))).toContain('24-hour customer service window is closed');
    const live = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [BOOTS.inbox] });
    expect(live.status, JSON.stringify(live.body)).toBe(201);
    try {
      expect((await admin.post(`/conversations/${id}/toggle_status`, { status: 'pending' })).status).toBe(200);
      const byAgent = `From the AI agent ${Date.now()}`;
      expect((await standIn.reply(id, { content: byAgent, protected: true, accountId: account })).status).toBe(201);
      const refused = await settled(id, byAgent);
      expect(refused.status).toBe('failed');
      expect(reasonOf(refused)).toContain('24-hour customer service window is closed');
      // The customer waits, so a person has the conversation now.
      await eventually(() => statusOf(id), value => value === 'open', { timeout: 45_000 });
    } finally {
      await admin.delete('/inclamo/ai/connection');
    }
    expect(await whatsapp.sent(BOOTS)).toEqual([]);

    // The approved template is offered, the rejected one is not.
    await page.reload();
    await templateButton(page).click({ timeout: 45_000 });
    await expect(picker(page).getByRole('button', { name: /order_shipped/ })).toBeVisible();
    await expect(picker(page).getByText('spring_sale')).toHaveCount(0);
    await page.screenshot({ path: info.outputPath('whatsapp-template-picker.png') });
    await picker(page).getByRole('button', { name: /order_shipped/ }).click();
    await picker(page).getByPlaceholder('Enter 1 value').fill('Olena');
    await picker(page).getByPlaceholder('Enter 2 value').fill('1001');
    await page.screenshot({ path: info.outputPath('whatsapp-template-values.png') });
    await picker(page).getByRole('button', { name: 'Send Message' }).click();
    const [call] = await eventually(() => whatsapp.sent(BOOTS), calls => calls.length > 0, { timeout: 45_000 });
    expect(call).toMatchObject({ outcome: 'answered', body: { to: '380500000901', type: 'template', template: { name: 'order_shipped', language: { code: 'en' } } } });
    expect(call.body.template.components[0].parameters.map(one => one.text)).toEqual(['Olena', '1001']);
    await expect(page.getByText('Hello Olena, your order 1001 is on its way.').last()).toBeVisible();

    const rejected = { content: 'Sale', template_params: { name: 'spring_sale', language: 'en', category: 'MARKETING', processed_params: {} } };
    expect((await agent.post(`/conversations/${id}/messages`, rejected)).status).toBe(200);
    expect(reasonOf(await settled(id, 'Sale'))).toContain('does not allow the template spring_sale now (status: REJECTED)');
    expect(await whatsapp.sent(BOOTS)).toHaveLength(1);
  });

  test('Identifier without a phone number', async ({ page }, info) => {
    test.setTimeout(420_000);
    await proxy.reset();
    await main.disconnect();
    expect((await main.connect(bench())).status).toBeLessThan(300);
    const store = await openStore(runTag('wa'));
    try {
      // The store knows a shopper of that name, with a phone number and an order.
      const maya = await store.customer('Maya');
      const order = await store.order(maya, { items: 1 });
      const shop = await connect('Hidden', { api: main });
      const buyer = customer(maya.displayName, { hidden: true });

      const id = await writes(buyer, shop, `Hello, where is my order ${order.number}?`, main);
      const { sender } = (await main.get(`/conversations/${id}`)).body.meta;
      expect(sender).toMatchObject({ name: maya.displayName, phone_number: null });

      await signIn(page, users.agent);
      const section = await openOrders(page, main.accountId, id);
      await expect(section).toHaveAttribute('data-state', 'no_identifier');
      await expect(section.locator('[data-testid^="inclamo-order-#"]')).toHaveCount(0);
      await expect(section).not.toContainText(maya.email);
      // The order named in the message is looked at in the background, and tied to nobody.
      await new Promise(resolve => setTimeout(resolve, 15_000));
      expect(await main.attributes(id)).not.toHaveProperty('shopify_order_number');
      await page.screenshot({ path: info.outputPath('whatsapp-no-phone.png') });

      await replyOnScreen(page, 'Which email did you order with?');
      await settled(id, 'Which email did you order with?', main);
      const [call] = await whatsapp.sent(shop);
      expect(call).toMatchObject({ outcome: 'answered', body: { recipient: buyer.userId, recipient_type: 'individual', text: { body: 'Which email did you order with?' } } });
      expect(call.body).not.toHaveProperty('to');
    } finally {
      await store.clean();
    }
  });
});

// --- Only Meta can write as a customer --------------------------------------

test.describe('Only Meta can write as a customer', () => {
  test('Message without a valid signature', async () => {
    const shop = await connect('Signed');
    const other = await connect('Other');
    const maya = customer('Maya');
    const event = body => ({ from: [maya], messages: [text(maya, body)] });

    expect(await deliver(shop, event('No signature'), { secret: null })).toBe(401);
    expect(await deliver(shop, event('A wrong one'), { secret: 'e2e-secret-of-nobody' })).toBe(401);
    expect(await deliver(shop, event('The one of another shop'), { secret: other.app.secret })).toBe(401);
    expect(await deliver(shop, event('Signed, then changed'), { changed: raw => raw.replace('Signed', 'Forged') })).toBe(401);
    await writes(maya, shop, 'Signed by Meta');

    const conversations = await conversationsOf(shop);
    expect(conversations).toHaveLength(1);
    expect((await messagesOf(admin, conversations[0].id)).filter(one => one.message_type === INCOMING).map(one => one.content)).toEqual(['Signed by Meta']);
    expect(await conversationsOf(other)).toEqual([]);
  });

  test('Number connected before the App secret was asked for', async ({ page }, info) => {
    const maya = customer('Maya');
    expect(await deliver(SOCKS, { from: [maya], messages: [text(maya, 'Before the secret')] })).toBe(401);

    await signIn(page, users.admin);
    await openSettings(page, SOCKS, 'inbox-settings');
    const notice = page.getByTestId('whatsapp-access-notice');
    await expect(notice).toContainText('Incoming messages are refused until the App secret is entered', { timeout: 45_000 });
    await page.screenshot({ path: info.outputPath('whatsapp-access-notice.png') });
    await notice.getByRole('button', { name: 'Go to Configuration' }).click();
    await expect(page.getByTestId('whatsapp-no-app-secret')).toBeVisible();
    await expect(page.getByTestId('whatsapp-app-secret')).toContainText('Not set');
    await looks(page, info, 'whatsapp-no-secret');
    await secretField(page).fill(SOCKS.app.secret);
    await page.getByTestId('whatsapp-save-access').click();
    await expect(page.getByTestId('whatsapp-no-app-secret')).toHaveCount(0, { timeout: 45_000 });
    await expect(page.getByTestId('whatsapp-app-secret')).toContainText('Saved');
    await expect.poll(async () => (await whatsapp.receiving(SOCKS)).callback).toBe(`${helpdeskUrl()}/webhooks/whatsapp/${SOCKS.phone}`);

    const id = await writes(maya, SOCKS, 'After the secret');
    expect((await messagesOf(admin, id)).map(one => one.content)).not.toContain('Before the secret');
  });

  test('Meta app of the installation', async () => {
    // The app whose secret this helpdesk holds for everybody (e2e/setup.rb).
    const secret = process.env.FB_APP_SECRET;
    const shop = await whatsapp.shop('Installation');
    shop.token = `${shop.token}i`;
    shop.app = { id: '118000000000990', secret };
    await whatsapp.token(shop, shop.token);

    const made = await admin.post('/whatsapp/manual/connect', { ...details(shop), app_secret: '' });
    expect(made.status, JSON.stringify(made.body)).toBe(201);
    shop.inbox = made.body.id;
    connected.push([admin, shop.inbox]);

    expect((await inboxOf(shop)).provider_config).toMatchObject({ api_key_saved: true, app_secret_saved: true });
    await writes(customer('Maya'), shop, 'Signed by the app of the installation');
  });
});

// --- What is saved of the access is never shown -----------------------------

test.describe('What is saved of the access is never shown', () => {
  test('Settings of a connected number', async ({ page }, info) => {
    const shop = await connect('Shown');
    const told = overhear(page);
    await signIn(page, users.admin);
    await openSettings(page, shop, 'configuration');
    await expect(page.getByTestId('whatsapp-configuration')).toBeVisible({ timeout: 45_000 });
    for (const field of ['whatsapp-token', 'whatsapp-app-secret']) {
      await expect(page.getByTestId(field)).toContainText('Saved');
      await expect(page.getByTestId(field).locator('input')).toHaveValue('');
    }
    await expect(page.getByTestId('whatsapp-callback-url')).toContainText(`/webhooks/whatsapp/${shop.phone}`);
    await looks(page, info, 'whatsapp-configuration');
    expectNoSecrets(await told(), shop);

    const shown = await inboxOf(shop);
    expect(shown.provider_config).toMatchObject({ api_key_saved: true, app_secret_saved: true, phone_number_id: shop.id });
    for (const api of [admin, agent]) {
      expectNoSecrets(JSON.stringify([await api.get('/inboxes'), await api.get(`/inboxes/${shop.inbox}`)]), shop);
    }

    // Whoever saves what was shown does not wipe out what was not.
    const saved = await admin.patch(`/inboxes/${shop.inbox}`, { channel: { provider_config: shown.provider_config } });
    expect(saved.status, JSON.stringify(saved.body)).toBe(200);
    expectNoSecrets(JSON.stringify(saved.body), shop);
    await whatsapp.forget();
    const id = await writes(customer('Maya'), shop, 'Still there?');
    await agent.post(`/conversations/${id}/messages`, { content: 'We are.' });
    await settled(id, 'We are.');
    expect((await whatsapp.sent(shop)).map(call => [call.outcome, call.access])).toEqual([['answered', digest(shop.token)]]);
  });

  test('New access is entered', async ({ page }, info) => {
    const shop = await connect('Renewed');
    const maya = customer('Maya');
    const renewed = whatsapp.newAccess();
    await whatsapp.token(shop, renewed.token, renewed.app);
    const enter = async (access, secret) => {
      await page.getByTestId('whatsapp-token').locator('input').fill(access);
      await secretField(page).fill(secret);
      await page.getByTestId('whatsapp-save-access').click();
    };
    await signIn(page, users.admin);
    await openSettings(page, shop, 'configuration');
    await expect(page.getByTestId('whatsapp-configuration')).toBeVisible({ timeout: 45_000 });

    // A token Meta does not know, and one of another app without that app's secret.
    await enter('EAAe2eTokenOfNobody', '');
    await expect(page.getByTestId('whatsapp-token').getByRole('alert')).toContainText('did not confirm that this access token works for the number');
    await enter(renewed.token, '');
    await expect(page.getByTestId('whatsapp-app-secret').getByRole('alert')).toContainText('does not belong to the Meta app that issued the access token');
    await page.screenshot({ path: info.outputPath('whatsapp-access-refused.png') });
    const id = await writes(maya, shop, 'The earlier access works');

    // Both together. Meta takes them, and at first not the address.
    await whatsapp.answers(shop.id, 'webhook', 'outage');
    await enter(renewed.token, renewed.app.secret);
    await expect(page.getByTestId('whatsapp-receiving-failure')).toContainText('The new access is saved, but the address for incoming messages could not be set', { timeout: 45_000 });
    await expect(page.getByTestId('whatsapp-token').locator('input')).toHaveValue('');
    await looks(page, info, 'whatsapp-receiving-failure');
    await whatsapp.answers(shop.id, 'webhook', null);
    await page.getByTestId('whatsapp-receiving-retry').click();
    await expect(page.getByTestId('whatsapp-receiving-failure')).toHaveCount(0, { timeout: 45_000 });
    const pointed = (await whatsapp.requests()).filter(call => call.method === 'POST' && call.path.endsWith(`/${shop.id}`)).at(-1);
    expect(pointed).toMatchObject({ outcome: 'answered', access: digest(renewed.token) });

    // From now on only the new app signs, and only the new token sends.
    expect(await deliver(shop, { from: [maya], messages: [text(maya, 'Signed by the earlier app')] })).toBe(401);
    shop.app = renewed.app;
    expect(await writes(maya, shop, 'Signed by the new app')).toBe(id);
    await whatsapp.forget();
    await agent.post(`/conversations/${id}/messages`, { content: 'With the new token' });
    await settled(id, 'With the new token');
    expect((await whatsapp.sent(shop)).map(call => call.access)).toEqual([digest(renewed.token)]);
  });
});

// --- A number of the WhatsApp Business app is not shared ---------------------

test.describe('A number of the WhatsApp Business app is not shared', () => {
  test('Number used on a phone', async ({ page }, info) => {
    const shop = await whatsapp.shop('Phone', { is_on_biz_app: true });
    await signIn(page, users.admin);
    await setupToAccess(page, shop);
    await secretField(page).fill(shop.app.secret);
    await verifyDetails(page);

    await expect(page.getByRole('alert').filter({ hasText: 'This number is used in the WhatsApp Business app. Use another number.' })).toBeVisible();
    await page.screenshot({ path: info.outputPath('whatsapp-phone-app.png') });
    expect(await admin.post('/whatsapp/manual/connect', details(shop))).toMatchObject({ status: 422, body: { error: 'number_in_business_app' } });
    expect(await inboxOf(shop)).toBeUndefined();
    expect(await whatsapp.receiving(shop)).toEqual({ callback: null, fields: [] });
  });

  test('Number moved to the phone later', async ({ page }, info) => {
    const shop = await connect('Moved', { facts: SENDS });
    const maya = customer('Maya');
    const id = await writes(maya, shop, 'Before the phone');
    await whatsapp.facts(shop, { is_on_biz_app: true });

    // What the store writes on the phone is not taken in; the customer still is.
    const echo = { from: shop.phone.slice(1), to: maya.phone, id: `wamid.E2Eecho${Date.now()}`, timestamp: String(Math.floor(Date.now() / 1000)), type: 'text', text: { body: 'Written on the phone' } };
    expect(await deliver(shop, { echoes: [echo] })).toBe(200);
    expect(await writes(maya, shop, 'After the phone')).toBe(id);
    expect((await messagesOf(admin, id)).map(one => one.content)).not.toContain('Written on the phone');

    await signIn(page, users.admin);
    await openSettings(page, shop, 'whatsapp-health');
    await expect(page.getByTestId('whatsapp-coexistence')).toContainText('Messages written on the phone do not appear here', { timeout: 45_000 });
    await looks(page, info, 'whatsapp-coexistence');
  });
});

// --- Meta's own window is offered only where the operator says ---------------

test.describe("Meta's own window is offered only where the operator says", () => {
  const viaMeta = { code: 'e2e-code', business_id: '1', waba_id: '2', phone_number_id: '3' };

  test('Account that is not named', async ({ page }) => {
    await signIn(page, users.admin);
    await openSetup(page);
    await page.getByTestId('whatsapp-provider-cloud').click({ timeout: 45_000 });
    await expect(page.getByRole('heading', { name: 'Connect WhatsApp manually' })).toBeVisible();
    await expect(page.getByText('Connect with WhatsApp Business')).toHaveCount(0);
    expect(await page.evaluate(() => window.chatwootConfig.whatsappAppId)).toBeFalsy();

    for (const api of [admin, agent]) expect((await api.post('/whatsapp/authorization', viaMeta)).status).toBe(401);
    expect(await whatsapp.requests()).toEqual([]);
  });

  test('Account the operator named', async ({ page }) => {
    // The second helpdesk process of the stack names every account (dev/docker-compose.e2e.yaml).
    await signIn(page, users.admin);
    const [session] = await page.context().cookies();
    await page.context().addCookies([{ name: session.name, value: session.value, url: unprovisionedUrl() }]);
    await page.route('https://connect.facebook.net/**', route => route.fulfill({ contentType: 'application/javascript', body: 'window.FB = { init() {}, login() {} };' }));
    await page.goto(`${unprovisionedUrl()}/app/accounts/${account}/settings/inboxes/new/whatsapp?provider=whatsapp`);
    await expect(page.getByRole('button', { name: 'Connect with WhatsApp Business' })).toBeVisible({ timeout: 45_000 });

    // The setup by hand stays, and an agent may use neither.
    await page.getByRole('link', { name: 'manual setup flow' }).click();
    await expect(page.getByRole('heading', { name: 'Connect WhatsApp manually' })).toBeVisible();
    for (const way of ['authorization', 'manual/connect']) {
      expect((await person.post(`${unprovisionedUrl()}/api/v1/accounts/${account}/whatsapp/${way}`, viaMeta)).status).toBe(401);
    }
  });
});

// --- Campaigns over WhatsApp are closed unless the operator opens them --------

test.describe('Campaigns over WhatsApp are closed unless the operator opens them', () => {
  const pages = (path, host = '') => `${host}/app/accounts/${account}/campaigns/${path}`;
  // Where the links of the menu to campaigns lead.
  const inTheMenu = page =>
    withWorkspaceTools(page, menu => menu.locator('a[href*="/campaigns/"]').evaluateAll(all => all.map(link => link.getAttribute('href').split('/campaigns/')[1])));
  const autumn = shop => ({
    campaign: { title: 'Autumn', message: 'Hello', inbox_id: shop.inbox, scheduled_at: new Date(Date.now() + 86_400_000).toISOString(), audience: [], template_params: { name: 'order_shipped', language: 'en_US' } },
  });

  test('Account without campaigns over WhatsApp', async ({ page }) => {
    const shop = await connect('No campaigns');
    await signIn(page, users.admin);
    for (const path of ['whatsapp', 'whatsapp/new', 'whatsapp/1', 'whatsapp/1/analytics']) {
      await page.goto(pages(path));
      await expect(page).toHaveURL(new RegExp(`${pages('live_chat')}$`), { timeout: 45_000 });
    }
    expect(await inTheMenu(page)).toEqual(['live_chat', 'sms']);

    const refused = await admin.post('/campaigns', autumn(shop));
    expect(refused).toMatchObject({ status: 422, body: { message: expect.stringContaining('Campaigns over WhatsApp are not available in this account.') } });
    expect((await admin.get('/campaigns')).body).toEqual([]);
  });

  test('Account with campaigns over WhatsApp', async ({ page }) => {
    // The second helpdesk process of the stack names every account (dev/docker-compose.e2e.yaml).
    const shop = await connect('With campaigns');
    const there = `${unprovisionedUrl()}/api/v1/accounts/${account}/campaigns`;
    const made = await main.post(there, autumn(shop));
    expect(made, JSON.stringify(made.body)).toMatchObject({ status: 200, body: { title: 'Autumn' } });

    await signIn(page, users.admin);
    const [session] = await page.context().cookies();
    await page.context().addCookies([{ name: session.name, value: session.value, url: unprovisionedUrl() }]);
    await page.goto(pages('live_chat', unprovisionedUrl()));
    expect(await inTheMenu(page)).toEqual(['live_chat', 'sms', 'whatsapp']);
    await withWorkspaceTools(page, async menu => {
      await menu.locator('a[href$="/campaigns/whatsapp"]').click();
      await expect(page).toHaveURL(pages('whatsapp', unprovisionedUrl()));
    });
    await expect(page.getByText('Autumn', { exact: true })).toBeVisible({ timeout: 45_000 });

    expect((await main.delete(`${there}/${made.body.id}`)).status).toBe(200);
    expect((await admin.get('/campaigns')).body).toEqual([]);
  });
});

// --- What a customer sends is not lost ---------------------------------------

test.describe('What a customer sends is not lost', () => {
  test('Several messages in one event', async () => {
    const shop = await connect('Several');
    const [maya, noah] = [customer('Maya'), customer('Noah')];
    const messages = [text(maya, 'One'), text(noah, 'From somebody else'), text(maya, 'Two'), text(maya, 'Three')];
    const event = { from: [maya, noah], messages };

    expect(await deliver(shop, event)).toBe(200);
    expect(await deliver(shop, event)).toBe(200);

    const said = async () => {
      const all = await conversationsOf(shop);
      const each = await Promise.all(all.map(async one => [one.meta.sender.name, (await messagesOf(admin, one.id)).filter(it => it.message_type === INCOMING).map(it => it.content)]));
      return Object.fromEntries(each);
    };
    await eventually(said, all => all.Maya?.length === 3 && all.Noah?.length === 1, { timeout: 45_000 });
    await new Promise(resolve => setTimeout(resolve, 5_000));
    expect(await said()).toEqual({ Maya: ['One', 'Two', 'Three'], Noah: ['From somebody else'] });
    expect(await conversationsOf(shop)).toHaveLength(2);
  });

  test('Photo that cannot be loaded', async ({ page }, info) => {
    const shop = await connect('Photo');
    const maya = customer('Maya');
    const photo = async (bytes, caption) => message(maya, 'image', { ...(await whatsapp.file(bytes)), caption });
    const id = await writes(maya, shop, 'Two photos are coming');

    expect(await deliver(shop, { from: [maya], messages: [await photo(pngBytes('box-front'), 'The front'), await photo(null, 'The side')] })).toBe(200);
    const incoming = async () => (await messagesOf(admin, id)).filter(one => one.message_type === INCOMING);
    const all = await eventually(incoming, list => list.length === 3 && list[2].content?.includes('The side'), { timeout: 45_000 });

    expect(all[1]).toMatchObject({ content: 'The front', attachments: [{ file_type: 'image' }] });
    expect(all[2].attachments || []).toEqual([]);
    expect(all[2].content).toBe('The side\n\n[The customer sent a photo or file that could not be loaded. Ask them to send it again.]');
    await openConversation(page, id);
    await expect(bubble(page, all[1]).locator('img').first()).toBeVisible();
    await expect(bubble(page, all[2])).toContainText('could not be loaded. Ask them to send it again.');
    await page.screenshot({ path: info.outputPath('whatsapp-photos.png') });
  });

  test('Message the helpdesk cannot show', async ({ page }, info) => {
    const shop = await connect('Unusual');
    const maya = customer('Maya');
    const id = await writes(maya, shop, 'I choose from your catalogue');
    const order = { catalog_id: '1', text: 'Please gift-wrap it', product_items: [{ product_retailer_id: 'LAMP-GREEN', quantity: 2, item_price: 40, currency: 'EUR' }] };
    const unsupported = { ...message(maya, 'unsupported'), errors: [{ code: 131051, title: 'Message type unknown' }] };

    expect(await deliver(shop, { from: [maya], messages: [message(maya, 'order', order), unsupported] })).toBe(200);
    const incoming = async () => (await messagesOf(admin, id)).filter(one => one.message_type === INCOMING);
    const all = await eventually(incoming, list => list.length === 3 && list.every(one => one.content), { timeout: 45_000 });

    expect(all.map(one => one.content).slice(1)).toEqual([
      'Order from the WhatsApp catalogue:\nLAMP-GREEN × 2\nNote: Please gift-wrap it',
      '[The customer sent a message that cannot be shown here. Ask them to send it in another way.]',
    ]);
    await openConversation(page, id);
    await expect(bubble(page, all[1])).toContainText('LAMP-GREEN × 2');
    await expect(bubble(page, all[2])).toContainText('cannot be shown here');
    await page.screenshot({ path: info.outputPath('whatsapp-order.png') });
  });
});

// --- A message that did not arrive says so -----------------------------------

test.describe('A message that did not arrive says so', () => {
  test('No answer from WhatsApp', async ({ page }, info) => {
    const shop = await connect('Silent');
    const id = await writes(customer('Maya'), shop, 'Can I return it?');
    await whatsapp.answers(shop.id, 'messages', 'silence');

    await openConversation(page, id);
    await replyOnScreen(page, 'Yes, within 30 days.');
    const failed = await settled(id, 'Yes, within 30 days.');

    expect(failed.status).toBe('failed');
    expect(reasonOf(failed)).toBe('No answer from WhatsApp. Check whether the message arrived before sending it again.');
    await expect(bubble(page, failed)).toContainText('Failed to send');
    await bubble(page, failed).locator('.i-lucide-alert-triangle').hover();
    await page.screenshot({ path: info.outputPath('whatsapp-no-answer.png'), animations: 'disabled' });
    // WhatsApp may have taken it, so it is not sent again by itself.
    await new Promise(resolve => setTimeout(resolve, 30_000));
    expect((await whatsapp.sent(shop)).map(call => call.outcome)).toEqual(['silence']);

    // A page of something between the helpdesk and Meta is not an answer of Meta's.
    await whatsapp.answers(shop.id, 'messages', 'gateway');
    await agent.post(`/conversations/${id}/messages`, { content: 'Are you there?' });
    expect(reasonOf(await settled(id, 'Are you there?'))).toBe('WhatsApp did not accept the message (HTTP 502)');
  });

  test('Failure reported later', async ({ page }) => {
    const shop = await connect('Later');
    const maya = customer('Maya');
    const id = await writes(maya, shop, 'Where do you ship to?');
    await agent.post(`/conversations/${id}/messages`, { content: 'To all of Europe.' });
    const { source_id: sent } = await settled(id, 'To all of Europe.');

    expect(await deliver(shop, { statuses: [status(sent, maya, 'failed', { code: 131026, title: 'Message undeliverable' }), status(sent, maya, 'sent')] })).toBe(200);
    await eventually(async () => (await sentMessages(id))[0].status, value => value === 'failed', { timeout: 45_000 });
    await new Promise(resolve => setTimeout(resolve, 3_000));
    const [failed] = await sentMessages(id);
    expect(failed.status).toBe('failed');
    expect(reasonOf(failed)).toContain('Message undeliverable');
    await openConversation(page, id);
    await expect(bubble(page, failed)).toContainText('Failed to send');
  });
});

// --- Templates are managed here ----------------------------------------------

test.describe('Templates are managed here', () => {
  test('New template', async ({ page }, info) => {
    const shop = await connect('Template');
    const id = await writes(customer('Maya'), shop, 'Tell me when the lamp is back');
    await signIn(page, users.admin);
    await openTemplates(page);
    await page.getByTestId('whatsapp-create-template').click();
    const form = page.getByTestId('whatsapp-template-form');
    await form.getByTestId('whatsapp-template-inbox').selectOption({ label: shop.name });
    await form.getByTestId('whatsapp-template-name').fill('Back in stock');
    await expect(form.getByTestId('whatsapp-template-name')).toHaveValue('back_in_stock');
    await form.getByTestId('whatsapp-template-body').fill('{{1}}, the {{2}} is back in our shop.');
    await form.getByTestId('whatsapp-template-submit').click();
    await expect(form.getByRole('alert').first()).toContainText('The text cannot begin or end with a variable');
    await form.getByTestId('whatsapp-template-body').fill('Hi {{1}}, the {{2}} is back in our shop.');
    await form.getByTestId('whatsapp-template-sample-1').fill('Maya');
    await form.getByTestId('whatsapp-template-sample-2').fill('green lamp');
    await looks(page, info, 'whatsapp-template-form', form.getByTestId('whatsapp-template-sample-2'));
    await form.getByTestId('whatsapp-template-submit').click();
    await expect(form).toBeHidden({ timeout: 45_000 });
    await expect(templateRow(page, shop, 'back_in_stock')).toContainText(/pending/i);

    // Meta has it as it was written, and it cannot be sent before Meta approves it.
    expect(await whatsapp.templates(shop)).toMatchObject([
      { name: 'back_in_stock', language: 'en', category: 'UTILITY', status: 'PENDING', components: [{ type: 'BODY', text: 'Hi {{1}}, the {{2}} is back in our shop.', example: { body_text: [['Maya', 'green lamp']] } }] },
    ]);
    const params = { name: 'back_in_stock', language: 'en', category: 'UTILITY', processed_params: { body: { 1: 'Maya', 2: 'green lamp' } } };
    await agent.post(`/conversations/${id}/messages`, { content: 'Too early', template_params: params });
    expect(reasonOf(await settled(id, 'Too early'))).toContain('status: PENDING');
    expect(await whatsapp.sent(shop)).toEqual([]);

    await whatsapp.review(shop, 'back_in_stock', 'APPROVED');
    await page.getByTestId('whatsapp-refresh-templates').click();
    await expect(templateRow(page, shop, 'back_in_stock')).not.toContainText(/pending/i, { timeout: 45_000 });
    expect((await templatesOf(shop)).map(one => one.status)).toEqual(['APPROVED']);
    await openConversation(page, id);
    await templateButton(page).click();
    await picker(page).getByRole('button', { name: /back_in_stock/ }).click();
    await picker(page).getByPlaceholder('Enter 1 value').fill('Maya');
    await picker(page).getByPlaceholder('Enter 2 value').fill('green lamp');
    await picker(page).getByRole('button', { name: 'Send Message' }).click();
    await eventually(() => whatsapp.sent(shop), calls => calls.length === 1 && calls[0].outcome === 'answered', { timeout: 45_000 });

    // The same name in the same language, and a member without the rights.
    const again = { inbox_id: shop.inbox, name: 'back_in_stock', language: 'en', category: 'UTILITY', body: 'It is back.', samples: [] };
    expect(await admin.post(TEMPLATES, again)).toMatchObject({ status: 409, body: { error: 'duplicate_name' } });
    expect(await agent.post(TEMPLATES, { ...again, name: 'by_an_agent' })).toMatchObject({ status: 403, body: { error: 'forbidden' } });
    expect(await whatsapp.templates(shop)).toHaveLength(1);
  });

  test('Rejected template', async ({ page }, info) => {
    const shop = await connect('Rejected');
    const body = 'Our spring sale has begun.';
    await whatsapp.setTemplates(shop, [
      { name: 'spring_sale', status: 'REJECTED', rejected_reason: 'INCORRECT_CATEGORY', components: [{ type: 'BODY', text: body }] },
      { name: 'order_ready', components: [{ type: 'BODY', text: 'Your order is ready.' }] },
    ]);
    expect((await refreshTemplates(shop)).status).toBe(200);
    await signIn(page, users.admin);
    await openTemplates(page);
    const row = templateRow(page, shop, 'spring_sale');
    await expect(row.getByTestId('whatsapp-rejection')).toContainText('Meta rejected this template: the category does not fit the text.');
    await expect(page.getByTestId('whatsapp-template-count')).toHaveText(/^\d+ templates$/);
    await looks(page, info, 'whatsapp-templates', row);

    await row.getByTestId('whatsapp-delete-template').click();
    const question = page.getByRole('dialog').filter({ has: page.getByTestId('whatsapp-delete-dialog') });
    await expect(question).toContainText('blocked for 30 days');
    await page.screenshot({ path: info.outputPath('whatsapp-template-delete.png') });
    await question.getByRole('button', { name: 'Cancel' }).click();
    expect(await whatsapp.templates(shop)).toHaveLength(2);
    await row.getByTestId('whatsapp-delete-template').click();
    await question.getByRole('button', { name: 'Delete', exact: true }).click();
    await expect(row).toHaveCount(0, { timeout: 45_000 });
    await expect(templateRow(page, shop, 'order_ready')).toBeVisible();
    expect((await whatsapp.templates(shop)).map(one => one.name)).toEqual(['order_ready']);
    expect((await templatesOf(shop)).map(one => one.name)).toEqual(['order_ready']);
  });

  test('Meta does not give the list', async ({ page }) => {
    const shop = await connect('Unanswered');
    await whatsapp.setTemplates(shop, [ORDER_SHIPPED]);
    expect((await refreshTemplates(shop)).status).toBe(200);
    await whatsapp.answers(shop.business, 'message_templates', 'outage');
    await signIn(page, users.admin);
    await openTemplates(page);
    await expect(templateRow(page, shop, 'order_shipped')).toBeVisible();

    await page.getByTestId('whatsapp-refresh-templates').click();
    await expect(page.getByText(`${shop.name}: Meta did not answer. The list stays as it was.`)).toBeVisible();
    await expect(templateRow(page, shop, 'order_shipped')).toBeVisible();
    expect((await templatesOf(shop)).map(one => [one.name, one.status])).toEqual([['order_shipped', 'APPROVED']]);
    await whatsapp.answers(shop.business, 'message_templates', null);
  });

  test('Value that was left out', async () => {
    const shop = await connect('Empty');
    await whatsapp.setTemplates(shop, [ORDER_SHIPPED]);
    expect((await refreshTemplates(shop)).status).toBe(200);
    const id = await writes(customer('Maya'), shop, 'Is it on its way?');

    const params = { name: 'order_shipped', language: 'en', category: 'UTILITY', processed_params: { body: { 1: 'Maya', 2: '' } } };
    await agent.post(`/conversations/${id}/messages`, { content: 'Half of it', template_params: params });
    const failed = await settled(id, 'Half of it');
    expect(failed.status).toBe('failed');
    expect(reasonOf(failed)).toBe('The template order_shipped needs a value for {{2}} in the text, so nothing was sent. Choose the template again and fill in every value.');
    expect(await whatsapp.sent(shop)).toEqual([]);
  });
});

// --- The settings say whether a number can send -------------------------------

test.describe('The settings say whether a number can send', () => {
  test('Restricted business account', async ({ page }, info) => {
    const shop = await connect('Restricted', {
      facts: {
        health_status: {
          can_send_message: 'BLOCKED',
          entities: [
            { entity_type: 'PHONE_NUMBER', id: '1', can_send_message: 'AVAILABLE' },
            { entity_type: 'WABA', id: '2', can_send_message: 'BLOCKED', errors: [{ error_code: 141006, error_description: 'There is an error with your payment method.', possible_solution: 'Please add a new payment method to the account.' }] },
          ],
        },
      },
    });
    await signIn(page, users.admin);
    await openSettings(page, shop, 'whatsapp-health');
    const notice = page.getByTestId('whatsapp-health');
    await expect(notice).toHaveAttribute('data-sending', 'BLOCKED', { timeout: 45_000 });
    await expect(notice).toContainText('This number cannot send messages.');
    await expect(notice.getByTestId('whatsapp-health-reason')).toHaveText(/WhatsApp Business account: There is an error with your payment method\.\s*\(code 141006\)\s*What to do: Please add a new payment method to the account\./);
    await expect(notice.getByRole('link', { name: 'Open WhatsApp Manager' })).toHaveAttribute('href', new RegExp(`asset_id=${shop.business}`));
    await looks(page, info, 'whatsapp-health');

    // When Meta does not say, nothing is claimed.
    await whatsapp.answers(shop.id, 'health_status', 'outage');
    await page.reload();
    await expect(page.getByText('CONNECTED', { exact: false }).or(page.getByText('Connected', { exact: true })).first()).toBeVisible({ timeout: 45_000 });
    await expect(notice).toHaveCount(0);
  });
});

// --- An administrator can give a number to the AI agent ------------------------

test.describe('An administrator can give a number to the AI agent', () => {
  test('Customer answered by the AI agent', async ({ page }, info) => {
    const shop = await connect('Assistant');
    const maya = customer('Maya');
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${account}/settings/ai-agent`);
    const settings = page.getByTestId('inclamo-ai-page');
    await settings.waitFor({ timeout: 45_000 });
    try {
      await settings.getByTestId('inclamo-ai-code').fill(await standIn.pairingCode());
      await settings.getByTestId(`inclamo-ai-inbox-${shop.inbox}`).locator('input').check();
      await settings.getByTestId('inclamo-ai-connect').click();
      await expect(settings.getByTestId(`inclamo-ai-connected-${shop.inbox}`)).toHaveText(shop.name, { timeout: 45_000 });
      await page.screenshot({ path: info.outputPath('whatsapp-ai-agent.png') });

      const question = 'Do you have the lamp in green?';
      const id = await writes(maya, shop, question);
      await eventually(() => whatsapp.sent(shop), calls => calls.length > 0, { timeout: 45_000 });
      const [answer] = await sentMessages(id);
      expect(fromAgent(answer)).toBe(true);

      // What the agent reads of the conversation names the channel.
      expect(await standIn.read(id, undefined, account)).toMatchObject({
        status: 200,
        body: { channel: 'whatsapp', status: 'pending', messages: [{ role: 'shopper', text: question }, { role: 'agent', text: answer.content }] },
      });
      // Nothing more is sent, and nobody took the conversation from the agent.
      await new Promise(resolve => setTimeout(resolve, 5_000));
      expect((await whatsapp.sent(shop)).map(call => [call.outcome, call.body.to, call.body.text.body])).toEqual([['answered', maya.phone, answer.content]]);
      expect(await settled(id, answer.content)).toMatchObject({ status: 'sent' });
      expect(await statusOf(id)).toBe('pending');
    } finally {
      await admin.delete('/inclamo/ai/connection');
    }
  });

  test('Number of an account where people answer', async ({ page }) => {
    // The second helpdesk process of the stack names no account (dev/docker-compose.e2e.yaml).
    const shop = await connect('People only');
    const other = (await admin.post('/inboxes', { name: `Other ${Date.now()}`, channel: { type: 'api' } })).body;
    const there = `${unprovisionedUrl()}/api/v1/accounts/${account}/inclamo/ai/connection`;
    try {
      await signIn(page, users.admin);
      const [session] = await page.context().cookies();
      await page.context().addCookies([{ name: session.name, value: session.value, url: unprovisionedUrl() }]);
      await page.goto(`${unprovisionedUrl()}/app/accounts/${account}/settings/ai-agent`);
      const settings = page.getByTestId('inclamo-ai-page');
      await expect(settings.getByTestId(`inclamo-ai-inbox-${other.id}`)).toBeVisible({ timeout: 45_000 });
      await expect(settings.getByTestId(`inclamo-ai-inbox-${shop.inbox}`)).toHaveCount(0);

      const refused = await main.post(there, { connection_code: await standIn.pairingCode(), inbox_ids: [other.id, shop.inbox] });
      expect(refused).toMatchObject({ status: 422, body: { error: 'invalid_inbox' } });
      expect((await main.get(there)).body).toMatchObject({ connected: false });
    } finally {
      await admin.delete(`/inboxes/${other.id}`);
    }
  });
});

// --- The team learns when the AI agent did not get through ---------------------

test.describe('The team learns when the AI agent did not get through', () => {
  test('Refused message of the AI agent', async () => {
    const shop = await connect('Agent');
    const live = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [shop.inbox] });
    expect(live.status, JSON.stringify(live.body)).toBe(201);
    try {
      const { id: connection } = await standIn.connection(account);
      // It answers a customer while WhatsApp takes its messages.
      const noah = await writes(customer('Noah'), shop, 'Hello there');
      await eventually(() => whatsapp.sent(shop), calls => calls.length === 1, { timeout: 45_000 });
      expect(await statusOf(noah)).toBe('pending');

      await whatsapp.answers(shop.id, 'messages', 'locked');
      const maya = await writes(customer('Maya'), shop, 'Hello, anybody?');
      await eventually(() => statusOf(maya), value => value === 'open', { timeout: 45_000 });
      const [failed] = await sentMessages(maya);
      expect(failed).toMatchObject({ status: 'failed' });
      expect(reasonOf(failed)).toContain('Business Account locked');
      // The agent is told once, and stops.
      await new Promise(resolve => setTimeout(resolve, 5_000));
      const told = entry => entry.connection_id === connection && entry.event === 'conversation_status_changed';
      expect(await standIn.deliveries(maya, told)).toHaveLength(1);
      expect(await sentMessages(maya)).toHaveLength(1);
      expect(await statusOf(noah)).toBe('pending');
    } finally {
      await admin.delete('/inclamo/ai/connection');
    }
  });
});
