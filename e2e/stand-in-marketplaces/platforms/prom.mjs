// Prom's side of the stand-in marketplaces (../server.mjs): the chat of a
// company on prom.ua and bigl.ua as Prom's API pages describe it
// (https://public-api.docs.prom.ua, the section Chat).
//
// The real address is https://my.prom.ua/api/v1, and /prom stands for the whole
// of it: https://my.prom.ua/api/v1/chat/rooms is /prom/chat/rooms here.
//
// Documented, and answered so:
//   - `Authorization: Bearer <token>`. 401 for a token that is wrong, deleted
//     or out of date; 403 without the right to chats, and for a POST with the
//     right to read only;
//   - GET /chat/rooms: status (active unless named), date_from and date_to by
//     the last message, limit (20, at most 20), offset, sort (asc unless desc)
//     by the last message, project;
//   - GET /chat/messages_history: status, date_from and date_to by the time
//     sent, limit (20, at most 100), offset, sort (asc unless desc), user_id,
//     room_ident, project. No answer names the project of a room or a message;
//   - POST /chat/send_message, JSON: room_ident, or user_id where there is none,
//     body of at most 2000 characters, project;
//   - POST /chat/send_attachments, multipart: room_ident or user_id, one or more
//     `attachments` of at most 10 MB, attachments_type IMAGE (jpg, png) or FILE
//     (pdf), project; one kind a request, and no text goes with them: a field
//     `body` beside the files is no error, and the buyer never sees it;
//   - POST /chat/mark_message_read, JSON: message_id (a number), room_id (the
//     uuid of a message, not the number of a room);
//   - a refusal of these three comes under HTTP 200 as { status: 'error',
//     message }: "Chat is disabled", "Not allowed Content-Type: ...", "No such
//     room_id";
//   - times are UTC without a zone, 2026-01-15T10:30:00.
// The section's other two calls, send_order_context and the deprecated
// send_file, are not here: the helpdesk makes neither.
//
// Where the pages are silent it takes the answer that is hardest on the
// helpdesk, so that nothing rests on a guess:
//   - a room shows once it has a message, and the history also has the messages
//     of archived and banned rooms;
//   - reading without a project gives both sites, sending without one is refused;
//   - a limit over the maximum, a time of another form and an unknown value of a
//     parameter are answered 400 { error }, the form of Prom's other sections;
//   - a text that is empty or too long, a file that is too large, an unknown
//     dialog and a banned one are refused under HTTP 200;
//   - the shop's own messages carry the name and the phone of its manager, and a
//     line of the platform the platform's name, never the buyer's;
//   - a file's address opens without the token;
//   - reading the history marks nothing as read; 429 has a Retry-After.
// Some points can be switched with POST /__e2e/prom/settings, to test each way;
// the first of each is the likeliest, and the usual one:
//   message_id    'data' (the schema: { status, data: { message_id } }), 'top'
//                 (the example: { status, message_id }), for send_message only, or
//                 'none': neither sending call names the message;
//   own_id        'same': the history has a message that was sent under the number
//                 the answer named; 'other': under another;
//   markup        'kept': the history gives a text as it was written; 'escaped': as
//                 HTML, with &lt; for < and <br> for a new line; 'removed': HTML tags
//                 are taken out of it, and the buyer does not see them either;
//   refused_with  200 (documented: the refusal is in the body) or 400 { error }, the
//                 form of Prom's other sections;
//   text_limit    2000 (documented) or 1000, which an integrator keeps to;
//   date_from     'after' leaves out what was sent in that very second, 'from'
//                 has it too;
//   context       'message' is a message of its own before the text it came with,
//                 'text' is in the fields of the text itself.
//
// The control API's own fields for Prom (../server.mjs has the rest):
//
//   shops     { id, key, name, rights, chat }: `id` is the company's number and is
//             made up when absent. `rights` of the key: write (reading too), read,
//             none, or revoked, as a key that was deleted or has ended. The same id
//             with another key gives the shop a second one; without a key the rights
//             are those of all its keys. `chat: false` is a chat switched off in the
//             shop's settings. Answers { id, name }
//   threads   { shop, buyer: { id, name, phone, client_id }, site, status, company,
//             ident, messages }: a room. `site` is promua or biglua. `company` puts
//             another company's number in its name, as a chat our people have with
//             another seller would have; `ident` gives the whole name. The same
//             room again changes it. Answers { thread, shop, site, id, room_id, buyer,
//             messages }, `thread` being the room's ident
//   messages  { thread, shop, site, author, text, files, context, type, written_at,
//             raw }: `author` is buyer, shop (written in the cabinet), system or
//             platform (a notification). `context` { type: order | product, id,
//             image_url } is the card of what the dialog is about. Prom has no text
//             beside a file, so a context, a text and the files come as messages of
//             their own, in this order (the setting `context` has the other way for
//             a context). `type` gives a message another type, and `raw` lays fields
//             over the message as it is answered, for one that makes no sense:
//             { date_sent: 'yesterday' }. `shop` and `site` are needed only where two
//             rooms have one ident. Answers { ids }
//
// The list `sent` has of each sending call { text, attachments_type, files },
// each file with its name, the type its part named, its size and its sha256; and
// `told_id`, the number the answer named, where `message_id` is the one the
// message has in the dialog.
import { randomUUID } from 'node:crypto';
import { STATUS_CODES } from 'node:http';
import { ControlError, allow, fileOf, inShort, oneOf, parse, seconds } from '../common.mjs';

const SITES = ['promua', 'biglua'];
const RIGHTS = ['write', 'read', 'none', 'revoked'];
const ROOM_STATUSES = ['active', 'archived', 'banned'];
// Prom's type of a message by its author; the last two are is_sender false.
const TYPES = { buyer: 'message', shop: 'message', system: 'system', platform: 'notification' };
const FILE_LIMIT = 10 * 1024 * 1024;
const FILE_TYPES = { IMAGE: ['image/jpeg', 'image/png'], FILE: ['application/pdf'] };
const TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/;

const SETTINGS = {
  message_id: ['data', 'top', 'none'],
  own_id: ['same', 'other'],
  markup: ['kept', 'escaped', 'removed'],
  refused_with: [200, 400],
  text_limit: [2000, 1000],
  date_from: ['after', 'from'],
  context: ['message', 'text'],
};
const USUAL = Object.fromEntries(Object.entries(SETTINGS).map(([name, [usual]]) => [name, usual]));
const ENTITIES = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;', '\n': '<br>' };

const CALLS = {
  rooms: ['GET', '/chat/rooms'],
  messages_history: ['GET', '/chat/messages_history'],
  send_message: ['POST', '/chat/send_message'],
  send_attachments: ['POST', '/chat/send_attachments'],
  mark_message_read: ['POST', '/chat/mark_message_read'],
  file: ['GET', '/files/'],
};
// The parameters the log shows; anything else in a query is not repeated.
const PARAMETERS = ['status', 'date_from', 'date_to', 'limit', 'offset', 'sort', 'project', 'user_id', 'room_ident'];

const ok = data => ({ status: 200, body: { status: 'ok', data } });
const failed = (status, error = STATUS_CODES[status]) => ({ status, body: { error }, reason: error });
const unauthorized = () => failed(401, 'Not Authenticated');

// A parameter Prom would not understand.
class BadParameter extends Error {}

const written = at => new Date(at * 1000).toISOString().slice(0, 19);

function create({ publicUrl, now }) {
  // One row of numbers for companies, users, rooms and messages: they fit
  // Prom's integers and are new after a restart of the stand-in too.
  let sequence = Math.floor(now() / 1000);
  const nextNumber = () => (sequence += 1);
  const shops = new Map(); // id -> { id, name, manager, chat }
  const keys = new Map(); // key -> { shop, rights }
  const rooms = []; // { id, uuid, ident, shop, site, status, buyer, messages }
  const files = new Map(); // uid -> what fileOf makes, and its room
  const settings = { ...USUAL };

  const refused = reason => (settings.refused_with === 400 ? failed(400, reason) : { status: 200, body: { status: 'error', message: reason }, reason });
  const inOrder = messages => [...messages].sort((a, b) => a.at - b.at || a.id - b.id);
  const lastOf = room => inOrder(room.messages).at(-1);

  function addMessage(room, { author, type, text = null, attached = [], context = null, at = Math.floor(now() / 1000), raw = null }) {
    const attachments = attached.map(file => {
      const uid = randomUUID();
      files.set(uid, { ...file, room });
      return { uid, ...file };
    });
    const message = { id: nextNumber(), author, type, text, attachments, context, at, edited_at: null, read: false, raw };
    room.messages.push(message);
    return message;
  }

  // --- Prom's own form of a room and a message ---------------------------------

  // A text as people see it on Prom, and as the history has it.
  const shown = text => (settings.markup === 'removed' ? text?.replace(/<[^<>]+>/g, '') ?? null : text);
  const told = text => (settings.markup === 'escaped' ? text?.replace(/[&<>"'\n]/g, one => ENTITIES[one]) ?? null : shown(text));

  const roomAnswer = room => ({
    id: room.id,
    ident: room.ident,
    date_sent: written(lastOf(room).at),
    status: room.status,
    last_message_id: lastOf(room).id,
    buyer_client_id: room.buyer.client_id,
  });

  function sender(room, author) {
    if (author === 'buyer') return { user_name: room.buyer.name, user_ident: String(room.buyer.id), user_phone: room.buyer.phone };
    if (author === 'shop') {
      const { manager } = shops.get(room.shop);
      return { user_name: manager.name, user_ident: String(manager.id), user_phone: manager.phone };
    }
    return { user_name: 'Prom.ua', user_ident: '0', user_phone: null };
  }

  const messageAnswer = (room, message) => ({
    id: message.id,
    room_id: room.uuid,
    room_ident: room.ident,
    body: told(message.text),
    date_sent: written(message.at),
    date_edited: message.edited_at && written(message.edited_at),
    type: message.type,
    status: message.read ? 'read' : 'new',
    context_item_id: message.context?.id ?? null,
    context_item_image_url: message.context?.image_url ?? null,
    context_item_type: message.context?.type ?? null,
    attachments: message.attachments.length
      ? message.attachments.map(file => ({
          attachment_uid: file.uid,
          attachment_name: file.name,
          attachment_type: file.content_type.startsWith('image/') ? 'IMAGE' : 'FILE',
          attachment_mime_type: file.content_type,
          attachment_size: file.said_size ?? file.bytes.length,
          attachment_url: file.address === false ? null : `${publicUrl}/prom/files/${file.uid}/${encodeURIComponent(file.name)}`,
        }))
      : null,
    ...sender(room, message.author),
    buyer_client_id: room.buyer.client_id,
    is_sender: message.author === 'shop',
    ...message.raw,
  });

  // --- reading -----------------------------------------------------------------

  const choice = (query, name, values) => {
    const value = query.get(name);
    if (value !== null && !values.includes(value)) throw new BadParameter(`${name}: one of ${values.join(', ')}`);
    return value;
  };
  const whole = (query, name, { usual, max = Infinity, min = 0 }) => {
    const value = query.has(name) ? query.get(name) : String(usual);
    if (!/^\d+$/.test(value) || Number(value) < min || Number(value) > max) throw new BadParameter(`${name}: a whole number${max === Infinity ? '' : ` of at most ${max}`}`);
    return Number(value);
  };
  const time = (query, name) => {
    const value = query.get(name);
    if (value !== null && (!TIME.test(value) || Number.isNaN(Date.parse(`${value}Z`)))) throw new BadParameter(`${name}: a time such as 2023-08-22T12:50:34`);
    return value === null ? null : Date.parse(`${value}Z`) / 1000;
  };

  // The rows a query asks for: within its dates, in its order, its page, and
  // whether the page is full.
  function page(rows, query, max) {
    const from = time(query, 'date_from');
    const to = time(query, 'date_to');
    const descending = choice(query, 'sort', ['asc', 'desc']) === 'desc';
    const limit = whole(query, 'limit', { usual: 20, max, min: 1 });
    const offset = whole(query, 'offset', { usual: 0 });
    const found = rows
      .filter(row => from === null || row.at > from || (settings.date_from === 'from' && row.at === from))
      .filter(row => to === null || row.at < to)
      .sort((a, b) => (a.at - b.at || a.id - b.id) * (descending ? -1 : 1));
    const shown = found.slice(offset, offset + limit).map(row => row.answer());
    return { shown, more: shown.length === limit };
  }

  const ofSite = (shop, query) => {
    const project = choice(query, 'project', [...SITES, 'all']) ?? 'all';
    return rooms.filter(room => room.shop === shop && (project === 'all' || room.site === project));
  };

  function roomList(shop, query) {
    const status = choice(query, 'status', ROOM_STATUSES) ?? 'active';
    const rows = ofSite(shop, query)
      .filter(room => room.status === status && room.messages.length)
      .map(room => ({ id: lastOf(room).id, at: lastOf(room).at, answer: () => roomAnswer(room) }));
    const { shown, more } = page(rows, query, 20);
    return { ...ok({ rooms: shown }), more };
  }

  function history(shop, query) {
    const status = choice(query, 'status', ['new', 'read']);
    const user = query.has('user_id') ? whole(query, 'user_id', {}) : null;
    const rows = ofSite(shop, query)
      .filter(room => (user === null || room.buyer.id === user) && (!query.has('room_ident') || room.ident === query.get('room_ident')))
      .flatMap(room => room.messages.map(message => ({ id: message.id, at: message.at, message, answer: () => messageAnswer(room, message) })))
      .filter(({ message }) => status === null || message.read === (status === 'read'));
    const { shown, more } = page(rows, query, 100);
    return { ...ok({ messages: shown }), more };
  }

  // --- sending -----------------------------------------------------------------

  // The body of a sending call as Prom takes it, or null: JSON, or a form whose
  // repeated `attachments` are files.
  async function sentBody(call, { headers, raw }) {
    const type = String(headers['content-type'] || '');
    if (call !== 'send_attachments') {
      const data = /^application\/json\b/i.test(type) ? parse(raw.toString('utf8')) : null;
      return data && typeof data === 'object' ? data : null;
    }
    const form = await new Response(raw, { headers: { 'content-type': type } }).formData().catch(() => null);
    if (!form) return null;
    const attachments = await Promise.all(
      form.getAll('attachments').filter(part => typeof part !== 'string')
        .map(async part => ({ name: part.name, content_type: part.type, bytes: Buffer.from(await part.arrayBuffer()) }))
    );
    return { ...Object.fromEntries([...form].filter(([, value]) => typeof value === 'string')), attachments };
  }

  // The answer to a message that was taken: its number at the place the settings
  // name, and maybe not the one it has in the history.
  function taken(call, { id }) {
    const said = settings.own_id === 'other' ? nextNumber() : id;
    if (settings.message_id === 'none') return { status: 200, body: { status: 'ok' }, message_id: id, told_id: null };
    const answer = settings.message_id === 'top' && call === 'send_message' ? { status: 200, body: { status: 'ok', message_id: said } } : ok({ message_id: said });
    return { ...answer, message_id: id, told_id: said };
  }

  // room_ident counts before user_id.
  const roomOf = (shop, body) =>
    rooms.find(room => room.shop === shop && room.site === body?.project && (body.room_ident ? room.ident === body.room_ident : String(room.buyer.id) === String(body.user_id)));

  function send(call, shop, body) {
    if (!body) return failed(400);
    if (!SITES.includes(body.project)) return refused(`project: one of ${SITES.join(', ')}`);
    if (!shops.get(shop).chat) return refused('Chat is disabled');
    const room = roomOf(shop, body);
    if (!room) return refused('No such room');
    if (room.status === 'banned') return refused('The room is banned');
    if (call === 'send_message') {
      const length = typeof body.body === 'string' ? [...body.body].length : 0;
      if (length < 1 || length > settings.text_limit) return refused(`body: 1 to ${settings.text_limit} characters`);
      return taken(call, addMessage(room, { author: 'shop', type: 'message', text: body.body }));
    }
    const allowed = FILE_TYPES[body.attachments_type];
    if (!allowed) return refused('attachments_type: IMAGE or FILE');
    if (!body.attachments.length) return refused('attachments: at least one file');
    const wrong = body.attachments.find(file => !allowed.includes(file.content_type));
    if (wrong) return refused(`Not allowed Content-Type: ${wrong.content_type} for attachments type: ${body.attachments_type}`);
    if (body.attachments.some(file => file.bytes.length > FILE_LIMIT)) return refused('attachments: at most 10 MB a file');
    return taken(call, addMessage(room, { author: 'shop', type: 'attachment', attached: body.attachments }));
  }

  function markRead(shop, body) {
    if (!body) return failed(400);
    const room = rooms.find(one => one.shop === shop && one.uuid === body.room_id);
    if (!room) return refused('No such room_id');
    const message = room.messages.find(one => one.id === body.message_id);
    if (!message) return refused('No such message_id');
    message.read = true;
    return { status: 200, body: { status: 'ok' } };
  }

  // --- what server.mjs asks for ------------------------------------------------

  async function identify(asked) {
    const call = Object.keys(CALLS).find(name => {
      const [method, path] = CALLS[name];
      return method === asked.method && (path.endsWith('/') ? asked.path.startsWith(path) : asked.path === path);
    }) ?? null;
    const query = Object.fromEntries([...asked.query].filter(([name]) => PARAMETERS.includes(name)));
    if (call === 'file') {
      const file = files.get(asked.path.split('/')[2]);
      return { call, file, shop: file?.room.shop, thread: file?.room.ident, site: file?.room.site, query };
    }
    const key = String(asked.headers.authorization || '').match(/^Bearer (.+)$/)?.[1];
    const access = keys.get(key);
    const named = { call, access, shop: access?.shop, thread: query.room_ident, site: query.project, query };
    if (!call || asked.method !== 'POST') return named;
    const body = await sentBody(call, asked);
    const room = body && (call === 'mark_message_read' ? rooms.find(one => one.uuid === body.room_id) : roomOf(access?.shop, body));
    Object.assign(named, { body, thread: room?.ident ?? body?.room_ident, site: room?.site ?? body?.project });
    if (call !== 'mark_message_read') {
      named.sending = { text: body?.body ?? null, attachments_type: body?.attachments_type ?? null, files: (body?.attachments ?? []).map(inShort) };
    }
    return named;
  }

  function perform(asked, { call, access, file, body }) {
    if (!call) return failed(404);
    if (call === 'file') {
      if (!file || file.missing) return failed(404);
      return { status: 200, body: file.bytes, headers: { 'Content-Type': file.content_type }, takes_ms: file.takes_ms };
    }
    if (!access || access.rights === 'revoked') return unauthorized();
    if (access.rights === 'none' || (asked.method === 'POST' && access.rights !== 'write')) return failed(403);
    try {
      if (call === 'rooms') return roomList(access.shop, asked.query);
      if (call === 'messages_history') return history(access.shop, asked.query);
    } catch (error) {
      if (error instanceof BadParameter) return failed(400, error.message);
      throw error;
    }
    return call === 'mark_message_read' ? markRead(access.shop, body) : send(call, access.shop, body);
  }

  const refusal = ({ status, message }) => {
    if (!status) return refused(message ?? 'Chat is disabled');
    return status === 401 && !message ? unauthorized() : failed(status, message);
  };

  const throttled = ({ retry_after: wait = 5 }) => ({ ...failed(429), headers: wait === null ? {} : { 'Retry-After': String(wait) } });

  // --- the control API ---------------------------------------------------------

  const knownShop = id => {
    if (!shops.has(String(id))) throw new ControlError('no such shop');
    return shops.get(String(id));
  };

  function knownRoom({ thread, shop, site }) {
    const found = rooms.filter(room => room.ident === thread && (shop === undefined || room.shop === String(shop)) && (site === undefined || room.site === site));
    if (!found.length) throw new ControlError('no such thread');
    if (found.length > 1) throw new ControlError('two rooms have this name: say the shop and the site');
    return found[0];
  }

  const control = {
    shops(data) {
      allow(data, ['id', 'key', 'name', 'rights', 'chat']);
      const { key, rights } = data;
      if (rights !== undefined) oneOf(rights, RIGHTS, 'rights');
      if (data.id !== undefined && !/^\d+$/.test(String(data.id))) throw new ControlError('the id of a shop is a number');
      if (keys.has(key) && String(data.id ?? keys.get(key).shop) !== keys.get(key).shop) throw new ControlError('this key is of another shop');
      const id = String(data.id ?? keys.get(key)?.shop ?? nextNumber());
      if (!shops.has(id) && !key) throw new ControlError('a new shop needs a key');
      const shop = shops.get(id) ?? { id, name: `Shop ${id}`, chat: true, manager: { id: nextNumber(), name: 'Manager Example', phone: '+15005550199' } };
      Object.assign(shop, { name: data.name ?? shop.name, chat: data.chat ?? shop.chat });
      shops.set(id, shop);
      if (key) keys.set(key, { shop: id, rights: rights ?? keys.get(key)?.rights ?? 'write' });
      else if (rights) keys.forEach(access => access.shop === id && Object.assign(access, { rights }));
      return { id, name: shop.name };
    },

    threads(data) {
      allow(data, ['shop', 'buyer', 'site', 'status', 'company', 'ident', 'messages']);
      const { id: shop } = knownShop(data.shop);
      const site = oneOf(data.site ?? 'promua', SITES, 'site');
      allow(data.buyer ?? {}, ['id', 'name', 'phone', 'client_id']);
      const buyerId = Number(data.buyer?.id ?? nextNumber());
      if (!Number.isSafeInteger(buyerId)) throw new ControlError('the id of a buyer is a number');
      const ident = data.ident ?? `${buyerId}_${data.company ?? shop}_buyer`;
      let room = rooms.find(one => one.shop === shop && one.site === site && one.ident === ident);
      if (!room) {
        room = { id: nextNumber(), uuid: randomUUID(), ident, shop, site, status: 'active', buyer: { id: buyerId, name: `Buyer ${buyerId}`, phone: null, client_id: null }, messages: [] };
        rooms.push(room);
      }
      Object.assign(room.buyer, data.buyer, { id: room.buyer.id });
      room.status = oneOf(data.status ?? room.status, ROOM_STATUSES, 'status');
      const messages = (data.messages ?? []).flatMap(one => control.messages({ ...(typeof one === 'string' ? { text: one } : one), thread: ident, shop, site }).ids);
      return { thread: ident, shop, site, id: room.id, room_id: room.uuid, buyer: room.buyer, messages };
    },

    messages(data) {
      allow(data, ['thread', 'shop', 'site', 'author', 'text', 'files', 'context', 'type', 'written_at', 'raw']);
      const room = knownRoom(data);
      const author = oneOf(data.author ?? 'buyer', Object.keys(TYPES), 'author');
      const { text, context, raw } = data;
      const attached = (data.files ?? []).map(fileOf);
      const at = data.written_at === undefined ? undefined : seconds(data.written_at, 'written_at');
      if (context) {
        allow(context, ['type', 'id', 'image_url']);
        oneOf(context.type, ['order', 'product', 'file'], 'the type of a context');
      }
      const withText = settings.context === 'text' && text !== undefined;
      const parts = [
        context && !withText && { type: 'context', context },
        text !== undefined && { type: TYPES[author], text, ...(withText && { context }) },
        attached.length > 0 && { type: 'attachment', attached },
      ].filter(Boolean);
      // A message of a type without a text: a notice, or one nobody knows.
      if (!parts.length && (data.type || raw || author !== 'buyer')) parts.push({ type: TYPES[author] });
      if (!parts.length) throw new ControlError('a message needs a text, files or a context');
      return { ids: parts.map(part => addMessage(room, { author, at, raw, ...part, type: data.type ?? part.type }).id) };
    },

    edit(data) {
      allow(data, ['id', 'text', 'edited_at']);
      const message = rooms.flatMap(room => room.messages).find(one => one.id === data.id);
      if (!message) throw new ControlError('no such message');
      Object.assign(message, { text: data.text ?? message.text, edited_at: data.edited_at === undefined ? Math.floor(now() / 1000) : seconds(data.edited_at, 'edited_at') });
      return { id: message.id };
    },

    dialog(query) {
      return inOrder(knownRoom(query).messages).map(message => ({
        id: message.id,
        author: message.author,
        type: message.type,
        text: shown(message.text),
        files: message.attachments.map(inShort),
        written_at: `${written(message.at)}Z`,
        edited_at: message.edited_at && `${written(message.edited_at)}Z`,
        read: message.read,
      }));
    },

    settings(data) {
      allow(data, Object.keys(SETTINGS));
      Object.entries(data).forEach(([name, value]) => oneOf(value, SETTINGS[name], name));
      return { ...Object.assign(settings, data) };
    },

    usual: () => Object.assign(settings, USUAL),
  };

  return { identify, perform, refusal, throttled, control };
}

export const prom = { key: 'prom', calls: Object.keys(CALLS), create };
