// TikTok Shop's side of the end-to-end tests: the stand-in TikTok Shop of
// e2e/stand-in-tiktok/server.mjs, which answers the channel's calls with the
// shops, conversations, orders and products a test gives it, sends its
// webhook notifications signed with the stack's app secret, and tells what
// the helpdesk sent; and TikTok Shop's authorization page, which the browser
// is sent to by Connect and which is answered here, never opened.
import { expect } from '@playwright/test';
import { signInWith } from './app.mjs';

const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';
const tiktokUrl = () => process.env.E2E_TIKTOK_URL || 'http://stand-in-tiktok:8092';

async function control(method, path, body) {
  const response = await fetch(`${tiktokUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in TikTok Shop answered ${response.status} to ${path}: ${await response.text()}`);
  return response.status === 204 ? null : response.json();
}

export const tiktok = {
  // { configured }: whether the stand-in holds the stack's app key and secret.
  status: () => control('GET', 'status'),
  shop: (id, name) => control('POST', 'shops', { id, name, region: 'GB' }),
  // The seller authorized the app for `shop_ids` on TikTok's page: { location }
  // is the helpdesk's callback with a new authorization code and the state.
  authorize: body => control('POST', 'authorize', body),
  // A buyer's conversation with the shop: { id, buyer }.
  conversation: (shopId, buyer, options = {}) => control('POST', 'conversations', { shop_id: shopId, buyer, ...options }),
  // A message in a conversation, delivered on the webhook: { message_id,
  // notification_id, status }. The buyer's by default; options: role, type,
  // content (TikTok's content object), is_visible, deliver.
  message: (conversationId, options) => control('POST', 'messages', { conversation_id: conversationId, ...options }),
  buyerWrites: (conversationId, text) => tiktok.message(conversationId, { content: { content: text } }),
  // The same message delivered again, under a new notification id.
  redeliver: messageId => control('POST', 'redeliver', { message_id: messageId }),
  order: (shopId, order, tracking = []) => control('POST', 'orders', { shop_id: shopId, order, tracking }),
  product: (shopId, product) => control('POST', 'products', { shop_id: shopId, product }),
  // How Send Message is answered from now on: { echo: 'after' | 'before' |
  // 'none', refuse: { code, message, count } | null }.
  sending: setting => control('POST', 'sending', setting),
  // The seller cancelled the authorization: TikTok refuses its tokens and notifies the helpdesk.
  revoke: shopId => control('POST', 'revoke', { shop_id: shopId }),
  // What the helpdesk sent to a conversation, accepted and refused, oldest
  // first: [{ type, content, sender_role, outcome, code, message_id }];
  // `content` is TikTok's content object ({ content } of a TEXT).
  sent: async conversationId => (await control('GET', `sent?conversation_id=${conversationId}`)).sent,
  // The calls the helpdesk made: [{ method, path, shop_id, outcome, code }], never a token.
  requests: async () => (await control('GET', 'requests')).requests,
  // The notifications sent: [{ type, notification_id, shop_id, message_id, status }].
  webhooks: async () => (await control('GET', 'webhooks')).webhooks,
};

// TikTok Shop's authorization pages (Authorization overview, by market).
export const AUTHORIZE_PAGE = /^https:\/\/services\.(?:us\.)?tiktokshop\.com\/open\/authorize\b/;

// The next visit of `page` to TikTok Shop's authorization page is the seller
// authorizing the app for `shopIds` there (or declining, with `deny`): the
// browser is sent on to the helpdesk's callback, once, as TikTok sends it.
// Nothing reaches TikTok.
export async function sellerAuthorizes(page, shopIds, options = {}) {
  await page.route(
    AUTHORIZE_PAGE,
    async route => {
      const asked = new URL(route.request().url());
      const { location } = await tiktok.authorize({
        service_id: asked.searchParams.get('service_id'),
        state: asked.searchParams.get('state'),
        shop_ids: shopIds,
        ...options,
      });
      await route.fulfill({
        status: 200,
        contentType: 'text/html',
        body: `<!DOCTYPE html><title>TikTok Shop</title><script>location.replace(${JSON.stringify(location)});</script>`,
      });
    },
    { times: 1 }
  );
}

// Connect and TikTok's page as the browser goes through them, without the
// browser: the callback's cookie is the one Connect set. `administrator` is the
// { email, password } of one of the account's. Answers what the callback says
// of the connection.
export async function connectThroughCallback(administrator, accountId, shopIds) {
  const session = await signInWith(administrator.email, administrator.password);
  expect(session.headers).toBeTruthy();
  const started = await fetch(`${helpdeskUrl()}/api/v1/accounts/${accountId}/inclamo/tiktok_shop/connections/connect`, {
    method: 'POST',
    headers: { ...session.headers, 'Content-Type': 'application/json' },
  });
  expect(started.status).toBe(200);
  const cookie = started.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const asked = new URL((await started.json()).authorize_url);
  const { location } = await tiktok.authorize({ service_id: asked.searchParams.get('service_id'), state: asked.searchParams.get('state'), shop_ids: shopIds });
  const back = await fetch(location, { headers: { cookie }, redirect: 'manual' });
  expect(back.status).toBe(302);
  return new URL(back.headers.get('location'), helpdeskUrl()).searchParams.get('result');
}

// TikTok's ids are long numbers; these are made up, and unique in the run.
const stamp = String(Date.now()).slice(-9);
let sequence = 0;
export const tiktokId = prefix => `${prefix}${stamp}${String((sequence += 1)).padStart(4, '0')}`;

// An order in TikTok's own shape (Get Order Detail), of one item in one
// package, placed a day ago, with the carrier's events of `tracking`.
export function tiktokOrder({ id, buyer, product, status = 'IN_TRANSIT', title = 'Desk lamp' }) {
  const placed = Math.floor(Date.now() / 1000) - 86_400;
  const packageId = `1152${id.slice(-12)}`;
  const trackingNumber = `TT${id.slice(-9)}GB`;
  return {
    id,
    user_id: buyer,
    status,
    create_time: placed,
    update_time: placed + 3_600,
    payment: { currency: 'GBP', total_amount: '24.90', sub_total: '24.90' },
    shipping_provider: 'Example Post',
    tracking_number: trackingNumber,
    packages: [{ id: packageId }],
    line_items: [{
      id: `577${id.slice(-12)}`,
      product_id: product.id,
      sku_id: product.skus[0].id,
      product_name: title,
      sku_name: 'Black',
      package_id: packageId,
      package_status: 'FULFILLING',
      shipping_provider_name: 'Example Post',
      tracking_number: trackingNumber,
    }],
    is_buyer_request_cancel: false,
  };
}

export const tiktokTracking = () => {
  const now = Date.now();
  return [
    { description: 'Parcel collected by the carrier', update_time_millis: now - 20 * 3_600_000, action_code: 10101 },
    { description: 'Parcel at the local depot', update_time_millis: now - 2 * 3_600_000, action_code: 10201 },
  ];
};

// A product in TikTok's own shape (Get Product) with one SKU.
export const tiktokProduct = ({ id, title, status = 'ACTIVATE', sku }) => ({
  id,
  title,
  status,
  skus: [{
    id: `${id}1`,
    seller_sku: sku,
    price: { currency: 'GBP', sale_price: '24.90', tax_exclusive_price: '20.75' },
    inventory: [{ warehouse_id: '6900000000000000001', quantity: 12 }],
    sales_attributes: [],
    status_info: { status: 'NORMAL' },
  }],
});
