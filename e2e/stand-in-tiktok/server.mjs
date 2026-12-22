// A stand-in for TikTok Shop, for the end-to-end tests of the TikTok Shop
// channel (docs/tiktok-shop-channel.md). It plays TikTok's side of every call
// the helpdesk makes, as TikTok Shop's reference pages describe them, so that
// the channel runs without TikTok:
//
//   - the authorization server (Authorization overview): GET
//     /auth/api/v2/token/get exchanges a seller's authorization code once,
//     GET /auth/api/v2/token/refresh renews an access token; both check the
//     app key and the app secret in the query;
//   - the open API ("Sign your API request", "Common parameters"): every call
//     carries app_key, a timestamp within [now - 5 min, now + 30 s] and
//     `sign`, HMAC-SHA256 with the app secret of the path, the sorted query
//     parameters except sign and access_token, and the body unless it is
//     multipart, wrapped in the secret; the access token travels in
//     x-tts-access-token and a shop call names its shop by shop_cipher.
//     Answered: Get Authorized Shops, Get Conversations, Get Conversation,
//     Get Conversation Messages, Mark Buyer Messages as Read, Send Message
//     (202606, with sender_role), Upload Buyer Messages Image, Get Order List,
//     Get Order Detail, Get Order Tracking, Search Cancellations (202602),
//     Search Returns (202610), Get Product and Search Products;
//   - the webhook ("Webhooks overview"): notifications are POSTed to the
//     helpdesk's /inclamo/tiktok-shop/webhooks, signed in the Authorization
//     header with HMAC-SHA256 of the app key followed by the raw body, the app
//     secret as the key: a buyer's message (type 14, "(14) New message"), the
//     echo of every message the helpdesk sends (TikTok delivers the shop's
//     own messages on the same webhook, by default once the send has been
//     answered), and a seller's deauthorization.
//
// The seller's authorization page itself is TikTok's and is never opened: a
// test answers the browser's visit to it with the callback address this
// stand-in gives (POST /__e2e/authorize).
//
// Where the saved pages are silent the stand-in takes the conservative
// choice and says so below: the codes of a refused signature or token, the
// number of the deauthorization notification (6, as the helpdesk reads it),
// and that a revoked authorization makes its tokens refused.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET    /__e2e/status        { configured, service_id }: whether it holds the app's key and secret
//   POST   /__e2e/shops         { id, name?, region? }: a shop TikTok knows
//   POST   /__e2e/authorize     { service_id, state, shop_ids, user_type?, seller_name?, seller_base_region?, deny? }
//                               the seller authorized the app on TikTok's page for
//                               these shops: { location } is the helpdesk's
//                               callback with a new authorization code and the state
//   POST   /__e2e/conversations { shop_id, buyer: { user_id, nickname? }, can_send_message? }
//                               a buyer's conversation with the shop: { id, buyer }
//   POST   /__e2e/messages      { conversation_id, role?, type?, content?, is_visible?, deliver? }
//                               a message in it (the buyer's by default, or a person's
//                               in Seller Center with role CUSTOMER_SERVICE), delivered
//                               on the webhook: { message_id, notification_id, status }
//   POST   /__e2e/redeliver     { message_id }: the same message under a new notification
//   POST   /__e2e/orders        { shop_id, order, tracking?, cancellations?, returns? }: an order in
//                               TikTok's own shape, with its cancellations and returns in the
//                               shapes of Search Cancellations and Search Returns
//   POST   /__e2e/products      { shop_id, product }: a product in TikTok's own shape
//   POST   /__e2e/sending       { echo?: 'after' | 'before' | 'none', refuse?: { code, message, count } | null }
//                               how Send Message is answered from now on: when the echo is
//                               delivered (before answering, the send is held until the
//                               helpdesk has answered the echo and `hold_ms` passed), and
//                               the next `count` sends refused with TikTok's code and message
//   POST   /__e2e/revoke        { shop_id }: the seller cancelled the authorization; its
//                               tokens are refused from now on and the notification is sent
//   GET    /__e2e/sent?conversation_id=   what the helpdesk sent, accepted and refused
//   GET    /__e2e/requests      the calls received: method, path, shop, outcome (never a token)
//   GET    /__e2e/webhooks      the notifications sent and the helpdesk's answers
//   DELETE /__e2e/log           forgets the three lists above
//
// It never logs or answers a token or the app secret. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

// TikTok's business codes. The first group is listed on the reference pages
// saved with this source; the rest are not, and are this stand-in's choice
// in the families the helpdesk reads (105xxx: the authorization).
export const CODES = {
  INVALID_PARAMS: 45101002, // Send Message
  RECORD_NOT_FOUND: 45101003, // Customer Service API
  SENSITIVE_CONTENT: 45101006, // Send Message
  CONVERSATION_RULES: 45109001, // Send Message
  INVALID_TIMESTAMP: 36009004, // Common parameters
  ORDER_NOT_SELLERS: 21008111, // Get Order Detail
  PRODUCT_NOT_FOUND: 12052032, // Get Product
  INVALID_REQUEST: 25001001, // Search Cancellations, Search Returns
  INVALID_SIGNATURE: 106001,
  INVALID_CREDENTIALS: 105001,
  EXPIRED_CREDENTIALS: 105002,
  SHOP_NOT_AUTHORIZED: 105005,
};

// The notification types the stand-in sends: TikTok's webhook pages number
// the New message event 14; the deauthorization's number is not on the saved
// pages, and 6 is the one the helpdesk reads.
export const NOTIFICATION = { NEW_MESSAGE: 14, SELLER_DEAUTHORIZATION: 6 };

const SENDER_ROLES = ['CUSTOMER_SERVICE', 'SYSTEM', 'ROBOT'];
const ROLES = ['BUYER', 'SHOP', 'CUSTOMER_SERVICE', 'SYSTEM', 'ROBOT'];
const SEND_TYPES = ['TEXT', 'IMAGE', 'VIDEO', 'PRODUCT_CARD', 'ORDER_CARD', 'RETURN_REFUND_CARD', 'COUPON_CARD', 'LOGISTICS_CARD'];
const TEXT_LIMIT = 2000;
const IMAGE_LIMIT = 10 * 1024 * 1024;
const CODE_LIFETIME_S = 30 * 60;
const ACCESS_LIFETIME_S = 7 * 24 * 3600;
const REFRESH_LIFETIME_S = 365 * 24 * 3600;
const ID = /^[A-Za-z0-9_-]{1,64}$/;

// The `sign` of an open API request ("Sign your API request"). `query` holds
// the parameters as sent, before URL encoding; `body` the exact body, or null
// for a multipart request.
export function signRequest({ path, query, body = null, secret }) {
  const names = Object.keys(query).filter(name => name !== 'sign' && name !== 'access_token').sort();
  const input = `${path}${names.map(name => `${name}${query[name]}`).join('')}${body ?? ''}`;
  return createHmac('sha256', secret).update(`${secret}${input}${secret}`).digest('hex');
}

// The Authorization header of a webhook notification ("Webhooks overview").
export function signWebhook({ appKey, secret, body }) {
  return createHmac('sha256', secret).update(Buffer.concat([Buffer.from(appKey), Buffer.from(body)])).digest('hex');
}

const same = (given, wanted) => {
  const a = Buffer.from(String(given || ''));
  const b = Buffer.from(String(wanted || ''));
  return a.length === b.length && timingSafeEqual(a, b);
};

export function createStandIn({ appKey, appSecret, serviceId, helpdeskUrl, fetchImpl = fetch, quiet = false, now = () => Date.now(), holdMs = 1_500 } = {}) {
  const configured = Boolean(appKey && appSecret);
  // Ids look like TikTok's: digits, 19 of them, unique for this process.
  let sequence = 7_000_000_000_000_000_000n + BigInt(now()) * 1000n;
  const nextId = () => String((sequence += 1n));
  const state = {
    shops: new Map(), // id -> { id, name, region, cipher, im_user_id }
    codes: new Map(), // code -> { shop_ids, user_type, seller_name, seller_base_region, issued_at, used }
    grants: [], // { access_token, refresh_token, access_expires, refresh_expires, shop_ids, open_id, ... revoked }
    conversations: new Map(), // id -> { id, shop_id, buyer, can_send_message, create_time, unread, messages: [] }
    messages: new Map(), // id -> { conversation_id, message }
    orders: new Map(), // id -> { shop_id, order, tracking, cancellations, returns }
    products: new Map(), // id -> { shop_id, product }
    images: new Set(),
    echo: 'after',
    refuse: null,
    sent: [],
    requests: [],
    webhooks: [],
  };
  const say = (...args) => quiet || console.log('stand-in tiktok:', ...args);
  const seconds = () => Math.floor(now() / 1000);
  const keep = (list, entry, limit = 2000) => {
    list.push({ at: new Date(now()).toISOString(), ...entry });
    if (list.length > limit) list.shift();
  };

  // --- the webhook -----------------------------------------------------------

  async function notify(payload) {
    const body = JSON.stringify(payload);
    const entry = { type: payload.type, notification_id: payload.tts_notification_id, shop_id: payload.shop_id, message_id: payload.data?.message_id ?? null };
    let status = null;
    try {
      const response = await fetchImpl(`${helpdeskUrl}/inclamo/tiktok-shop/webhooks`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: signWebhook({ appKey, secret: appSecret, body }) },
        body,
      });
      status = response.status;
      await response.text();
    } catch (error) {
      say(`a notification was not delivered: ${error.name}`);
    }
    keep(state.webhooks, { ...entry, status });
    return { notification_id: payload.tts_notification_id, status };
  }

  const messageNotification = (conversation, message) => ({
    type: NOTIFICATION.NEW_MESSAGE,
    tts_notification_id: nextId(),
    shop_id: conversation.shop_id,
    timestamp: seconds(),
    data: {
      message_id: message.id,
      index: message.index,
      conversation_id: conversation.id,
      type: message.type,
      content: message.content,
      create_time: message.create_time,
      is_visible: message.is_visible,
      sender: { im_user_id: message.sender.im_user_id, role: message.sender.role },
    },
  });

  function addMessage(conversation, { role, type, content, isVisible = true }) {
    const shop = state.shops.get(conversation.shop_id);
    const message = {
      id: nextId(),
      index: nextId(),
      type,
      content: typeof content === 'string' ? content : JSON.stringify(content),
      create_time: seconds(),
      is_visible: isVisible,
      sender: role === 'BUYER'
        ? { im_user_id: conversation.buyer.im_user_id, role, nickname: conversation.buyer.nickname }
        : { im_user_id: shop.im_user_id, role, nickname: shop.name },
    };
    conversation.messages.push(message);
    if (role === 'BUYER') conversation.unread += 1;
    state.messages.set(message.id, { conversation_id: conversation.id, message });
    return message;
  }

  // --- answers ---------------------------------------------------------------

  const requestId = () => randomBytes(12).toString('hex').toUpperCase();
  const ok = (response, data) => send(response, 200, { code: 0, message: 'Success', request_id: requestId(), data });
  const fail = (response, code, message, status = 200) => send(response, status, { code, message, request_id: requestId() });
  // A business refusal of a handler, which the request log records as such.
  const refusal = (response, code, message) => {
    fail(response, code, message);
    return 'refused';
  };

  // --- the authorization server ----------------------------------------------

  function tokenCall(url, response) {
    const query = Object.fromEntries(url.searchParams);
    const refused = (code, message) => {
      keep(state.requests, { method: 'GET', path: url.pathname, outcome: 'refused', code });
      return fail(response, code, message);
    };
    if (!configured) return refused(CODES.INVALID_CREDENTIALS, 'The stand-in holds no app key and secret.');
    if (!same(query.app_key, appKey) || !same(query.app_secret, appSecret)) return refused(CODES.INVALID_CREDENTIALS, 'Invalid app key or app secret.');
    let grant;
    if (url.pathname === '/auth/api/v2/token/get') {
      if (query.grant_type !== 'authorized_code') return refused(CODES.INVALID_CREDENTIALS, 'grant_type must be authorized_code.');
      const code = state.codes.get(query.auth_code);
      if (!code || code.used || seconds() - code.issued_at > CODE_LIFETIME_S) return refused(CODES.INVALID_CREDENTIALS, 'The authorization code is invalid, used or expired.');
      code.used = true;
      grant = {
        shop_ids: code.shop_ids,
        open_id: nextId(),
        seller_name: code.seller_name,
        seller_base_region: code.seller_base_region,
        user_type: code.user_type,
        refresh_expires: seconds() + REFRESH_LIFETIME_S,
        revoked: false,
      };
      state.grants.push(grant);
    } else {
      if (query.grant_type !== 'refresh_token') return refused(CODES.INVALID_CREDENTIALS, 'grant_type must be refresh_token.');
      grant = state.grants.find(one => one.refresh_token && same(one.refresh_token, query.refresh_token));
      if (!grant || grant.revoked || grant.refresh_expires < seconds()) return refused(CODES.EXPIRED_CREDENTIALS, 'The refresh token is invalid or expired.');
    }
    grant.access_token = `TTP_${randomBytes(24).toString('base64url')}`;
    grant.refresh_token = `TTP_${randomBytes(24).toString('base64url')}`;
    grant.access_expires = seconds() + ACCESS_LIFETIME_S;
    keep(state.requests, { method: 'GET', path: url.pathname, outcome: 'granted', shop_ids: grant.shop_ids });
    return ok(response, {
      access_token: grant.access_token,
      access_token_expire_in: grant.access_expires,
      refresh_token: grant.refresh_token,
      refresh_token_expire_in: grant.refresh_expires,
      open_id: grant.open_id,
      seller_name: grant.seller_name,
      seller_base_region: grant.seller_base_region,
      user_type: grant.user_type,
      granted_scopes: ['seller.authorization.info', 'seller.customer_service', 'seller.order.info', 'seller.fulfillment.basic', 'seller.product.basic', 'seller.return_refund.basic'],
    });
  }

  // --- the open API ----------------------------------------------------------

  const ROUTES = [
    ['GET', /^\/authorization\/202309\/shops$/, authorizedShops, false],
    ['GET', /^\/customer_service\/202309\/conversations$/, conversationList, true],
    ['GET', /^\/customer_service\/202601\/conversations\/([^/]+)$/, conversationDetail, true],
    ['GET', /^\/customer_service\/202309\/conversations\/([^/]+)\/messages$/, conversationMessages, true],
    ['POST', /^\/customer_service\/202309\/conversations\/([^/]+)\/messages\/read$/, markRead, true],
    ['POST', /^\/customer_service\/202606\/conversations\/([^/]+)\/messages$/, sendMessage, true],
    ['POST', /^\/customer_service\/202309\/images\/upload$/, uploadImage, true],
    ['POST', /^\/order\/202309\/orders\/search$/, orderList, true],
    ['GET', /^\/order\/202507\/orders$/, orderDetail, true],
    ['GET', /^\/fulfillment\/202309\/orders\/([^/]+)\/tracking$/, orderTracking, true],
    ['POST', /^\/return_refund\/202602\/cancellations\/search$/, cancellationSearch, true],
    ['POST', /^\/return_refund\/202610\/returns\/search$/, returnSearch, true],
    ['GET', /^\/product\/202309\/products\/([^/]+)$/, productDetail, true],
    ['POST', /^\/product\/202502\/products\/search$/, productSearch, true],
  ];

  async function openApi(request, url, raw, response) {
    const query = Object.fromEntries(url.searchParams);
    const multipart = /^multipart\/form-data/i.test(String(request.headers['content-type'] || ''));
    const entry = { method: request.method, path: url.pathname };
    const refused = (code, message, status = 200) => {
      keep(state.requests, { ...entry, outcome: 'refused', code });
      return fail(response, code, message, status);
    };
    const route = ROUTES.find(([method, pattern]) => method === request.method && pattern.test(url.pathname));
    if (!route) {
      keep(state.requests, { ...entry, outcome: 'unknown' });
      return send(response, 404, { code: 404, message: 'Not found.', request_id: requestId() });
    }
    if (!configured || !same(query.app_key, appKey)) return refused(CODES.INVALID_CREDENTIALS, 'Invalid app_key.', 401);
    const expected = signRequest({ path: url.pathname, query, body: multipart ? null : raw.toString('utf8'), secret: appSecret });
    if (!same(query.sign, expected)) return refused(CODES.INVALID_SIGNATURE, 'The signature is invalid.');
    const timestamp = Number(query.timestamp);
    if (!/^\d{10}$/.test(String(query.timestamp)) || timestamp < seconds() - 300 || timestamp > seconds() + 30) return refused(CODES.INVALID_TIMESTAMP, 'Invalid timestamp.');
    const token = request.headers['x-tts-access-token'];
    const grant = token && state.grants.find(one => one.access_token && same(one.access_token, token));
    if (!grant || grant.revoked || grant.access_expires < seconds()) return refused(CODES.EXPIRED_CREDENTIALS, 'Expired credentials.', 401);
    const [, , handler, shopCall] = route;
    let shop = null;
    if (shopCall) {
      shop = [...state.shops.values()].find(one => one.cipher === query.shop_cipher);
      if (!shop || !grant.shop_ids.includes(shop.id)) return refused(CODES.SHOP_NOT_AUTHORIZED, 'The shop_cipher names no shop of this authorization.', 401);
      entry.shop_id = shop.id;
    }
    const match = url.pathname.match(route[1]);
    const context = { grant, shop, query, raw, multipart, contentType: String(request.headers['content-type'] || ''), param: match[1] && decodeURIComponent(match[1]) };
    const outcome = await handler(context, response);
    keep(state.requests, { ...entry, outcome: outcome || 'answered' });
    return undefined;
  }

  // Get Authorized Shops: the shops of the token's authorization.
  function authorizedShops({ grant }, response) {
    const shops = grant.shop_ids.map(id => state.shops.get(id)).filter(Boolean)
      .map(shop => ({ id: shop.id, name: shop.name, region: shop.region, seller_type: 'LOCAL', cipher: shop.cipher, code: shop.code }));
    ok(response, { shops });
  }

  const participants = conversation => [
    { im_user_id: conversation.buyer.im_user_id, user_id: conversation.buyer.user_id, role: 'BUYER', nickname: conversation.buyer.nickname, avatar: '', platform: 'TIKTOK_SHOP', buyer_platform: 'TIKTOK_SHOP' },
  ];
  const latestOf = conversation => conversation.messages.at(-1) || null;
  const ownConversation = (shop, id) => {
    const conversation = state.conversations.get(id);
    return conversation && conversation.shop_id === shop.id ? conversation : null;
  };
  const pageOf = (list, query, max) => {
    const size = Number(query.page_size);
    if (!Number.isInteger(size) || size < 1 || size > max) return null;
    const start = Number(query.page_token || 0) || 0;
    const items = list.slice(start, start + size);
    return { items, next_page_token: start + size < list.length ? String(start + size) : '', total_count: list.length };
  };

  // Get Conversations: page_size 1-20, the latest conversations first.
  function conversationList({ shop, query }, response) {
    const list = [...state.conversations.values()].filter(one => one.shop_id === shop.id)
      .sort((a, b) => (latestOf(b)?.create_time ?? b.create_time) - (latestOf(a)?.create_time ?? a.create_time));
    const page = pageOf(list, query, 20);
    if (!page) return refusal(response, CODES.INVALID_PARAMS, 'page_size must be between 1 and 20.');
    return ok(response, {
      conversations: page.items.map(conversation => ({
        id: conversation.id,
        participant_count: 2,
        can_send_message: conversation.can_send_message,
        unread_count: conversation.unread,
        create_time: conversation.create_time,
        participants: participants(conversation),
        latest_message: latestOf(conversation),
      })),
      next_page_token: page.next_page_token,
    });
  }

  // Get Conversation: one conversation with its participants.
  function conversationDetail({ shop, param }, response) {
    const conversation = ownConversation(shop, param);
    if (!conversation) return refusal(response, CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    return ok(response, {
      conversation: { id: conversation.id, participant_count: 2, participants: participants(conversation), create_time: conversation.create_time, unread_count: conversation.unread, can_send_message: conversation.can_send_message },
    });
  }

  // Get Conversation Messages: page_size 1-10, newest first unless asked otherwise.
  function conversationMessages({ shop, param, query }, response) {
    const conversation = ownConversation(shop, param);
    if (!conversation) return refusal(response, CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    const ascending = query.sort_order === 'ASC';
    const list = [...conversation.messages].sort((a, b) => (a.create_time - b.create_time || (BigInt(a.index) < BigInt(b.index) ? -1 : 1)) * (ascending ? 1 : -1));
    const page = pageOf(list, query, 10);
    if (!page) return refusal(response, CODES.INVALID_PARAMS, 'page_size must be between 1 and 10.');
    return ok(response, { messages: page.items, next_page_token: page.next_page_token });
  }

  // Mark Buyer Messages as Read: everything the buyer has sent so far.
  function markRead({ shop, param }, response) {
    const conversation = ownConversation(shop, param);
    if (!conversation) return refusal(response, CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    conversation.unread = 0;
    return ok(response, {});
  }

  // Send Message (202606): checked as TikTok's page describes it, then
  // recorded and echoed on the webhook.
  async function sendMessage({ shop, param, raw }, response) {
    // The echo is delivered as the setting was when the send came in.
    const echoMode = state.echo;
    const conversation = ownConversation(shop, param);
    const body = parse(raw.toString('utf8'));
    const record = (outcome, extra = {}) => keep(state.sent, { conversation_id: param, shop_id: shop.id, type: body?.type ?? null, content: parse(body?.content) ?? body?.content ?? null, sender_role: body?.sender_role ?? null, outcome, ...extra });
    const refuse = (code, message) => {
      record('refused', { code });
      fail(response, code, message);
      return 'refused';
    };
    if (!conversation) return refuse(CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    if (!body || !SEND_TYPES.includes(body.type) || typeof body.content !== 'string') return refuse(CODES.INVALID_PARAMS, 'Invalid params.');
    if (body.sender_role !== undefined && !SENDER_ROLES.includes(body.sender_role)) return refuse(CODES.INVALID_PARAMS, 'Invalid params: sender_role.');
    const content = parse(body.content);
    if (!content || typeof content !== 'object') return refuse(CODES.INVALID_PARAMS, 'Invalid params: content is not a JSON object.');
    if (body.type === 'TEXT' && (typeof content.content !== 'string' || !content.content || content.content.length > TEXT_LIMIT)) {
      return refuse(CODES.INVALID_PARAMS, `Invalid params: a TEXT message holds 1 to ${TEXT_LIMIT} characters.`);
    }
    if (body.type === 'PRODUCT_CARD' && state.products.get(String(content.product_id))?.shop_id !== shop.id) return refuse(CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    if (body.type === 'ORDER_CARD' && state.orders.get(String(content.order_id))?.shop_id !== shop.id) return refuse(CODES.RECORD_NOT_FOUND, 'Record not found. Please check the parameters.');
    if (body.type === 'IMAGE' && !state.images.has(String(content.url))) return refuse(CODES.INVALID_PARAMS, 'Invalid params: upload the image first.');
    if (!conversation.can_send_message) return refuse(CODES.CONVERSATION_RULES, 'Unable to send messages due to conversation rules.');
    if (state.refuse && state.refuse.count > 0) {
      state.refuse.count -= 1;
      const { code, message } = state.refuse;
      if (state.refuse.count <= 0) state.refuse = null;
      return refuse(code, message);
    }
    const message = addMessage(conversation, { role: body.sender_role || 'CUSTOMER_SERVICE', type: body.type, content: body.content });
    record('sent', { message_id: message.id });
    const echo = messageNotification(conversation, message);
    if (echoMode === 'before') {
      await notify(echo);
      await new Promise(resolve => setTimeout(resolve, holdMs));
    }
    ok(response, { message_id: message.id });
    if (echoMode === 'after') setTimeout(() => notify(echo), 50);
    return 'sent';
  }

  // Upload Buyer Messages Image: multipart, the file in the field `data`.
  function uploadImage({ raw, contentType }, response) {
    const boundary = contentType.match(/boundary=([^;]+)/i)?.[1]?.replace(/^"|"$/g, '');
    const text = raw.toString('latin1');
    const start = boundary ? text.indexOf(`--${boundary}\r\n`) : -1;
    const head = start >= 0 ? text.indexOf('\r\n\r\n', start) : -1;
    const end = boundary ? text.indexOf(`\r\n--${boundary}--`, head) : -1;
    if (start < 0 || head < 0 || end < 0 || !/name="data"/.test(text.slice(start, head))) return refusal(response, CODES.INVALID_PARAMS, 'Invalid params: the image goes in the field data.');
    const size = end - head - 4;
    if (size <= 0 || size > IMAGE_LIMIT) return refusal(response, CODES.INVALID_PARAMS, 'Invalid params: an image of at most 10 MB.');
    const url = `https://tiktok-images.example.test/${nextId()}.image`;
    state.images.add(url);
    return ok(response, { url, width: 640, height: 480 });
  }

  // Get Order List: page_size 1-100; `buyer_user_id` in the body filters.
  function orderList({ shop, query, raw }, response) {
    const body = parse(raw.toString('utf8')) || {};
    const descending = query.sort_order === 'DESC';
    const list = [...state.orders.values()].filter(entry => entry.shop_id === shop.id)
      .map(entry => entry.order)
      .filter(order => !body.buyer_user_id || order.user_id === String(body.buyer_user_id))
      .sort((a, b) => (a.create_time - b.create_time) * (descending ? -1 : 1));
    const page = pageOf(list, query, 100);
    if (!page) return refusal(response, CODES.INVALID_PARAMS, 'page_size must be between 1 and 100.');
    return ok(response, { orders: page.items, next_page_token: page.next_page_token, total_count: page.total_count });
  }

  // Get Order Detail: 1 to 50 ids. An order of another seller is refused; an
  // id TikTok does not know is left out.
  function orderDetail({ shop, query }, response) {
    const ids = String(query.ids || '').split(',').filter(Boolean);
    if (ids.length < 1 || ids.length > 50) return refusal(response, CODES.INVALID_PARAMS, 'Specify 1 to 50 order ids.');
    if (ids.some(id => state.orders.has(id) && state.orders.get(id).shop_id !== shop.id)) return refusal(response, CODES.ORDER_NOT_SELLERS, 'The order or package does not belong to the current seller.');
    return ok(response, { orders: ids.map(id => state.orders.get(id)).filter(Boolean).map(entry => entry.order) });
  }

  function orderTracking({ shop, param }, response) {
    const entry = state.orders.get(param);
    if (!entry || entry.shop_id !== shop.id) return refusal(response, CODES.ORDER_NOT_SELLERS, 'The order or package does not belong to the current seller.');
    return ok(response, { tracking: entry.tracking });
  }

  // Search Cancellations and Search Returns: the requests of the shop's
  // orders named in `order_ids` (of all its orders without it), by
  // `create_time` unless `sort_field` says `update_time`, ascending unless
  // `sort_order` is DESC. `page_size` 1-50 for cancellations, 10-50 for returns.
  function afterSalesSearch({ shop, query, raw }, response, { kind, min, listName }) {
    const body = parse(raw.toString('utf8')) || {};
    if (body.order_ids !== undefined && (!Array.isArray(body.order_ids) || body.order_ids.some(id => !/^\d{1,19}$/.test(String(id))))) {
      return refusal(response, CODES.INVALID_REQUEST, 'An invalid request parameter was passed.');
    }
    const size = Number(query.page_size || 10);
    if (!Number.isInteger(size) || size < min || size > 50) return refusal(response, CODES.INVALID_REQUEST, `page_size must be between ${min} and 50.`);
    const named = Array.isArray(body.order_ids) ? body.order_ids.map(String) : null;
    const field = query.sort_field === 'update_time' ? 'update_time' : 'create_time';
    const descending = query.sort_order === 'DESC';
    const list = [...state.orders.entries()].filter(([id, entry]) => entry.shop_id === shop.id && (!named || named.includes(id)))
      .flatMap(([id, entry]) => entry[kind].map(one => ({ order_id: id, ...one })))
      .sort((a, b) => ((a[field] || 0) - (b[field] || 0)) * (descending ? -1 : 1));
    const page = pageOf(list, { ...query, page_size: String(size) }, 50);
    const data = { total_count: page.total_count, next_page_token: page.next_page_token };
    // Search Returns omits its list on a page without returns.
    if (page.items.length || listName === 'cancellations') data[listName] = page.items;
    return ok(response, data);
  }

  function cancellationSearch(context, response) {
    return afterSalesSearch(context, response, { kind: 'cancellations', min: 1, listName: 'cancellations' });
  }

  function returnSearch(context, response) {
    return afterSalesSearch(context, response, { kind: 'returns', min: 10, listName: 'return_orders' });
  }

  function productDetail({ shop, param }, response) {
    const entry = state.products.get(param);
    if (!entry || entry.shop_id !== shop.id) return refusal(response, CODES.PRODUCT_NOT_FOUND, 'The product does not exist');
    return ok(response, entry.product);
  }

  // Search Products: page_size 1-100; `status` in the body filters.
  function productSearch({ shop, query, raw }, response) {
    const body = parse(raw.toString('utf8')) || {};
    const list = [...state.products.values()].filter(entry => entry.shop_id === shop.id).map(entry => entry.product)
      .filter(product => !body.status || product.status === body.status)
      .filter(product => !Array.isArray(body.seller_skus) || product.skus.some(sku => body.seller_skus.includes(sku.seller_sku)));
    const page = pageOf(list, query, 100);
    if (!page) return refusal(response, CODES.INVALID_PARAMS, 'page_size must be between 1 and 100.');
    return ok(response, {
      products: page.items.map(product => ({ id: product.id, title: product.title, status: product.status, skus: product.skus.map(sku => ({ id: sku.id, seller_sku: sku.seller_sku, price: sku.price, inventory: sku.inventory })) })),
      next_page_token: page.next_page_token,
      total_count: page.total_count,
    });
  }

  // --- the tests' control API ------------------------------------------------

  async function control(request, url, raw, response) {
    const path = url.pathname;
    const data = parse(raw.toString('utf8')) || {};
    const route = `${request.method} ${path}`;
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'GET /__e2e/status') return send(response, 200, { configured, service_id: serviceId || null });
    if (route === 'POST /__e2e/shops') {
      if (!ID.test(String(data.id))) return bad('a shop needs an id of digits');
      const shop = state.shops.get(String(data.id)) || { id: String(data.id), cipher: `ROW_${randomBytes(18).toString('base64url')}`, code: `GB${randomBytes(4).toString('hex').toUpperCase()}`, im_user_id: nextId() };
      Object.assign(shop, { name: data.name || `Shop ${data.id}`, region: data.region || 'GB' });
      state.shops.set(shop.id, shop);
      return send(response, 201, { id: shop.id, name: shop.name, region: shop.region });
    }
    if (route === 'POST /__e2e/authorize') {
      if (!serviceId || String(data.service_id) !== String(serviceId)) return bad('the authorization page was opened with another service id');
      const back = new URL(`${helpdeskUrl}/inclamo/tiktok-shop/callback`);
      if (data.deny) {
        back.search = new URLSearchParams({ code: 'null', error: 'auth_denied', state: String(data.state ?? '') }).toString();
        return send(response, 200, { location: back.toString() });
      }
      const shopIds = (data.shop_ids || []).map(String);
      if (!shopIds.every(id => state.shops.has(id))) return bad('every shop must be known first');
      const code = `TTP_${randomBytes(18).toString('base64url')}`;
      state.codes.set(code, {
        shop_ids: shopIds,
        user_type: data.user_type ?? 0,
        seller_name: data.seller_name || 'E2E seller',
        seller_base_region: data.seller_base_region || 'GB',
        issued_at: seconds(),
        used: false,
      });
      back.search = new URLSearchParams({ code, state: String(data.state ?? '') }).toString();
      return send(response, 200, { location: back.toString() });
    }
    if (route === 'POST /__e2e/conversations') {
      const shop = state.shops.get(String(data.shop_id));
      if (!shop || !ID.test(String(data.buyer?.user_id))) return bad('a conversation needs a known shop and a buyer with a user_id');
      const conversation = {
        id: nextId(),
        shop_id: shop.id,
        buyer: { user_id: String(data.buyer.user_id), im_user_id: nextId(), nickname: data.buyer.nickname || 'E2E buyer' },
        can_send_message: data.can_send_message !== false,
        create_time: seconds(),
        unread: 0,
        messages: [],
      };
      state.conversations.set(conversation.id, conversation);
      return send(response, 201, { id: conversation.id, buyer: conversation.buyer });
    }
    if (route === 'POST /__e2e/messages') {
      const conversation = state.conversations.get(String(data.conversation_id));
      const role = data.role || 'BUYER';
      if (!conversation || !ROLES.includes(role)) return bad('a message needs a known conversation and a role of TikTok');
      const message = addMessage(conversation, { role, type: data.type || 'TEXT', content: data.content ?? { content: '' }, isVisible: data.is_visible !== false });
      if (data.deliver === false) return send(response, 201, { message_id: message.id });
      const delivered = await notify(messageNotification(conversation, message));
      return send(response, 201, { message_id: message.id, ...delivered });
    }
    if (route === 'POST /__e2e/redeliver') {
      const known = state.messages.get(String(data.message_id));
      if (!known) return bad('no such message');
      const delivered = await notify(messageNotification(state.conversations.get(known.conversation_id), known.message));
      return send(response, 200, { message_id: known.message.id, ...delivered });
    }
    if (route === 'POST /__e2e/orders') {
      if (!state.shops.has(String(data.shop_id)) || !ID.test(String(data.order?.id))) return bad('an order needs a known shop and an id');
      state.orders.set(String(data.order.id), {
        shop_id: String(data.shop_id), order: data.order, tracking: data.tracking || [], cancellations: data.cancellations || [], returns: data.returns || [],
      });
      return send(response, 201, { id: String(data.order.id) });
    }
    if (route === 'POST /__e2e/products') {
      if (!state.shops.has(String(data.shop_id)) || !ID.test(String(data.product?.id)) || !Array.isArray(data.product?.skus)) return bad('a product needs a known shop, an id and its skus');
      state.products.set(String(data.product.id), { shop_id: String(data.shop_id), product: data.product });
      return send(response, 201, { id: String(data.product.id) });
    }
    if (route === 'POST /__e2e/sending') {
      if (data.echo !== undefined) {
        if (!['after', 'before', 'none'].includes(data.echo)) return bad('echo is after, before or none');
        state.echo = data.echo;
      }
      if (data.refuse !== undefined) state.refuse = data.refuse && { code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.'), count: Number(data.refuse.count || 1) };
      return send(response, 200, { echo: state.echo, refuse: state.refuse });
    }
    if (route === 'POST /__e2e/revoke') {
      const shop = state.shops.get(String(data.shop_id));
      if (!shop) return bad('no such shop');
      state.grants.filter(grant => grant.shop_ids.includes(shop.id)).forEach(grant => (grant.revoked = true));
      const delivered = await notify({ type: NOTIFICATION.SELLER_DEAUTHORIZATION, tts_notification_id: nextId(), shop_id: shop.id, timestamp: seconds(), data: { shop_id: shop.id } });
      return send(response, 200, delivered);
    }
    if (route === 'GET /__e2e/sent') {
      const wanted = url.searchParams.get('conversation_id');
      return send(response, 200, { sent: wanted ? state.sent.filter(entry => entry.conversation_id === wanted) : state.sent });
    }
    if (route === 'GET /__e2e/requests') return send(response, 200, { requests: state.requests });
    if (route === 'GET /__e2e/webhooks') return send(response, 200, { webhooks: state.webhooks });
    if (route === 'DELETE /__e2e/log') {
      state.sent = [];
      state.requests = [];
      state.webhooks = [];
      return send(response, 204);
    }
    return send(response, 404, { error: 'not_found' });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks);
      const url = new URL(request.url, 'http://stand-in');
      Promise.resolve()
        .then(() => {
          if (url.pathname.startsWith('/__e2e/')) return control(request, url, raw, response);
          if (request.method === 'GET' && /^\/auth\/api\/v2\/token\/(get|refresh)$/.test(url.pathname)) return tokenCall(url, response);
          return openApi(request, url, raw, response);
        })
        .catch(error => {
          say(`a request failed: ${error.name}`);
          if (!response.headersSent) send(response, 500, { code: 36009003, message: 'Internal error.', request_id: requestId() });
        });
    });
  });

  return { server, state };
}

function parse(text) {
  if (typeof text !== 'string' || !text) return null;
  try {
    return JSON.parse(text);
  } catch (error) {
    return null;
  }
}

function send(response, status, body) {
  response.writeHead(status, body === undefined ? {} : { 'Content-Type': 'application/json' });
  response.end(body === undefined ? undefined : JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8092);
  const standIn = createStandIn({
    appKey: process.env.TIKTOK_SHOP_APP_KEY,
    appSecret: process.env.TIKTOK_SHOP_APP_SECRET,
    serviceId: process.env.TIKTOK_SHOP_SERVICE_ID,
    helpdeskUrl: (process.env.HELPDESK_URL || 'http://rails:3000').replace(/\/$/, ''),
  });
  if (!process.env.TIKTOK_SHOP_APP_SECRET) console.log('stand-in tiktok: no app secret: every call is refused');
  standIn.server.listen(port, () => console.log(`stand-in tiktok: listening on ${port}`));
}
