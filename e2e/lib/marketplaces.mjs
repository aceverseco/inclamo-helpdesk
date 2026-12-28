// The marketplaces' side of the end-to-end tests: the stand-in of
// e2e/stand-in-marketplaces/server.mjs, which answers the helpdesk's calls with
// the shops and dialogs a test gives it, meets them otherwise when it is told
// to, and tells what the helpdesk asked and sent; and OLX's sign-in page, which
// the browser is sent to and which is answered here, never opened. The parts of
// the stack of e2e/marketplaces that only its tests know: its second account and
// the helpdesk process that offers no platform. And what those tests do in the
// helpdesk: connecting a shop, its row and form on the settings page, its
// conversations, and the stand-in AI agent of e2e/stand-in-agent.
import { randomBytes } from 'node:crypto';
import { expect } from '@playwright/test';
import { photoBytes, standIn } from './agent.mjs';
import { eventually, signIn } from './helpdesk.mjs';

const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://helpdesk:3000';
const standInUrl = () => process.env.E2E_MARKETPLACES_URL || 'http://stand-in-marketplaces:8094';

async function control(method, path, body) {
  const response = await fetch(`${standInUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in marketplaces answered ${response.status} to ${method} ${path}: ${await response.text()}`);
  return response.status === 204 ? null : response.json();
}

// Times of messages, as the stand-in takes them, in whole seconds as Prom has
// them. `ago(3 * DAY)` was before any connection; a shop's messages count as new
// from two minutes before it was connected.
export const DAY = 86_400;
export const later = (time, seconds) => new Date(Math.floor(Date.parse(time) / 1000 + seconds) * 1000).toISOString();
export const ago = seconds => later(new Date().toISOString(), -seconds);

// How often this stack reads a shop, and the longest it waits by itself before
// it tries something again, in seconds (e2e/marketplaces/compose.yaml).
export const pace = {
  poll: Number(process.env.INCLAMO_MARKETPLACE_POLL_SECONDS || 30),
  wait: Number(process.env.INCLAMO_MARKETPLACE_WAIT_SECONDS || 900),
};

// A real photo for the `files` of a message.
export const photo = (name = 'box-front.png') => ({ name, content_type: 'image/png', base64: photoBytes('front').toString('base64') });

const queryOf = wanted => new URLSearchParams(Object.entries(wanted).filter(([, value]) => value !== undefined)).toString();

// One platform of the stand-in. The fields each call takes are described in
// e2e/stand-in-marketplaces/platforms/<key>.mjs, the rules of `next` in server.mjs.
// `listing` tells a call that asks what is new in the whole shop.
export const marketplace = (key, { listing } = {}) => {
  const platform = {
    // A key nobody has yet, invented.
    newKey: () => `e2e-${key}-${randomBytes(16).toString('hex')}`,
    // A shop and a key that opens it: { id, name, key }. `rights` of the key:
    // write (the usual), read, none or revoked. With the `id` of a shop there
    // is, another key of that shop.
    shop: async ({ key: given = platform.newKey(), ...options } = {}) => ({ ...(await control('POST', `${key}/shops`, { key: given, ...options })), key: given }),
    // What every key of the shop may do from now on.
    setRights: (shopId, rights) => control('POST', `${key}/shops`, { id: shopId, rights }),
    // Another field of the shop, { name } or, on Prom, { chat: false }.
    changeShop: (shopId, fields) => control('POST', `${key}/shops`, { id: shopId, ...fields }),
    // A dialog with its messages so far, texts of the buyer or whole messages:
    // { thread, id, room_id, buyer, messages }.
    thread: (shopId, options = {}) => control('POST', `${key}/threads`, { shop: shopId, ...options }),
    // A message in a dialog: { ids }.
    message: (thread, fields) => control('POST', `${key}/messages`, { thread, ...fields }),
    // Several, in any dialogs, at once: no reading comes between them. Each names
    // its `thread`; answers [{ ids }].
    messages: async list => (await control('POST', `${key}/messages`, { messages: list })).messages,
    buyerWrites: (thread, text, fields = {}) => platform.message(thread, { text, ...fields }),
    // The shop answers in the platform's own cabinet.
    shopWrites: (thread, text, fields = {}) => platform.message(thread, { author: 'shop', text, ...fields }),
    correct: (id, text) => control('PATCH', `${key}/messages`, { id, text }),
    // The dialog as it stands on the platform: [{ id, author, type, text, files, written_at, read }].
    dialog: async (thread, wanted = {}) => (await control('GET', `${key}/messages?${queryOf({ thread, ...wanted })}`)).messages,
    // How the next calls are met; without a rule, as usual again, and what is
    // held is let go.
    next: (...rules) => control('POST', `${key}/behaviour`, { next: rules }),
    settings: values => control('POST', `${key}/settings`, values),
    // As usual again: no rules, nothing held, the settings of a start.
    reset: () => control('DELETE', `${key}/behaviour`),
    // What the helpdesk sent and asked for, the oldest first, of { shop, thread,
    // call }. Neither names a key; `shop` is null for a key no shop has.
    sent: async (wanted = {}) => (await control('GET', `${key}/sent?${queryOf(wanted)}`)).sent,
    requests: async (wanted = {}) => (await control('GET', `${key}/requests?${queryOf(wanted)}`)).requests,
    // The readings of a shop, each by its first call: { at, status, behaviour,
    // outcome }. The further pages of a long answer are of the same reading.
    readings: async shopId => (await platform.requests({ shop: shopId })).filter(listing).filter((call, index, calls) => !calls[index - 1]?.more),
    // Returns when the helpdesk has read the shop `times` times from now on, and
    // answers those readings. One is over when the next begins: what it brought
    // is filed then, and what it did not bring will not come.
    read: async (shopId, { times = 1, timeout = 45_000 } = {}) => {
      const { length } = await platform.readings(shopId);
      return (await eventually(() => platform.readings(shopId), list => list.length > length + times, { timeout, every: 250 })).slice(length);
    },
  };
  return platform;
};

// A reading of Prom asks for the history of all dialogs since a time, page by page.
export const prom = marketplace('prom', { listing: ({ call, thread }) => call === 'messages_history' && !thread });

// OLX, where a shop is a seller's OLX account: nobody has a key, the seller
// signs in. All else of `marketplace` holds: threads take { buyer, advert }, and
// a rule of `next` may name OLX's own refusal as its `error`.
export const olx = {
  ...marketplace('olx'),
  // An OLX account: { id, name }. OLX tells its email and phone too, made up
  // unless { email, phone } are given.
  shop: (options = {}) => control('POST', 'olx/shops', options),
  // The seller opened `url`, the address the helpdesk sent him to, signed in as
  // `shopId` and allowed the access: { location }, the address OLX sends the
  // browser back to. Options: `scope` for less than was asked, `code` 'used' or
  // 'ended' for one OLX takes no more, `decline: true` for a seller who did not
  // allow it and needs no `shopId`. An address OLX would not accept throws.
  authorize: (url, shopId, options = {}) => control('POST', 'olx/authorize', { url, shop: shopId, ...options }),
  // Changes the access the seller has given: { expires_in: 0 } ends its token
  // now, { refresh: 'new' } brings a new refresh token at the next renewal,
  // { refresh: 'ended' } leaves nothing to renew with, { scope: 'v2 read' }
  // narrows it, { removed: true } is the application removed at OLX.
  access: (shopId, fields) => control('POST', 'olx/access', { shop: shopId, ...fields }),
  // What the helpdesk may show nobody: { application, codes, tokens }, its
  // application's secret and every code and token given to the account.
  secrets: shopId => control('POST', 'olx/secrets', { shop: shopId }),
  // The helpdesk's application at OLX: 'active', 'inactive' or 'new_secret'.
  application: state => control('POST', 'olx/application', { state }),
  // The seller opened the chat in the OLX app: all of it is read.
  open: thread => control('POST', 'olx/open', { thread }),
  // No rules, the usual settings, and the application in order.
  reset: async () => {
    await olx.next();
    return control('POST', 'olx/reset', {});
  },
};

// OLX's sign-in page, at OLX or at the stand-in that stands for its site.
export const OLX_SIGN_IN = /^(?:https:\/\/www\.olx\.ua|https?:\/\/[^/]+\/olx)\/oauth\/authorize\/?\?/;

// The next visit of `page` to OLX's sign-in page is the seller `shopId` signing
// in there and allowing the access (or not, with `decline`): the browser is
// sent on to the address OLX returns to, once. Nothing reaches OLX. Options are
// those of `olx.authorize`.
export async function sellerSignsIn(page, shopId, options = {}) {
  await page.route(
    OLX_SIGN_IN,
    async route => {
      const { location } = await olx.authorize(route.request().url(), shopId, options);
      await route.fulfill({
        status: 200,
        contentType: 'text/html',
        body: `<!DOCTYPE html><title>OLX</title><script>location.replace(${JSON.stringify(location)});</script>`,
      });
    },
    { times: 1 }
  );
}
export const sellerDeclines = page => sellerSignsIn(page, undefined, { decline: true });

// A shop with dialogs of `buyers` different buyers, which is what tells whose
// key it is on Prom: { id, name, key, threads }. They are of earlier days, so
// they open no conversation.
export async function shopWithBuyers(options = {}, buyers = 2, platform = prom) {
  const shop = await platform.shop(options);
  const threads = [];
  for (let index = 0; index < buyers; index += 1) threads.push(await platform.thread(shop.id, { messages: [{ text: 'Is it in stock?', written_at: ago(3 * DAY) }] }));
  return { ...shop, threads };
}

// Forgets what was asked and sent, on every platform.
export const forgetCalls = () => control('DELETE', 'log');

// The accounts of e2e/marketplaces/seed.rb. In the first are users.admin and
// users.agent of e2e/lib/helpdesk.mjs, in the second users.secondAdmin.
export const accounts = {
  first: process.env.E2E_ACCOUNT_ID || '1',
  second: process.env.E2E_SECOND_ACCOUNT_ID || '2',
};

// The same installation as a process whose operator offers no marketplace: its
// pages for a browser and, as a whole address, its API for `apiAs`.
export const unlistedUrl = () => process.env.E2E_UNLISTED_URL || 'http://helpdesk-unlisted:3000';
export const unlisted = (path, accountId = accounts.first) => `${unlistedUrl()}/api/v1/accounts/${accountId}${path}`;

// Signs the page's browser in to both processes: they share one database.
export async function signInToBoth(page, user) {
  await signIn(page, user);
  const { name, value } = (await page.context().cookies()).find(cookie => cookie.name === 'cw_d_session_info');
  await page.context().addCookies([{ name, value, url: unlistedUrl() }]);
}

// --- The connections of an account, through its API ------------------------------

export const CONNECTIONS = '/inclamo/marketplaces/connections';
export const inboxName = (shopName, title = 'Prom.ua') => `${title} · ${shopName}`;
export const listOf = async api => (await api.get(CONNECTIONS)).body;
export const connectionOf = async (api, id) => (await listOf(api)).connections.find(connection => connection.id === id);
// A connection without what each reading changes by itself.
export const apartFromReading = ({ last_success_at: _, ...connection }) => connection;

// Asks the API to connect a shop of the stand-in: { status, body }.
export const ask = (api, { name, key }, path = CONNECTIONS, platform = 'prom') => api.post(path, { platform, name, credentials: { token: key } });

// A shop connected before the test's own steps begin.
export async function connected(api, shop) {
  const answer = await ask(api, shop);
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(answer.body.status).toBe('connected');
  return answer.body;
}

// The shops of earlier tests: disconnected at once, and gone with their inboxes
// a moment later, which no test waits for.
export async function disconnectAll(api) {
  for (const { id, inbox_id: inboxId } of (await listOf(api)).connections) {
    // 404: its inbox was being deleted already.
    expect([204, 404]).toContain((await api.delete(`${CONNECTIONS}/${id}`)).status);
    if (inboxId) await api.delete(`/inboxes/${inboxId}`);
  }
}

// --- The settings page -------------------------------------------------------------

export const WAIT = { timeout: 45_000 };

export async function openMarketplaces(page, { account = accounts.first, origin = '' } = {}) {
  await page.goto(`${origin}/app/accounts/${account}/settings/marketplaces`);
  const view = page.getByTestId('inclamo-marketplaces-page');
  await expect(view).toBeVisible(WAIT);
  return view;
}

// The row of a shop and what is in it: name, status, problem, key, inbox...
export const rowOf = (page, id) => page.locator(`[data-testid="inclamo-marketplaces-connection"][data-connection-id="${id}"]`);
export const inRow = (row, part) => row.getByTestId(`inclamo-marketplaces-${part}`);

// The form for a key, and one field of it.
export const form = page => page.getByTestId('inclamo-marketplaces-dialog');
export const field = (page, name) => form(page).getByTestId(`inclamo-marketplaces-field-${name}`);

export async function openKeyOf(page, row) {
  await inRow(row, 'key').click();
  await expect(form(page)).toBeVisible();
}

// Fills the open form and sends it; what the helpdesk answered: { status, body }.
export async function send(page, { name, key, until } = {}, timeout = 20_000) {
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

// The interface in another language for what `use` does, by the choice of the
// person `api` is signed in as.
export async function inLanguage(api, locale, use) {
  const profile = `${helpdeskUrl()}/api/v1/profile`;
  const settings = (await api.get(profile)).body.ui_settings || {};
  const choose = async chosen => expect((await api.put(profile, { profile: { ui_settings: chosen } })).status).toBe(200);
  await choose({ ...settings, locale });
  try {
    await use();
  } finally {
    await choose(settings);
  }
}

// The page as a person sees it, kept with the run's results: wide, and in a
// window of 1024 pixels, where nothing in `within` may stick out.
export async function pictures(page, info, name, within = '.inclamo-settings-page') {
  const size = page.viewportSize();
  for (const [width, height] of [[size.width, size.height], [1024, 768]]) {
    await page.setViewportSize({ width, height });
    await page.evaluate(() => document.fonts.ready.then(() => null));
    const part = page.locator(within);
    await expect.poll(() => part.evaluate(element => element.scrollWidth - element.clientWidth), { message: `the page fits in ${width} pixels` }).toBeLessThanOrEqual(1);
    await page.screenshot({ path: info.outputPath(`${name}-${width}.png`), animations: 'disabled' });
  }
  await page.setViewportSize(size);
}

// --- Conversations and the AI agent ---------------------------------------------------

// The conversations of an inbox as the team's list has them, of every status.
export const conversationsIn = async (api, inboxId) => (await api.get(`/conversations?inbox_id=${inboxId}&status=all&assignee_type=all`)).body.data.payload;

// The conversation with the buyer of this name, once it is there and `accept`
// likes it, and there is one of them.
export async function conversationWithBuyer(api, inboxId, name, accept = () => true, timing = WAIT) {
  const found = await eventually(async () => (await conversationsIn(api, inboxId)).filter(one => one.meta.sender.name === name), list => list.length > 0 && list.every(accept), timing);
  expect(found, `one conversation with ${name}`).toHaveLength(1);
  return found[0];
}

// The figures of an inbox in Chatwoot's reports, two days around now: times
// such as avg_first_response_time are in seconds.
export async function reportOf(api, inboxId) {
  const now = Math.floor(Date.now() / 1000);
  const path = `/api/v2/accounts/${api.accountId}/reports/summary?type=inbox&id=${inboxId}&since=${now - DAY}&until=${now + DAY}`;
  const { status, body } = await api.get(`${helpdeskUrl()}${path}`);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}

// The stand-in AI agent answers in these inboxes from now on, and new
// conversations there begin as Pending. A quiet one takes its turns and does
// nothing in them. `standIn` of e2e/lib/agent.mjs tells what it was sent and
// the turns it took; what it reads is agentReads.
export async function connectAgent(api, inboxIds, { quiet = true } = {}) {
  await disconnectAgent(api);
  await standIn.quiet(api.accountId, quiet);
  const paired = await api.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: inboxIds });
  expect(paired.status, JSON.stringify(paired.body)).toBe(201);
  return standIn.connection(api.accountId);
}

export async function disconnectAgent(api) {
  if ((await api.get('/inclamo/ai/connection')).body.connected) await api.delete('/inclamo/ai/connection');
  await standIn.quiet(api.accountId, false);
}

// What the agent reads of a conversation: the answer of GET .../messages.
export async function agentReads(api, conversationId) {
  const { status, body } = await standIn.read(conversationId, undefined, api.accountId);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}
