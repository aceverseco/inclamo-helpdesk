// The marketplaces' side of the end-to-end tests: the stand-in of
// e2e/stand-in-marketplaces/server.mjs, which answers the helpdesk's calls with
// the shops and dialogs a test gives it, meets them otherwise when it is told
// to, and tells what the helpdesk asked and sent. And the parts of the stack of
// e2e/marketplaces that only its tests know: its second account and the
// helpdesk process that offers no platform.
import { randomBytes } from 'node:crypto';
import { signIn } from './helpdesk.mjs';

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

const queryOf = wanted => new URLSearchParams(Object.entries(wanted).filter(([, value]) => value !== undefined)).toString();

// One platform of the stand-in. The fields each call takes are described in
// e2e/stand-in-marketplaces/platforms/<key>.mjs, the rules of `next` in server.mjs.
export const marketplace = key => {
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
    // What the helpdesk sent and asked for, the oldest first, of { shop, thread,
    // call }. Neither names a key; `shop` is null for a key no shop has.
    sent: async (wanted = {}) => (await control('GET', `${key}/sent?${queryOf(wanted)}`)).sent,
    requests: async (wanted = {}) => (await control('GET', `${key}/requests?${queryOf(wanted)}`)).requests,
  };
  return platform;
};

export const prom = marketplace('prom');

// A shop with dialogs of `buyers` different buyers, which is what tells whose
// key it is on Prom: { id, name, key, threads }.
export async function shopWithBuyers(options = {}, buyers = 2, platform = prom) {
  const shop = await platform.shop(options);
  const threads = [];
  for (let index = 0; index < buyers; index += 1) threads.push(await platform.thread(shop.id, { messages: ['Is it in stock?'] }));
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
