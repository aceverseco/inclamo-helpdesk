// monomarket's side of the stand-in marketplaces (../server.mjs): the requests
// of monomarket's support as its Seller API describes them (the reference of
// 23.10.2026, the section of support requests).
//
// The reference names no address of the API. /monomarket stands for the whole
// of it, so /v1/support-requests is /monomarket/v1/support-requests here.
//
// Documented, and answered so:
//   - `Authorization: Bearer <key>`. 401 without a key and for one that is
//     wrong, ended or revoked; 403 for a forbidden action. A key has no scopes.
//     A shop has at most two keys: making the second leaves the first seven days;
//   - errors are application/problem+json { type, title, status, detail };
//   - each call has its own limit in a minute: the list 60, one request 60, its
//     messages 120, sending 30. A successful answer has X-RateLimit-Limit,
//     -Remaining and -Reset; beyond the limit 429 with a Retry-After of at most 60;
//   - GET /v1/support-requests: status (OPEN or CLOSED), limit (20, 1 to 100),
//     cursor, the newest first. The answer is { items, self, prev, next }, without
//     prev on the first page and next on the last. A cursor is opaque and remembers
//     the status and the limit; another status beside it is answered 400;
//   - GET /v1/support-requests/{id}, 404 for one that is not the shop's;
//   - GET /v1/support-requests/{id}/messages: limit and cursor as above. The
//     name and the type of a file are null unless it came through the API;
//   - POST /v1/support-requests/{id}/messages: { message } of 1 to 1000
//     characters and no other field, or a form with the JSON in `payload` and up
//     to ten PNG, JPEG, WebP or PDF files of 5 MB in `files`. 201 with Location.
//     409 for a closed request, whose `payload.reopenableInCabinet` says whether it
//     can still be opened again; 413, 415, 422 for a file that does not pass; one bad
//     file, and nothing is sent;
//   - a closed request is opened again only in the cabinet, within 14 days, with
//     a message that says so (isReopeningMessage).
// Not here, because the helpdesk asks for none of it: `search`, opening a
// request, the topics, and everything the same key opens beside the requests
// (orders, returns, cancellations). A call for any of these is answered 404 and
// stands in the list of calls with its path.
//
// Where the reference is silent it takes the answer that is hardest on the
// helpdesk. The points a test may want both ways are in SETTINGS; the others:
//   - an unknown parameter is answered 400, and so are another limit beside a
//     cursor and an eleventh file;
//   - characters are counted as UTF-16 does;
//   - a file is looked at: one whose bytes are not of its type is answered 422;
//   - the calls beyond a limit do not count, and a minute begins with the first call.
//
// The control API's own fields for monomarket (../server.mjs has the rest):
//
//   shops     { id, key, name, rights, ends_at }: `id` is ours, no answer names it.
//             `rights` of the key: write, which is all a key can do, none, for one
//             that is answered 403, or revoked. `ends_at` is when the key ends. The
//             same id with another key gives the shop its second one; without a key
//             the rest is for all its keys. Answers { id, name }
//   threads   { shop, id, title, order, merchant_order, product, initiator, topic,
//             subtopic, created_at, raw, messages }: a request. `initiator` is support
//             or shop, `created_at: null` a request that does not say when it was
//             made. The same id again changes it. Answers { thread, shop, id, messages },
//             `thread` being its id
//   messages  { thread, author, author_name, text, files, written_at, raw }: `author`
//             is support, or shop for one written in the cabinet. `author_name: null`
//             and `written_at: null` are for what monomarket may leave out; `raw` lays
//             fields over the message as it is answered. Nobody writes into a closed
//             request. Answers { ids }
//   close     { thread, at }: the support closed the request, now or at that time
//   reopen    { thread, text, files, author_name, written_at }: the shop opened it
//             again in the cabinet. Answers { ids }
//   remove    { thread }: the request is not among those of the shop any more
//   reset     the settings as they were at the start, and nothing counted
import { randomUUID } from 'node:crypto';
import { ControlError, allow, fileOf, oneOf, parse, seconds } from '../common.mjs';

const REQUESTS = '/v1/support-requests';
const RIGHTS = ['write', 'none', 'revoked'];
const SIDES = { support: 'SUPPORT', shop: 'MERCHANT' };
const DAY = 86_400;
const WINDOW = 60;
const TEXT_LIMIT = 1000;
const FILES_LIMIT = 10;
const FILE_LIMIT = 5 * 1024 * 1024;
const BODY_LIMIT = 51 * 1024 * 1024;
// How a file of each type begins.
const FILE_TYPES = {
  'image/png': bytes => bytes.subarray(0, 4).toString('latin1') === '\x89PNG',
  'image/jpeg': bytes => bytes.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff])),
  'image/webp': bytes => bytes.subarray(0, 4).toString('latin1') === 'RIFF' && bytes.subarray(8, 12).toString('latin1') === 'WEBP',
  'application/pdf': bytes => bytes.subarray(0, 5).toString('latin1') === '%PDF-',
};

const CALLS = {
  list: ['GET', /^\/v1\/support-requests$/, 60],
  request: ['GET', /^\/v1\/support-requests\/([^/]+)$/, 60],
  messages: ['GET', /^\/v1\/support-requests\/([^/]+)\/messages$/, 120],
  send_message: ['POST', /^\/v1\/support-requests\/([^/]+)\/messages$/, 30],
  file: ['GET', /^\/files\/([^/]+)\//, Infinity],
};
const PARAMETERS = { list: ['status', 'limit', 'cursor'], messages: ['limit', 'cursor'] };

// What the reference leaves open, the first being what a start has:
//   list_order      what "newest" goes by: the last message, so that a request moves
//                   while its list is read, or when the request was made;
//   last_message    'absent' is a list whose requests do not name their last message;
//   messages_order  'oldest' first is what the example shows. 'mixed' has every other
//                   message first and then the rest;
//   limits_per      whether two keys of one shop share its limits;
//   files           'key': a file opens with a key of its shop only.
const SETTINGS = {
  list_order: ['last_message', 'created'],
  last_message: ['told', 'absent'],
  messages_order: ['oldest', 'newest', 'mixed'],
  limits_per: ['shop', 'key'],
  files: ['key', 'open'],
};
const usualSettings = () => Object.fromEntries(Object.entries(SETTINGS).map(([name, [first]]) => [name, first]));

// --- monomarket's refusals -------------------------------------------------------

const problem = (status, title, { detail, type = 'about:blank', headers, payload } = {}) => ({
  status,
  body: { type, title, status, ...(detail && { detail }), ...(payload && { payload }) },
  headers: { 'Content-Type': 'application/problem+json', ...headers },
  reason: detail ?? title,
});
const NOT_SENT = 'Повідомлення не надіслано.';
const REFUSALS = {
  invalid: (detail = 'Невалідний параметр запиту.') => problem(400, 'Bad Request', { detail }),
  invalid_body: () => problem(400, 'Bad Request', { detail: 'Невалідне тіло запиту або невідоме поле в ньому.' }),
  unauthorized: () => problem(401, 'Unauthorized', { detail: 'Ключ доступу відсутній, недійсний, прострочений або відкликаний' }),
  forbidden: () => problem(403, 'Forbidden', { detail: 'Доступ заборонено' }),
  not_found: () => problem(404, 'Not Found', { detail: 'Звернення не знайдено серед ваших.' }),
  closed: (reopenable = true) => problem(409, 'Conflict', { detail: `Звернення закрите. ${NOT_SENT}`, payload: { reopenableInCabinet: reopenable } }),
  too_large: () => problem(413, 'Content Too Large', { detail: `Тіло більше за 51 МБ або файл більший за 5 МБ. ${NOT_SENT}` }),
  file_type: () => problem(415, 'Unsupported Media Type', { detail: `Тіло не JSON і не multipart, або файл не PNG, JPEG, WebP чи PDF. ${NOT_SENT}` }),
  bad_files: () => problem(422, 'Unprocessable Content', { detail: `Файли не пройшли перевірку. ${NOT_SENT}` }),
  too_many: (wait = 5) =>
    problem(429, 'Too Many Requests', {
      type: '/problems/too-many-requests',
      detail: 'Ліміт запитів вичерпано',
      headers: wait === null ? {} : { 'Retry-After': String(Math.min(wait, WINDOW)) },
    }),
  unavailable: () => problem(503, 'Service Unavailable', { type: '/problems/service-unavailable', detail: 'Сервіс тимчасово недоступний' }),
  files_not_kept: () =>
    problem(503, 'Service Unavailable', { type: '/problems/service-unavailable', detail: 'Не вдалося зберегти файли. Повідомлення не надіслано, повторіть пізніше.' }),
  timeout: () => problem(504, 'Gateway Timeout', { type: '/problems/gateway-timeout', detail: 'Сервіс не відповів вчасно' }),
};

// A question or a message monomarket does not take.
class Refused extends Error {
  constructor(answer) {
    super('refused');
    this.answer = answer;
  }
}
const refuse = (name, ...rest) => {
  throw new Refused(REFUSALS[name](...rest));
};

// RFC 3339 in the time of Kyiv, as in the reference: 2026-10-21T09:12:44+03:00.
const CLOCK = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Kyiv', dateStyle: 'short', timeStyle: 'medium' });
function written(at) {
  if (at === null) return null;
  const local = CLOCK.format(at * 1000).replace(' ', 'T');
  const hours = Math.round((Date.parse(`${local}Z`) / 1000 - at) / 3600);
  return `${local}+${String(hours).padStart(2, '0')}:00`;
}

function create({ publicUrl, now }) {
  // Numbers as text, new after a restart of the stand-in too.
  let sequence = Math.floor(now() / 1000);
  const nextId = () => String((sequence += 1));
  const at = () => Math.floor(now() / 1000);
  const shops = new Map(); // id -> { id, name }
  const keys = new Map(); // key -> { number, shop, rights, ends }
  const tickets = new Map(); // id -> { id, shop, title, ..., closed_at, made, messages }
  const files = new Map(); // uid -> { name, content_type, bytes, missing, ticket }
  const counted = new Map(); // call and whose -> { since, calls }
  const settings = usualSettings();

  function addMessage(ticket, { side, name, text, attached = [], time = at(), reopening = false, raw = null, told = false }) {
    const attachments = attached.map(file => {
      const uid = randomUUID();
      files.set(uid, { ...file, ticket });
      return { uid, told, ...file };
    });
    const message = { id: nextId(), side, name, text, attachments, at: time, made: at(), reopening, raw };
    ticket.messages.push(message);
    return message;
  }

  // --- monomarket's own form of a request and a message ----------------------------

  const reopenable = ticket => at() - ticket.closed_at <= 14 * DAY;
  // By the time each says, and one that says none by when it came.
  const timeOf = message => message.at ?? message.made;
  const inOrder = messages => [...messages].sort((a, b) => timeOf(a) - timeOf(b) || a.id - b.id);
  const lastOf = ticket => inOrder(ticket.messages).at(-1);

  const attachmentAnswer = file => ({
    url: file.address === false ? '' : `${publicUrl}/monomarket/files/${file.uid}/${encodeURIComponent(file.name)}`,
    filename: file.told ? file.name : null,
    contentType: file.told ? file.content_type : null,
  });

  const messageAnswer = message => ({
    id: message.id,
    sender: SIDES[message.side],
    authorName: message.name,
    text: message.text,
    attachments: message.attachments.map(attachmentAnswer),
    isReopeningMessage: message.reopening,
    createdAt: written(message.at),
    ...message.raw,
  });

  function ticketAnswer(ticket) {
    const last = lastOf(ticket);
    const closed = ticket.closed_at !== null;
    return {
      id: ticket.id,
      title: ticket.title,
      status: closed ? 'CLOSED' : 'OPEN',
      topicId: ticket.topic,
      subtopicId: ticket.subtopic,
      initiator: SIDES[ticket.initiator],
      context: { orderNumber: ticket.order, merchantOrderNumber: ticket.merchant_order, productId: ticket.product },
      createdAt: written(ticket.at),
      ...(last && settings.last_message === 'told' && { lastMessage: { id: last.id, sender: SIDES[last.side], text: last.text, createdAt: written(last.at) } }),
      unread: !closed && last?.side === 'support',
      ...(closed && { reopenableInCabinet: reopenable(ticket) }),
      ...ticket.raw,
    };
  }

  // --- reading -----------------------------------------------------------------------

  const cursorOf = place => Buffer.from(JSON.stringify(place)).toString('base64url');

  // Where a page begins, out of the cursor or of the parameters: { r, o, l, s },
  // `r` being what is read.
  function placeOf(r, query) {
    const limit = query.get('limit');
    const status = query.get('status');
    if (limit !== null && !(/^\d+$/.test(limit) && Number(limit) >= 1 && Number(limit) <= 100)) refuse('invalid', 'Невалідний cursor чи limit.');
    if (status !== null && !['OPEN', 'CLOSED'].includes(status)) refuse('invalid');
    if (!query.has('cursor')) return { v: 1, r, o: 0, l: Number(limit ?? 20), ...(status && { s: status }) };
    const place = parse(Buffer.from(query.get('cursor'), 'base64url').toString('utf8'));
    const same = place && place.v === 1 && place.r === r && (limit === null || Number(limit) === place.l) && (status === null || status === place.s);
    return same ? place : refuse('invalid', 'Невалідний cursor чи limit.');
  }

  function page(rows, place) {
    const items = rows.slice(place.o, place.o + place.l);
    const next = place.o + place.l < rows.length;
    return {
      status: 200,
      body: {
        items: items.map(row => row()),
        self: cursorOf(place),
        ...(place.o > 0 && { prev: cursorOf({ ...place, o: Math.max(place.o - place.l, 0) }) }),
        ...(next && { next: cursorOf({ ...place, o: place.o + place.l }) }),
      },
      more: next,
    };
  }

  function list(shop, query) {
    const place = placeOf('support-requests', query);
    const newest = ticket => (settings.list_order === 'created' || !ticket.messages.length ? ticket.at ?? ticket.made : timeOf(lastOf(ticket)));
    const rows = [...tickets.values()]
      .filter(ticket => ticket.shop === shop && (!place.s || (ticket.closed_at === null) === (place.s === 'OPEN')))
      .sort((a, b) => newest(b) - newest(a) || b.made - a.made || b.place - a.place);
    return page(rows.map(ticket => () => ticketAnswer(ticket)), place);
  }

  function messagesOf(ticket, query) {
    const place = placeOf(`support-requests/${ticket.id}/messages`, query);
    let rows = inOrder(ticket.messages);
    if (settings.messages_order === 'newest') rows.reverse();
    if (settings.messages_order === 'mixed') rows = [...rows.filter((_, index) => index % 2), ...rows.filter((_, index) => index % 2 === 0)];
    return page(rows.map(message => () => messageAnswer(message)), place);
  }

  // --- sending ----------------------------------------------------------------------

  // What was sent: { data, files }, `data` null where it is no JSON, or null for a
  // body of another kind.
  async function sentBody({ headers, raw }) {
    const type = String(headers['content-type'] || '');
    if (/^application\/json\b/i.test(type)) return { data: parse(raw.toString('utf8')), files: [] };
    if (!/^multipart\/form-data\b/i.test(type)) return null;
    const form = await new Response(raw, { headers: { 'content-type': type } }).formData().catch(() => null);
    const parts = form ? [...form] : [];
    const known = parts.every(([name, value]) => (name === 'files' ? typeof value !== 'string' : name === 'payload' && typeof value === 'string'));
    const attached = await Promise.all(
      parts.filter(([, value]) => typeof value !== 'string').map(async ([, part]) => ({ name: part.name, content_type: part.type, bytes: Buffer.from(await part.arrayBuffer()) }))
    );
    return { data: known && form.getAll('payload').length === 1 ? parse(form.get('payload')) : null, files: attached };
  }

  function send(ticket, body, size) {
    if (!body) return refuse('file_type');
    if (size > BODY_LIMIT) return refuse('too_large');
    const { data, files: attached } = body;
    const text = data?.message;
    const isMessage = data && typeof data === 'object' && Object.keys(data).every(name => name === 'message') && typeof text === 'string';
    if (!isMessage || text.length < 1 || text.length > TEXT_LIMIT || attached.length > FILES_LIMIT) return refuse('invalid_body');
    if (ticket.closed_at !== null) return refuse('closed', reopenable(ticket));
    if (attached.some(file => !Object.hasOwn(FILE_TYPES, file.content_type))) return refuse('file_type');
    if (attached.some(file => file.bytes.length > FILE_LIMIT)) return refuse('too_large');
    if (attached.some(file => !FILE_TYPES[file.content_type](file.bytes))) return refuse('bad_files');
    const message = addMessage(ticket, { side: 'shop', name: 'Seller API', text, attached, told: true });
    return { status: 201, body: messageAnswer(message), headers: { Location: `${REQUESTS}/${ticket.id}/messages/${message.id}` }, message_id: message.id };
  }

  // --- what server.mjs asks for ------------------------------------------------------

  const keyOf = ({ headers }) => keys.get(String(headers.authorization || '').match(/^Bearer (.+)$/)?.[1]);
  const isAlive = access => access.rights !== 'revoked' && (access.ends === null || access.ends > at());

  async function identify(asked) {
    const call = Object.keys(CALLS).find(name => CALLS[name][0] === asked.method && CALLS[name][1].test(asked.path)) ?? null;
    const query = Object.fromEntries([...asked.query].filter(([name]) => PARAMETERS[call]?.includes(name)));
    const access = keyOf(asked);
    // The ids here are numbers: one that has to be decoded is none of them.
    const part = call && asked.path.match(CALLS[call][1])[1];
    if (call === 'file') {
      const file = files.get(part);
      return { call, access, file, shop: file?.ticket.shop, thread: file?.ticket.id, query };
    }
    const named = { call, access, shop: access?.shop, thread: part, query };
    if (call !== 'send_message') return named;
    const body = await sentBody(asked);
    const text = typeof body?.data?.message === 'string' ? body.data.message : null;
    return { ...named, body, sending: { text, files: (body?.files ?? []).map(({ name, content_type, bytes }) => ({ name, content_type, size: bytes.length })) } };
  }

  // Counts a call against its limit: the headers of its answer, or a refusal.
  function count(call, access) {
    const [, , limit] = CALLS[call];
    const whose = `${call} ${settings.limits_per === 'key' ? `key ${access.number}` : `shop ${access.shop}`}`;
    const begun = counted.get(whose);
    const minute = begun && at() - begun.since < WINDOW ? begun : { since: at(), calls: 0 };
    const reset = minute.since + WINDOW - at();
    if (minute.calls >= limit) refuse('too_many', reset);
    counted.set(whose, { ...minute, calls: minute.calls + 1 });
    return { 'X-RateLimit-Limit': `${limit}, ${limit};w=${WINDOW}`, 'X-RateLimit-Remaining': String(limit - minute.calls - 1), 'X-RateLimit-Reset': String(reset) };
  }

  function fileAnswer(file, access) {
    if (!file || file.missing) return REFUSALS.not_found();
    if (settings.files === 'key' && !(access && isAlive(access) && access.shop === file.ticket.shop)) return REFUSALS.unauthorized();
    return { status: 200, body: file.bytes, headers: { 'Content-Type': file.content_type }, takes_ms: file.takes_ms };
  }

  function answerOf(asked, { call, access, thread, body }) {
    if (!access || !isAlive(access)) return refuse('unauthorized');
    if (access.rights === 'none') return refuse('forbidden');
    const headers = count(call, access);
    if ([...asked.query.keys()].some(name => !PARAMETERS[call]?.includes(name))) return refuse('invalid');
    const ticket = tickets.get(thread);
    if (call !== 'list' && ticket?.shop !== access.shop) return refuse('not_found');
    const answers = {
      list: () => list(access.shop, asked.query),
      request: () => ({ status: 200, body: ticketAnswer(ticket) }),
      messages: () => messagesOf(ticket, asked.query),
      send_message: () => send(ticket, body, asked.raw.length),
    };
    const answer = answers[call]();
    return { ...answer, headers: { ...answer.headers, ...headers } };
  }

  function perform(asked, named) {
    if (!named.call) return problem(404, 'Not Found');
    if (named.call === 'file') return fileAnswer(named.file, named.access);
    try {
      return answerOf(asked, named);
    } catch (error) {
      if (error instanceof Refused) return error.answer;
      throw error;
    }
  }

  function refusal({ error, status, message }) {
    if (error) return REFUSALS[error]();
    if (!status) return REFUSALS.forbidden();
    const known = Object.values(REFUSALS).map(answer => answer()).find(answer => answer.status === status);
    return message || !known ? problem(status, known?.body.title ?? 'Error', { type: known?.body.type, detail: message }) : known;
  }

  const throttled = ({ retry_after: wait }) => REFUSALS.too_many(wait);

  // --- the control API ----------------------------------------------------------------

  const knownShop = id => {
    if (!shops.has(String(id))) throw new ControlError('no such shop');
    return shops.get(String(id));
  };
  const knownTicket = id => {
    if (!tickets.has(String(id))) throw new ControlError('no such thread');
    return tickets.get(String(id));
  };
  const timeGiven = (data, name) => (data[name] === null || data[name] === undefined ? data[name] : seconds(data[name], name));

  function usual() {
    Object.assign(settings, usualSettings());
    counted.clear();
    return { ...settings };
  }

  const own = {
    close(data) {
      allow(data, ['thread', 'at']);
      const ticket = knownTicket(data.thread);
      if (ticket.closed_at !== null) throw new ControlError('the request is closed already');
      ticket.closed_at = timeGiven(data, 'at') ?? at();
      return { thread: ticket.id };
    },

    reopen(data) {
      allow(data, ['thread', 'text', 'files', 'author_name', 'written_at']);
      const ticket = knownTicket(data.thread);
      if (ticket.closed_at === null) throw new ControlError('the request is open');
      if (!reopenable(ticket)) throw new ControlError('a request is opened again within 14 days only');
      if (!data.text) throw new ControlError('a request is opened again with a message');
      ticket.closed_at = null;
      return { ids: [putInto(ticket, { ...data, author: 'shop' }, true)] };
    },

    remove(data) {
      allow(data, ['thread']);
      tickets.delete(knownTicket(data.thread).id);
      return {};
    },

    reset(data) {
      allow(data, []);
      return usual();
    },
  };

  // A message a test puts into a request; answers its id.
  function putInto(ticket, data, reopening = false) {
    const side = oneOf(data.author ?? 'support', Object.keys(SIDES), 'author');
    const attached = (data.files ?? []).map(fileOf);
    if (data.text === undefined && !attached.length && !data.raw) throw new ControlError('a message needs a text or files');
    const usualName = side === 'support' ? 'Підтримка мономаркету' : 'Manager Example';
    const name = data.author_name === undefined ? usualName : data.author_name;
    return addMessage(ticket, { side, name, text: data.text ?? '', attached, time: timeGiven(data, 'written_at'), reopening, raw: data.raw }).id;
  }

  const control = {
    own,
    usual,

    shops(data) {
      allow(data, ['id', 'key', 'name', 'rights', 'ends_at']);
      const { key, rights } = data;
      if (rights !== undefined) oneOf(rights, RIGHTS, 'rights');
      if (keys.has(key) && String(data.id ?? keys.get(key).shop) !== keys.get(key).shop) throw new ControlError('this key is of another shop');
      const id = String(data.id ?? keys.get(key)?.shop ?? nextId());
      if (!shops.has(id) && !key) throw new ControlError('a new shop needs a key');
      const ofShop = [...keys.values()].filter(access => access.shop === id);
      const others = ofShop.filter(isAlive);
      if (key && !keys.has(key) && others.length > 1) throw new ControlError('a shop has at most two keys');
      const shop = shops.get(id) ?? { id, name: `Shop ${id}` };
      shop.name = data.name ?? shop.name;
      shops.set(id, shop);
      const ends = timeGiven(data, 'ends_at');
      if (key && !keys.has(key)) {
        others.forEach(access => Object.assign(access, { ends: Math.min(access.ends ?? Infinity, at() + 7 * DAY) }));
        keys.set(key, { number: nextId(), shop: id, rights: 'write', ends: null });
      }
      (key ? [keys.get(key)] : ofShop).forEach(access => Object.assign(access, { rights: rights ?? access.rights, ends: ends === undefined ? access.ends : ends }));
      return { id, name: shop.name };
    },

    threads(data) {
      const fields = ['title', 'order', 'merchant_order', 'product', 'initiator', 'topic', 'subtopic', 'raw'];
      allow(data, ['shop', 'id', 'created_at', 'messages', ...fields]);
      const { id: shop } = knownShop(data.shop);
      if (data.initiator !== undefined) oneOf(data.initiator, Object.keys(SIDES), 'initiator');
      const id = String(data.id ?? nextId());
      if (tickets.has(id) && tickets.get(id).shop !== shop) throw new ControlError('this request is of another shop');
      const ticket = tickets.get(id) ?? {
        id, shop, title: data.order ? `Замовлення ${data.order}` : `Звернення ${id}`, order: null, merchant_order: null, product: null,
        initiator: 'support', topic: null, subtopic: null, raw: null, at: at(), made: at(), place: tickets.size, closed_at: null, messages: [],
      };
      fields.filter(name => data[name] !== undefined).forEach(name => {
        ticket[name] = data[name];
      });
      if (data.created_at !== undefined) ticket.at = timeGiven(data, 'created_at');
      tickets.set(id, ticket);
      const messages = (data.messages ?? []).flatMap(one => control.messages({ ...(typeof one === 'string' ? { text: one } : one), thread: id }).ids);
      return { thread: id, shop, id, messages };
    },

    messages(data) {
      allow(data, ['thread', 'author', 'author_name', 'text', 'files', 'written_at', 'raw']);
      const ticket = knownTicket(data.thread);
      if (ticket.closed_at !== null) throw new ControlError('nobody writes into a closed request: reopen it first');
      return { ids: [putInto(ticket, data)] };
    },

    edit() {
      throw new ControlError('monomarket has no way to correct a message');
    },

    dialog({ thread }) {
      return inOrder(knownTicket(thread).messages).map(message => ({
        id: message.id,
        author: message.side,
        author_name: message.name,
        text: message.text,
        files: message.attachments.map(file => ({ name: file.name, content_type: file.content_type, size: file.bytes.length })),
        written_at: message.at === null ? null : new Date(message.at * 1000).toISOString().replace('.000', ''),
        reopening: message.reopening,
      }));
    },

    settings(data) {
      allow(data, Object.keys(SETTINGS));
      Object.entries(data).forEach(([name, value]) => oneOf(value, SETTINGS[name], name));
      return { ...Object.assign(settings, data) };
    },
  };

  return { identify, perform, refusal, throttled, control };
}

export const monomarket = { key: 'monomarket', calls: Object.keys(CALLS), refusals: Object.keys(REFUSALS), create };
