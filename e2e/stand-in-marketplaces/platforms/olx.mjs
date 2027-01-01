// OLX's side of the stand-in marketplaces (../server.mjs): signing in at
// olx.ua and the chats of a seller's account, as OLX's pages describe them
// (https://developer.olx.ua/api-reference and https://developer.olx.ua/docs).
//
// /olx stands for the whole of https://www.olx.ua, because OLX has its sign-in
// beside the Partner API: https://www.olx.ua/api/partner/threads is
// /olx/api/partner/threads here. The browser never comes: a test hands the
// address of the sign-in page to `authorize` below and gets the address OLX
// would send the seller back to.
//
// The application is the one in OLX_UA_CLIENT_ID and OLX_UA_CLIENT_SECRET, the
// same as the helpdesk's, and OLX_UA_CALLBACK_URL has the return addresses
// entered for it at OLX, separated by a space.
//
// Documented, and answered so:
//   - the sign-in page takes client_id, response_type=code, scope, state and
//     redirect_uri; the last is one of the application's return addresses and
//     is needed when it has several. The seller comes back with code and state;
//   - POST /api/open/oauth/token, JSON: grant_type, client_id, client_secret,
//     then code, scope and the redirect_uri of the sign-in page, or
//     refresh_token. The answer has access_token, expires_in, token_type, scope
//     and refresh_token;
//   - a code works once, for 10 minutes. A renewal before the access token has
//     ended returns the same token with the time left. A refresh token lives 30
//     days, and a renewal a day after it was issued brings a new one;
//   - invalid_request, invalid_grant and invalid_scope 400; invalid_client 401
//     for an application that is switched off and 400 for a wrong secret;
//     invalid_token and insufficient_scope 401;
//   - every call of the Partner API needs `Version: 2.0`, and a GET with
//     `Content-Type: application/json` is answered 400. A form of answer the
//     caller does not accept is 406, and a body that is no JSON is 400;
//   - GET /users/me, /users/{id} and /adverts/{id}, the last for the account's
//     own adverts only;
//   - GET /threads (advert_id, interlocutor_id, offset, limit), /threads/{id},
//     /threads/{id}/messages and /threads/{id}/messages/{id}. `id` is the uuid
//     or the old number. No time of the last message is in a thread;
//   - POST /threads/{id}/messages, JSON: text, and attachments as [{ url }];
//   - a file is downloaded from its `url` with the same authorization;
//   - POST /threads/{id}/commands: mark-as-read, set-favourite;
//   - the errors of the Partner API are { error: { status, title, detail,
//     validation } }, and the block of an address is a page in HTML under 403.
// Not here, because the helpdesk asks for none of it: the grant
// client_credentials, the list of adverts, deleting a message, and counting the
// requests of an address (the block is a rule of `next`, see REFUSALS).
//
// Where the pages are silent it takes the answer that is hardest on the
// helpdesk. The points a test may want both ways are in SETTINGS; the others:
//   - the token call takes a form as well as JSON, and a redirect_uri that is
//     missing or another one is an invalid_grant;
//   - the missing Version is answered { data: { error } }, as integrators saw;
//   - tokens given at an earlier sign-in go on working after a new one;
//   - a token of a switched-off application works until it ends;
//   - a chat shows once it has a message, and `limit` is cut to the page;
//   - a text over 4000 characters, more than 9 files, a file that is no JPG or
//     PNG, and an address that does not open at once are refused under 400;
//   - 429 names no time to wait unless the rule does.
//
// The control API's own fields for OLX (../server.mjs has the rest). A shop is
// an OLX account, known by its number; it has no key.
//
//   shops     { id, name, email, phone, is_business }. Answers { id, name }
//   authorize { url, shop, scope, decline, code }: the seller of `shop` opened
//             `url`, signed in and allowed the access. `scope` allows less than was
//             asked for; `code` is new, used or ended, to come back with one that is
//             no good any more; `decline: true` is a seller who did not allow it. An
//             address OLX would not accept is refused. Answers { location }
//   access    { shop, expires_in, refresh, scope, removed }: changes the access the
//             seller has given. `expires_in` is what is left of the access token, 0
//             ends it now. `refresh` is new, for a new refresh token at the next
//             renewal, or ended. `removed: true` is the application removed in the
//             seller's OLX account, or his password changed
//   application  { state }: active, inactive, or new_secret, as after "Generate new
//             secret": the secret the helpdesk has is no good any more
//   secrets   { shop }: what the helpdesk may show nobody, for a test that looks for
//             it: { application, codes, tokens }, the application's secret and every
//             code and token this account was ever given
//   reset     the settings and the application as they were at the start
//   threads   { shop, buyer: { id, name }, advert: { id, title, url, own, deleted },
//             created_at, favourite, messages }: a chat about an advert. `own: false` is
//             an advert of somebody else, which the seller wrote about; OLX shows
//             neither it nor a deleted one. The same buyer and advert again change the
//             chat. Answers { thread, shop, id, buyer, advert, messages }, `thread` being its uuid
//   messages  { thread, author, text, files, cvs, type, written_at, raw }: `author` is
//             buyer, the other person of the chat, or shop, written in the OLX app,
//             which also reads what came before. `type` gives a type nobody knows, `raw`
//             lays fields over the message as it is answered. Answers { ids }
//   open      { thread }: the seller opened the chat in the OLX app
import { randomBytes, randomUUID } from 'node:crypto';
import { STATUS_CODES } from 'node:http';
import { ControlError, allow, fileOf, oneOf, parse, seconds } from '../common.mjs';

const SITE = 'https://www.olx.ua';
const TOKEN_PATH = '/api/open/oauth/token';
const PARTNER = '/api/partner';
const SCOPES = ['v2', 'read', 'write'];
const PAGE_PARAMETERS = ['client_id', 'response_type', 'scope', 'state', 'redirect_uri'];
const CODE_LIFE = 10 * 60;
const DAY = 24 * 60 * 60;
const REFRESH_LIFE = 30 * DAY;
const TEXT_LIMIT = 4000;
const FILES_LIMIT = 9;
const PICTURES = ['image/jpeg', 'image/png'];

// How OLX behaves where its pages are silent, or where the test decides. The
// first of a list is the usual one; a number may be any from 1.
const SETTINGS = {
  // The life of the access tokens given from now on, in seconds.
  expires_in: 900,
  // Whether a renewal brings a new refresh token once a day or each time.
  refresh_token: ['daily', 'each'],
  // Whether the refresh token before the latest one still works.
  previous_refresh: ['refused', 'taken'],
  // The HTTP status of a refresh token that is no good.
  refused_refresh_status: [400, 401],
  // What the seller comes back with who declined: error=access_denied or no more than the state.
  declined: ['error', 'nothing'],
  // Whether answers are { data: ... }, as OLX's guide has them, or bare, as its reference does.
  wrapper: ['data', 'none'],
  // The chats: the latest message first, the newest chat first, or the oldest chat first.
  thread_order: ['changed', 'created', 'oldest'],
  message_order: ['oldest', 'newest'],
  // The most chats, or messages, one answer holds.
  page: 50,
  // Whether reading the messages of a chat marks them as read.
  reading: ['marks_nothing', 'marks_read'],
  // What becomes of `offset` and `limit` for the messages of a chat, which OLX does not name.
  message_paging: ['taken', 'ignored', 'refused'],
  // What total_count counts: every message, or those of the other person.
  total_count: ['all', 'received'],
  // The status of an advert that is somebody else's or was deleted.
  hidden_advert: [404, 403],
  // Whether the answer to a message sent holds that message.
  sent_answer: ['message', 'empty'],
  // What becomes of the phones and links in a message sent.
  contacts: ['kept', 'removed'],
  // The clock of created_at, which names no zone.
  zone: ['Europe/Kyiv', 'UTC'],
};
const usual = () => Object.fromEntries(Object.entries(SETTINGS).map(([name, values]) => [name, Array.isArray(values) ? values[0] : values]));

const CALLS = {
  me: ['GET', /^\/users\/me$/],
  user: ['GET', /^\/users\/(\d+)$/],
  advert: ['GET', /^\/adverts\/(\d+)$/],
  threads: ['GET', /^\/threads$/],
  thread: ['GET', /^\/threads\/([^/]+)$/],
  messages: ['GET', /^\/threads\/([^/]+)\/messages$/],
  message: ['GET', /^\/threads\/([^/]+)\/messages\/([^/]+)$/],
  attachment: ['GET', /^\/threads\/([^/]+)\/messages\/([^/]+)\/attachments\/(\d+)$/],
  send_message: ['POST', /^\/threads\/([^/]+)\/messages$/],
  commands: ['POST', /^\/threads\/([^/]+)\/commands$/],
};
// One address of OLX, told apart by the grant: a code, a renewal, anything else.
const GRANTS = { authorization_code: 'exchange', refresh_token: 'renew' };
const TOKEN_CALLS = ['exchange', 'renew', 'token'];
// The parameters the log shows; anything else in a query is not repeated.
const PARAMETERS = ['advert_id', 'interlocutor_id', 'offset', 'limit'];

// --- OLX's refusals --------------------------------------------------------------

// Of the sign-in, and of a token.
const denied = (status, error, description, title) => ({
  status,
  body: { error, error_description: description, ...(title && { error_human_title: title }) },
  reason: description,
});
// Of the Partner API.
const failed = (status, detail = STATUS_CODES[status], validation = null) => ({
  status,
  body: { error: { status, title: validation ? 'Invalid request' : STATUS_CODES[status], detail, ...(validation && { validation }) } },
  reason: validation?.[0].detail ?? detail,
});
const invalid = (field, detail) => failed(400, 'Data validation error occurred', [{ field, title: detail, detail }]);

const badCode = () => denied(400, 'invalid_grant', "Authorization code doesn't exist or is invalid for the client");
const badRefresh = status => denied(status, 'invalid_grant', 'Invalid refresh token', 'Provided authorization credentials are invalid or expired.');
const badToken = () => denied(401, 'invalid_token', 'The access token provided is invalid');

// The page of the network in front of OLX, for an address that asked too much.
const blocked = () => ({
  status: 403,
  headers: { 'Content-Type': 'text/html' },
  body: Buffer.from(`<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN" "http://www.w3.org/TR/html4/loose.dtd">
<HTML><HEAD><TITLE>ERROR: The request could not be satisfied</TITLE></HEAD><BODY>
<H1>403 ERROR</H1>
<H2>The request could not be satisfied.</H2>
<HR noshade size="1px">
Request blocked. We can't connect to the server for this app or website at this time.
<PRE>
Generated by cloudfront (CloudFront)
Request ID: ${randomBytes(20).toString('base64url')}==
</PRE>
</BODY></HTML>
`),
  reason: 'The request could not be satisfied',
});

// What a rule of `next` may name as its `error`; `*` with `blocked` is the block.
const REFUSALS = {
  blocked,
  forbidden: () => failed(403),
  inactive_client: () => denied(401, 'invalid_client', 'Client is not active'),
  insufficient_scope: () => denied(401, 'insufficient_scope', 'The request requires higher privileges than provided by the access token', 'Insufficient scope.'),
  invalid_client: () => denied(400, 'invalid_client', 'The client credentials are invalid'),
  invalid_grant: (call, status) => (call === 'renew' ? badRefresh(status) : badCode()),
  invalid_scope: () => denied(400, 'invalid_scope', 'The scope requested is invalid for this client'),
  invalid_token: badToken,
  unauthorized_client: () => denied(400, 'unauthorized_client', 'The grant type is unauthorized for this client_id', 'Unauthorized client.'),
};

// A parameter OLX would not understand.
class BadParameter extends Error {}

const newSecret = () => randomBytes(20).toString('hex');
const isJson = headers => /^application\/json\b/i.test(headers['content-type'] ?? '');
const words = text => String(text).split(/\s+/).filter(Boolean);
// Whether an `Accept` allows an answer of this type; without one everything goes.
const accepts = (accept, type) =>
  !accept || accept.split(',').some(one => ['*/*', `${type.split('/')[0]}/*`, type].includes(one.split(';')[0].trim().toLowerCase()));
const withoutContacts = text => text.replace(/https?:\/\/\S+|\+?\d[\d ()-]{7,}\d/g, '***');

function create({ publicUrl, now, env = {} }) {
  // One row of numbers for accounts, buyers, adverts, chats and messages: they
  // are new after a restart of the stand-in too.
  let sequence = Math.floor(now() / 1000);
  const nextNumber = () => (sequence += 1);
  const application = {
    id: env.OLX_UA_CLIENT_ID,
    secret: env.OLX_UA_CLIENT_SECRET,
    callbacks: words(env.OLX_UA_CALLBACK_URL ?? ''),
    state: 'active',
  };
  const shops = new Map(); // id -> { id, name, email, phone, is_business, created }
  const codes = new Map(); // code -> { shop, scopes, redirect_uri, ends, used }
  // What a seller has given: { shop, scopes, token, ends, refreshes, renew_refresh, removed },
  // `refreshes` being [{ token, issued, ended }], the latest last.
  const accesses = [];
  const tokens = new Map(); // every access and refresh token -> its access
  const people = new Map(); // id -> { id, name }
  const adverts = new Map(); // id -> { id, shop, title, url, own, deleted, created }
  const threads = []; // { id, uuid, shop, buyer, advert, created, favourite, messages }
  const settings = usual();

  const at = () => Math.floor(now() / 1000);
  const written = time => new Date(time * 1000).toLocaleString('sv-SE', { timeZone: settings.zone });
  const inOrder = messages => [...messages].sort((a, b) => a.at - b.at || a.id - b.id);
  const wrapped = data => ({ status: 200, body: settings.wrapper === 'data' ? { data } : data });

  // --- signing in --------------------------------------------------------------

  function addRefresh(access) {
    const token = newSecret();
    access.refreshes.push({ token, issued: at(), ended: false });
    access.renew_refresh = false;
    tokens.set(token, access);
  }

  function addToken(access) {
    Object.assign(access, { token: newSecret(), ends: at() + settings.expires_in });
    tokens.set(access.token, access);
  }

  const tokenAnswer = access => ({
    status: 200,
    body: {
      access_token: access.token,
      expires_in: access.ends - at(),
      token_type: 'bearer',
      scope: access.scopes.join(' '),
      refresh_token: access.refreshes.at(-1).token,
    },
  });

  function exchange({ code, scope, redirect_uri: redirectUri }) {
    if (!code) return denied(400, 'invalid_request', 'Missing parameter: "code" is required');
    const asked = scope === undefined ? SCOPES : words(scope);
    if (asked.some(one => !SCOPES.includes(one))) return REFUSALS.invalid_scope();
    const found = codes.get(code);
    if (!found || found.used || at() >= found.ends) return badCode();
    if (found.redirect_uri !== null && redirectUri !== found.redirect_uri) {
      return denied(400, 'invalid_grant', 'The redirect URI is missing or is not the one of the authorization request');
    }
    found.used = true;
    const access = { shop: found.shop, scopes: found.scopes.filter(one => asked.includes(one)), refreshes: [], removed: false };
    accesses.push(access);
    addToken(access);
    addRefresh(access);
    return tokenAnswer(access);
  }

  function renew({ refresh_token: token }) {
    if (!token) return denied(400, 'invalid_request', 'Missing parameter: "refresh_token" is required');
    const access = tokens.get(token);
    const given = access?.refreshes.find(one => one.token === token);
    const latest = access?.refreshes.at(-1);
    const good = given && !access.removed && !given.ended && at() < given.issued + REFRESH_LIFE && (given === latest || settings.previous_refresh === 'taken');
    if (!good) return badRefresh(settings.refused_refresh_status);
    if (at() >= access.ends) addToken(access);
    if (access.renew_refresh || settings.refresh_token === 'each' || at() >= latest.issued + DAY) addRefresh(access);
    return tokenAnswer(access);
  }

  function token(call, body) {
    if (!body.grant_type) return denied(400, 'invalid_request', 'The grant type was not specified in the request');
    const known = application.id && String(body.client_id) === application.id;
    if (known && application.state === 'inactive') return REFUSALS.inactive_client();
    if (!known || body.client_secret !== application.secret || application.state === 'new_secret') return REFUSALS.invalid_client();
    if (call === 'token') return REFUSALS.unauthorized_client();
    return call === 'exchange' ? exchange(body) : renew(body);
  }

  function tokenBody({ headers, raw }) {
    const text = raw.toString('utf8');
    const data = isJson(headers) ? parse(text) : Object.fromEntries(new URLSearchParams(text));
    return data && typeof data === 'object' ? data : {};
  }

  // --- OLX's own form of an account, a chat and a message --------------------------

  const accountAnswer = shop => ({
    id: Number(shop.id),
    email: shop.email,
    status: 'confirmed',
    name: shop.name,
    phone: shop.phone,
    phone_login: shop.phone,
    created_at: written(shop.created),
    last_login_at: written(shop.created),
    avatar: null,
    is_business: shop.is_business,
  });

  const advertAnswer = advert => ({
    id: advert.id,
    status: 'active',
    url: advert.url,
    created_at: written(advert.created),
    activated_at: written(advert.created),
    valid_to: written(advert.created + 30 * DAY),
    title: advert.title,
    description: `About ${advert.title}`,
    category_id: 1,
    advertiser_type: 'business',
    external_id: null,
    external_url: null,
    contact: { name: shops.get(advert.shop).name, phone: shops.get(advert.shop).phone },
    location: { city_id: 1, district_id: null },
    images: [],
    price: { value: 100, currency: 'UAH', negotiable: false, trade: false, budget: false },
    salary: null,
    attributes: [],
    courier: null,
  });

  const threadAnswer = thread => ({
    id: thread.id,
    uuid: thread.uuid,
    advert_id: thread.advert.id,
    interlocutor_id: thread.buyer.id,
    total_count: thread.messages.filter(({ type }) => settings.total_count === 'all' || type === 'received').length,
    unread_count: thread.messages.filter(message => !message.read).length,
    created_at: written(thread.created ?? inOrder(thread.messages)[0].at),
    is_favourite: thread.favourite,
  });

  // `byUuid` is the answer to a message sent to a chat named by its uuid, which
  // leaves the old number out.
  const messageAnswer = (thread, message, { byUuid = false } = {}) => ({
    id: message.id,
    uuid: message.uuid,
    ...(!byUuid && { thread_id: thread.id }),
    thread_uuid: thread.uuid,
    created_at: written(message.at),
    type: message.type,
    text: message.text,
    is_read: message.read,
    attachments: message.files.length
      ? message.files.map(({ name }, index) => ({ name, url: `${publicUrl}/olx${PARTNER}/threads/${thread.uuid}/messages/${message.uuid}/attachments/${index}` }))
      : null,
    cvs: message.cvs.map(({ name, uid }) => ({ name, url: `${publicUrl}/olx/cv/${uid}/${encodeURIComponent(name)}` })),
    ...message.raw,
  });

  function addMessage(thread, { author, type = author === 'shop' ? 'sent' : 'received', text = null, files = [], cvs = [], at: time = at(), raw = null }) {
    const message = { id: nextNumber(), uuid: randomUUID(), author, type, text, files, cvs: cvs.map(file => ({ ...file, uid: randomUUID() })), at: time, read: author === 'shop', raw };
    thread.messages.push(message);
    return message;
  }

  const readAll = thread => thread.messages.forEach(message => Object.assign(message, { read: true }));

  // --- reading -----------------------------------------------------------------

  const whole = (query, name, { usual: value, min = 0 }) => {
    if (!query.has(name)) return value;
    if (!/^\d+$/.test(query.get(name)) || Number(query.get(name)) < min) throw new BadParameter(name);
    return Number(query.get(name));
  };

  function page(rows, query) {
    const offset = whole(query, 'offset', { usual: 0 });
    const limit = Math.min(whole(query, 'limit', { usual: settings.page, min: 1 }), settings.page);
    return rows.slice(offset, offset + limit);
  }

  function threadList(shop, query) {
    const advert = whole(query, 'advert_id', { usual: null });
    const buyer = whole(query, 'interlocutor_id', { usual: null });
    const found = threads.filter(
      thread => thread.shop === shop && thread.messages.length && (advert === null || thread.advert.id === advert) && (buyer === null || thread.buyer.id === buyer)
    );
    const changed = thread => inOrder(thread.messages).at(-1);
    const orders = {
      changed: (a, b) => changed(b).at - changed(a).at || changed(b).id - changed(a).id,
      created: (a, b) => b.id - a.id,
      oldest: (a, b) => a.id - b.id,
    };
    return wrapped(page(found.sort(orders[settings.thread_order]), query).map(threadAnswer));
  }

  function messageList(thread, query) {
    const paged = ['offset', 'limit'].find(name => query.has(name));
    if (paged && settings.message_paging === 'refused') throw new BadParameter(paged);
    const messages = inOrder(thread.messages);
    if (settings.message_order === 'newest') messages.reverse();
    const asked = settings.message_paging === 'taken' ? query : new URLSearchParams();
    const answer = wrapped(page(messages, asked).map(message => messageAnswer(thread, message)));
    if (settings.reading === 'marks_read') readAll(thread);
    return answer;
  }

  // --- sending -----------------------------------------------------------------

  // A file as OLX gets it from the address it was given: no sign-in goes with
  // the request and no redirect is followed. Null when it does not open.
  async function fetched(address) {
    try {
      const response = await fetch(address, { redirect: 'error', signal: AbortSignal.timeout(5_000) });
      if (!response.ok) return null;
      const name = decodeURIComponent(new URL(address).pathname.split('/').at(-1));
      return { name, content_type: String(response.headers.get('content-type')).split(';')[0], bytes: Buffer.from(await response.arrayBuffer()) };
    } catch (error) {
      return null;
    }
  }

  async function send(thread, { body, sending, byUuid }) {
    if (typeof body.text !== 'string' || !body.text.trim()) return invalid('text', 'This value should not be blank.');
    if ([...body.text].length > TEXT_LIMIT) return invalid('text', `This value is too long. It should have ${TEXT_LIMIT} characters or less.`);
    const attachments = body.attachments ?? [];
    if (!Array.isArray(attachments) || attachments.some(one => typeof one?.url !== 'string')) return invalid('attachments', 'This value is not valid.');
    if (attachments.length > FILES_LIMIT) return invalid('attachments', `This collection should contain ${FILES_LIMIT} elements or less.`);
    const files = await Promise.all(attachments.map(({ url }) => fetched(url)));
    // The list `sent` tells what OLX got from each address.
    files.forEach((file, index) => file && Object.assign(sending.files[index], { name: file.name, content_type: file.content_type, size: file.bytes.length }));
    if (files.some(file => !file || !PICTURES.includes(file.content_type))) return invalid('attachments', 'This file could not be used.');
    const text = settings.contacts === 'kept' ? body.text : withoutContacts(body.text);
    const message = addMessage(thread, { author: 'shop', text, files });
    const answer = settings.sent_answer === 'message' ? wrapped(messageAnswer(thread, message, { byUuid })) : { status: 200 };
    return { ...answer, message_id: message.uuid };
  }

  function command(thread, body) {
    if (body.command === 'mark-as-read') readAll(thread);
    else if (body.command === 'set-favourite' && typeof body.is_favourite === 'boolean') thread.favourite = body.is_favourite;
    else return invalid(body.command === 'set-favourite' ? 'is_favourite' : 'command', 'This value is not valid.');
    return { status: 204 };
  }

  // --- what server.mjs asks for ------------------------------------------------

  const isNamed = name => one => one.uuid === name || String(one.id) === name;

  function identify(asked) {
    const query = Object.fromEntries([...asked.query].filter(([name]) => PARAMETERS.includes(name)));
    if (asked.method === 'POST' && asked.path === TOKEN_PATH) {
      const body = tokenBody(asked);
      const call = GRANTS[body.grant_type] ?? 'token';
      const shop = call === 'exchange' ? codes.get(body.code)?.shop : tokens.get(body.refresh_token)?.shop;
      return { call, body, shop, query };
    }
    if (asked.method === 'GET' && asked.path.startsWith('/cv/')) {
      const uid = asked.path.split('/')[2];
      const thread = threads.find(one => one.messages.some(message => message.cvs.some(cv => cv.uid === uid)));
      return { call: 'cv', file: thread?.messages.flatMap(message => message.cvs).find(cv => cv.uid === uid), shop: thread?.shop, thread: thread?.uuid, query };
    }
    const path = asked.path.startsWith(`${PARTNER}/`) ? asked.path.slice(PARTNER.length) : '';
    const [call = null, [, pattern] = []] = Object.entries(CALLS).find(([, [method, one]]) => method === asked.method && one.test(path)) ?? [];
    const names = call ? path.match(pattern).slice(1) : [];
    const given = String(asked.headers.authorization ?? '').match(/^Bearer (.+)$/)?.[1];
    const access = tokens.get(given);
    // A token that has ended is still known by its seller in the lists.
    const lives = Boolean(access && access.token === given && !access.removed && at() < access.ends);
    const thread = path.startsWith('/threads/') ? threads.find(one => one.shop === access?.shop && isNamed(names[0])(one)) : undefined;
    const named = { call, access, lives, names, room: thread, shop: access?.shop, thread: thread?.uuid, query };
    if (asked.method !== 'POST') return named;
    const data = isJson(asked.headers) ? parse(asked.raw.toString('utf8')) : null;
    named.body = data && typeof data === 'object' ? data : null;
    named.byUuid = thread?.uuid === names[0];
    if (call === 'send_message') {
      const attachments = Array.isArray(named.body?.attachments) ? named.body.attachments : [];
      named.sending = { text: named.body?.text ?? null, files: attachments.map(one => ({ url: one?.url ?? null, name: null, content_type: null, size: null })) };
    }
    return named;
  }

  // Why the Partner API lets a call no further, or null.
  function stopped({ method, headers }, { call, access, lives, body }) {
    if (!headers.version) return { ...failed(400), body: { data: failed(400, 'Missing required header').body } };
    if (headers.version !== '2.0') return failed(400, 'Unknown version');
    if (method === 'GET' && isJson(headers)) return failed(400);
    if (!accepts(headers.accept, call === 'attachment' ? 'application/octet-stream' : 'application/json')) return failed(406);
    if (!lives) return badToken();
    if (!['v2', method === 'GET' ? 'read' : 'write'].every(scope => access.scopes.includes(scope))) return REFUSALS.insufficient_scope();
    if (method === 'POST' && !isJson(headers)) return failed(415);
    return method === 'POST' && !body ? { ...failed(400), body: { data: failed(400, 'Error while decoding JSON data: Syntax error').body } } : null;
  }

  const found = (value, answer) => (value ? answer(value) : failed(404));

  function read(asked, { call, access, names, room }) {
    const message = names[1] && room.messages.find(isNamed(names[1]));
    if (call === 'me') return wrapped(accountAnswer(shops.get(access.shop)));
    if (call === 'user') return found(people.get(names[0]) ?? shops.get(names[0]), ({ id, name }) => wrapped({ id: Number(id), name, avatar: null }));
    if (call === 'advert') {
      const advert = adverts.get(names[0]);
      // Its reference and its guide agree on `data` here.
      if (advert?.shop !== access.shop || !advert.own || advert.deleted) return failed(settings.hidden_advert);
      return { status: 200, body: { data: advertAnswer(advert) } };
    }
    if (call === 'threads') return threadList(access.shop, asked.query);
    if (call === 'thread') return wrapped(threadAnswer(room));
    if (call === 'messages') return messageList(room, asked.query);
    if (call === 'message') return found(message, () => wrapped(messageAnswer(room, message)));
    const file = message?.files[Number(names[2])];
    if (!file || file.missing) return failed(404, 'Attachment not found');
    return { status: 200, body: file.bytes, headers: { 'Content-Type': 'application/octet-stream' } };
  }

  function perform(asked, named) {
    const { call, body, room, file } = named;
    if (!call) return failed(404);
    if (TOKEN_CALLS.includes(call)) return token(call, body);
    if (call === 'cv') return file && !file.missing ? { status: 200, body: file.bytes, headers: { 'Content-Type': file.content_type } } : failed(404);
    const refused = stopped(asked, named);
    if (refused) return refused;
    if (asked.path.startsWith(`${PARTNER}/threads/`) && !room) return failed(404);
    if (call === 'send_message') return send(room, named);
    if (call === 'commands') return command(room, body);
    try {
      return read(asked, named);
    } catch (error) {
      if (error instanceof BadParameter) return invalid(error.message, 'This value is not valid.');
      throw error;
    }
  }

  function refusal({ error, status, message }, { call }) {
    if (error) return REFUSALS[error](call, status ?? settings.refused_refresh_status);
    if (!status) return TOKEN_CALLS.includes(call) ? REFUSALS.invalid_grant(call, settings.refused_refresh_status) : failed(403, message);
    return status === 401 && !message ? badToken() : failed(status, message);
  }

  const throttled = ({ retry_after: wait = null }) => ({ ...failed(429), headers: wait === null ? {} : { 'Retry-After': String(wait) } });

  // --- the control API ---------------------------------------------------------

  const knownShop = id => {
    if (!shops.has(String(id))) throw new ControlError('no such shop');
    return shops.get(String(id));
  };
  const knownThread = uuid => {
    const thread = threads.find(one => one.uuid === uuid);
    if (!thread) throw new ControlError('no such thread');
    return thread;
  };
  const number = (value, name) => {
    if (!/^[1-9]\d{0,14}$/.test(String(value))) throw new ControlError(`${name} is a number`);
    return Number(value);
  };
  const scopesOf = text => {
    const asked = words(text);
    asked.forEach(one => oneOf(one, SCOPES, 'a scope'));
    return SCOPES.filter(one => asked.includes(one));
  };

  // What the sign-in page was asked for: { redirect_uri, state, scopes }, or a
  // refusal that names the parameter and never its value.
  function signInPage(address) {
    if (!application.id || !application.secret || !application.callbacks.length) {
      throw new ControlError('the stand-in has no application: set OLX_UA_CLIENT_ID, OLX_UA_CLIENT_SECRET and OLX_UA_CALLBACK_URL');
    }
    if (!URL.canParse(address)) throw new ControlError('url is the address of the sign-in page');
    const url = new URL(address);
    if (![SITE, `${publicUrl}/olx`].some(site => [`${site}/oauth/authorize/`, `${site}/oauth/authorize`].includes(`${url.origin}${url.pathname}`))) {
      throw new ControlError('this is not the sign-in page of OLX');
    }
    const asked = Object.fromEntries(url.searchParams);
    const unknown = Object.keys(asked).find(name => !PAGE_PARAMETERS.includes(name));
    if (unknown) throw new ControlError(`the sign-in page has no parameter ${unknown}`);
    if (asked.client_id !== application.id) throw new ControlError('client_id: not the application of the stand-in');
    if (application.state === 'inactive') throw new ControlError('the application is switched off');
    if (asked.response_type !== 'code') throw new ControlError('response_type is code');
    if (asked.redirect_uri === undefined && application.callbacks.length > 1) throw new ControlError('redirect_uri is needed: the application has several');
    if (asked.redirect_uri !== undefined && !application.callbacks.includes(asked.redirect_uri)) throw new ControlError('redirect_uri: not a return address of the application');
    return { redirect_uri: asked.redirect_uri ?? null, state: asked.state, scopes: scopesOf(asked.scope ?? SCOPES.join(' ')) };
  }

  const own = {
    authorize(data) {
      allow(data, ['url', 'shop', 'scope', 'decline', 'code']);
      const asked = signInPage(data.url);
      const kind = oneOf(data.code ?? 'new', ['new', 'used', 'ended'], 'code');
      const location = new URL(asked.redirect_uri ?? application.callbacks[0]);
      if (data.decline) {
        if (settings.declined === 'error') location.searchParams.set('error', 'access_denied');
      } else {
        const { id: shop } = knownShop(data.shop);
        const allowed = data.scope === undefined ? SCOPES : scopesOf(data.scope);
        const code = newSecret();
        codes.set(code, {
          shop,
          scopes: asked.scopes.filter(one => allowed.includes(one)),
          redirect_uri: asked.redirect_uri,
          ends: at() + (kind === 'ended' ? 0 : CODE_LIFE),
          used: kind === 'used',
        });
        location.searchParams.set('code', code);
      }
      if (asked.state !== undefined) location.searchParams.set('state', asked.state);
      return { location: location.toString() };
    },

    access(data) {
      allow(data, ['shop', 'expires_in', 'refresh', 'scope', 'removed']);
      const { id } = knownShop(data.shop);
      const given = accesses.filter(access => access.shop === id && !access.removed);
      if (!given.length) throw new ControlError('nobody has signed in as this shop');
      if (data.expires_in !== undefined && !(Number.isInteger(data.expires_in) && data.expires_in >= 0)) throw new ControlError('expires_in is a whole number of seconds');
      if (data.refresh !== undefined) oneOf(data.refresh, ['new', 'ended'], 'refresh');
      const scopes = data.scope === undefined ? null : scopesOf(data.scope);
      given.forEach(access => {
        if (data.expires_in !== undefined) access.ends = at() + data.expires_in;
        if (data.refresh === 'new') access.renew_refresh = true;
        if (data.refresh === 'ended') access.refreshes.forEach(one => Object.assign(one, { ended: true }));
        if (scopes) access.scopes = scopes;
        if (data.removed) access.removed = true;
      });
      return { shop: id, changed: given.length };
    },

    secrets(data) {
      allow(data, ['shop']);
      const { id } = knownShop(data.shop);
      const ofShop = given => [...given].filter(([, { shop }]) => shop === id).map(([value]) => value);
      return { application: application.secret, codes: ofShop(codes), tokens: ofShop(tokens) };
    },

    application(data) {
      allow(data, ['state']);
      application.state = oneOf(data.state, ['active', 'inactive', 'new_secret'], 'state');
      return { state: application.state };
    },

    reset(data) {
      allow(data, []);
      application.state = 'active';
      return { ...Object.assign(settings, usual()) };
    },

    open(data) {
      allow(data, ['thread']);
      const thread = knownThread(data.thread);
      readAll(thread);
      return { thread: thread.uuid };
    },
  };

  const control = {
    own,
    usual: () => Object.assign(settings, usual()),

    shops(data) {
      allow(data, ['id', 'name', 'email', 'phone', 'is_business']);
      const id = String(data.id === undefined ? nextNumber() : number(data.id, 'the id of a shop'));
      const shop = shops.get(id) ?? { id, name: `Seller ${id}`, email: `seller-${id}@example.test`, phone: '+15005550198', is_business: true, created: at() };
      shops.set(id, Object.assign(shop, { ...data, id }));
      return { id, name: shop.name };
    },

    threads(data) {
      allow(data, ['shop', 'buyer', 'advert', 'created_at', 'favourite', 'messages']);
      const { id: shop } = knownShop(data.shop);
      allow(data.buyer ?? {}, ['id', 'name']);
      allow(data.advert ?? {}, ['id', 'title', 'url', 'own', 'deleted']);
      const buyerId = data.buyer?.id === undefined ? nextNumber() : number(data.buyer.id, 'the id of a buyer');
      const advertId = data.advert?.id === undefined ? nextNumber() : number(data.advert.id, 'the id of an advert');
      if (adverts.has(String(advertId)) && adverts.get(String(advertId)).shop !== shop) throw new ControlError('this advert is of another shop');
      const buyer = Object.assign(people.get(String(buyerId)) ?? { name: `Buyer ${buyerId}` }, data.buyer, { id: buyerId });
      const advert = Object.assign(
        adverts.get(String(advertId)) ?? { shop, title: `Advert ${advertId}`, url: `${SITE}/d/uk/obyavlenie/ID${advertId}.html`, own: true, deleted: false, created: at() },
        data.advert,
        { id: advertId }
      );
      people.set(String(buyerId), buyer);
      adverts.set(String(advertId), advert);
      let thread = threads.find(one => one.shop === shop && one.buyer.id === buyerId && one.advert.id === advertId);
      if (!thread) {
        thread = { id: nextNumber(), uuid: randomUUID(), shop, buyer, advert, created: null, favourite: false, messages: [] };
        threads.push(thread);
      }
      if (data.created_at !== undefined) thread.created = seconds(data.created_at, 'created_at');
      thread.favourite = data.favourite ?? thread.favourite;
      const messages = (data.messages ?? []).flatMap(one => control.messages({ ...(typeof one === 'string' ? { text: one } : one), thread: thread.uuid }).ids);
      const { title, url } = advert;
      return { thread: thread.uuid, shop, id: thread.id, buyer: { ...buyer }, advert: { id: advertId, title, url }, messages };
    },

    messages(data) {
      allow(data, ['thread', 'author', 'text', 'files', 'cvs', 'type', 'written_at', 'raw']);
      const thread = knownThread(data.thread);
      const author = oneOf(data.author ?? 'buyer', ['buyer', 'shop'], 'author');
      const { text, type, raw } = data;
      const files = (data.files ?? []).map(fileOf);
      const cvs = (data.cvs ?? []).map(fileOf);
      if (text === undefined && !files.length && !cvs.length && !type && !raw) throw new ControlError('a message needs a text or files');
      const time = data.written_at === undefined ? undefined : seconds(data.written_at, 'written_at');
      if (author === 'shop') readAll(thread);
      return { ids: [addMessage(thread, { author, type, text, files, cvs, at: time, raw }).uuid] };
    },

    edit() {
      throw new ControlError('a message cannot be corrected on OLX');
    },

    dialog({ thread }) {
      return inOrder(knownThread(thread).messages).map(message => ({
        id: message.uuid,
        author: message.author,
        type: message.type,
        text: message.text,
        files: message.files.map(file => ({ name: file.name, content_type: file.content_type, size: file.bytes.length })),
        written_at: new Date(message.at * 1000).toISOString().replace('.000', ''),
        read: message.read,
      }));
    },

    settings(data) {
      allow(data, Object.keys(SETTINGS));
      Object.entries(data).forEach(([name, value]) => {
        if (Array.isArray(SETTINGS[name])) oneOf(value, SETTINGS[name], name);
        else if (!(Number.isInteger(value) && value > 0)) throw new ControlError(`${name} is a whole number from 1`);
      });
      return { ...Object.assign(settings, data) };
    },
  };

  return { identify, perform, refusal, throttled, control };
}

export const olx = { key: 'olx', calls: [...TOKEN_CALLS, ...Object.keys(CALLS), 'cv'], refusals: Object.keys(REFUSALS), create };
