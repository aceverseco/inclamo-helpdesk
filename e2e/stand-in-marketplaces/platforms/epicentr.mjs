// Epicentr's side of the stand-in marketplaces (../server.mjs): a company's
// orders and the comments its call centre writes on them, as Epicentr's
// specification describes them (https://merchant-api.epicentrm.com.ua/swagger).
//
// /epicentr stands for the whole of https://mp-api.epicentrm.com.ua:
// https://mp-api.epicentrm.com.ua/v4/oms/orders is /epicentr/v4/oms/orders here.
//
// Documented, and answered so:
//   - `Authorization: Bearer <token>`. 401 { code, message } for a token that is
//     wrong or deleted; a second token of a company works beside the first, and
//     none ends by itself;
//   - GET /v4/oms/orders: limit (25), cursor, sort[] with - for the latest
//     first, filter[createdAt][from] and filter[updatedAt][from], days such as
//     2020-10-09. The answer is { limit, current, next, prev, last, items }, of
//     whose cursors only `prev` may be null, so `next` is a cursor on the last
//     page too. An order has its companyId, number, commentsCount, updatedAt,
//     which may be null, its buyer's note in `comment`, and the name, phone, email
//     and address of the buyer and of who receives it;
//   - GET /v2/oms/orders/{id}/comments: offset (0), limit (25). The answer is
//     { total, items }, `total` being the "number of returned items", and a
//     comment { content, firstName, lastName, avatar, userId, createdAt }: no
//     number and no word of whose side its author is on;
//   - POST /v3/orders/{id}/comments, JSON { content }: 201 with the comment;
//   - 403 { code, message: "Access denied." } and 404 { code, message:
//     "entity.not_found" }, the latter also for another company's order. 400
//     { code, message, errors: { field: [words] } } for what makes no sense;
//   - times are UTC, 2020-05-20T05:35:12+00:00.
// The older POST /v2/oms/orders/{id}/comments, which answers 204, is not here,
// nor are the filters and orders of the list that the helpdesk does not ask
// for: they are answered 404 and 400, so that a test notices.
//
// Where the documents are silent it takes the answer that is hardest on the
// helpdesk. The points a test may want both ways are in SETTINGS; the others:
//   - without sort[] the oldest order comes first;
//   - `last` is the cursor of the last page, and `current` of the first page is
//     one too; a cursor that is not one is a 400;
//   - an empty text is a 400;
//   - 429 { code, message } names no time to wait unless the rule does.
//
// The control API's own fields for Epicentr (../server.mjs has the rest). A
// person is { id, first_name, last_name }.
//
//   shops     { id, key, name, rights, author, colleague }: a company; `id` is its
//             uuid. `rights` of the key are write, read (403 when it writes), none
//             (403) or revoked (401), as on the other platforms; Epicentr's
//             documents name the 403 and not what brings it. The same id with
//             another key gives a second one; without a key the rights are those of
//             all its keys. `author` is under whom comments made with a token
//             appear, and the administrator's in the cabinet; `colleague` has a login
//             of his own. Answers { id, name, author, colleague }
//   threads   { shop, thread, number, created_at, updated_at, status, note, buyer:
//             { first_name, last_name, phone, email }, messages }: an order. With the
//             `thread` of one there is, it is changed. An order is new until the shop
//             confirms it, which it has unless `status` says otherwise. Answers
//             { thread, shop, number, messages }, `thread` being the order's uuid
//   messages  { thread, author, by, text, written_at, raw }: a comment. `author` is
//             operator, shop (written in the cabinet by the administrator) or
//             colleague, and `by` another person of that side. `raw` lays fields over
//             the comment as it is answered. Two alike of one second are two. Answers
//             { ids }: numbers of the stand-in, which Epicentr never shows; `sent` has
//             them as message_id
//   remove    { thread }: the order is gone; { id }: the comment was deleted
import { createHash, randomUUID } from 'node:crypto';
import { STATUS_CODES } from 'node:http';
import { ControlError, allow, oneOf, parse, seconds } from '../common.mjs';

const RIGHTS = ['write', 'read', 'none', 'revoked'];
const AUTHORS = ['operator', 'shop', 'colleague'];
const STATUSES = ['new', 'confirmed_by_merchant', 'confirmed', 'sent', 'received', 'delivered', 'completed', 'closed', 'canceled', 'returned', 'return_requested', 'canceled_by_merchant', 'completed_merchant_rejection', 'closed_merchant_rejection'];
const SORTS = ['createdAt', 'updatedAt'];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const DAY = /^\d{4}-\d\d-\d\d$/;
const DEFAULT_LIMIT = 25;

// How Epicentr behaves where its documents are silent. The first of a list is
// the usual one; a number may be any from 1.
const SETTINGS = {
  // Whether a comment changes the order's updatedAt.
  updated_at: ['stays', 'moves'],
  // The most orders, or comments, one answer holds, and what a larger limit gets.
  page: 100,
  over_page: ['cut', 'refused'],
  // What `next` is on the last page: a page with nothing on it, one that is answered 404, the page itself,
  // or, against the documents, null or not there.
  last_next: ['empty', 'gone', 'same', 'null', 'missing'],
  // Whether a cursor is good only with the filter and the order it was given for.
  cursor: ['bound', 'free'],
  // Which way the comments of an order are listed; `mixed` is neither.
  comment_order: ['oldest', 'newest', 'mixed'],
  // What `total` counts: the comments in the answer, as the documents say, or all of the order.
  total: ['answer', 'all'],
  // Whether the list shows a comment made with a token with the second it was answered with, or the next one.
  comment_second: ['same', 'next'],
  // Whether an order the shop has not confirmed takes a comment.
  unconfirmed: ['refused', 'taken'],
  // The most characters of a comment.
  text_limit: 2000,
};
const usual = () => Object.fromEntries(Object.entries(SETTINGS).map(([name, values]) => [name, Array.isArray(values) ? values[0] : values]));

const CALLS = {
  orders: ['GET', /^\/v4\/oms\/orders$/],
  comments: ['GET', /^\/v2\/oms\/orders\/([^/]+)\/comments$/],
  add_comment: ['POST', /^\/v3\/orders\/([^/]+)\/comments$/],
};
// The parameters each reading call takes, which are also those the log shows.
const PARAMETERS = {
  orders: ['limit', 'cursor', 'sort[]', 'filter[createdAt][from]', 'filter[updatedAt][from]'],
  comments: ['offset', 'limit'],
};

const failed = (status, message = STATUS_CODES[status]) => ({ status, body: { code: status, message }, reason: message });
const invalid = (field, words) => ({
  status: 400,
  body: { code: 400, message: 'Sorry, something went wrong. We cannot complete this operation at this time. Code: Invalid request parameters.', errors: { [field]: [words] } },
  reason: words,
});
const denied = () => failed(403, 'Access denied.');
const notFound = () => failed(404, 'entity.not_found');

// What a rule of `next` may name as its `error`: a page of whatever stands
// before Epicentr, with the rule's `status` or 200.
const page = (status = 200) => ({
  status,
  headers: { 'Content-Type': 'text/html' },
  body: Buffer.from('<!DOCTYPE html>\n<html><head><title>One moment</title></head><body><p>Checking your browser.</p></body></html>\n'),
  reason: 'a page',
});

// A parameter Epicentr would not understand.
class BadParameter extends Error {
  constructor(field, words) {
    super(words);
    this.field = field;
  }
}

const written = at => new Date(at * 1000).toISOString().replace('.000Z', '+00:00');
const cursorOf = place => Buffer.from(JSON.stringify(place)).toString('base64url');
const placeOf = cursor => {
  const place = parse(Buffer.from(cursor, 'base64url').toString('utf8'));
  if (!place || typeof place.of !== 'string') throw new BadParameter('cursor', 'This value is not valid.');
  return place;
};

function create({ now }) {
  // One row of numbers for people, orders and comments: they are new after a
  // restart of the stand-in too.
  let sequence = Math.floor(now() / 1000);
  const nextNumber = () => (sequence += 1);
  const shops = new Map(); // uuid -> { id, name, author, colleague }
  const keys = new Map(); // key -> { shop, rights }
  const orders = new Map(); // uuid -> { id, shop, number, created, updated, status, note, buyer, comments }
  const settings = usual();

  const at = () => Math.floor(now() / 1000);
  const inOrder = comments => [...comments].sort((a, b) => a.at - b.at || a.id - b.id);

  // --- Epicentr's own form of an order and a comment ---------------------------

  const orderAnswer = order => ({
    id: order.id,
    externalId: null,
    companyId: order.shop,
    legalEntityId: 2,
    trustedCompany: true,
    customerId: order.buyer.id,
    assignee: null,
    comment: order.note,
    commentsCount: order.comments.length,
    number: order.number,
    createdAt: written(order.created),
    updatedAt: order.updated && written(order.updated),
    statusCode: order.status,
    callStatus: null,
    subtotal: 1201.5,
    payed: false,
    skipCustomerContact: false,
    items: [{ offerId: order.buyer.id, productId: '16', sku: 'LAMP-1', title: 'Desk lamp', price: 1201.5, quantity: 1, subtotal: 1201.5, measure: 'шт.', ratio: 1 }],
    address: {
      firstName: order.buyer.first_name,
      lastName: order.buyer.last_name,
      patronymic: null,
      email: order.buyer.email,
      phone: order.buyer.phone,
      isAlternateRecipient: false,
      recipient: { firstName: order.buyer.first_name, lastName: order.buyer.last_name, patronymic: null, phone: order.buyer.phone },
      payerName: null,
      govNumber: null,
      shipment: { provider: 'nova_poshta', number: null },
    },
    cancel: null,
    hasFeedback: false,
    hasPreOrderItems: false,
  });

  const commentAnswer = ({ text, by, at: time, raw }) => ({
    content: text,
    firstName: by.first_name,
    lastName: by.last_name,
    avatar: `https://example.test/avatars/${by.id}.jpg`,
    userId: String(by.id),
    createdAt: written(time),
    ...raw,
  });

  function addComment(order, { author, by, text, at: time = at(), raw = null }) {
    const comment = { id: nextNumber(), author, by, text, at: time, raw };
    order.comments.push(comment);
    if (settings.updated_at === 'moves') order.updated = Math.max(order.updated ?? 0, time);
    return comment;
  }

  // --- reading -----------------------------------------------------------------

  const whole = (query, name, { usual: value, min = 0 }) => {
    if (!query.has(name)) return value;
    if (!/^\d+$/.test(query.get(name)) || Number(query.get(name)) < min) throw new BadParameter(name, 'This value is not valid.');
    return Number(query.get(name));
  };

  function limitOf(query) {
    const limit = whole(query, 'limit', { usual: Math.min(DEFAULT_LIMIT, settings.page), min: 1 });
    if (limit > settings.page && settings.over_page === 'refused') throw new BadParameter('limit', `This value should be ${settings.page} or less.`);
    return Math.min(limit, settings.page);
  }

  function dayOf(query, name) {
    const day = query.get(name);
    if (day === null) return -Infinity;
    if (!DAY.test(day) || Number.isNaN(Date.parse(day))) throw new BadParameter(name, 'This value is not a valid date.');
    return Date.parse(day) / 1000;
  }

  // The orders behind a cursor. It names the last order of the page before, not
  // a number of orders, so what comes in meanwhile moves nothing.
  function orderList(shop, query) {
    const [created, updated] = ['createdAt', 'updatedAt'].map(name => dayOf(query, `filter[${name}][from]`));
    const sort = query.get('sort[]') ?? 'createdAt';
    const descending = sort.startsWith('-');
    const field = descending ? sort.slice(1) : sort;
    if (!SORTS.includes(field)) throw new BadParameter('sort', 'This value is not valid.');
    const limit = limitOf(query);
    const of = createHash('sha256').update(JSON.stringify([shop, created, updated, sort])).digest('hex').slice(0, 16);
    const place = query.has('cursor') ? placeOf(query.get('cursor')) : { of, behind: null };
    if (settings.cursor === 'bound' && place.of !== of) throw new BadParameter('cursor', 'This cursor is of another list.');
    if (place.gone) return notFound();

    const by = order => [(field === 'createdAt' ? order.created : order.updated) ?? 0, order.id];
    const compare = (a, b) => (a[0] - b[0] || (a[1] < b[1] ? -1 : Number(a[1] > b[1]))) * (descending ? -1 : 1);
    const all = [...orders.values()]
      .filter(order => order.shop === shop && order.created >= created && (order.updated ?? order.created) >= updated)
      .sort((a, b) => compare(by(a), by(b)));
    const found = place.behind ? all.filter(order => compare(by(order), place.behind) > 0) : all;
    const shown = found.slice(0, limit);
    const behind = order => cursorOf({ of, behind: order ? by(order) : place.behind });
    const current = query.get('cursor') ?? cursorOf({ of, behind: null });
    const more = found.length > shown.length;
    const last = Math.floor((all.length - 1) / limit) * limit;
    const next = more ? behind(shown.at(-1)) : { empty: behind(shown.at(-1)), gone: cursorOf({ of, gone: true }), same: current, null: null, missing: undefined }[settings.last_next];
    return {
      status: 200,
      body: { limit, current, next, prev: null, last: last > 0 ? behind(all[last - 1]) : cursorOf({ of, behind: null }), items: shown.map(orderAnswer) },
      more,
    };
  }

  function commentList(order, query) {
    const offset = whole(query, 'offset', { usual: 0 });
    const limit = limitOf(query);
    const comments = inOrder(order.comments);
    if (settings.comment_order === 'newest') comments.reverse();
    if (settings.comment_order === 'mixed') comments.sort((a, b) => (a.id % 3) - (b.id % 3) || a.id - b.id);
    const shown = comments.slice(offset, offset + limit);
    return {
      status: 200,
      body: { total: settings.total === 'all' ? comments.length : shown.length, items: shown.map(commentAnswer) },
      more: offset + shown.length < comments.length,
    };
  }

  // --- writing -----------------------------------------------------------------

  function write(order, body) {
    const text = body?.content;
    if (typeof text !== 'string' || !text.trim()) return invalid('content', 'This value should not be blank.');
    if ([...text].length > settings.text_limit) return invalid('content', `This value is too long. It should have ${settings.text_limit} characters or less.`);
    if (order.status === 'new' && settings.unconfirmed === 'refused') return invalid('orderId', 'The order is not confirmed yet.');
    const comment = addComment(order, { author: 'shop', by: shops.get(order.shop).author, text });
    const answer = { status: 201, body: commentAnswer(comment), message_id: comment.id };
    if (settings.comment_second === 'next') comment.at += 1;
    return answer;
  }

  // --- what server.mjs asks for ------------------------------------------------

  function identify({ method, path, query: asked, headers, raw }) {
    const [call = null, [, pattern] = []] = Object.entries(CALLS).find(([, [verb, one]]) => verb === method && one.test(path)) ?? [];
    const access = keys.get(String(headers.authorization ?? '').match(/^Bearer (.+)$/)?.[1]);
    const query = Object.fromEntries([...asked].filter(([name]) => PARAMETERS[call]?.includes(name)));
    const found = orders.get(call && path.match(pattern)[1]);
    const order = found?.shop === access?.shop ? found : undefined;
    const named = { call, access, order, shop: access?.shop, thread: order?.id, query };
    if (call !== 'add_comment') return named;
    const body = /^application\/json\b/i.test(headers['content-type'] ?? '') ? parse(raw.toString('utf8')) : null;
    return { ...named, body, sending: { text: body?.content ?? null, files: [] } };
  }

  function perform({ query }, { call, access, order, body }) {
    if (!call) return failed(404);
    if (!access || access.rights === 'revoked') return failed(401);
    if (access.rights === 'none' || (call === 'add_comment' && access.rights !== 'write')) return denied();
    if (call !== 'orders' && !order) return notFound();
    if (call === 'add_comment') return write(order, body);
    try {
      const unknown = [...query.keys()].find(name => !PARAMETERS[call].includes(name));
      if (unknown) throw new BadParameter(unknown, 'This parameter is not played here.');
      return call === 'orders' ? orderList(access.shop, query) : commentList(order, query);
    } catch (error) {
      if (error instanceof BadParameter) return invalid(error.field, error.message);
      throw error;
    }
  }

  function refusal({ error, status, message }, { call }) {
    if (error) return page(status);
    if (!status && !message) return call === 'add_comment' ? invalid('content', 'This value is not valid.') : denied();
    if (!status || status === 400) return invalid('content', message ?? 'This value is not valid.');
    if (message) return failed(status, message);
    return { 403: denied(), 404: notFound() }[status] ?? failed(status);
  }

  const throttled = ({ retry_after: wait = null }) => ({ ...failed(429), headers: wait === null ? {} : { 'Retry-After': String(wait) } });

  // --- the control API ---------------------------------------------------------

  const knownShop = id => {
    if (!shops.has(id)) throw new ControlError('no such shop');
    return shops.get(id);
  };
  const knownOrder = id => {
    if (!orders.has(id)) throw new ControlError('no such thread');
    return orders.get(id);
  };
  const uuid = (value, name) => {
    if (!UUID.test(String(value))) throw new ControlError(`${name} is a uuid`);
    return value;
  };
  const person = (data, before) => {
    allow(data ?? {}, ['id', 'first_name', 'last_name']);
    return { ...before, ...data, id: String(data?.id ?? before.id) };
  };
  const time = (value, name) => (value === null ? null : seconds(value, name));

  const control = {
    shops(data) {
      allow(data, ['id', 'key', 'name', 'rights', 'author', 'colleague']);
      const { key, rights } = data;
      if (rights !== undefined) oneOf(rights, RIGHTS, 'rights');
      if (keys.has(key) && (data.id ?? keys.get(key).shop) !== keys.get(key).shop) throw new ControlError('this key is of another shop');
      const id = data.id === undefined ? keys.get(key)?.shop ?? randomUUID() : uuid(data.id, 'the id of a shop');
      if (!shops.has(id) && !key) throw new ControlError('a new shop needs a key');
      const shop = shops.get(id) ?? {
        id,
        name: `Company ${id.slice(0, 8)}`,
        author: { id: nextNumber(), first_name: 'Admin', last_name: 'Example' },
        colleague: { id: nextNumber(), first_name: 'Colleague', last_name: 'Example' },
      };
      Object.assign(shop, { name: data.name ?? shop.name, author: person(data.author, shop.author), colleague: person(data.colleague, shop.colleague) });
      shops.set(id, shop);
      if (key) keys.set(key, { shop: id, rights: rights ?? keys.get(key)?.rights ?? 'write' });
      else if (rights) keys.forEach(access => access.shop === id && Object.assign(access, { rights }));
      return { id, name: shop.name, author: shop.author, colleague: shop.colleague };
    },

    threads(data) {
      allow(data, ['shop', 'thread', 'number', 'created_at', 'updated_at', 'status', 'note', 'buyer', 'messages']);
      allow(data.buyer ?? {}, ['first_name', 'last_name', 'phone', 'email']);
      const { id: shop } = knownShop(data.shop ?? orders.get(data.thread)?.shop);
      const order = orders.get(data.thread) ?? {
        id: data.thread === undefined ? randomUUID() : uuid(data.thread, 'the id of an order'),
        shop,
        number: String(1_000_000_000 + (nextNumber() % 1_000_000_000)),
        created: at(),
        updated: null,
        status: 'confirmed',
        note: '',
        buyer: { id: randomUUID(), first_name: 'Buyer', last_name: 'Example', phone: '+15005550177', email: 'buyer@example.test' },
        comments: [],
      };
      if (order.shop !== shop) throw new ControlError('this order is of another shop');
      if (data.created_at !== undefined) order.created = seconds(data.created_at, 'created_at');
      if (data.updated_at !== undefined) order.updated = time(data.updated_at, 'updated_at');
      Object.assign(order, { number: String(data.number ?? order.number), status: oneOf(data.status ?? order.status, STATUSES, 'status'), note: data.note ?? order.note });
      Object.assign(order.buyer, data.buyer);
      orders.set(order.id, order);
      const messages = (data.messages ?? []).flatMap(one => control.messages({ ...(typeof one === 'string' ? { text: one } : one), thread: order.id }).ids);
      return { thread: order.id, shop, number: order.number, messages };
    },

    messages(data) {
      allow(data, ['thread', 'author', 'by', 'text', 'written_at', 'raw']);
      const order = knownOrder(data.thread);
      const author = oneOf(data.author ?? 'operator', AUTHORS, 'author');
      if (typeof data.text !== 'string' && !data.raw) throw new ControlError('a comment needs a text: Epicentr takes no files');
      const { author: administrator, colleague } = shops.get(order.shop);
      const by = person(data.by, { operator: { id: '42', first_name: 'Olena', last_name: 'Operator' }, shop: administrator, colleague }[author]);
      const when = data.written_at === undefined ? undefined : seconds(data.written_at, 'written_at');
      return { ids: [addComment(order, { author, by, text: data.text, at: when, raw: data.raw }).id] };
    },

    edit() {
      throw new ControlError('a comment cannot be corrected on Epicentr');
    },

    dialog({ thread }) {
      return inOrder(knownOrder(thread).comments).map(({ id, author, by, text, at: when }) => ({ id, author, by, text, written_at: written(when).replace('+00:00', 'Z') }));
    },

    settings(data) {
      allow(data, Object.keys(SETTINGS));
      Object.entries(data).forEach(([name, value]) => {
        if (Array.isArray(SETTINGS[name])) oneOf(value, SETTINGS[name], name);
        else if (!(Number.isInteger(value) && value > 0)) throw new ControlError(`${name} is a whole number from 1`);
      });
      return { ...Object.assign(settings, data) };
    },

    usual: () => Object.assign(settings, usual()),

    own: {
      remove(data) {
        allow(data, ['thread', 'id']);
        if (data.thread !== undefined) return { removed: orders.delete(knownOrder(data.thread).id) };
        const order = [...orders.values()].find(one => one.comments.some(comment => comment.id === data.id));
        if (!order) throw new ControlError('no such message');
        order.comments = order.comments.filter(comment => comment.id !== data.id);
        return { removed: true };
      },
    },
  };

  return { identify, perform, refusal, throttled, control };
}

export const epicentr = { key: 'epicentr', calls: Object.keys(CALLS), refusals: ['page'], create };
