// A stand-in for the store app, for the end-to-end tests. It plays the app's
// side of docs/app-provisioning.md, docs/app-storefront-chat.md,
// docs/app-agent-connection.md and docs/app-store-erasure.md: it signs
// the calls with the secret it shares with the helpdesk and sends them, and it
// serves a storefront page that shows the chat widget as the app's theme embed
// would, so every scenario runs without the store app. It also answers the
// helpdesk's signed requests for a store key (docs/app-store-access.md) and
// about the accounts that belong to a website (docs/app-website-account.md).
//
// A test drives it through a control API; each call answers what the helpdesk
// answered, as { status, body, retry_after, provisioning, request_id }, where
// `provisioning` is the answer's X-Inclamo-Provisioning header (null without):
//
//   POST   /__e2e/provision   { domain, shop?, admin?, store_access_url?, body?, ...switches }
//                             PUT stores/{domain}: the store has an account.
//                             `shop` and `admin` are laid over a valid body;
//                             a field given as null is left out of it.
//                             `store_access_url` is added to it.
//                             `body` replaces the whole body.
//   POST   /__e2e/status      { domain, ...switches }   GET stores/{domain}
//   POST   /__e2e/removal     { domain, ...switches }   POST stores/{domain}/removal
//   POST   /__e2e/storefront-chat         { domain, storefront_url?, body?, ...switches }
//                             PUT stores/{domain}/storefront-chat: the store
//                             has its storefront inbox. `body` replaces the body.
//   POST   /__e2e/storefront-chat-status  { domain, ...switches }
//                             GET stores/{domain}/storefront-chat
//   POST   /__e2e/agent       { domain, service_url?, token?, refuse?, extra?, body?, ...switches }
//                             PUT stores/{domain}/agent: the store's account is
//                             connected to the AI agent. Without `token` the
//                             app takes a new pairing token from the stand-in
//                             agent (`refuse` is passed to it, to make the AI
//                             service refuse or answer late) and sends the
//                             address the agent gave unless `service_url` names
//                             another. `extra` is laid over the body; `body`
//                             replaces it. Waits 15 s for the answer.
//   POST   /__e2e/agent-status      { domain, ...switches }   GET stores/{domain}/agent
//   POST   /__e2e/agent-disconnect  { domain, ...switches }   DELETE stores/{domain}/agent
//                             These three take { account_id } in place of the
//                             domain, for the agent of an account of a website:
//                             accounts/{account_id}/agent (docs/app-website-account.md,
//                             section 10, part 3).
//   POST   /__e2e/site-pages  { account_id, pages?, left_out?, reason?, leads_to?, site_url?,
//                             move_site?, body?, ...switches }
//                             PUT accounts/{account_id}/site-pages (section 10,
//                             part 2): what the app read of the account's site,
//                             `pages`, or why it could not, `reason`. It
//                             answers the wish and the address the helpdesk
//                             named last unless the test names others. `body`
//                             replaces the whole body.
//   POST   /__e2e/entry       { domain, staff?, body?, ...switches }
//                             POST stores/{domain}/entry: a staff member wants
//                             into the store's account (docs/app-admin-entry.md).
//                             `staff` is laid over { email, email_verified: true };
//                             a field given as null is left out of it. `body`
//                             replaces the whole body. The answer's entry_url
//                             goes to the test and is kept nowhere.
//   POST   /__e2e/erasure     { domain, body?, ...switches }
//                             POST stores/{domain}/erasure: Shopify asked to
//                             erase the store. `body` replaces { contract: 1 }.
//   POST   /__e2e/shopper-erasure  { domain, shopper?, order_ids?, body?, ...switches }
//                             POST stores/{domain}/shoppers/erasure: Shopify
//                             asked to erase one shopper, named by `shopper`
//                             ({ email, phone }) and `order_ids`; `body` replaces it.
//   POST   /__e2e/data-request     { domain, shopper?, order_ids?, body?, ...switches }
//                             POST stores/{domain}/shoppers/data-request, the same body.
//   POST   /__e2e/shopper-requests { domain, ...switches }
//                             GET stores/{domain}/shoppers/requests
//   GET    /__e2e/log         what was sent since the last DELETE /__e2e/log
//   DELETE /__e2e/log
//
// Switches, for what the store app must never send and the helpdesk must refuse:
//   wrong_signature: true   signs with another secret
//   stale: true             signs with a time ten minutes in the past
//   request_id: "<uuid>"    repeats an earlier request id instead of a new one
//   timestamp: <seconds>    signs with this time instead of now; with
//                           request_id it sends an earlier request unchanged
// and one for an installation that has no provisioning:
//   helpdesk_url: "<url>"   sends to this helpdesk instead of the stack's own
//
// The store's keys (docs/app-store-access.md), asked for by the helpdesk:
//
//   POST   <any prefix>/stores/{domain}/store-key
//                             The signature (§2), its time and a request id
//                             not seen before are checked with the shared
//                             secret, and a request that fails is answered
//                             401 {"error":"unauthorized"}. Otherwise answered
//                             as the test set it for the store; a store the
//                             test set nothing for does not have the app
//                             (404 store_not_installed).
//   POST   /__e2e/store-key   { domain, answer?, access_token?, scopes?, expires_in?,
//                               shop_domain?, account_id?, retry_after? }
//                             How the app answers the store's key requests
//                             from now on. `answer`: grant (the default),
//                             store_not_installed, account_mismatch,
//                             store_unavailable, unauthorized, unprocessable,
//                             rate_limited, server_error, unreadable, or
//                             silent (no answer for 15 s). A grant hands out
//                             `access_token` with `scopes` (default: those
//                             asked for), ending in `expires_in` seconds
//                             (default 3600) and naming `shop_domain` (default
//                             the store itself). With `account_id`, a request
//                             in another account's name is answered
//                             account_mismatch. `retry_after` goes with 503 and 429.
//   GET    /__e2e/store-keys  the key requests received since the last DELETE,
//                             each { at, domain, path, account_id, scopes, signed, status }
//   DELETE /__e2e/store-keys
//
// The accounts that belong to a website (docs/app-website-account.md), told of
// by the helpdesk:
//
//   PUT    <any prefix>/accounts/{account id}
//                             The signature, its time and the body are checked,
//                             and the account is held as the contract says, in
//                             memory: a request that fails is answered with the
//                             contract's refusal, any other with what the app
//                             holds, unless the test set another answer for the
//                             account.
//   POST   /__e2e/website-account  { accounts, answer?, retry_after?, user_limit?, site_url?,
//                               articles?, move_site?, agent?, allowance? }
//                             How the app answers about `accounts`, a list of
//                             ids or "*" for every account without an answer of
//                             its own, from now on. `answer`: contract (the
//                             default), a refusal of the contract by its code
//                             (unauthorized, installation_mismatch,
//                             website_accounts_off, account_has_merchant,
//                             account_mismatch, account_active, account_erased,
//                             rate_limited, unavailable), server_error, or
//                             unreadable (a page with a success); with any but
//                             the first nothing is held anew. `retry_after`
//                             goes with 503 and 429, `user_limit` (default 5)
//                             with an account that is held, and so do the words
//                             for what came with it, each null for an app that
//                             does not read it: `site_url` and `move_site`
//                             (default taken, or none), and `articles` (default
//                             taken, or refused when they are not as the
//                             contract has them). `agent` and `allowance`, its
//                             side of the AI agent and what is used of the
//                             month, it says of an active account when the
//                             test set them, as they are: `paused_by` beside
//                             `until` too, or left out for an app that does
//                             not name whose limit a pause comes from.
//   GET    /__e2e/website-accounts  { held, requests }: the state of each
//                             account the app holds, by its id, and the
//                             requests received since the last DELETE, each
//                             { at, account_id, path, request_id, timestamp,
//                             fields, state, created_at, site_url, language,
//                             move_site, articles, signed, status, outcome }
//   DELETE /__e2e/website-accounts  forgets the requests, not the accounts
//
// The storefront page, for a browser:
//
//   GET    /storefront/{domain}   a page of the store's site. It loads the
//                             widget exactly as docs/app-storefront-chat.md §4
//                             has the app embed do, with the two values the
//                             helpdesk last answered for that store, and sets
//                             no presentation option. Before any answer it is
//                             a page without a chat. The values are replaced
//                             only by a later answer that carries values: an
//                             answer that there is no chat leaves the page as a
//                             storefront whose embed was not updated yet.
//
// It never logs or answers the secret or a signature, and its log holds no
// body: a password link passes through to the test that asked and is kept
// nowhere, and so does a pairing token, which the helpdesk is sent once, and a
// shopper's email and phone. The two widget values it keeps are public ones. A
// store key the test gives it is kept in memory to hand to the helpdesk, and
// is in no log or control answer. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const STALE_SECONDS = 600;
const WINDOW_SECONDS = 300;
// How long a silent app keeps the helpdesk waiting: past its 10 seconds.
export const SILENT_MS = 15_000;
const KEY_PATH = /^(.*)\/stores\/([^/]+)\/store-key$/;
const ACCOUNT_PATH = /^(.*)\/accounts\/([^/]+)$/;
// The refusals of docs/app-website-account.md, as the app sends them, and an
// error of something in front of it.
export const ACCOUNT_REFUSALS = {
  unauthorized: [401, { error: 'unauthorized', message: 'The request is not signed for this app.' }],
  contract_unsupported: [422, { error: 'contract_unsupported', message: 'This address takes contract 2.' }],
  invalid_request: [422, { error: 'invalid_request', message: 'The request does not read.' }],
  not_found: [404, { error: 'not_found', message: 'No such account.' }],
  installation_mismatch: [403, { error: 'installation_mismatch', message: 'helpdesk_url is not the address of the installation.' }],
  website_accounts_off: [403, { error: 'website_accounts_off', message: 'This app takes no website accounts.' }],
  request_id_reused: [409, { error: 'request_id_reused', message: 'This request was taken already.' }],
  account_has_merchant: [409, { error: 'account_has_merchant', message: 'Another merchant holds this account.' }],
  account_mismatch: [409, { error: 'account_mismatch', message: 'The account is known with another creation time.' }],
  account_active: [409, { error: 'account_active', message: 'The app holds the account as active.' }],
  account_erased: [409, { error: 'account_erased', message: 'The account was erased.' }],
  rate_limited: [429, { error: 'rate_limited', message: 'Too many new accounts within the hour.' }],
  unavailable: [503, { error: 'unavailable', message: 'A base of the app does not answer now.' }],
  server_error: [502, '<html>Bad gateway</html>'],
};
// The refusals of docs/app-store-access.md §3.4, as the app sends them.
export const KEY_REFUSALS = {
  store_not_installed: [404, { error: 'store_not_installed', message: 'The store does not have the app.' }],
  account_mismatch: [403, { error: 'account_mismatch', message: 'The account is not the one provisioned for this store.' }],
  store_unavailable: [503, { error: 'store_unavailable', message: 'No key can be made now.' }],
  unauthorized: [401, { error: 'unauthorized' }],
  unprocessable: [422, { error: 'contract_unsupported', message: 'The request did not read.' }],
  rate_limited: [429, { error: 'rate_limited' }],
  server_error: [500, { error: 'internal_error' }],
};
const OTHER_SECRET = 'another-secret-the-helpdesk-was-never-given-0123456789';

// sha256=<hex HMAC-SHA256(secret, "<timestamp>.<request id>.<METHOD>.<path>.<raw body>")>
export function sign(secret, { timestamp, requestId, method, path, body = '' }) {
  return `sha256=${createHmac('sha256', secret).update(`${timestamp}.${requestId}.${String(method).toUpperCase()}.${path}.${body}`).digest('hex')}`;
}

export const storePath = (domain, suffix = '') => `/inclamo/provisioning/stores/${domain}${suffix}`;
// The agent's address, of an account of a website or of a store.
const agentPath = ({ domain, account_id: accountId }) => (accountId ? `/inclamo/provisioning/accounts/${accountId}/agent` : storePath(domain, '/agent'));

// The body of "what was read of the account's site" (docs/app-website-account.md,
// section 10, part 2), for the wish and the address it answers.
export const sitePagesBody = ({ move_site, site_url, pages, left_out = [], reason, leads_to }) => ({
  contract: 2,
  move_site,
  site_url,
  ...(pages
    ? { outcome: 'read', pages, left_out, left_out_count: left_out.length }
    : { outcome: 'unreadable', reason, ...(leads_to === undefined ? {} : { leads_to }) }),
});

// A body the helpdesk accepts, with `shop` and `admin` laid over it.
export function provisionBody(domain, { shop = {}, admin = {}, store_access_url } = {}) {
  const without = fields => Object.fromEntries(Object.entries(fields).filter(([, value]) => value !== null));
  return {
    contract: 1,
    shop: without({ domain, name: 'Stand-in Store', locale: 'en', timezone: 'Etc/UTC', ...shop }),
    admin: without({ email: 'staff@example.test', name: 'Stand-in Staff', email_verified: true, ...admin }),
    ...(store_access_url === undefined ? {} : { store_access_url }),
  };
}

// The storefront page: the snippet of docs/app-storefront-chat.md §4 with the
// two answered values, or no script at all while the app holds none.
export function storefrontPage(domain, values) {
  const embed = values
    ? `<script>
      (function (d, t) {
        var BASE_URL = ${inline(values.widget_base_url)};
        var g = d.createElement(t), s = d.getElementsByTagName(t)[0];
        g.src = BASE_URL + "/packs/js/sdk.js";
        g.async = true;
        s.parentNode.insertBefore(g, s);
        g.onload = function () {
          window.chatwootSDK.run({ websiteToken: ${inline(values.website_token)}, baseUrl: BASE_URL });
        };
      })(document, "script");
    </script>`
    : '<!-- no storefront chat -->';
  return `<!doctype html>
<html lang="en">
  <head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${html(domain)}</title></head>
  <body style="font:16px system-ui;margin:32px">
    <h1>${html(domain)}</h1>
    <p>A page of the store's site, with the store app's chat embed.</p>
    ${embed}
  </body>
</html>`;
}

const html = text => String(text).replace(/[&<>"']/g, character => `&#${character.charCodeAt(0)};`);
// A value inside an inline script: JSON, with nothing that could end the script.
const inline = value => JSON.stringify(String(value)).replace(/</g, '\\u003c');

// The body of "the store has its storefront inbox"; without an address the
// field is left out.
export const chatBody = storefrontUrl => ({ contract: 1, ...(storefrontUrl === undefined ? {} : { storefront_url: storefrontUrl }) });

// The body of a request about one shopper (docs/app-store-erasure.md §4.1):
// the shopper's email and phone as Shopify gave them, and the order ids.
export const shopperBody = ({ shopper = {}, order_ids: orderIds } = {}) => ({
  contract: 1,
  shopper,
  ...(orderIds === undefined ? {} : { order_ids: orderIds }),
});

// The body of "the store's account is connected to the agent": the pairing
// token's two fields, and `extra` laid over them (fields the contract does not
// have, such as inboxes, which the helpdesk must ignore).
export const agentBody = ({ service_url: serviceUrl, token }, extra = {}) => ({ contract: 1, service_url: serviceUrl, token, ...extra });

// The body of "let this staff member in" (docs/app-admin-entry.md §1): the
// email Shopify gave for the signed-in staff member, stated as verified, with
// `staff` laid over it; a field given as null is left out.
export const entryBody = (staff = {}) => ({
  contract: 1,
  staff: Object.fromEntries(Object.entries({ email: 'staff@example.test', email_verified: true, ...staff }).filter(([, value]) => value !== null)),
});

export function createStandInApp({ helpdeskUrl, secret, agentUrl, fetchImpl = fetch, quiet = false, now = () => Date.now(), silentMs = SILENT_MS } = {}) {
  // `chats` is what the app would keep where its theme extension reads it:
  // per store, the two widget values of the helpdesk's last answer. `keys` is
  // how the app answers each store's key requests; `keyLog` what it was asked.
  // `accounts` are the website accounts the app holds, `accountAnswers` how it
  // answers about each, and `accountLog` what it was told.
  const state = {
    log: [], chats: new Map(), keys: new Map(), keyLog: [], seenKeyRequests: new Set(),
    accounts: new Map(), accountAnswers: new Map(), accountLog: [], seenAccountRequests: new Set(),
  };
  const say = (...args) => quiet || console.log('stand-in app:', ...args);

  // Signs one call and sends it. The body is signed as the bytes that are sent.
  async function call(method, path, raw, switches = {}, waitMs = 10_000) {
    if (!secret) return { status: 503, body: { error: 'stand_in_has_no_secret' } };
    const base = String(switches.helpdesk_url || helpdeskUrl || '').replace(/\/$/, '');
    const requestId = switches.request_id || randomUUID();
    const timestamp = switches.timestamp ?? Math.floor(now() / 1000) - (switches.stale ? STALE_SECONDS : 0);
    const signature = sign(switches.wrong_signature ? OTHER_SECRET : secret, { timestamp, requestId, method, path, body: raw });
    const response = await fetchImpl(`${base}${path}`, {
      method,
      headers: {
        ...(raw ? { 'Content-Type': 'application/json' } : {}),
        'X-Inclamo-Timestamp': String(timestamp),
        'X-Inclamo-Request-Id': requestId,
        'X-Inclamo-Signature': signature,
      },
      body: raw || undefined,
      signal: AbortSignal.timeout(waitMs),
    });
    const text = await response.text();
    const body = parse(text);
    state.log.push({
      at: new Date(now()).toISOString(),
      method,
      path,
      request_id: requestId,
      status: response.status,
      ...(body?.outcome ? { outcome: body.outcome } : {}),
      ...(body?.error ? { error: body.error } : {}),
    });
    if (state.log.length > 2000) state.log.shift();
    say(`${method} ${path} answered ${response.status}`);
    return {
      status: response.status,
      body,
      retry_after: response.headers.get('retry-after'),
      provisioning: response.headers.get('x-inclamo-provisioning'),
      request_id: requestId,
    };
  }

  const calls = {
    provision: ({ domain, shop, admin, store_access_url, body, ...switches }) =>
      call('PUT', storePath(domain), JSON.stringify(body === undefined ? provisionBody(domain, { shop, admin, store_access_url }) : body), switches),
    status: ({ domain, ...switches }) => call('GET', storePath(domain), '', switches),
    removal: ({ domain, ...switches }) => call('POST', storePath(domain, '/removal'), '', switches),
    'storefront-chat': async ({ domain, storefront_url: storefrontUrl, body, ...switches }) =>
      remember(domain, await call('PUT', storePath(domain, '/storefront-chat'), JSON.stringify(body === undefined ? chatBody(storefrontUrl) : body), switches)),
    'storefront-chat-status': async ({ domain, ...switches }) => remember(domain, await call('GET', storePath(domain, '/storefront-chat'), '', switches)),
    agent: async ({ domain, account_id, service_url: serviceUrl, token, refuse, extra, body, ...switches }) => {
      let raw = body === undefined ? null : JSON.stringify(body);
      if (raw === null) {
        const pairing = token === undefined ? await mint(refuse) : { token };
        // Accounts of websites came with version 2 of the contract.
        raw = JSON.stringify(agentBody({ service_url: serviceUrl ?? pairing.service_url, token: pairing.token }, { ...(account_id ? { contract: 2 } : {}), ...extra }));
      }
      return call('PUT', agentPath({ domain, account_id }), raw, switches, 15_000);
    },
    'agent-status': ({ domain, account_id, ...switches }) => call('GET', agentPath({ domain, account_id }), '', switches),
    'agent-disconnect': ({ domain, account_id, ...switches }) => call('DELETE', agentPath({ domain, account_id }), '', switches),
    'site-pages': ({ account_id, pages, left_out, reason, leads_to, site_url, move_site, body, ...switches }) => {
      const wished = state.accountLog.findLast(entry => entry.account_id === account_id && entry.move_site);
      const about = { move_site: move_site ?? wished?.move_site ?? null, site_url: site_url === undefined ? wished?.site_url : site_url };
      const read = body === undefined ? sitePagesBody({ ...about, pages, left_out, reason, leads_to }) : body;
      return call('PUT', `/inclamo/provisioning/accounts/${account_id}/site-pages`, JSON.stringify(read), switches);
    },
    entry: ({ domain, staff, body, ...switches }) => call('POST', storePath(domain, '/entry'), JSON.stringify(body === undefined ? entryBody(staff) : body), switches),
    erasure: ({ domain, body, ...switches }) => call('POST', storePath(domain, '/erasure'), JSON.stringify(body === undefined ? { contract: 1 } : body), switches),
    'shopper-erasure': ({ domain, shopper, order_ids: orderIds, body, ...switches }) =>
      call('POST', storePath(domain, '/shoppers/erasure'), JSON.stringify(body === undefined ? shopperBody({ shopper, order_ids: orderIds }) : body), switches),
    'data-request': ({ domain, shopper, order_ids: orderIds, body, ...switches }) =>
      call('POST', storePath(domain, '/shoppers/data-request'), JSON.stringify(body === undefined ? shopperBody({ shopper, order_ids: orderIds }) : body), switches),
    'shopper-requests': ({ domain, ...switches }) => call('GET', storePath(domain, '/shoppers/requests'), '', switches),
  };

  // A one-time pairing token for the store, made immediately before the
  // request, as the app makes one with the AI service (docs/app-agent-connection.md §3.1).
  async function mint(refuse = null) {
    if (!agentUrl) throw new Error('the stand-in app has no AI service to take a pairing token from');
    const response = await fetchImpl(`${String(agentUrl).replace(/\/$/, '')}/__e2e/tokens`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ refuse }),
      signal: AbortSignal.timeout(10_000),
    });
    if (response.status !== 201) throw new Error(`the stand-in agent answered ${response.status} to a pairing token`);
    return response.json();
  }

  // Keeps the two values of an answer that carries them, as the app does
  // after the `PUT`. The store is the same store whatever the case of its letters.
  function remember(domain, answer) {
    const { website_token: websiteToken, widget_base_url: widgetBaseUrl } = answer.body || {};
    if (answer.status < 300 && websiteToken && widgetBaseUrl) state.chats.set(String(domain).toLowerCase(), { website_token: websiteToken, widget_base_url: widgetBaseUrl });
    return answer;
  }

  function storefront(request, path, response) {
    if (request.method !== 'GET') return send(response, 405, { error: 'method_not_allowed' });
    const domain = decodeURIComponent(path.slice('/storefront/'.length)).toLowerCase();
    if (!/^[a-z0-9][a-z0-9.-]*$/.test(domain)) return send(response, 404, { error: 'not_found' });
    response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    return response.end(storefrontPage(domain, state.chats.get(domain)));
  }

  // What a request of the helpdesk's is signed with: its time and id, and
  // whether the shared secret signed it within the window.
  function signatureOf(request, path, raw) {
    const timestamp = String(request.headers['x-inclamo-timestamp'] || '');
    const requestId = String(request.headers['x-inclamo-request-id'] || '');
    const given = Buffer.from(String(request.headers['x-inclamo-signature'] || ''));
    const wanted = Buffer.from(secret ? sign(secret, { timestamp, requestId, method: request.method, path, body: raw }) : '');
    const fresh = /^\d{1,12}$/.test(timestamp) && Math.abs(now() / 1000 - Number(timestamp)) <= WINDOW_SECONDS;
    return { timestamp, requestId, valid: Boolean(secret) && given.length === wanted.length && timingSafeEqual(given, wanted) && fresh };
  }

  // The helpdesk asks for a key to a store (docs/app-store-access.md §2–§3).
  function storeKey(request, path, raw, response) {
    const [, , rawDomain] = path.match(KEY_PATH);
    const domain = decodeURIComponent(rawDomain).toLowerCase();
    const { requestId, valid } = signatureOf(request, path, raw);
    const signed = valid && !state.seenKeyRequests.has(requestId);
    if (signed) state.seenKeyRequests.add(requestId);
    const asked = parse(raw) || {};
    const entry = { at: new Date(now()).toISOString(), domain, path, account_id: asked.account_id ?? null, scopes: Array.isArray(asked.scopes) ? asked.scopes : null, signed, status: null };
    state.keyLog.push(entry);
    if (state.keyLog.length > 2000) state.keyLog.shift();
    const answer = (status, body, headers = {}) => {
      entry.status = status;
      say(`key for ${domain} answered ${status}`);
      response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
      response.end(typeof body === 'string' ? body : JSON.stringify(body));
    };
    if (request.method !== 'POST') return answer(405, { error: 'method_not_allowed' });
    if (!signed) return answer(...KEY_REFUSALS.unauthorized);

    const setting = state.keys.get(domain) || { answer: 'store_not_installed' };
    const kind = setting.answer || 'grant';
    if (kind === 'silent') {
      // Logged as silent: the late answer, after the helpdesk gave up, is not what it got.
      entry.status = 'silent';
      return setTimeout(() => {
        response.writeHead(504, { 'Content-Type': 'application/json' });
        response.end(JSON.stringify({ error: 'gateway_timeout' }));
      }, silentMs);
    }
    if (kind === 'unreadable') return answer(200, '<html>not a key</html>');
    if (kind === 'grant' && setting.account_id !== undefined && asked.account_id !== setting.account_id) return answer(...KEY_REFUSALS.account_mismatch);
    if (kind !== 'grant') {
      const [status, body] = KEY_REFUSALS[kind] || KEY_REFUSALS.server_error;
      return answer(status, body, setting.retry_after && [429, 503].includes(status) ? { 'Retry-After': String(setting.retry_after) } : {});
    }
    const scopes = setting.scopes || (Array.isArray(asked.scopes) ? asked.scopes : []);
    return answer(200, {
      contract: 1,
      shop_domain: setting.shop_domain || domain,
      access_token: setting.access_token,
      expires_at: new Date(now() + (setting.expires_in ?? 3600) * 1000).toISOString(),
      scopes,
    });
  }

  // How the app answers a store's key requests from now on (see the top).
  function setKey(raw, response) {
    const { domain, ...setting } = parse(raw) || {};
    if (!domain) return send(response, 400, { error: 'domain_missing' });
    const kind = setting.answer || 'grant';
    if (kind === 'grant' && !setting.access_token) return send(response, 400, { error: 'access_token_missing' });
    if (kind !== 'grant' && kind !== 'silent' && kind !== 'unreadable' && !KEY_REFUSALS[kind]) return send(response, 400, { error: 'answer_unknown' });
    state.keys.set(String(domain).toLowerCase(), setting);
    return send(response, 204);
  }

  // The helpdesk tells of an account that belongs to a website
  // (docs/app-website-account.md).
  function websiteAccount(request, path, raw, response) {
    const segment = path.match(ACCOUNT_PATH)[2];
    const id = /^[1-9]\d{0,9}$/.test(segment) ? Number(segment) : null;
    const { timestamp, requestId, valid } = signatureOf(request, path, raw);
    const told = parse(raw) || {};
    const entry = {
      at: new Date(now()).toISOString(), account_id: id, path, request_id: requestId, timestamp: Number(timestamp) || null, fields: Object.keys(told).sort(),
      state: told.state ?? null, created_at: told.created_at ?? null, site_url: told.site_url ?? null,
      language: told.language ?? null, move_site: told.move_site ?? null, articles: told.articles ?? null, signed: valid, status: null, outcome: null,
    };
    state.accountLog.push(entry);
    if (state.accountLog.length > 2000) state.accountLog.shift();
    const answer = (status, body, headers = {}) => {
      Object.assign(entry, { status, outcome: body.outcome ?? body.error ?? null });
      say(`account ${segment} answered ${status}`);
      response.writeHead(status, { 'Content-Type': typeof body === 'string' ? 'text/html' : 'application/json', 'Cache-Control': 'no-store', ...headers });
      response.end(typeof body === 'string' ? body : JSON.stringify(body));
    };
    const refuse = (code, headers) => answer(...ACCOUNT_REFUSALS[code], headers);
    if (request.method !== 'PUT') return answer(405, { error: 'method_not_allowed' });
    if (id === null) return refuse('not_found');
    if (!valid) return refuse('unauthorized');
    if (told.contract !== 2) return refuse('contract_unsupported');
    if (!['active', 'suspended', 'erased'].includes(told.state) || Number.isNaN(Date.parse(told.created_at))) return refuse('invalid_request');
    if (told.helpdesk_url !== String(helpdeskUrl || '').replace(/\/$/, '')) return refuse('installation_mismatch');

    const setting = state.accountAnswers.get(id) || state.accountAnswers.get('*') || {};
    const kind = setting.answer || 'contract';
    if (kind === 'unreadable') return answer(200, '<html>not the app</html>');
    if (kind !== 'contract') {
      const waits = setting.retry_after !== undefined && [429, 503].includes(ACCOUNT_REFUSALS[kind][0]);
      return refuse(kind, waits ? { 'Retry-After': String(setting.retry_after) } : {});
    }
    // An exact copy only: a retry keeps its id and has a new time.
    const copy = `${requestId}.${timestamp}`;
    if (state.seenAccountRequests.has(copy)) return refuse('request_id_reused');
    state.seenAccountRequests.add(copy);
    return hold(id, told, setting, { answer, refuse });
  }

  // The contract's table: what the app holds, and what it is told.
  function hold(id, told, setting, { answer, refuse }) {
    const held = state.accounts.get(id);
    const nothing = outcome => answer(200, { contract: 2, account_id: id, outcome });
    if (held?.state === 'erased') return told.state === 'erased' ? nothing('erased') : refuse('account_erased');
    if (!held && told.state !== 'active') return nothing('none');
    if (held && Math.floor(Date.parse(held.created_at) / 1000) !== Math.floor(Date.parse(told.created_at) / 1000)) return refuse('account_mismatch');
    if (told.state === 'erased') {
      if (held.state === 'active') return refuse('account_active');
      state.accounts.set(id, { ...held, state: 'erased' });
      return nothing('erased');
    }
    const outcome = told.state === 'suspended' ? 'suspended' : { active: 'existed', suspended: 'restored' }[held?.state] || 'created';
    state.accounts.set(id, { created_at: told.created_at, state: told.state });
    return answer(outcome === 'created' ? 201 : 200, {
      contract: 2, account_id: id, outcome, state: told.state, plan: 'free', userLimit: setting.user_limit ?? 5, ...words(told, setting),
    });
  }

  // What the app says of each field that came, and of its side of the agent; the
  // articles and the wish are read, and the agent told of, with an active account only.
  function words(told, setting) {
    const said = { site_url: told.site_url ? 'taken' : 'none' };
    if (told.state === 'active') Object.assign(said, { agent: null, allowance: null });
    if (told.state === 'active' && 'articles' in told) said.articles = readable(told.articles) ? 'taken' : 'refused';
    if (told.state === 'active' && 'move_site' in told) said.move_site = told.move_site ? 'taken' : 'none';
    return Object.fromEntries(Object.entries(said).map(([name, word]) => [name, setting[name] === undefined ? word : setting[name]]).filter(([, word]) => word !== null));
  }

  // How the app answers about website accounts from now on (see the top).
  function setAccountAnswer(raw, response) {
    const { accounts, ...setting } = parse(raw) || {};
    const named = accounts === '*' ? ['*'] : accounts;
    if (!Array.isArray(named) || !named.length) return send(response, 400, { error: 'accounts_missing' });
    const kind = setting.answer || 'contract';
    if (kind !== 'contract' && kind !== 'unreadable' && !ACCOUNT_REFUSALS[kind]) return send(response, 400, { error: 'answer_unknown' });
    named.forEach(id => state.accountAnswers.set(id, setting));
    return send(response, 204);
  }

  async function control(request, path, raw, response) {
    const name = path.slice('/__e2e/'.length);
    if (name === 'log' && request.method === 'GET') return send(response, 200, { log: state.log });
    if (name === 'log' && request.method === 'DELETE') {
      state.log = [];
      return send(response, 204);
    }
    if (name === 'store-key' && request.method === 'POST') return setKey(raw, response);
    if (name === 'store-keys' && request.method === 'GET') return send(response, 200, { requests: state.keyLog });
    if (name === 'store-keys' && request.method === 'DELETE') {
      state.keyLog = [];
      return send(response, 204);
    }
    if (name === 'website-account' && request.method === 'POST') return setAccountAnswer(raw, response);
    if (name === 'website-accounts' && request.method === 'GET') {
      const held = Object.fromEntries([...state.accounts].map(([id, account]) => [id, account.state]));
      return send(response, 200, { held, requests: state.accountLog });
    }
    if (name === 'website-accounts' && request.method === 'DELETE') {
      state.accountLog = [];
      return send(response, 204);
    }
    if (request.method === 'POST' && calls[name]) {
      const asked = parse(raw);
      if (!asked?.domain && !(asked?.account_id && (name.startsWith('agent') || name === 'site-pages'))) return send(response, 400, { error: 'domain_missing' });
      return send(response, 200, await calls[name](asked));
    }
    return send(response, 404, { error: 'not_found' });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      const path = new URL(request.url, 'http://stand-in-app').pathname;
      Promise.resolve()
        .then(() => {
          if (path.startsWith('/__e2e/')) return control(request, path, raw, response);
          if (KEY_PATH.test(path)) return storeKey(request, path, raw, response);
          if (ACCOUNT_PATH.test(path)) return websiteAccount(request, path, raw, response);
          if (path.startsWith('/storefront/')) return storefront(request, path, response);
          return send(response, 404, { error: 'not_found' });
        })
        .catch(error => {
          say(`a request failed: ${error.name}`);
          if (!response.headersSent) send(response, 502, { error: 'helpdesk_unreachable' });
        });
    });
  });

  return { server, state, ...calls };
}

// A set of articles as the contract has it: whole texts, 40,000 characters
// together at most.
function readable(articles) {
  if (!Array.isArray(articles)) return false;
  const whole = articles.every(({ id, title, content }) => Number.isInteger(id) && typeof title === 'string' && typeof content === 'string');
  return whole && articles.reduce((sum, { title, content }) => sum + [...title].length + [...content].length, 0) <= 40_000;
}

function parse(text) {
  try {
    return text ? JSON.parse(text) : null;
  } catch (error) {
    return null;
  }
}

function send(response, status, body) {
  response.writeHead(status, body === undefined ? {} : { 'Content-Type': 'application/json' });
  response.end(body === undefined ? undefined : JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8091);
  const helpdeskUrl = process.env.HELPDESK_URL || 'http://rails:3000';
  const secret = (process.env.INCLAMO_APP_PROVISIONING_SECRET || '').trim();
  const agentUrl = process.env.AGENT_URL || 'http://stand-in-agent:8090';
  if (!secret) console.log('stand-in app: no INCLAMO_APP_PROVISIONING_SECRET, every call will answer 503');
  createStandInApp({ helpdeskUrl, secret, agentUrl }).server.listen(port, () => console.log(`stand-in app: listening on ${port} for ${helpdeskUrl}`));
}
