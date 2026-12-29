// Rozetka's side of the stand-in marketplaces (../server.mjs): the private chats
// of a shop with its buyers, as the pages of the seller API describe them
// (https://api-seller.rozetka.com.ua/apidoc, the section Messages).
//
// What everybody reads of a shop, its questions and reviews, is in
// rozetka-public.mjs, with the control calls of its own.
//
// /rozetka stands for the whole of https://api-seller.rozetka.com.ua:
// https://api-seller.rozetka.com.ua/messages/search is /rozetka/messages/search.
//
// Documented, and answered so:
//   - `Authorization: Bearer <token>`. A key is made for one of the shop's roles
//     and dies when nobody uses it for 24 hours;
//   - every refusal comes under HTTP 200 as { success: false, errors: { message,
//     code, description, details } }. A key that is no good is 5401 in the search
//     and 1020 in the other calls, a role without the right 1010;
//   - GET /messages/search: msgType orders, items (when it is not named) or
//     deleted; id, read, star_market, has_response_to_user, search with
//     searchType, created_from, created_to, updated_from, updated_to (days),
//     page, sort by read_market, user_fio or updated (-read_market when it is not
//     named), and expand for what does not come by itself, the messages too. A
//     filter that makes no sense is passed over, and refused with 1005 only under
//     the header Accept-Validate-Exception;
//   - the answer is { chats, _meta: { totalCount, pageCount, currentPage, perPage } },
//     20 chats a page. `type` of a chat is 0 for an order, 1 for a product and 2
//     for a question to the shop; `sender` of a message is 0 and 1 for Rozetka's
//     lines to the shop and to the buyer, 2 for the shop's manager, 3 for the buyer;
//   - an order has a chat from its first minute, with two such lines. They are not
//     given, and a chat with nothing else is not listed;
//   - GET /messages/{id} opens a chat, which marks it as read; PUT /messages/{id}
//     with read_market: null makes it unread again;
//   - POST /messages/create, JSON: chat_id, receiver_id, body, sendEmailUser (0, 1
//     or null), file. The answer is the message, `status` being 0 new, 1 in
//     moderation, 2 blocked by a moderator, 3 passed, 4 blocked and 5 passed by the
//     automatic check;
//   - GET /messages/counts, and GET /messages/download-file/{id}, which gives the
//     bytes of a file or a refusal.
//
// Where the pages are silent it takes the answer that is hardest on the
// helpdesk. The points a test may want both ways are in SETTINGS; the others:
//   - a chat nobody has read comes last by default, behind all that were read;
//   - every parameter of a new message is needed but the file, and one with a file
//     is refused with 1012: no page says how a file is sent;
//   - a text with one of = + < >, with an address or a phone is taken and blocked at
//     once, as the rules of the chat forbid these; one over 4000 characters, the
//     length integrators name, is refused with 1005;
//   - a refused call does not keep a key alive;
//   - 429 comes as a page, and names no time to wait unless the rule does.
//
// The control API's own fields for Rozetka (../server.mjs has the rest). `site`
// of a rule and of the lists is the message type a search asked for.
//
//   shops     { id, key, name, rights, public_rights, used_at }. `rights` of the key: write (both
//             message types, and answering), read (both, no answering), orders or
//             items (that type alone), none, or revoked, as a key that was deleted.
//             `public_rights`, of questions and reviews: write, read (no answering)
//             or none.
//             `used_at` is when the key was last used. The same id with another key
//             gives the shop a second one; without a key the rights are those of all
//             its keys. Answers { id, name }
//   threads   { shop, buyer: { id, name }, order: { id }, item: { id, name, url },
//             created_at, deleted, messages }: a chat about an order, about a product,
//             or with neither a question to the shop. The same buyer and the same
//             subject again change the chat. Answers { thread, shop, buyer, order, item,
//             messages }, `thread` being its number
//   messages  { thread, author, text, files, status, written_at, raw }: `author` is
//             buyer, shop (written in the cabinet), system or platform (Rozetka's line
//             to the shop, or to the buyer). `raw` lays fields over the message as it is
//             answered. Answers { ids }
//   open      { thread }: the seller opened the chat in the cabinet
//   decide    { message, verdict }: what the check says of a message that waits for
//             it: passes, blocks or, for a moderator, moderator_blocks. The chat's
//             time stays what it was, as no page says that it changes. Answers
//             { message, status }
//   reset     the settings as they were at the start
import { ControlError, allow, fileOf, oneOf, parse, seconds } from '../common.mjs';
import { PUBLIC_CALLS, PUBLIC_PARAMETERS, PUBLIC_RIGHTS, createPublic, isPublic } from './rozetka-public.mjs';

const HOUR = 60 * 60;
const KEY_LIFE = 24 * HOUR;
const PAGE = 20;
const TEXT_LIMIT = 4000;
const SENDERS = { system: 0, platform: 1, shop: 2, buyer: 3 };
const LINES = ['system', 'platform'];
const TYPES = { order: 0, item: 1, shop: 2 };
const STATUS = { new: 0, checked: 1, blocked: 4, passed: 5 };
const VERDICTS = { passes: STATUS.passed, blocks: STATUS.blocked, moderator_blocks: 2 };
// The message types a role sees, by the rights of its key.
const RIGHTS = { write: ['orders', 'items'], read: ['orders', 'items'], orders: ['orders'], items: ['items'], none: [], revoked: [] };

// How Rozetka behaves where its pages are silent, or where the test decides. The
// first of a list is the usual one.
const SETTINGS = {
  // Where a message has its number: the tables of fields name one, no example does.
  message_ids: ['everywhere', 'nowhere', 'lists', 'answers'],
  // What becomes of a message with nothing wrong in it. One that waits is in
  // moderation until the test decides.
  moderation: ['passes', 'blocks_at_once', 'waits'],
  // Whether the e-mail about a message leaves. When it does not, the message is saved all the same.
  mail: ['works', 'fails'],
  // A message without the parameter `file`, which no page calls optional.
  without_file: ['taken', 'refused'],
  // The clock of all times, which name no zone.
  zone: ['Europe/Kyiv', 'UTC'],
  // Whether the times of messages have a fraction of a second, as that of reading has.
  fractions: ['none', 'microseconds'],
  // Whether a search that brings the messages marks the chats as read.
  reading: ['marks_nothing', 'marks_read'],
  // What comes for a page after the last one.
  past_the_end: ['last', 'empty'],
  // Which message type has the questions to the shop.
  shop_questions: ['items', 'orders'],
  // Whether Rozetka's own lines come along.
  system_messages: ['hidden', 'shown'],
  message_order: ['oldest', 'newest'],
  // How a dead key is refused: as the pages say, or under HTTP 401.
  dead_key: ['documented', 'status_401'],
};
const usual = () => Object.fromEntries(Object.entries(SETTINGS).map(([name, values]) => [name, values[0]]));

const CALLS = {
  search: ['GET', /^\/messages\/search$/],
  counts: ['GET', /^\/messages\/counts$/],
  file: ['GET', /^\/messages\/download-file\/(\d+)$/],
  create: ['POST', /^\/messages\/create$/],
  chat: ['GET', /^\/messages\/(\d+)$/],
  update_chat: ['PUT', /^\/messages\/(\d+)$/],
  ...PUBLIC_CALLS,
};
// The parameters the log shows. The words of a search are not repeated.
const PARAMETERS = ['msgType', 'id', 'read', 'star_market', 'has_response_to_user', 'searchType', 'created_from', 'created_to', 'updated_from', 'updated_to', 'page', 'sort', 'expand', ...PUBLIC_PARAMETERS];

// Rozetka's refusals, by their `message`: what a rule of `next` may name as its `error`.
const REFUSALS = {
  server_error: [0, 'Код непередбачуваної помилки'],
  check_correctness_of_data: [1005, 'Перевірте правильність введених даних'],
  access_denied: [1010, 'В доступі відмовлено'],
  file_copy_failed: [1012, 'Помилка при копіюванні файлу'],
  unexpected_error: [1015, 'Неочікувана помилка'],
  mail_fail: [1016, 'Помилка відправки e-mail'],
  incorrect_enter_token: [1018, 'Некоректний токен входу'],
  entity_not_found: [1019, 'Сутність не знайдено'],
  incorrect_access_token: [1020, 'Невірний токен доступу'],
  user_not_found: [1021, 'Не вдалося знайти користувача'],
  invalid_credentials: [5401, 'Спроба неавторизованого доступу до методів, які вимагають авторизації'],
  not_found: [5404, 'Не знайдено'],
  technical_maintenance: [5503, 'Технічне обслуговування'],
  session_expired: [6001, 'Сесія закінчилася'],
};
const refused = (name, words) => {
  const [code, description] = REFUSALS[name];
  return { status: 200, body: { success: false, errors: { message: name, code, description: words ?? description, details: code === 1005 ? [] : null } }, reason: words ?? description };
};
const taken = content => ({ status: 200, body: { success: true, content } });
// What stands before Rozetka answers with a page and not in its form.
const page = (status, headers = {}) => ({
  status,
  headers: { 'Content-Type': 'text/html; charset=UTF-8', ...headers },
  body: Buffer.from(`<html>\r\n<head><title>${status}</title></head>\r\n<body>\r\n<center><h1>${status}</h1></center>\r\n<hr><center>nginx</center>\r\n</body>\r\n</html>\r\n`),
  reason: `a page under ${status}`,
});

// What the rules of the chat forbid.
const FORBIDDEN = [/[=+<>]/, /https?:|www\.|[\w-]+\.(?:com|net|org|ua|shop|store)\b|[\p{L}\d-]+\.укр(?!\p{L})/iu, /[\w.+-]+@[\w-]+\.\w+/, /(?<!\d)(?:(?:38)?0\d{9}|\(?\d{3}\)?[\s-]\d{3}[\s-]?\d{2}[\s-]?\d{2})(?!\d)/];

const isDay = value => /^\d{4}-\d\d-\d\d$/.test(value) && !Number.isNaN(Date.parse(`${value}T00:00Z`)) && new Date(`${value}T00:00Z`).toISOString().startsWith(value);
const isFlag = value => ['0', '1'].includes(value);
const isNumber = value => /^[1-9]\d{0,14}$/.test(value);
// What each filter of a search has to be.
const FILTERS = {
  msgType: value => ['orders', 'items', 'deleted'].includes(value),
  id: isNumber,
  read: isFlag,
  star_market: isFlag,
  has_response_to_user: isFlag,
  searchType: value => ['0', '1', '2', '3'].includes(value),
  created_from: isDay,
  created_to: isDay,
  updated_from: isDay,
  updated_to: isDay,
  page: isNumber,
  sort: value => /^[+-]?(?:read_market|user_fio|updated)$/.test(value),
};

const hasOwn = (data, name) => Object.hasOwn(data, name);

function create({ publicUrl, now }) {
  // One row of numbers for shops, buyers, orders, chats, messages and files:
  // they are new after a restart of the stand-in too.
  let sequence = Math.floor(now() / 1000);
  const nextNumber = () => (sequence += 1);
  const shops = new Map(); // id -> { id, name, manager }
  const keys = new Map(); // key -> { shop, rights, public_rights, used }
  const chats = []; // { id, shop, type, buyer, order, item, created, read, star, deleted, messages }
  const files = new Map(); // id -> what fileOf makes, and its chat
  const settings = usual();

  const at = () => Math.floor(now() / 1000);
  // sv-SE writes a time as Rozetka does: 2026-12-28 10:00:00.
  const written = time => new Date(time * 1000).toLocaleString('sv-SE', { timeZone: settings.zone });
  const publicTexts = createPublic({ shops, nextNumber, at, written, refused, taken });
  const fraction = number => `.${String(number % 1_000_000).padStart(6, '0')}`;
  const inOrder = messages => [...messages].sort((a, b) => a.at - b.at || a.id - b.id);
  const isLine = message => LINES.includes(message.author);
  const given = chat => inOrder(chat.messages).filter(message => settings.system_messages === 'shown' || !isLine(message));
  const isListed = chat => chat.messages.some(message => !isLine(message));
  const updated = chat => Math.max(chat.created, ...chat.messages.map(message => message.at));
  const unread = chat => chat.messages.filter(message => message.author === 'buyer' && !message.read);
  // Which message type a chat is of.
  const listOf = chat => (chat.type === TYPES.order || (chat.type === TYPES.shop && settings.shop_questions === 'orders') ? 'orders' : 'items');

  function addMessage(chat, { author, text = '', attached = [], status = STATUS.passed, at: time = at(), raw = null }) {
    const message = { id: nextNumber(), author, text, status, at: time, read: author === 'shop' ? null : false, raw, files: [] };
    message.files = attached.map(file => {
      const kept = { ...file, id: nextNumber(), chat };
      files.set(String(kept.id), kept);
      return kept;
    });
    chat.messages.push(message);
    return message;
  }

  function readAll(chat) {
    unread(chat).forEach(message => Object.assign(message, { read: true }));
    chat.read = at();
  }

  // --- Rozetka's own form of a chat and a message -------------------------------

  const TYPE_NAMES = { 'application/pdf': 'PDF', 'application/msword': 'DOC', 'application/vnd.ms-excel': 'EXCEL' };

  // `where` is lists or answers, which may differ in having the number.
  function messageAnswer(chat, message, where) {
    const { manager } = shops.get(chat.shop);
    const fromShop = message.author === 'shop';
    return {
      ...(['everywhere', where].includes(settings.message_ids) && { id: message.id }),
      chat_id: chat.id,
      body: message.text,
      created: `${written(message.at)}${settings.fractions === 'microseconds' ? fraction(message.id) : ''}`,
      read: message.read ? written(chat.read ?? message.at) : null,
      receiver_id: message.author === 'buyer' || message.author === 'system' ? manager.id : chat.buyer.id,
      sender: SENDERS[message.author],
      seller: fromShop
        ? {
            id: manager.id,
            login: manager.login,
            status: 0,
            skype: manager.login,
            fio: manager.name,
            email: manager.email,
            agent_id: null,
            lang: 'ua',
            seller_roles: [{ name: 'default_owner', type: 1, description: 'Власник', rule_name: null, data: null, created_at: 1486413514, updated_at: null }],
            seller_phones: [{ id: manager.id, phone_number: manager.phone, confirmed: true }],
            notify_phone: true,
            notify_email: true,
          }
        : null,
      seller_id: fromShop ? manager.id : null,
      files: message.files.map(file => ({
        id: file.id,
        name: file.name,
        size: file.bytes.length,
        chat_message_id: message.id,
        chat_id: chat.id,
        typeName: file.content_type.startsWith('image/') ? 'IMG' : TYPE_NAMES[file.content_type] ?? 'DOC',
      })),
      status: message.status,
      ...message.raw,
    };
  }

  // What comes only when `expand` names it. An order holds the buyer's phone and
  // the shop its bank account, as Rozetka's do.
  const EXTRAS = {
    messages: chat => {
      const messages = given(chat).map(message => messageAnswer(chat, message, 'lists'));
      return settings.message_order === 'newest' ? messages.reverse() : messages;
    },
    item: ({ item }) => item && { id: item.id, name: item.name, name_ua: item.name, price: '100.00', url: item.url },
    market: chat => ({ id: Number(chat.shop), title: shops.get(chat.shop).name, email: shops.get(chat.shop).manager.email, iban: 'UA00-EXAMPLE-ONLY' }),
    market_title: chat => shops.get(chat.shop).name,
    order: ({ order, created }) => order && { id: order.id, created: written(created), amount: '100.00', status: 1, status_group: 1, user_phone: '+15005550155', ttn: '' },
    order_data: ({ order, created }) => order && { id: order.id, created: written(created), amount: '100.00', total_quantity: 1, status: 1 },
    user_fio: ({ buyer }) => buyer.name,
    order_status: ({ order }) => order && { id: 1, name: 'Новый заказ', name_uk: 'Нове замовлення', status_group: 1 },
    unread_messages_count: chat => unread(chat).length,
    has_auto_message: () => false,
  };

  const chatAnswer = (chat, expand) => ({
    id: chat.id,
    created: written(chat.created),
    updated: written(updated(chat)),
    subject: { [TYPES.order]: `Замовлення № ${chat.order?.id}`, [TYPES.item]: chat.item?.name, [TYPES.shop]: `Питання від користувача ${chat.buyer.name}` }[chat.type],
    user: { id: chat.buyer.id, has_email: true, contact_fio: chat.buyer.name },
    read_market: chat.read === null ? null : `${written(chat.read)}${fraction(chat.id)}`,
    trash_market: Number(chat.deleted),
    star_market: Number(chat.star),
    order_id: chat.order?.id ?? null,
    type: chat.type,
    item_id: chat.item?.id ?? null,
    user_id: chat.buyer.id,
    ...Object.fromEntries(Object.entries(EXTRAS).filter(([name]) => expand.includes(name)).map(([name, extra]) => [name, extra(chat)])),
  });
  const expandOf = query => (query.get('expand') ?? '').split(',').map(name => name.trim());

  // --- reading -----------------------------------------------------------------

  const ORDERS = {
    // Those nobody has read are behind the others whichever way the list goes.
    read_market: (a, b, way) => (a.read === null) - (b.read === null) || (a.read - b.read) * way,
    user_fio: (a, b, way) => a.buyer.name.localeCompare(b.buyer.name) * way,
    updated: (a, b, way) => (updated(a) - updated(b)) * way,
  };

  // The words of a search, in the sender, the subject or the messages.
  function hasWords(chat, words, where) {
    const places = [[chat.buyer.name], [chatAnswer(chat, []).subject], chat.messages.filter(message => !isLine(message)).map(message => message.text)];
    const looked = where === '0' ? places.flat() : places[Number(where) - 1];
    return looked.some(text => String(text).toLowerCase().includes(words.toLowerCase()));
  }

  // What a search asks for, or null when a filter makes no sense and its
  // sender wants to know.
  function filtersOf(query, strict) {
    const asked = [...query].filter(([name]) => hasOwn(FILTERS, name));
    if (strict && asked.some(([name, value]) => !FILTERS[name](value))) return null;
    return Object.fromEntries(asked.filter(([name, value]) => FILTERS[name](value)));
  }

  function search(access, { query, headers }) {
    const asked = filtersOf(query, ['1', 'true'].includes(headers['accept-validate-exception']));
    if (!asked) return refused('check_correctness_of_data');
    const type = asked.msgType ?? 'items';
    const allowed = RIGHTS[access.rights];
    if (type === 'deleted' ? !allowed.length : !allowed.includes(type)) return refused('access_denied');

    const day = time => written(time).slice(0, 10);
    const words = query.get('search');
    const tests = [
      chat => chat.shop === access.shop && isListed(chat) && allowed.includes(listOf(chat)),
      chat => (type === 'deleted' ? chat.deleted : !chat.deleted && listOf(chat) === type),
      chat => !asked.id || String(chat.id) === asked.id,
      chat => !asked.read || (unread(chat).length === 0) === (asked.read === '1'),
      chat => !asked.star_market || chat.star === (asked.star_market === '1'),
      chat => !asked.has_response_to_user || chat.messages.some(message => message.author === 'shop') === (asked.has_response_to_user === '1'),
      chat => !asked.created_from || day(chat.created) >= asked.created_from,
      chat => !asked.created_to || day(chat.created) <= asked.created_to,
      chat => !asked.updated_from || day(updated(chat)) >= asked.updated_from,
      chat => !asked.updated_to || day(updated(chat)) <= asked.updated_to,
      chat => !words || hasWords(chat, words, asked.searchType ?? '0'),
    ];
    const sort = asked.sort ?? '-read_market';
    const order = ORDERS[sort.replace(/^[+-]/, '')];
    const found = chats.filter(chat => tests.every(fits => fits(chat))).sort((a, b) => order(a, b, sort.startsWith('-') ? -1 : 1) || b.id - a.id);
    const pageCount = Math.ceil(found.length / PAGE);
    const wanted = Number(asked.page ?? 1);
    const currentPage = settings.past_the_end === 'last' ? Math.max(1, Math.min(wanted, pageCount)) : wanted;
    const shown = found.slice((currentPage - 1) * PAGE, currentPage * PAGE);
    const expand = expandOf(query);
    const answer = taken({ chats: shown.map(chat => chatAnswer(chat, expand)), _meta: { totalCount: found.length, pageCount, currentPage, perPage: PAGE } });
    if (settings.reading === 'marks_read' && expand.includes('messages')) shown.forEach(readAll);
    return { ...answer, more: currentPage < pageCount };
  }

  function counts(access) {
    const own = chats.filter(chat => chat.shop === access.shop && isListed(chat) && RIGHTS[access.rights].includes(listOf(chat)));
    const live = own.filter(chat => !chat.deleted);
    const of = type => live.filter(chat => chat.type === TYPES[type]);
    const unreadOf = list => list.filter(chat => unread(chat).length).length;
    const messagesOf = list => list.reduce((sum, chat) => sum + unread(chat).length, 0);
    return taken({
      totalUnread: unreadOf(live),
      total: live.length,
      totalUnreadMessages: messagesOf(live),
      ordersChatUnread: unreadOf(of('order')),
      ordersChatAll: of('order').length,
      orderMessagesUnread: messagesOf(of('order')),
      itemSellerMessagesUnread: messagesOf([...of('item'), ...of('shop')]),
      itemsChatUnread: unreadOf(of('item')),
      itemsChatFeatured: of('item').filter(chat => chat.star).length,
      itemsChatAll: of('item').length,
      sellerChatAll: of('shop').length,
      sellerChatUnread: unreadOf(of('shop')),
      deletedChats: own.length - live.length,
      customerRequestsUnread: 0,
      customerRequestsAll: 0,
      customerRequestsInProcessingCount: 0,
      orderRefundAll: 0,
      orderRefundRead: 0,
      orderRefundUnread: 0,
      feedback: { all: 0, unread: 0 },
    });
  }

  // --- writing -----------------------------------------------------------------

  const isWhole = value => Number.isSafeInteger(value) && value > 0;

  function send(access, chat, body) {
    const complete =
      body &&
      typeof body.body === 'string' && body.body.trim() && [...body.body].length <= TEXT_LIMIT &&
      isWhole(body.chat_id) && isWhole(body.receiver_id) &&
      hasOwn(body, 'sendEmailUser') && [0, 1, null].includes(body.sendEmailUser) &&
      (settings.without_file === 'taken' || hasOwn(body, 'file'));
    if (!complete) return refused('check_correctness_of_data');
    if (!chat) return refused('entity_not_found');
    if (body.receiver_id !== chat.buyer.id) return refused('user_not_found');
    if (body.file) return refused('file_copy_failed');
    const isBlocked = settings.moderation === 'blocks_at_once' || FORBIDDEN.some(sign => sign.test(body.body));
    const message = addMessage(chat, { author: 'shop', text: body.body, status: isBlocked ? STATUS.blocked : STATUS.new });
    const answer = settings.mail === 'fails' ? refused('mail_fail') : taken(messageAnswer(chat, message, 'answers'));
    // The automatic check comes after the answer.
    if (!isBlocked) message.status = settings.moderation === 'waits' ? STATUS.checked : STATUS.passed;
    return { ...answer, message_id: message.id };
  }

  function update(chat, body) {
    if (!body) return refused('check_correctness_of_data');
    if (hasOwn(body, 'star_market')) chat.star = Boolean(body.star_market);
    if (body.read_market === null) {
      chat.read = null;
      const last = inOrder(chat.messages).filter(message => message.author === 'buyer').at(-1);
      if (last) last.read = false;
    }
    return taken(chatAnswer(chat, []));
  }

  // --- what server.mjs asks for ------------------------------------------------

  function identify(asked) {
    const query = Object.fromEntries([...asked.query].filter(([name]) => PARAMETERS.includes(name)));
    const [call = null, [, pattern] = []] = Object.entries(CALLS).find(([, [method, one]]) => method === asked.method && one.test(asked.path)) ?? [];
    const [, name] = call ? asked.path.match(pattern) : [];
    const access = keys.get(String(asked.headers.authorization ?? '').match(/^Bearer (.+)$/)?.[1]);
    const named = { call, access, name, shop: access?.shop, query };
    if (call === 'search') return { ...named, thread: query.id, site: query.msgType ?? 'items' };
    const file = call === 'file' ? files.get(name) : null;
    if (file && file.chat.shop === access?.shop) return { ...named, thread: String(file.chat.id) };
    if (['chat', 'update_chat'].includes(call)) Object.assign(named, { thread: name });
    if (!['create', 'update_chat', 'create_comment', 'reply_review'].includes(call)) return isPublic(call) ? { ...named, ...publicTexts.named(call, query) } : named;
    const data = /^application\/json\b/i.test(asked.headers['content-type'] ?? '') ? parse(asked.raw.toString('utf8')) : null;
    named.body = data && typeof data === 'object' && !Array.isArray(data) ? data : null;
    if (isPublic(call)) return { ...named, ...publicTexts.named(call, query, named.body) };
    if (call !== 'create') return named;
    return {
      ...named,
      thread: named.body?.chat_id === undefined ? undefined : String(named.body.chat_id),
      sending: { text: named.body?.body ?? null, files: named.body?.file ? [{ name: null, content_type: null, size: null }] : [] },
    };
  }

  function carryOut(asked, named) {
    const { call, access, name, thread, body } = named;
    if (call === 'search') return search(access, asked);
    if (isPublic(call)) return publicTexts.perform(asked, named);
    if (!RIGHTS[access.rights].length) return refused('access_denied');
    if (call === 'counts') return counts(access);
    const file = call === 'file' ? files.get(name) : null;
    const id = file ? String(file.chat.id) : thread;
    const chat = chats.find(one => one.shop === access.shop && String(one.id) === id);
    if (chat && !RIGHTS[access.rights].includes(listOf(chat))) return refused('access_denied');
    if (['create', 'update_chat'].includes(call) && access.rights === 'read') return refused('access_denied');
    if (call === 'create') return send(access, chat, body);
    if (!chat || file?.missing) return refused('entity_not_found');
    if (call === 'file') return { status: 200, body: file.bytes, headers: { 'Content-Type': file.content_type }, takes_ms: file.takes_ms };
    if (call === 'update_chat') return update(chat, body);
    readAll(chat);
    return taken(chatAnswer(chat, expandOf(asked.query)));
  }

  function perform(asked, named) {
    const { call, access } = named;
    if (!call) return refused('not_found');
    if (access && at() - access.used > KEY_LIFE) access.rights = 'revoked';
    if (!access || access.rights === 'revoked') {
      return { ...refused(call === 'search' || isPublic(call) ? 'invalid_credentials' : 'incorrect_access_token'), ...(settings.dead_key === 'status_401' && { status: 401 }) };
    }
    const answer = carryOut(asked, named);
    if (answer.body.success !== false) access.used = at();
    return answer;
  }

  const refusal = ({ error, status, message }) => (status && !error ? page(status) : { ...refused(error ?? 'check_correctness_of_data', message), status: status ?? 200 });

  const throttled = ({ retry_after: wait = null }) => page(429, wait === null ? {} : { 'Retry-After': String(wait) });

  // --- the control API ---------------------------------------------------------

  const knownShop = id => {
    if (!shops.has(String(id))) throw new ControlError('no such shop');
    return shops.get(String(id));
  };
  const knownChat = thread => {
    const chat = chats.find(one => String(one.id) === String(thread));
    if (!chat) throw new ControlError('no such thread');
    return chat;
  };
  const number = (value, name) => {
    if (value === undefined) return nextNumber();
    if (!isNumber(String(value))) throw new ControlError(`the id of ${name} is a number`);
    return Number(value);
  };

  const control = {
    usual: () => Object.assign(settings, usual()),

    own: {
      reset(data) {
        allow(data, []);
        return { ...control.usual() };
      },

      open(data) {
        allow(data, ['thread']);
        const chat = knownChat(data.thread);
        readAll(chat);
        return { thread: String(chat.id) };
      },

      decide(data) {
        allow(data, ['message', 'verdict']);
        const status = VERDICTS[oneOf(data.verdict, Object.keys(VERDICTS), 'verdict')];
        const message = chats.flatMap(chat => chat.messages).find(one => one.id === data.message);
        if (message?.status !== STATUS.checked) throw new ControlError('no such message waits for the check');
        message.status = status;
        return { message: message.id, status };
      },

      ...publicTexts.own,
    },

    shops(data) {
      allow(data, ['id', 'key', 'name', 'rights', 'public_rights', 'used_at']);
      const { key, rights, public_rights: publicRights } = data;
      if (rights !== undefined) oneOf(rights, Object.keys(RIGHTS), 'rights');
      if (publicRights !== undefined) oneOf(publicRights, Object.keys(PUBLIC_RIGHTS), 'public_rights');
      const used = data.used_at === undefined ? undefined : seconds(data.used_at, 'used_at');
      const known = keys.get(key);
      if (known && data.id !== undefined && String(data.id) !== known.shop) throw new ControlError('this key is of another shop');
      const id = known?.shop ?? String(number(data.id, 'a shop'));
      if (!shops.has(id) && !key) throw new ControlError('a new shop needs a key');
      const managerId = shops.get(id)?.manager.id ?? nextNumber();
      const shop = shops.get(id) ?? {
        id,
        name: `Shop ${id}`,
        manager: { id: managerId, login: `manager-${managerId}`, name: 'Manager Example', email: `manager-${managerId}@example.test`, phone: '+15005550199' },
      };
      shops.set(id, Object.assign(shop, { name: data.name ?? shop.name }));
      if (key) keys.set(key, { shop: id, rights: rights ?? known?.rights ?? 'write', public_rights: publicRights ?? known?.public_rights ?? 'write', used: used ?? (rights ? undefined : known?.used) ?? at() });
      else keys.forEach(access => access.shop === id && Object.assign(access, { rights: rights ?? access.rights, public_rights: publicRights ?? access.public_rights, used: used ?? access.used }));
      return { id, name: shop.name };
    },

    threads(data) {
      allow(data, ['shop', 'buyer', 'order', 'item', 'created_at', 'deleted', 'messages']);
      const { id: shop } = knownShop(data.shop);
      allow(data.buyer ?? {}, ['id', 'name']);
      allow(data.order ?? {}, ['id']);
      allow(data.item ?? {}, ['id', 'name', 'url']);
      if (data.order && data.item) throw new ControlError('a chat is about an order or about a product');
      const buyerId = number(data.buyer?.id, 'a buyer');
      const kind = (data.order && 'order') || (data.item && 'item') || 'shop';
      const subjectId = kind === 'shop' ? null : number(data[kind].id, `an ${kind}`);
      let chat = chats.find(one => one.shop === shop && one.buyer.id === buyerId && one.type === TYPES[kind] && (one[kind]?.id ?? null) === subjectId);
      if (!chat) {
        const created = data.created_at === undefined ? Math.min(at(), ...(data.messages ?? []).map(one => (one.written_at ? seconds(one.written_at, 'written_at') : at()))) : seconds(data.created_at, 'created_at');
        chat = { id: nextNumber(), shop, type: TYPES[kind], buyer: { id: buyerId, name: `Buyer ${buyerId}` }, order: null, item: null, created, read: null, star: false, deleted: false, messages: [] };
        if (kind === 'order') {
          chat.order = { id: subjectId };
          addMessage(chat, { author: 'system', text: `Нове замовлення № ${subjectId}`, at: created });
          addMessage(chat, { author: 'platform', text: `Ваше замовлення № ${subjectId} прийнято`, at: created });
        }
        if (kind === 'item') chat.item = { id: subjectId, name: `Product ${subjectId}`, url: `https://rozetka.com.ua/ua/${subjectId}/p${subjectId}/` };
        chats.push(chat);
      }
      Object.assign(chat.buyer, data.buyer, { id: buyerId });
      if (chat.item) Object.assign(chat.item, data.item, { id: subjectId });
      chat.deleted = data.deleted ?? chat.deleted;
      const messages = (data.messages ?? []).flatMap(one => control.messages({ ...(typeof one === 'string' ? { text: one } : one), thread: chat.id }).ids);
      return { thread: String(chat.id), shop, buyer: { ...chat.buyer }, order: chat.order && { ...chat.order }, item: chat.item && { ...chat.item }, messages };
    },

    messages(data) {
      allow(data, ['thread', 'author', 'text', 'files', 'status', 'written_at', 'raw']);
      const chat = knownChat(data.thread);
      const author = oneOf(data.author ?? 'buyer', Object.keys(SENDERS), 'author');
      const { text, status, raw } = data;
      if (status !== undefined) oneOf(status, [0, 1, 2, 3, 4, 5], 'status');
      const attached = (data.files ?? []).map(fileOf);
      if (text === undefined && !attached.length && !raw) throw new ControlError('a message needs a text or files');
      const time = data.written_at === undefined ? undefined : seconds(data.written_at, 'written_at');
      if (author === 'shop') readAll(chat);
      return { ids: [addMessage(chat, { author, text, attached, status, at: time, raw }).id] };
    },

    edit() {
      throw new ControlError('a message cannot be corrected on Rozetka');
    },

    dialog({ thread }) {
      return inOrder(knownChat(thread).messages).map(message => ({
        id: message.id,
        author: message.author,
        text: message.text,
        files: message.files.map(file => ({ name: file.name, content_type: file.content_type, size: file.bytes.length })),
        status: message.status,
        written_at: new Date(message.at * 1000).toISOString().replace('.000', ''),
        read: Boolean(message.read),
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

export const rozetka = { key: 'rozetka', calls: Object.keys(CALLS), refusals: Object.keys(REFUSALS), create };
