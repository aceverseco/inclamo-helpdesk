// Scenarios of behavior contract `external-channels`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// What holds for every inbox of another platform is shown on TikTok Shop, with
// the stand-in TikTok Shop of e2e/stand-in-tiktok (its own rules are in
// tiktok-shop-channel.spec.mjs). The account is that of an invented store the
// stand-in store app provisions in this run, so no account or AI connection of
// the other files is touched; the AI agent is the stand-in agent of
// e2e/stand-in-agent.
//
// The tests share one connected shop. Each has a buyer of its own, so each can
// also run alone.
import { test, expect } from '@playwright/test';
import { storeApp, setPassword, personApi, signInWith } from '../lib/app.mjs';
import { eventually } from '../lib/helpdesk.mjs';
import { standIn, messagesOf, fromAgent } from '../lib/agent.mjs';
import { tiktok, tiktokId } from '../lib/tiktok.mjs';

const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';
const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// Unique per worker as well: a worker started again after a failure makes a store of its own.
const once = Date.now().toString(36);
const store = `e2e-${run}-external-${once}.myshopify.com`;
const admin = { email: `e2e-${run}-external-${once}@example.test`, name: 'E2E External' };
const PASSWORD = 'Own-external-Passw0rd!';
// Marks the texts of this run; no long run of digits, which the agent would read as an order id.
const tag = name => `${name} ${once}`;
const OUTGOING = 1;
const REFUSAL = { code: 45101006, message: 'The message may contain sensitive content.' };
const REASON = /^TikTok Shop refused the reply \(.*45101006: The message may contain sensitive content\./;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

let made;
let withStoreApp = true;
let withTiktok = true;

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async () => {
  withStoreApp = await storeApp.status(store).then(() => true, () => false);
  const status = await tiktok.status().catch(() => null);
  withTiktok = status !== null;
  // A stack with the stand-in TikTok Shop but without the app's secret is set up wrong: said, not skipped.
  if (status) expect(status.configured, 'the stand-in TikTok Shop holds the stack\'s app key and secret').toBe(true);
});

test.beforeEach(async () => {
  test.skip(!withStoreApp, 'this stack has no store app, and the account of this file is made through it');
  test.skip(!withTiktok, 'this stack has no stand-in TikTok Shop');
  await standIn.failWith(null);
  await tiktok.sending({ echo: 'after', refuse: null });
});

test.afterAll(async () => {
  await tiktok.sending({ echo: 'after', refuse: null }).catch(() => {});
});

// --- helpers of this file ---------------------------------------------------

// The store: its administrator, its AI agent, and a TikTok Shop connected
// through the callback with the cookie Connect set.
async function shopOfThisFile() {
  if (made) return made;
  const answer = await storeApp.provision(store, { shop: { name: `External store ${run}` }, admin });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, PASSWORD)).toBe(200);
  const accountId = answer.body.account_id;
  const api = await personApi(admin.email, PASSWORD);
  const account = api.within(accountId);
  expect((await account.patch('/onboarding', { onboarding_step: 'account_details' })).status).toBe(200);
  const chat = await storeApp.storefrontChat(store);
  expect(chat.status).toBe(200);
  const agent = await account.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [chat.body.inbox_id] });
  expect(agent.status, JSON.stringify(agent.body)).toBe(201);

  const shopId = tiktokId('73');
  await tiktok.shop(shopId, `E2E External ${run}`);
  const session = await signInWith(admin.email, PASSWORD);
  const started = await fetch(`${helpdeskUrl()}/api/v1/accounts/${accountId}/inclamo/tiktok_shop/connections/connect`, {
    method: 'POST',
    headers: { ...session.headers, 'Content-Type': 'application/json' },
  });
  expect(started.status).toBe(200);
  const cookie = started.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const asked = new URL((await started.json()).authorize_url);
  const { location } = await tiktok.authorize({ service_id: asked.searchParams.get('service_id'), state: asked.searchParams.get('state'), shop_ids: [shopId] });
  expect((await fetch(location, { headers: { cookie }, redirect: 'manual' })).status).toBe(302);
  const { connections } = (await account.get('/inclamo/tiktok_shop/connections')).body;
  const connection = connections.find(entry => entry.shop_id === shopId);
  expect(connection?.status).toBe('connected');
  made = { accountId, account, shopId, inboxId: connection.inbox_id, chatInboxId: chat.body.inbox_id };
  return made;
}

const conversationOf = async (shop, id) => (await shop.account.get(`/conversations/${id}`)).body;
const statusOf = async (shop, id) => (await conversationOf(shop, id)).status;
const messageOf = async (shop, id, accept) => (await messagesOf(shop.account, id)).find(accept);
const attributes = (shop, id, values) => shop.account.post(`/conversations/${id}/custom_attributes`, { custom_attributes: values });
const taken = async conversation => (await tiktok.sent(conversation.id)).filter(entry => entry.outcome === 'sent');
const textsOf = list => list.filter(entry => entry.type === 'TEXT').map(entry => entry.content?.content);

// A buyer of the shop writes for the first time: the TikTok conversation and
// the helpdesk's conversation it became.
async function buyerStarts(shop, text) {
  const buyer = { user_id: tiktokId('75'), nickname: 'E2E buyer' };
  const conversation = await tiktok.conversation(shop.shopId, buyer);
  expect((await tiktok.buyerWrites(conversation.id, text)).status).toBe(200);
  const list = await eventually(
    async () => (await shop.account.get(`/conversations?inbox_id=${shop.inboxId}&status=all&assignee_type=all`)).body?.data?.payload || [],
    found => found.some(entry => entry.additional_attributes?.tiktok_conversation_id === conversation.id),
    { timeout: 45_000 }
  );
  return { conversation, buyer, id: list.find(entry => entry.additional_attributes?.tiktok_conversation_id === conversation.id).id };
}

// A buyer the AI agent has answered, so that nothing of the agent's is on its way.
async function answeredBuyer(shop, text) {
  const started = await buyerStarts(shop, text);
  await eventually(() => taken(started.conversation), list => list.some(entry => entry.sender_role === 'ROBOT' && entry.type === 'TEXT'), { timeout: 60_000 });
  await eventually(() => messagesOf(shop.account, started.id), list => list.some(message => fromAgent(message) && Boolean(message.source_id)));
  return started;
}

// The AI agent was told that the conversation is the team's. Conversations are
// numbered from 1 in every account and the agent's log is one for all, so only
// what came through this account's connection counts.
async function handOvers(shop, id) {
  const { id: connection } = await standIn.connection(shop.accountId);
  expect(connection).toBeTruthy();
  const told = entry => entry.connection_id === connection && entry.event === 'conversation_status_changed' && entry.conversation_status === 'open';
  return standIn.deliveries(id, told);
}

// --- An external channel is recognised by its connection ---------------------

test.describe('An external channel is recognised by its connection', () => {
  test('An attribute written by hand makes no external channel', async () => {
    const shop = await shopOfThisFile();
    const inbox = (await shop.account.post('/inboxes', { name: `Plain API ${tag('plain')}`, channel: { type: 'api', webhook_url: '' } })).body;
    const contact = (await shop.account.post('/contacts', { inbox_id: inbox.id, name: 'Maya Example' })).body.payload;
    const { id } = (await shop.account.post('/conversations', { source_id: contact.contact_inbox.source_id, inbox_id: inbox.id, contact_id: contact.contact.id })).body;
    const chosen = await shop.account.patch('/inclamo/ai/connection', { inbox_ids: [shop.chatInboxId, shop.inboxId, inbox.id] });
    expect(chosen.status, JSON.stringify(chosen.body)).toBe(200);
    const panel = async () => (await shop.account.get(`/inclamo/shopify/conversations/${id}/panel`)).body.state;
    const lookup = async () => (await shop.account.get(`/inclamo/shopify/conversations/${id}/lookup?number=1001`)).status;
    const before = { panel: await panel(), lookup: await lookup() };

    expect((await attributes(shop, id, { inclamo_channel: 'tiktok_shop' })).status).toBe(200);
    expect((await conversationOf(shop, id)).custom_attributes.inclamo_channel).toBe('tiktok_shop');

    // The reply takes Chatwoot's way: it is not refused for want of a TikTok conversation.
    const posted = await shop.account.post(`/conversations/${id}/messages`, { content: `Hello from the team ${tag('plain')}` });
    expect(posted.status).toBe(200);
    await sleep(5_000);
    const shown = await messageOf(shop, id, message => message.id === posted.body.id);
    expect(shown.status).toBe('sent');
    expect(shown.content_attributes?.external_error).toBeFalsy();
    // The agent is told the conversation's own channel, and the store's section stays the store's.
    const read = await standIn.read(id, undefined, shop.accountId);
    expect(read.status).toBe(200);
    expect(read.body.channel).toBeNull();
    expect({ panel: await panel(), lookup: await lookup() }).toEqual(before);
    expect(before.panel).not.toBe('tiktok_shop');
    expect(before.lookup).not.toBe(409);
  });

  test('The attribute removed from a real one', async () => {
    const shop = await shopOfThisFile();
    const { conversation, id } = await answeredBuyer(shop, `Hello, is the lamp in stock? ${tag('removed')}`);
    expect((await conversationOf(shop, id)).custom_attributes.inclamo_channel).toBe('tiktok_shop');

    expect((await attributes(shop, id, {})).status).toBe(200);
    expect((await conversationOf(shop, id)).custom_attributes.inclamo_channel).toBeUndefined();

    const words = `Yes, ten are left ${tag('removed')}.`;
    expect((await shop.account.post(`/conversations/${id}/messages`, { content: words })).status).toBe(200);
    await eventually(() => taken(conversation), list => textsOf(list).includes(words), { timeout: 45_000 });
  });
});

// --- The AI agent's reply that did not leave ----------------------------------

test.describe("The AI agent's reply that did not leave gives the conversation to the team", () => {
  test("The platform refuses the AI agent's reply", async () => {
    const shop = await shopOfThisFile();
    await tiktok.sending({ refuse: { ...REFUSAL, count: 1 } });
    const { id } = await buyerStarts(shop, `Hello, does the lamp fold? ${tag('refused')}`);

    await eventually(() => statusOf(shop, id), status => status === 'open', { timeout: 60_000 });

    const failed = await messageOf(shop, id, message => message.message_type === OUTGOING && fromAgent(message));
    expect(failed.status).toBe('failed');
    expect(failed.content_attributes.external_error).toMatch(REASON);
    await eventually(() => handOvers(shop, id), list => list.length === 1);
  });

  test('Two messages of one answer are refused', async () => {
    const shop = await shopOfThisFile();
    const { id } = await answeredBuyer(shop, `Hello, which bulb fits? ${tag('twice')}`);
    expect(await statusOf(shop, id)).toBe('pending');
    await tiktok.sending({ refuse: { ...REFUSAL, count: 2 } });

    const parts = [`The first part ${tag('twice')}`, `The second part ${tag('twice')}`];
    const posted = await Promise.all(parts.map(content => standIn.reply(id, { content, accountId: shop.accountId })));
    expect(posted.map(answer => answer.status)).toEqual([200, 200]);

    const both = await eventually(
      async () => (await messagesOf(shop.account, id)).filter(message => parts.includes(message.content)),
      list => list.length === 2 && list.every(message => message.status === 'failed'),
      { timeout: 60_000 }
    );
    both.forEach(message => expect(message.content_attributes.external_error).toMatch(REASON));
    await eventually(() => statusOf(shop, id), status => status === 'open');
    // Time for a second hand-over, if there were one.
    await sleep(5_000);
    expect(await handOvers(shop, id)).toHaveLength(1);
  });

  test("A teammate's reply is refused", async () => {
    const shop = await shopOfThisFile();
    const { id } = await answeredBuyer(shop, `Hello, is there a warranty? ${tag('team')}`);
    const me = (await shop.account.get('/agents')).body.find(person => person.email === admin.email);
    expect((await shop.account.post(`/conversations/${id}/assignments`, { assignee_id: me.id })).status).toBe(200);
    await eventually(() => statusOf(shop, id), status => status === 'open');
    await tiktok.sending({ refuse: { ...REFUSAL, count: 1 } });

    const posted = await shop.account.post(`/conversations/${id}/messages`, { content: `Two years ${tag('team')}.` });
    const failed = await eventually(() => messageOf(shop, id, message => message.id === posted.body.id), message => message?.status === 'failed', { timeout: 45_000 });

    expect(failed.content_attributes.external_error).toMatch(REASON);
    await sleep(3_000);
    const after = await conversationOf(shop, id);
    expect(after.status).toBe('open');
    expect(after.meta.assignee?.id).toBe(me.id);
  });
});

// --- The store's customers and orders do not apply ----------------------------

test.describe("The store's customers and orders do not apply", () => {
  test('Choosing a store customer is refused', async () => {
    const shop = await shopOfThisFile();
    const { id } = await buyerStarts(shop, `Hello, where are you based? ${tag('customer')}`);

    const refused = await shop.account.post(`/inclamo/shopify/conversations/${id}/customer`, { customer_id: 'gid://shopify/Customer/1' });

    expect(refused.status).toBe(409);
    expect(refused.body).toEqual({ error: 'tiktok_shop_conversation' });
    const { meta } = await conversationOf(shop, id);
    const contact = (await shop.account.get(`/contacts/${meta.sender.id}`)).body.payload;
    expect(contact.custom_attributes).not.toHaveProperty('inclamo_shopify_customer_id');
  });

  test('The AI agent asks for an order action', async () => {
    const shop = await shopOfThisFile();
    const { id } = await answeredBuyer(shop, `Hello, how heavy is the lamp? ${tag('order')}`);

    const orders = await standIn.orderTool(id, 'context', undefined, undefined, shop.accountId);
    expect(orders.status).toBe(409);
    expect(orders.body).toMatchObject({ error: 'tiktok_shop_conversation' });
    const proposal = await standIn.orderTool(
      id,
      'propose',
      { request_id: `external-${once}`, action_name: 'cancel', order_id: 'gid://shopify/Order/1' },
      undefined,
      shop.accountId
    );
    expect(proposal.status).toBe(409);
    expect(proposal.body).toMatchObject({ error: 'tiktok_shop_conversation' });
  });
});

// --- The public inbox API stays shut -------------------------------------------

test.describe('The public inbox API stays shut', () => {
  test("A stranger asks for a buyer's conversations", async () => {
    const shop = await shopOfThisFile();
    const { buyer } = await buyerStarts(shop, `Hello, my address is a secret ${tag('stranger')}`);
    const { inbox_identifier: identifier } = (await shop.account.get(`/inboxes/${shop.inboxId}`)).body;
    expect(identifier).toBeTruthy();
    const ask = async name => {
      const response = await fetch(`${helpdeskUrl()}/public/api/v1/inboxes/${name}/contacts/${buyer.user_id}/conversations`);
      return { status: response.status, body: await response.text() };
    };

    const real = await ask(identifier);

    expect(real.status).toBe(404);
    expect(real.body).not.toContain(tag('stranger'));
    // Nothing tells the stranger that this inbox exists.
    expect(real).toEqual(await ask('an-inbox-that-does-not-exist'));
  });
});
