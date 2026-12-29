// The marketplaces' side of the end-to-end tests: the stand-in of
// e2e/stand-in-marketplaces/server.mjs, which answers the helpdesk's calls with
// the shops and dialogs a test gives it, meets them otherwise when it is told
// to, and tells what the helpdesk asked and sent; and OLX's sign-in page, which
// the browser is sent to and which is answered here, never opened. The parts of
// the stack of e2e/marketplaces that only its tests know: its second account and
// the helpdesk process that offers no platform. And what those tests do in the
// helpdesk: connecting a shop, its row and form on the settings page, its
// conversations and the replies in them, and the stand-in AI agent of
// e2e/stand-in-agent.
import { createHash, randomBytes } from 'node:crypto';
import { expect } from '@playwright/test';
import { fromAgent, messagesOf, photoBytes, standIn } from './agent.mjs';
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

// How often this stack reads a shop, the longest it waits by itself before it
// tries something again, and how long it leaves OLX alone after OLX shut its
// address out, in seconds (e2e/marketplaces/compose.yaml).
export const pace = {
  poll: Number(process.env.INCLAMO_MARKETPLACE_POLL_SECONDS || 30),
  wait: Number(process.env.INCLAMO_MARKETPLACE_WAIT_SECONDS || 900),
  olxPause: Number(process.env.INCLAMO_MARKETPLACE_OLX_PAUSE_SECONDS || 1800),
};

// A real photo for the `files` of a message.
export const photo = (name = 'box-front.png') => ({ name, content_type: 'image/png', base64: photoBytes('front').toString('base64') });

const queryOf = wanted => new URLSearchParams(Object.entries(wanted).filter(([, value]) => value !== undefined)).toString();

// One platform of the stand-in. The fields each call takes are described in
// e2e/stand-in-marketplaces/platforms/<key>.mjs, the rules of `next` in server.mjs.
// `listing` tells a call that asks what is new in the whole shop, on the `site`
// a test means where a shop has several, and `lists` is the rule for those calls:
// { call }, and what else narrows it to them. Where the further pages of an answer
// are such calls too, they are told by the full page before them; `begins: true`
// says that only a first page is one.
export const marketplace = (key, { listing, lists, begins = false } = {}) => {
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
    // What the buyer has before him there, in order, each message as its author,
    // its text and the names of its files, of the two what it has:
    // ['shop', 'Here it is.'], ['shop', ['box-front.png']].
    lines: async (thread, wanted) => (await platform.dialog(thread, wanted)).map(({ author, text, files = [] }) => [author, text, files.length ? files.map(file => file.name) : null].filter(part => part !== null)),
    // Returns when the dialog has exactly these lines.
    shows: (thread, expected, timing = WAIT) => eventually(() => platform.lines(thread), lines => JSON.stringify(lines) === JSON.stringify(expected), timing),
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
    // outcome }. The further pages of a long answer are of the same reading. On
    // Prom those of prom.ua, or of the `site` that is named.
    readings: async (shopId, site) =>
      (await platform.requests({ shop: shopId })).filter(call => listing(call, site)).filter((call, index, calls) => begins || !calls[index - 1]?.more),
    // Returns when the helpdesk has read the shop `times` times from now on, and
    // answers those readings. One is over when the next begins: what it brought
    // is filed then, and what it did not bring will not come.
    read: async (shopId, { times = 1, timeout = 45_000, site } = {}) => {
      const { length } = await platform.readings(shopId, site);
      return (await eventually(() => platform.readings(shopId, site), list => list.length > length + times, { timeout, every: 250 })).slice(length);
    },
    // From now until the next `next`, the helpdesk learns nothing new of the shop
    // by itself, and a call for one dialog is answered as ever: what is written
    // meanwhile is there before the helpdesk's next reply and is not known to it.
    // Returns when the reading before that is over. `rules` are for other calls.
    unread: async (shopId, ...rules) => {
      const { length } = await platform.readings(shopId);
      await platform.next(...rules, { ...lists, shop: shopId, answer: 'refuse', status: 503, times: 'always' });
      await eventually(() => platform.readings(shopId), list => list.slice(length).some(({ status }) => status === 503), { ...WAIT, every: 250 });
    },
    // The readings of one dialog alone, the oldest first: { at, status, behaviour,
    // outcome }. The helpdesk makes one of its own accord when a dialog gets its
    // conversation, so a test counts from the reply on.
    looks: async thread => (await platform.requests({ thread })).filter(({ call, method }) => method === 'GET' && call !== 'file'),
  };
  return platform;
};

// A reading of Prom asks for the history of all dialogs of a site since a time,
// page by page. One key opens two sites, each with readings of its own. With
// every tenth of them goes a call for the day before, which begins no other.
export const BIGL = 'biglua';
const aDayBack = ({ at, query }) => Date.parse(`${query.date_from}Z`) < Date.parse(at) - 24 * 3_600_000;
export const prom = marketplace('prom', {
  listing: ({ call, thread, site, ...rest }, wanted = 'promua') => call === 'messages_history' && !thread && site === wanted && !aDayBack(rest),
  lists: { call: 'messages_history', thread: null },
});

// Rozetka, where a shop's chats are in two lists and each reading searches both,
// first the one about orders. A look at one chat names it, and the check of a key
// asks for no messages. A thread takes { buyer, order } or { buyer, item }, and
// with neither it is a question to the shop.
export const rozetka = {
  ...marketplace('rozetka', {
    listing: ({ call, thread, query }) => call === 'search' && !thread && query.msgType === 'orders' && (query.expand ?? '').split(',').includes('messages'),
    lists: { call: 'search', thread: null },
  }),
  // The seller opened the chat in the cabinet: all of it is read there.
  open: thread => control('POST', 'rozetka/open', { thread }),
  // What its check says of a reply that waits for it, under the setting
  // `moderation: 'waits'`: passes, blocks or moderator_blocks.
  decide: (message, verdict) => control('POST', 'rozetka/decide', { message, verdict }),

  // What everybody reads there. A buyer's question (the usual `kind`), a review of
  // a product (`review`) or of the shop (`shop_review`), with the fields of
  // platforms/rozetka-public.mjs: { id, order, email, phone }. `public_rights` of
  // `shop` say what its key may do with them.
  entry: (shopId, fields = {}) => control('POST', 'rozetka/entries', { shop: shopId, ...fields }),
  // Somebody writes under it: a buyer, or the shop in its cabinet.
  comment: (entry, text, fields = {}) => control('POST', 'rozetka/comments', { entry, text, ...fields }),
  // What Rozetka decides of a text: publishes, blocks or vanishes.
  verdict: (id, verdict, reason) => control('POST', 'rozetka/verdict', { id, verdict, reason }),
  // The entry as it stands there, the oldest text first: [{ id, author, text, status }].
  texts: async entry => (await control('POST', 'rozetka/entry', { id: entry })).texts,
  // The searches of the public lists: the calls of one entry name it as `thread`.
  publicSearches: async shopId => (await rozetka.requests({ shop: shopId })).filter(({ call }) => ['item_comments', 'market_reviews'].includes(call)),
  // Returns when both lists were read `times` times from now on. The reviews come
  // second, and what a reading brought is filed when the next begins.
  readPublic: async (shopId, times = 1) => {
    const begun = async () => (await rozetka.publicSearches(shopId)).filter(({ call, thread, query }) => call === 'item_comments' && !thread && query.page === '1').length;
    const before = await begun();
    await eventually(begun, count => count > before + times, { ...WAIT, every: 250 });
  },
};

// Epicentr, where a dialog is an order with the comments on it, and nobody but the
// operator of its call centre writes there: a thread takes { number, created_at,
// note, buyer, messages }, and a message is a comment of `author` operator, shop
// (the administrator's, under whose name what a token sends stands too) or
// colleague, with `by` for another person of that side. A reading begins with the
// newest orders and goes on with a page of the others; the check of a token asks
// for one order.
export const epicentr = marketplace('epicentr', {
  listing: ({ call, query }) => call === 'orders' && !query.cursor && query.limit !== '1',
  lists: { call: 'orders' },
  begins: true,
});

// OLX, where a shop is a seller's OLX account: nobody has a key, the seller
// signs in. All else of `marketplace` holds: threads take { buyer, advert }, and
// a rule of `next` may name OLX's own refusal as its `error`. A reading asks for
// the beginning of the list of chats; the check of a sign-in asks for one chat.
export const olx = {
  ...marketplace('olx', { listing: ({ call, query }) => call === 'threads' && query.offset === '0' && query.limit !== '1', lists: { call: 'threads' } }),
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

// An OLX account connected before the test's own steps begin, by a sign-in
// without a page: the connection. `context` is what `api` was made with.
export async function connectedAtOlx(context, api, seller) {
  const { status, body } = await api.post('/inclamo/marketplaces/authorizations', { platform: 'olx', country: 'ua' });
  expect(status, JSON.stringify(body)).toBe(200);
  const { location } = await olx.authorize(body.authorize_url, seller.id);
  // A browser brings the cookie of the first answer, which tells the return who
  // started, and its session in the helpdesk.
  const { cookies } = await context.storageState();
  const started = cookies.find(cookie => cookie.name === 'inclamo_marketplaces_sign_in');
  const session = encodeURIComponent(JSON.stringify(api.headers));
  const back = await context.get(location, { maxRedirects: 0, headers: { Cookie: `${started.name}=${started.value}; cw_d_session_info=${session}` } });
  expect([back.status(), back.headers().location]).toEqual([302, `${helpdeskUrl()}/app/accounts/${api.accountId}/settings/marketplaces?result=connected`]);
  const [connection, ...others] = (await listOf(api)).connections.filter(one => one.platform === 'olx' && one.name === seller.name);
  expect([connection?.status, others]).toEqual(['connected', []]);
  return connection;
}

// monomarket, where a dialog is a request of its support, who is the author of a
// message unless the shop is: `buyerWrites` is the support writing. A key has the
// rights write, none or revoked. A reading goes through the open requests, page by
// page; the check of a key asks for one request, and some readings look for the
// closed ones too.
export const monomarket = {
  ...marketplace('monomarket', { listing: ({ call, query }) => call === 'list' && query.status !== 'CLOSED' && query.limit !== '1', lists: { call: 'list' } }),
  // The support closed the request. From then on it takes no message.
  close: thread => control('POST', 'monomarket/close', { thread }),
  // The shop opened it again in monomarket's cabinet, with a message: { ids }.
  reopen: (thread, text, fields = {}) => control('POST', 'monomarket/reopen', { thread, text, ...fields }),
  // The request is not among those of the shop any more.
  remove: thread => control('POST', 'monomarket/remove', { thread }),
  // No rules, the usual settings, and nothing counted against a limit.
  reset: async () => {
    await monomarket.next();
    return control('POST', 'monomarket/reset', {});
  },
};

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

// The operator of the installation runs a command of the guides in it
// (e2e/marketplaces/operator.rb): { status, said }.
export async function operatorRuns(command, values) {
  const response = await fetch(process.env.E2E_OPERATOR_URL || 'http://operator:8095', { method: 'POST', body: JSON.stringify({ command, values }) });
  const answer = await response.json();
  expect(response.status, JSON.stringify(answer)).toBe(200);
  return answer;
}

// --- The connections of an account, through its API ------------------------------

export const CONNECTIONS = '/inclamo/marketplaces/connections';
export const inboxName = (shopName, title = 'Prom.ua') => `${title} · ${shopName}`;
export const listOf = async api => (await api.get(CONNECTIONS)).body;
export const connectionOf = async (api, id) => (await listOf(api)).connections.find(connection => connection.id === id);
// A connection without what each reading changes by itself: the time of the last
// one, and how each site is read.
export const apartFromReading = ({ last_success_at: _, sites, ...connection }) => ({ ...connection, sites: sites.map(({ key, title }) => ({ key, title })) });

// Asks the API to connect a shop of the stand-in: { status, body }. `until` is
// the day its key ends, "2027-01-02", where the platform's form asks for it.
export const ask = (api, { name, key, until }, path = CONNECTIONS, platform = 'prom') =>
  api.post(path, { platform, name, credentials: { token: key }, ...(until && { credential_expires_on: until }) });

// A shop connected before the test's own steps begin.
export async function connected(api, shop, platform = 'prom') {
  const answer = await ask(api, shop, CONNECTIONS, platform);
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
// nothing in them; with `answers`, the rules of `standIn.answers`, it says what
// the test gives. `standIn` of e2e/lib/agent.mjs tells what it was sent and
// the turns it took; what it reads is agentReads.
export async function connectAgent(api, inboxIds, { answers = [], quiet = answers.length === 0 } = {}) {
  await disconnectAgent(api);
  await standIn.quiet(api.accountId, quiet);
  await standIn.answers(api.accountId, ...answers);
  const paired = await api.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: inboxIds });
  expect(paired.status, JSON.stringify(paired.body)).toBe(201);
  return standIn.connection(api.accountId);
}

export async function disconnectAgent(api) {
  if ((await api.get('/inclamo/ai/connection')).body.connected) await api.delete('/inclamo/ai/connection');
  await standIn.quiet(api.accountId, false);
  await standIn.answers(api.accountId);
  // What an earlier test left waiting: said now, it is refused.
  await standIn.release();
}

// Returns when the AI agent has an answer ready in the conversation and holds it
// (`hold` of its rules). What is done now comes before it; `agentSpeaks` lets it go.
export const agentHolds = conversationId => eventually(() => standIn.held(conversationId), list => list.length > 0, { ...WAIT, every: 250 });

// Lets go of what it holds, and answers what the helpdesk said: 201 when it took
// the reply, 409 when the team had the conversation already.
export async function agentSpeaks(conversationId) {
  const { length } = await standIn.replied(conversationId);
  await standIn.release();
  return (await eventually(() => standIn.replied(conversationId), list => list.length > length, { ...WAIT, every: 250 })).at(-1);
}

// The AI agent's messages in the conversation, once there are `count` of them.
export const agentMessages = (api, conversationId, count = 1) =>
  eventually(async () => (await messagesOf(api, conversationId)).filter(fromAgent), list => list.length >= count, WAIT);

// What the agent reads of a conversation: the answer of GET .../messages.
export async function agentReads(api, conversationId) {
  const { status, body } = await standIn.read(conversationId, undefined, api.accountId);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}

// --- Replies --------------------------------------------------------------------------

// Files a person attaches: { name, content_type, bytes }. `asSent` is one as
// `prom.sent` and `prom.dialog` tell of it, to the last byte.
export const pictureFile = (name = 'box-front.png', side = 'front') => ({ name, content_type: 'image/png', bytes: photoBytes(side) });
export const pdfFile = (name = 'invoice.pdf') => ({ name, content_type: 'application/pdf', bytes: Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n') });
export const asSent = ({ name, content_type, bytes }) => ({ name, content_type, size: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex') });

// The person `api` is signed in as writes in a conversation, past the page: the
// message as the helpdesk made it, which has not left yet.
export async function replyAs(api, conversationId, { text, files = [], note = false }) {
  const form = new FormData();
  if (text !== undefined) form.append('content', text);
  form.append('private', String(note));
  files.forEach(({ name, content_type: type, bytes }) => form.append('attachments[]', new Blob([bytes], { type }), name));
  const response = await fetch(`${helpdeskUrl()}/api/v1/accounts/${api.accountId}/conversations/${conversationId}/messages`, { method: 'POST', headers: api.headers, body: form });
  const answer = await response.text();
  expect(response.status, answer).toBe(200);
  return JSON.parse(answer);
}

// The same from the reply box of the conversation `page` has open, turned to
// replies or to private notes first.
export async function replyOn(page, { text, files = [], note = false }) {
  const box = page.locator('.reply-box');
  const editor = box.locator('.ProseMirror').first();
  await expect(editor).toBeEditable(WAIT);
  // Changing between a reply and a note clears the files, so it comes first.
  await box.getByRole('tab', { name: note ? 'Private Note' : 'Reply', exact: true }).click();
  if (text !== undefined) await editor.fill(text);
  // One after another: files chosen together are taken in the order they were read in.
  for (const { name, content_type: mimeType, bytes } of files) {
    await page.locator('#conversationAttachment').setInputFiles({ name, mimeType, buffer: bytes });
    await expect(box).toContainText(name);
  }
  const answered = page.waitForResponse(response => response.request().method() === 'POST' && /\/conversations\/\d+\/messages$/.test(new URL(response.url()).pathname), WAIT);
  await box.getByRole('button', { name: note ? /^Add note/i : /^Send/ }).click();
  const response = await answered;
  expect(response.status()).toBe(200);
  return response.json();
}

// A message as the helpdesk has it now, and once its reply has come to an end:
// all of it left (it has the platform's number then) or it failed. Until then it
// reads "sent", as every message of Chatwoot does while a channel works.
export const messageNow = async (api, { id, conversation_id: conversationId }) => (await messagesOf(api, conversationId)).find(message => message.id === id);
export const settled = (api, message, timing = WAIT) => eventually(() => messageNow(api, message), now => now.status === 'failed' || Boolean(now.source_id), timing);

// Why a message did not arrive, in the helpdesk's words.
export const reasonOf = message => message.content_attributes?.external_error;

// A message on the page; its failure as a person comes to read it; and Retry.
export const bubbleOf = (page, message) => page.locator(`#message${message.id}`);
export async function failureOn(page, message, reason) {
  const bubble = bubbleOf(page, message);
  await expect(bubble).toContainText('Failed to send', WAIT);
  await bubble.locator('.i-lucide-alert-triangle').hover();
  await expect(bubble.getByText(reason, { exact: true })).toBeVisible();
}
export async function retryOn(page, message) {
  const answered = page.waitForResponse(response => response.request().method() === 'POST' && new URL(response.url()).pathname.endsWith(`/messages/${message.id}/retry`), WAIT);
  await bubbleOf(page, message).locator('button', { has: page.locator('.i-lucide-refresh-ccw') }).click();
  expect((await answered).status()).toBe(200);
}
