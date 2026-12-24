// WhatsApp's side of the end-to-end tests: the stand-in for Meta
// (e2e/stand-in-meta/whatsapp.mjs), told of the numbers e2e/setup.rb or a test
// connected, of their templates and of what goes wrong; and the events Meta
// would send, signed here with the secret of the shop's Meta app and sent to
// the address the helpdesk gave Meta for the number.
import { createHmac } from 'node:crypto';
import { digest } from '../stand-in-meta/server.mjs';
import { helpdeskUrl } from './website.mjs';

export { digest };
const metaUrl = () => process.env.E2E_META_URL || 'http://stand-in-meta:8093';

async function control(method, path, body) {
  const response = await fetch(`${metaUrl()}/__e2e/whatsapp/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in Meta answered ${response.status} to whatsapp/${path}: ${await response.text()}`);
  return response.json();
}

// The two numbers of the "E2E WhatsApp" account (e2e/setup.rb). The first has a
// conversation from two days ago, the second was connected without an App secret.
const seeded = (name, digits) => ({
  name,
  phone: `+380440000${digits}`,
  id: `1020000000000${digits}`,
  business: `1010000000000${digits}`,
  token: `EAAe2eTokenOfNumber${digits}`,
  app: { id: `1030000000000${digits}`, secret: `e2e-secret-of-app-${digits}` },
});
export const BOOTS = seeded('E2E Boots', '901');
export const SOCKS = seeded('E2E Socks', '902');

// Chatwoot looks at connected numbers by itself, at their health every hour and
// at their templates every few hours. These two are there for a whole run, so it
// may ask Meta about them in the middle of any test; that is no call of the test.
export const byTheClock = call => call.method === 'GET' && [BOOTS, SOCKS].some(({ id, business }) => [id, business].some(one => call.path.includes(`/${one}`)));

// Meta's ids are long numbers; these are made up, and so are the phone numbers.
// All are new in every run.
const stamp = String(Date.now());
let sequence = Number(stamp.slice(-8, -1));
const nextDigits = () => String((sequence += 1) % 10_000_000).padStart(7, '0');
const nextId = kind => `10${kind}${stamp}${nextDigits()}`;

const tell = async shop => {
  await control('POST', 'numbers', { id: shop.id, account: { id: shop.business, name: shop.name }, verified_name: shop.name, display_phone_number: shop.phone.replace(/^\+(\d{3})(\d{2})(\d{3})(\d{2})(\d{2})$/, '+$1 $2 $3 $4 $5') });
  await whatsapp.token(shop, shop.token, shop.app);
};

export const whatsapp = {
  // Tells the stand-in of the numbers of e2e/setup.rb and forgets the calls of
  // an earlier file.
  async start() {
    for (const shop of [BOOTS, SOCKS]) await tell(shop);
    await whatsapp.forget();
  },
  // A business of its own at Meta, with one number: { name, phone, id, business,
  // token, app: { id, secret } }. Nothing of it is connected here yet.
  async shop(name, facts = {}) {
    const shop = {
      name: `${name} ${nextDigits()}`, phone: `+38044${nextDigits()}`, id: nextId(2), business: nextId(1), token: `EAAe2eToken${nextId(4)}`, app: { id: nextId(3), secret: `e2e-secret-of-app-${nextId(3)}` },
    };
    await tell(shop);
    if (Object.keys(facts).length) await whatsapp.facts(shop, facts);
    return shop;
  },
  // Another token for the shop's number; with `app`, of another Meta app.
  token: (shop, token, app = shop.app, rest = {}) => control('POST', 'tokens', { token, app, accounts: [shop.business], ...rest }),
  newAccess: () => ({ token: `EAAe2eToken${nextId(4)}`, app: { id: nextId(3), secret: `e2e-secret-of-app-${nextId(3)}` } }),
  // What Meta says of the number from now on, under its own names.
  facts: (shop, facts) => control('POST', 'numbers', { id: shop.id, ...facts }),
  // Where the number's events go and what of them the helpdesk asked for.
  receiving: async shop => (await control('GET', 'numbers'))[shop.id],
  // How a call is answered from now on; `id` is the number's or the business
  // account's (e2e/stand-in-meta/whatsapp.mjs lists the calls and the answers).
  answers: (id, call, answer, message) => control('POST', 'failing', { id, call, answer, message }),
  templates: async shop => (await control('GET', 'templates'))[shop.business],
  setTemplates: (shop, items) => control('POST', 'templates', { account: shop.business, items }),
  // Meta's review of a template has ended.
  async review(shop, name, status, rejected_reason = 'NONE') {
    await whatsapp.setTemplates(shop, (await whatsapp.templates(shop)).map(one => (one.name === name ? { ...one, status, rejected_reason } : one)));
  },
  // A file a customer sent; without bytes, one Meta no longer has.
  async file(bytes, mime_type = 'image/png') {
    const id = nextId(5);
    await control('POST', 'media', { id, mime_type, base64: bytes?.toString('base64') });
    return { id, mime_type };
  },
  requests: async () => (await control('GET', 'requests')).requests.filter(call => !byTheClock(call)),
  // The messages the helpdesk asked to send from the number.
  sent: async shop => (await whatsapp.requests()).filter(call => call.method === 'POST' && call.path.endsWith(`/${shop.id}/messages`)),
  forget: () => control('DELETE', 'log'),
};

// A customer: with a phone number, or `hidden`, whom Meta names by an id only.
export const customer = (name, { hidden = false } = {}) => (hidden ? { name, userId: `UA.e2e${nextId(6)}` } : { name, phone: `38050${nextDigits()}` });

const nextMessageId = () => `wamid.E2E${nextId(7)}`;
// A message of `from` as Meta gives it: its type and the block of that type.
export const message = (from, type, block) => ({
  ...(from.phone && { from: from.phone }),
  ...(from.userId && { from_user_id: from.userId }),
  id: nextMessageId(),
  timestamp: String(Math.floor(Date.now() / 1000)),
  type,
  ...(block !== undefined && { [type]: block }),
});
export const text = (from, body) => message(from, 'text', { body });
// What became of a message of the helpdesk.
export const status = (id, to, value, error) => ({ id, status: value, timestamp: String(Math.floor(Date.now() / 1000)), recipient_id: to.phone, ...(error && { errors: [error] }) });

const event = (shop, field, value) => ({
  object: 'whatsapp_business_account',
  entry: [{ id: shop.business, changes: [{ field, value: { messaging_product: 'whatsapp', metadata: { display_phone_number: shop.phone.slice(1), phone_number_id: shop.id }, ...value } }] }],
});
const contactOf = from => ({ profile: { name: from.name }, ...(from.phone && { wa_id: from.phone }), ...(from.userId && { user_id: from.userId }) });
const signature = (raw, secret) => `sha256=${createHmac('sha256', secret).update(raw).digest('hex')}`;

// Sends an event and answers the helpdesk's HTTP status. `from` are the
// customers it is from. `secret` signs it in place of the app's own, null not
// at all; `changed` alters the body once it is signed.
export async function deliver(shop, { from = [], messages, statuses, echoes }, { secret = shop.app.secret, changed = raw => raw } = {}) {
  const value = echoes ? { message_echoes: echoes } : { contacts: from.map(contactOf), messages, statuses };
  const raw = JSON.stringify(event(shop, echoes ? 'smb_message_echoes' : 'messages', value));
  const address = (await whatsapp.receiving(shop)).callback || `${helpdeskUrl()}/webhooks/whatsapp/${shop.phone}`;
  const headers = { 'Content-Type': 'application/json', ...(secret && { 'X-Hub-Signature-256': signature(raw, secret) }) };
  return (await fetch(address, { method: 'POST', headers, body: changed(raw) })).status;
}
