// WhatsApp's part of the stand-in for Meta's Graph API (server.mjs), for the
// end-to-end tests of WhatsApp numbers (docs/whatsapp.md). It plays what the
// helpdesk asks, as Meta's reference pages describe it, in any version of the
// API:
//
//   GET    /{version}/me                               whose token it is; checks the appsecret_proof
//   GET    /{version}/me/permissions                   what the token may do
//   GET    /{version}/{account}                        a WhatsApp Business account and its business
//   GET    /{version}/{account}/phone_numbers          its numbers
//   GET    /{version}/{account}/subscribed_apps        the apps its events go to
//   POST   /{version}/{account}/subscribed_apps        the token's app among them
//   GET    /{version}/{account}/message_templates      its templates, in pages
//   POST   /{version}/{account}/message_templates      a new one, which then waits for its review
//   DELETE /{version}/{account}/message_templates      one language of a template, by hsm_id and name
//   GET    /{version}/{number}                         the facts of a number that were asked for
//   POST   /{version}/{number}                         webhook_configuration: where its events go.
//                                                      Meta first asks that address to answer a challenge
//   GET    /{version}/{number}/whatsapp_business_profile
//   POST   /{version}/{number}/messages                a message to a customer
//   GET    /{version}/{media}                          where a customer's file is
//   GET    /whatsapp-media/{media}                     the file, for the token only
//
// Everything about these ids that is not above is refused as Meta refuses it
// and recorded as `unknown`, so a test can say that the helpdesk did nothing
// else. Events are not sent from here: a test signs and sends them to the
// address the helpdesk gave (e2e/lib/whatsapp.mjs).
//
// Stricter than Meta on purpose:
//   - a customer without a phone number is written to by `recipient`. Meta takes
//     such an id in `to` too, answers as if all were well and sends nothing;
//   - a template has to be sent with as many values as its text has variables;
//   - the text of a new template needs an example for each variable.
//
// A test drives it through a control API under /__e2e/whatsapp (JSON in, JSON
// out):
//
//   POST   numbers    { id, account?: { id, name }, ...facts }: a number, or new facts of one that
//                     is known: is_on_biz_app, health_status, status, display_phone_number...
//   GET    numbers    { [id]: { callback, fields } }: where the helpdesk had the number's events
//                     sent, null when nowhere, and what of them it asked for
//   POST   tokens     { token, app: { id, secret }, accounts: [id], permissions?, is_valid? }
//   POST   templates  { account, items }: the whole list in Meta's own shape; an item needs a name
//   GET    templates  { [account]: [template] }
//   POST   media      { id, mime_type, base64? }: a file a customer sent; without its bytes it is
//                     one Meta no longer has
//   POST   failing    { id, call, answer, message? }: a call about an account or a number ('messages',
//                     'message_templates', 'webhook', 'is_on_biz_app', 'health_status' and so on) is
//                     answered from now on with 'locked' (131031), 'token' (190), 'outage' (HTTP 500),
//                     'gateway' (a page that is not Meta's) or 'silence' (the connection breaks);
//                     null answers it again. `message` puts other words in place of Meta's
//   GET    requests   { requests: [{ at, method, path, query, body?, access?, outcome, code? }] }.
//                     Never a token or the PIN: `access` is a short digest of the token
//   DELETE log        forgets those calls
import { createHash, createHmac, randomBytes } from 'node:crypto';

const KEPT_REQUESTS = 2000;
const LIST_DEFAULT = 25;
const LIST_MAX = 100;
const ID = /^[0-9]{5,32}$/;
// A customer who hides the phone number, as Meta names one: "UA.8a…".
const USER_ID = /^[A-Z]{2}\.[A-Za-z0-9.]+$/;
const PERMISSIONS = ['whatsapp_business_management', 'whatsapp_business_messaging'];
const VARIABLE = /\{\{\s*([^{}]+?)\s*\}\}/g;

// What Meta tells of a number that works.
const FACTS = {
  verified_name: 'E2E Shop',
  status: 'CONNECTED',
  code_verification_status: 'VERIFIED',
  name_status: 'APPROVED',
  quality_rating: 'GREEN',
  whatsapp_business_manager_messaging_limit: 'TIER_1K',
  account_mode: 'LIVE',
  platform_type: 'CLOUD_API',
  throughput: { level: 'STANDARD' },
  last_onboarded_time: '2026-12-01T10:00:00+0000',
  is_on_biz_app: false,
};
const FACT_NAMES = [...Object.keys(FACTS), 'id', 'display_phone_number', 'webhook_configuration', 'health_status'];
const TEMPLATE_FIELDS = ['id', 'name', 'language', 'status', 'category', 'components', 'parameter_format', 'rejected_reason'];

const refusal = (status, code, message, extra = {}) => ({ status, code, message, ...extra });
const invalid = message => refusal(400, 100, `(#100) ${message}`);
const FAILURES = {
  // The account of the number is restricted or switched off.
  locked: refusal(403, 131031, '(#131031) Business Account locked'),
  token: refusal(401, 190, 'Error validating access token: Session has expired.', { subcode: 463 }),
  outage: refusal(500, 2, 'An unexpected error has occurred. Please retry your request later.'),
  gateway: null,
  silence: null,
};
const UNKNOWN = refusal(400, 100, 'Unsupported request. The object does not exist, cannot be loaded due to missing permissions, or does not support this operation.', { subcode: 33, type: 'GraphMethodException' });
const TEMPLATE_EXISTS = refusal(400, 100, 'Invalid parameter', { subcode: 2388024, user: 'There is already English content for this template. You can create a new template and try again.' });

// Puts itself in front of `server`: takes the calls about WhatsApp and leaves
// every other one to it. `digest` and `send` are the server's own.
export function withWhatsapp(server, { digest, send }) {
  const accounts = new Map(); // id -> { id, name, templates, apps: Map(app id -> [field]) }
  const numbers = new Map(); // id -> { account, facts, callback }
  const tokens = new Map(); // token -> { app, accounts, permissions, is_valid }
  const media = new Map(); // id -> { mime_type, bytes }
  const failing = new Map(); // "<id>/<call>" -> { answer, message }
  let requests = [];

  const [others] = server.listeners('request');
  server.off('request', others);
  server.on('request', (request, response) => {
    const url = new URL(request.url, 'http://stand-in');
    const called = place(url.pathname);
    if (!called) return void others.call(server, request, response);
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      Promise.resolve()
        .then(() => (called.control ? control(`${request.method} ${called.control}`, parse(raw) || {}, response) : graph(request, url, raw, called, response)))
        .catch(error => {
          console.error(`stand-in meta: a WhatsApp request failed: ${error.name}`);
          if (!response.headersSent) send(response, 500, { error: { message: 'An unknown error occurred.', type: 'OAuthException', code: 1 } });
        });
    });
  });

  // What an address is about: { control }, { file } or { id, name }; null when it is not WhatsApp's.
  function place(path) {
    const [, controlled] = path.match(/^\/__e2e\/whatsapp\/([a-z]+)$/) || [];
    if (controlled) return { control: controlled };
    const [, file] = path.match(/^\/whatsapp-media\/([^/]+)$/) || [];
    if (file) return { file };
    const [, id, name] = path.match(/^\/v[\d.]+\/([^/]+)(?:\/([^/]+))?$/) || [];
    if (id === 'me') return name === undefined || name === 'permissions' ? { id, name } : null;
    return accounts.has(id) || numbers.has(id) || media.has(id) ? { id, name } : null;
  }

  // --- the Graph API ---------------------------------------------------------

  async function graph(request, url, raw, { id, name, file }, response) {
    const { access_token: inUrl, appsecret_proof: proof, ...query } = Object.fromEntries(url.searchParams);
    const [, bearer] = String(request.headers.authorization || '').match(/^Bearer (.+)$/) || [];
    const token = bearer ?? inUrl;
    const grant = tokens.get(token);
    const body = parse(raw);
    const entry = { at: new Date().toISOString(), method: request.method, path: url.pathname, query, ...(body && { body: withoutSecrets(body) }), ...(token && { access: digest(token) }) };
    const record = (outcome, extra = {}) => {
      requests.push({ ...entry, outcome, ...extra });
      if (requests.length > KEPT_REQUESTS) requests.shift();
    };
    const refuse = (error, outcome = 'refused') => {
      record(outcome, { code: error.code });
      const told = { message: error.message, type: error.type || 'OAuthException', code: error.code, error_subcode: error.subcode, error_user_msg: error.user, error_data: error.details && { messaging_product: 'whatsapp', details: error.details } };
      return send(response, error.status, { error: { ...told, fbtrace_id: randomBytes(8).toString('base64url') } });
    };
    const answer = given => {
      record('answered');
      return send(response, 200, given);
    };
    // Broken on purpose for `call` of this id: answers and says so.
    const broken = call => {
      const { answer: how, message } = failing.get(`${id}/${call}`) || {};
      if (!how) return false;
      if (how === 'silence') {
        record('silence');
        request.socket.destroy();
      } else if (how === 'gateway') {
        record('gateway');
        response.writeHead(502, { 'Content-Type': 'text/html' });
        response.end('<html><body><h1>502 Bad Gateway</h1></body></html>');
      } else refuse({ ...FAILURES[how], ...(message && { message }) });
      return true;
    };

    if (!grant?.is_valid) return refuse(FAILURES.token);
    if (proof && proof !== createHmac('sha256', grant.app.secret).update(token).digest('hex')) return refuse({ ...invalid('Invalid appsecret_proof provided in the API argument'), type: 'GraphMethodException' });
    const call = { method: request.method, id, name, query, body, grant, host: request.headers.host, refuse, answer, broken, token };
    if (id === 'me') return request.method === 'GET' ? ofToken(call) : refuse(UNKNOWN, 'unknown');
    if (file) return download(file, record, refuse, response);
    if (media.has(id)) return name || request.method !== 'GET' ? refuse(UNKNOWN, 'unknown') : ofMedia(call);
    const account = accounts.get(id) || numbers.get(id).account;
    if (!grant.accounts.includes(account.id)) return refuse(UNKNOWN);
    const played = (accounts.has(id) ? OF_ACCOUNT : OF_NUMBER)[`${request.method} ${name || ''}`.trim()];
    return played ? played(call, account) : refuse(UNKNOWN, 'unknown');
  }

  function ofToken({ name, grant, broken, answer }) {
    if (broken(name || 'me')) return undefined;
    return answer(name ? { data: grant.permissions.map(permission => ({ permission, status: 'granted' })) } : { id: `${grant.app.id}1`, name: 'E2E system user' });
  }

  function ofMedia({ id, host, refuse, answer }) {
    const { mime_type: type, bytes } = media.get(id);
    if (!bytes) return refuse(UNKNOWN);
    return answer({ url: `http://${host}/whatsapp-media/${id}`, mime_type: type, sha256: createHash('sha256').update(bytes).digest('hex'), file_size: bytes.length, id, messaging_product: 'whatsapp' });
  }

  function download(id, record, refuse, response) {
    const found = media.get(id);
    if (!found?.bytes) return refuse({ ...UNKNOWN, status: 404 });
    record('answered');
    response.writeHead(200, { 'Content-Type': found.mime_type, 'Content-Length': found.bytes.length });
    return response.end(found.bytes);
  }

  const OF_ACCOUNT = {
    GET: ({ broken, answer }, account) => broken('account') || answer({ id: account.id, name: account.name, owner_business_info: { id: `${account.id}9`, name: `${account.name} Ltd` } }),
    'GET phone_numbers': (call, account) => {
      const own = [...numbers.values()].filter(number => number.account === account).map(number => number.facts);
      return call.broken('phone_numbers') || paged(call, own, call.query.fields?.split(',') || ['display_phone_number', 'verified_name', 'code_verification_status', 'quality_rating', 'platform_type', 'throughput']);
    },
    'GET subscribed_apps': ({ broken, answer }, account) =>
      broken('subscribed_apps') || answer({ data: [...account.apps.keys()].map(id => ({ whatsapp_business_api_data: { id, name: 'E2E', link: 'https://example.com/' } })) }),
    'POST subscribed_apps': ({ grant, body, broken, answer }, account) => {
      if (broken('subscribe')) return undefined;
      account.apps.set(grant.app.id, body?.subscribed_fields || ['messages']);
      return answer({ success: true });
    },
    'GET message_templates': (call, account) => {
      const { fields, status } = call.query;
      const asked = fields?.split(',') || TEMPLATE_FIELDS.filter(field => field !== 'rejected_reason');
      const stranger = asked.find(field => !TEMPLATE_FIELDS.includes(field));
      if (call.broken('message_templates')) return undefined;
      if (stranger) return call.refuse(invalid(`Tried accessing nonexisting field (${stranger})`));
      return paged(call, account.templates.filter(one => !status || one.status === status), asked);
    },
    'POST message_templates': ({ body, broken, refuse, answer }, account) => {
      if (broken('create_template')) return undefined;
      const { name, language, category, components } = body || {};
      const text = components?.find(part => part.type === 'BODY');
      if (!name || !language || !category || !text?.text) return refuse(invalid('Invalid parameter'));
      if (account.templates.some(one => one.name === name && one.language === language)) return refuse(TEMPLATE_EXISTS);
      if (variables(text.text).length !== (text.example?.body_text?.[0] || []).length) return refuse(invalid('Message template "components" param is missing expected field(s): example'));
      const made = { id: nextId(), name, language, category, components, parameter_format: 'POSITIONAL', status: 'PENDING', rejected_reason: 'NONE' };
      account.templates.push(made);
      return answer({ id: made.id, status: made.status, category });
    },
    'DELETE message_templates': ({ query, broken, refuse, answer }, account) => {
      if (broken('delete_template')) return undefined;
      const found = account.templates.find(one => one.id === query.hsm_id && one.name === query.name);
      if (!found) return refuse(invalid('Message template not found'));
      account.templates = account.templates.filter(one => one !== found);
      return answer({ success: true });
    },
  };

  const OF_NUMBER = {
    GET: ({ id, query, broken, refuse, answer }) => {
      const asked = query.fields?.split(',') || ['display_phone_number', 'verified_name', 'quality_rating'];
      // Each of these two is asked for alone, and can be broken alone.
      if (broken(['is_on_biz_app', 'health_status'].includes(query.fields) ? query.fields : 'number')) return undefined;
      const stranger = asked.find(field => !FACT_NAMES.includes(field));
      if (stranger) return refuse(invalid(`Tried accessing nonexisting field (${stranger})`));
      const { facts, callback } = numbers.get(id);
      return answer(pick({ ...facts, webhook_configuration: { application: 'https://example.com/webhooks', ...(callback && { phone_number: callback }) } }, ['id', ...asked]));
    },
    POST: async ({ id, body, broken, refuse, answer }) => {
      if (broken('webhook')) return undefined;
      const { override_callback_uri: callback, verify_token: verifyToken } = body?.webhook_configuration || {};
      if (callback === undefined) return refuse(UNKNOWN, 'unknown');
      if (callback && !(await answersChallenge(callback, verifyToken))) return refuse(refusal(400, 2200, '(#2200) Callback verification failed: the callback did not answer the challenge.'));
      numbers.get(id).callback = callback || null;
      return answer({ success: true });
    },
    'GET whatsapp_business_profile': ({ broken, answer }) => broken('whatsapp_business_profile') || answer({ data: [{ about: 'E2E', vertical: 'RETAIL', messaging_product: 'whatsapp' }] }),
    'POST messages': ({ body, broken, refuse, answer }, account) => {
      if (broken('messages')) return undefined;
      const problem = body?.messaging_product === 'whatsapp' ? wrongRecipient(body) || (body.type === 'template' && wrongTemplate(body.template, account)) : invalid('The parameter messaging_product is required.');
      if (problem) return refuse(problem);
      const given = body.recipient ?? body.to;
      return answer({
        messaging_product: 'whatsapp',
        contacts: [body.recipient ? { input: given, user_id: given } : { input: given, wa_id: given.replace(/\D/g, '') }],
        messages: [{ id: `wamid.${randomBytes(24).toString('base64url')}`, ...(body.type === 'template' && { message_status: 'accepted' }) }],
      });
    },
  };

  function wrongRecipient({ to, recipient, recipient_type: type }) {
    if (recipient !== undefined) return USER_ID.test(recipient) && type === 'individual' ? null : invalid('Param recipient must be a business-scoped user id with recipient_type individual');
    return /^\+?\d{6,16}$/.test(String(to)) ? null : invalid('Param to must be a phone number');
  }

  function wrongTemplate({ name, language, components = [] } = {}, account) {
    const known = account.templates.find(one => one.name === name && one.language === language?.code);
    if (known?.status !== 'APPROVED') return refusal(404, 132001, '(#132001) Template name does not exist in the translation', { details: `template name (${name}) does not exist in ${language?.code}` });
    const needed = variables(known.components.find(part => part.type === 'BODY').text).length;
    const given = components.find(part => part.type.toUpperCase() === 'BODY')?.parameters?.length || 0;
    return needed === given ? null : refusal(400, 132000, '(#132000) Number of parameters does not match the expected number of params', { details: `body: number of localizable_params (${given}) does not match the expected number of params (${needed})` });
  }

  // As Meta checks an address before it sends anything there.
  async function answersChallenge(callback, verifyToken) {
    const challenge = randomBytes(6).toString('hex');
    const address = new URL(callback);
    address.search = new URLSearchParams({ 'hub.mode': 'subscribe', 'hub.challenge': challenge, 'hub.verify_token': verifyToken ?? '' });
    try {
      const said = await fetch(address, { signal: AbortSignal.timeout(8_000) });
      return said.ok && (await said.text()).replace(/"/g, '') === challenge;
    } catch (error) {
      return false;
    }
  }

  // One answer of a list; `after` is the id of the last item given before.
  function paged({ query, host, id, name, refuse, answer }, items, fields) {
    const limit = query.limit === undefined ? LIST_DEFAULT : Number(query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > LIST_MAX) return refuse(invalid(`Param limit must be a number between 1 and ${LIST_MAX}`));
    const start = query.after === undefined ? 0 : items.findIndex(item => item.id === query.after) + 1;
    const taken = items.slice(start, start + limit);
    if (!taken.length) return answer({ data: [] });
    const cursors = { before: taken[0].id, after: taken.at(-1).id };
    const more = start + taken.length < items.length;
    return answer({ data: taken.map(item => pick(item, ['id', ...fields])), paging: { cursors, ...(more && { next: `http://${host}/v22.0/${id}/${name}?after=${cursors.after}` }) } });
  }

  // --- the control API -------------------------------------------------------

  function control(route, data, response) {
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'POST numbers') {
      const { id, account, ...facts } = data;
      const known = numbers.get(id);
      if (!ID.test(String(id)) || (!known && !ID.test(String(account?.id)))) return bad('a new number needs an id of digits and an account with one');
      if (known) Object.assign(known.facts, facts);
      else {
        if (!accounts.has(account.id)) accounts.set(account.id, { id: account.id, name: account.name || 'E2E Shop', templates: [], apps: new Map() });
        numbers.set(id, { account: accounts.get(account.id), facts: { ...FACTS, id, ...facts }, callback: null });
      }
      return send(response, known ? 200 : 201, { id });
    }
    if (route === 'GET numbers') return send(response, 200, Object.fromEntries([...numbers].map(([id, { account, callback }]) => [id, { callback, fields: [...new Set([...account.apps.values()].flat())] }])));
    if (route === 'POST tokens') {
      if (!data.token || !data.app?.id || !data.app.secret || !data.accounts?.every(id => accounts.has(id))) return bad('a token needs its app, with a secret, and known accounts');
      tokens.set(data.token, { app: data.app, accounts: data.accounts, permissions: data.permissions || PERMISSIONS, is_valid: data.is_valid ?? true });
      return send(response, 201, {});
    }
    if (route === 'POST templates') {
      const account = accounts.get(data.account);
      if (!account || !data.items?.every(one => one.name)) return bad('templates need a known account and a name each');
      account.templates = data.items.map(one => ({ id: nextId(), language: 'en', category: 'UTILITY', status: 'APPROVED', parameter_format: 'POSITIONAL', rejected_reason: 'NONE', components: [{ type: 'BODY', text: 'Hello from the shop.' }], ...one }));
      return send(response, 200, account.templates);
    }
    if (route === 'GET templates') return send(response, 200, Object.fromEntries([...accounts].map(([id, { templates }]) => [id, templates])));
    if (route === 'POST media') {
      if (!ID.test(String(data.id)) || !data.mime_type) return bad('a file needs an id of digits and a mime_type');
      media.set(data.id, { mime_type: data.mime_type, bytes: data.base64 && Buffer.from(data.base64, 'base64') });
      return send(response, 201, { id: data.id });
    }
    if (route === 'POST failing') {
      if ((!accounts.has(data.id) && !numbers.has(data.id) && data.id !== 'me') || !data.call) return bad('a failure needs a known account or number and a call');
      if (data.answer !== null && !Object.hasOwn(FAILURES, data.answer)) return bad(`answer is one of ${Object.keys(FAILURES).join(', ')} or null`);
      if (data.answer) failing.set(`${data.id}/${data.call}`, { answer: data.answer, message: data.message });
      else failing.delete(`${data.id}/${data.call}`);
      return send(response, 200, { answer: data.answer });
    }
    if (route === 'GET requests') return send(response, 200, { requests });
    if (route === 'DELETE log') {
      requests = [];
      return send(response, 200, {});
    }
    return send(response, 404, { error: 'not_found' });
  }

  return server;
}

// Ids of what is made here, long numbers as Meta's own.
let made = 0;
const nextId = () => `9${Date.now()}${String((made += 1)).padStart(4, '0')}`;
const variables = text => [...new Set([...text.matchAll(VARIABLE)].map(match => match[1]))];
const pick = (item, names) => Object.fromEntries(names.filter(name => item[name] !== undefined).map(name => [name, item[name]]));
// The two-step PIN and the token by which a callback is verified.
const withoutSecrets = body => JSON.parse(JSON.stringify(body, (name, value) => (['pin', 'verify_token'].includes(name) ? undefined : value)));

function parse(text) {
  try {
    return JSON.parse(text);
  } catch (error) {
    return null;
  }
}
