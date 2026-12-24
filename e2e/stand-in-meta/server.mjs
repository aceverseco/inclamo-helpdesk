// A stand-in for Meta's Graph API, for the end-to-end tests of the gallery of
// published posts (docs/posts-and-reels.md), of access to comments
// (docs/meta-comments.md) and of the Comments section (docs/social-comments.md).
// It plays what the helpdesk asks, as Meta's reference pages describe it, so
// that all three run without Meta. The calls about comments, the webhooks Meta
// sends for them and what a test drives them by stand in comments.mjs; the rest
// is here:
//
//   GET  /v25.0/{page}/published_posts       a Page's published posts
//   GET  /v25.0/{page}/video_reels           a Page's Reels
//   GET  /v25.0/{instagram account}/media    the Instagram account's posts and Reels
//   GET  /v25.0/debug_token                  what a Page's token may do (input_token)
//   GET  /v25.0/{page}/subscribed_apps       what the Page sends to which app
//   POST /v25.0/{page}/subscribed_apps       the same for our app (subscribed_fields)
//   GET  /v25.0/oauth/access_token           a login's token exchanged for a lasting one
//   GET  /v25.0/me/accounts                  the Pages of that login, one in an answer
//
// An answer of a list holds the fields that were asked for and `id`, newest
// first, at most `limit` items, and paging: { cursors, next }. As Meta says, an
// answer may hold fewer items than asked, or none, while there are more: only a
// missing `next` ends the list. `next` is a whole address with the access
// token in it, as Meta's is.
//
// Every other path or method is refused as Meta refuses it and recorded, so a
// test can say what the helpdesk did there and that it did nothing else.
//
// Stricter than Meta on purpose, or where Meta's pages do not say:
//   - the access token is taken only from the Authorization header. Meta also
//     takes it from the address, where logs keep it; here such a call is
//     refused and recorded as `token_in_url`, and so is one that follows `next`;
//   - an appsecret_proof may be missing, and is refused when it is wrong;
//   - POST subscribed_apps REPLACES the Page's fields, so a field left out is
//     lost and a test sees it;
//   - only the exchanged token of a login lists its Pages: the Page tokens Meta
//     gives for the token of the browser expire within hours.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET    /__e2e/status    { pages: [id], configured }: the Pages it was told of, and whether it
//                           holds the app's secret
//   POST   /__e2e/pages     { id, token, instagram_id?, name?, username? }: a Page anew, its access
//                           token and the Instagram account linked to it, read with the same token,
//                           and the name of each; its posts and their comments stay. The
//                           token holds the permissions of Chatwoot's login, and the Page sends
//                           our app the fields Chatwoot subscribes to
//   POST   /__e2e/lists     { id, list, items, sizes? }: the whole of a list ('published_posts',
//                           'video_reels' or 'media') in Meta's own shape. `sizes` is how many
//                           items the first answers hold, e.g. [2, 0]: two, none, then as asked
//   POST   /__e2e/grants    { token, scopes?, targets?, is_valid?, data_access_expires_at? }: what
//                           a Page's token may do from now on. `targets` names the ids a permission
//                           holds for, { permission: [id] }; without it, the Page or its Instagram
//                           account
//   POST   /__e2e/logins    { user_token, pages: [{ id, token, ...grants }] }: what a person's
//                           Facebook login gives: the Pages they chose, each with a token
//   POST   /__e2e/subscriptions { id, fields }: what the Page sends our app
//   GET    /__e2e/subscriptions { [page id]: [field] }
//   POST   /__e2e/failing   { id, list, answer }: a list, or a call about a Page ('debug_token',
//                           'subscribed_apps' or, for the POST, 'subscribe'), is answered from now
//                           on with an error: 'token' (190), 'permission' (100, or 200 for
//                           subscriptions), 'rate_limit' (80001) or 'outage' (HTTP 500); null
//                           answers it again
//   GET    /__e2e/requests  { requests: [{ at, method, path, query, form?, access?, outcome, code? }],
//                           methods }: the latest calls and how many calls of each method there
//                           were. Never a token: `access` is a short digest of the one the call was
//                           made with or about, by which a test knows it
//   DELETE /__e2e/log       forgets those calls and the webhooks sent
//
// GET /images/<name>.svg is a small picture for the previews, one colour per
// name; a name that starts with "gone" is answered 404, as an expired address.
// Pictures are asked for by the browser and are not recorded.
//
// It never logs a token. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createComments } from './comments.mjs';

export const VERSION = 'v25.0';
const LIMIT_MAX = 100; // "limit above 100 returns an error" (published_posts)
const LIMIT_DEFAULT = 25;
const KEPT_REQUESTS = 2000;
const LASTING = 60 * 86_400; // seconds an exchanged token of a person lives

// What Chatwoot's own login asks for, and what it subscribes a connected Page to.
export const LOGIN_PERMISSIONS = ['pages_manage_metadata', 'business_management', 'pages_messaging', 'pages_show_list', 'pages_read_engagement', 'instagram_basic', 'instagram_manage_messages'];
export const MESSAGING_FIELDS = ['messages', 'message_deliveries', 'message_echoes', 'message_reads', 'standby', 'messaging_handovers', 'messaging_postbacks'];
// Fields of a Page the stand-in knows. Instagram's `comments` is none of them:
// Meta switches it on for the whole app, in the app's dashboard.
const PAGE_FIELDS = [...MESSAGING_FIELDS, 'message_reactions', 'feed', 'mention', 'ratings'];
const ACCOUNT_FIELDS = ['id', 'name', 'access_token', 'instagram_business_account'];
// The calls about a Page that a test can make fail, beside its lists.
const CALLS = ['debug_token', 'subscribed_apps', 'subscribe'];

// The lists, whose id each is asked by, the field that dates an item and the
// fields of the reference pages the stand-in knows.
const LISTS = {
  published_posts: {
    owner: 'page',
    date: 'created_time',
    fields: ['id', 'message', 'story', 'created_time', 'permalink_url', 'full_picture', 'status_type', 'is_published', 'updated_time'],
  },
  video_reels: {
    owner: 'page',
    date: 'created_time',
    fields: ['id', 'post_id', 'title', 'description', 'picture', 'created_time', 'updated_time', 'permalink_url', 'published', 'length'],
  },
  media: {
    owner: 'instagram',
    date: 'timestamp',
    fields: ['id', 'caption', 'media_type', 'media_product_type', 'media_url', 'thumbnail_url', 'permalink', 'shortcode', 'timestamp', 'username'],
  },
};
// Fields of a post that hold what other people wrote. Meta refuses the whole
// call without pages_read_user_content; the helpdesk asks for none of them and
// reads comments by calls of their own (comments.mjs).
const OF_OTHER_PEOPLE = /^(comments|likes|reactions)\b/;

const ERRORS = {
  token: { status: 400, code: 190, subcode: 460, message: 'Error validating access token: The session has been invalidated.' },
  // Meta's own answer for a Page the token may not read (23 December 2026): the code of any invalid parameter, and no subcode.
  permission: { status: 400, code: 100, message: "(#100) Object does not exist, cannot be loaded due to missing permission or reviewable feature, or does not support this operation. This endpoint requires the 'pages_read_engagement' permission or the 'Page Public Content Access' feature or the 'Page Public Metadata Access' feature." },
  other_people: { status: 403, code: 10, message: "(#10) This endpoint requires the 'pages_read_user_content' permission." },
  rate_limit: { status: 400, code: 80001, message: '(#80001) There have been too many calls to this Page account. Wait a bit and try again.' },
  outage: { status: 500, code: 1, message: 'An unknown error occurred.' },
  // A wrong secret of the app looks like a dead token: the same code, but of the call itself.
  app_token: { status: 401, code: 190, message: 'Invalid OAuth access token signature.' },
  client_secret: { status: 400, code: 1, message: 'Error validating client secret.' },
  unknown_object: { status: 400, code: 100, subcode: 33, type: 'GraphMethodException', message: 'Unsupported get request. The object does not exist, cannot be loaded due to missing permissions, or does not support this operation.' },
};
const invalid = message => ({ status: 400, code: 100, message: `(#100) ${message}` });
const lacking = (permission, field) => ({ status: 403, code: 200, message: `(#200) To subscribe to the ${field} field, one of these permissions is needed: ${permission}` });
const FAILURES = ['token', 'permission', 'rate_limit', 'outage'];
const ID = /^[0-9]{1,32}$/;
// Never kept: a token, the app's secret or the proof of it.
const SECRETS = ['access_token', 'appsecret_proof', 'input_token', 'fb_exchange_token', 'client_secret'];

// By which a test knows a token in the record of the calls.
export const digest = token => createHash('sha256').update(String(token)).digest('hex').slice(0, 12);
// Meta gives a time as ISO 8601 or, for some videos, as unix seconds.
const moment = value => (typeof value === 'number' ? value * 1000 : Date.parse(value));

export function createStandIn({
  quiet = false,
  app = { id: process.env.FB_APP_ID, secret: process.env.FB_APP_SECRET },
  helpdeskUrl = (process.env.HELPDESK_URL || 'http://rails:3000').replace(/\/$/, ''),
  fetchImpl = fetch,
  now = () => Date.now(),
} = {}) {
  const pages = new Map(); // page id -> { id, name, instagram_id, username, fields }
  const tokens = new Map(); // a Page's token -> { page, scopes, targets, is_valid, data_access_expires_at }
  const logins = new Map(); // a person's token -> { lasting, tokens }: what it is exchanged for, and the Page tokens
  const lists = new Map(); // "<id>/<list>" -> { items, sizes }
  const failing = new Map(); // "<id>/<list or call>" -> one of FAILURES
  let requests = [];
  let methods = {};
  const say = (...args) => quiet || console.log('stand-in meta:', ...args);
  const comments = createComments({ app, helpdeskUrl, fetchImpl, now, say, pages, lists, listFields: name => LISTS[name].fields, paged, picked });

  // --- the Graph API ---------------------------------------------------------

  function graph(request, url, raw, response) {
    const given = Object.fromEntries(url.searchParams);
    const isForm = String(request.headers['content-type']).startsWith('application/x-www-form-urlencoded');
    const isJson = String(request.headers['content-type']).startsWith('application/json');
    const form = isJson ? parse(raw) || {} : Object.fromEntries(new URLSearchParams(isForm ? raw : ''));
    const secret = Object.fromEntries(SECRETS.map(name => [name, form[name] ?? given[name]]));
    const tokenInUrl = 'access_token' in given;
    for (const name of SECRETS) {
      delete given[name];
      delete form[name];
    }
    const [, bearer] = String(request.headers.authorization || '').match(/^Bearer (.+)$/) || [];
    methods[request.method] = (methods[request.method] || 0) + 1;

    const record = (outcome, extra = {}) => {
      const about = secret.input_token || secret.fb_exchange_token || bearer;
      requests.push({ at: new Date().toISOString(), method: request.method, path: url.pathname, query: given, ...(isForm && { form }), ...(about && { access: digest(about) }), outcome, ...extra });
      if (requests.length > KEPT_REQUESTS) requests.shift();
    };
    const refuse = (error, outcome = 'refused') => {
      record(outcome, { code: error.code });
      return send(response, error.status, {
        error: { message: error.message, type: error.type || 'OAuthException', code: error.code, ...(error.subcode && { error_subcode: error.subcode }), fbtrace_id: randomBytes(8).toString('base64url') },
      });
    };
    const answer = body => {
      record('answered');
      return send(response, 200, body);
    };
    // The call was carried out, and its answer never comes.
    const drop = () => {
      record('silent');
      response.socket.destroy();
    };
    const call = { method: request.method, url, query: given, form, secret, bearer, host: request.headers.host, refuse, answer, drop };

    const [, version, path] = url.pathname.match(/^\/([^/]+)\/(.+)$/) || [];
    const [, id, name] = String(path).match(/^([^/]+)\/([^/]+)$/) || [];
    const its = PLAYED.get(path) || (name === 'subscribed_apps' && subscribedApps) || (Object.hasOwn(LISTS, name) && list);
    const ofComments = !its && path && comments.routeOf(request.method, path);
    const play = its || (ofComments && commented(ofComments));
    if (version !== VERSION || !play) return refuse(ERRORS.unknown_object, 'unknown');
    if (request.method !== 'GET' && !ofComments && !(play === subscribedApps && request.method === 'POST')) return refuse(invalid(`Unsupported ${request.method.toLowerCase()} request.`));
    if (tokenInUrl) return refuse(ERRORS.token, 'token_in_url');
    const proof = app.secret && createHmac('sha256', app.secret).update(bearer || '').digest('hex');
    if (secret.appsecret_proof && proof && secret.appsecret_proof !== proof) return refuse(invalid('Invalid appsecret_proof provided in the API argument'));
    return play(call, id, name);
  }

  // The grant of the token a call about the Page or Instagram account `id` was
  // made with, or the error: a Page's token reads that Page and its Instagram
  // account, nothing else.
  function reader({ bearer }, id) {
    const grant = tokens.get(bearer);
    if (!grant?.is_valid) return { error: ERRORS.token };
    return [grant.page.id, grant.page.instagram_id].includes(id) ? { grant } : { error: ERRORS.unknown_object };
  }

  // A call about comments, made with the token of a Page.
  const commented = play => call => {
    const grant = tokens.get(call.bearer);
    return grant?.is_valid ? play(call, grant) : call.refuse(ERRORS.token);
  };

  function list(call, id, name) {
    const known = LISTS[name];
    const { grant, error } = reader(call, id);
    if (error) return call.refuse(error);
    if ((known.owner === 'page' ? grant.page.id : grant.page.instagram_id) !== id) return call.refuse(ERRORS.unknown_object);
    const failure = ERRORS[failing.get(`${id}/${name}`)] || comments.unreadable();
    if (failure) return call.refuse(failure);
    return paged(call, lists.get(`${id}/${name}`) || { items: [], sizes: [] }, known.fields);
  }

  // One object, with the fields that were asked for.
  function picked({ query, refuse, answer }, item, known) {
    const { fields, error } = askedFields(query, known);
    return error ? refuse(error) : answer(pick(item, ['id', ...fields]));
  }

  // One answer of a list, as Meta gives lists.
  function paged({ query, url, bearer, host, refuse, answer }, { items, sizes }, known) {
    const { fields, error } = askedFields(query, known);
    if (error) return refuse(error);
    const limit = query.limit === undefined ? LIMIT_DEFAULT : Number(query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > LIMIT_MAX) return refuse(invalid(`Param limit must be a number between 1 and ${LIMIT_MAX}`));

    const from = position(query.after, items);
    if (!from) return refuse(invalid('The After Cursor specified is invalid.'));
    const taken = items.slice(from.start, from.start + Math.min(limit, sizes[from.answers] ?? limit));
    const end = from.start + taken.length;
    const after = cursor(from.answers + 1, items[end - 1]?.id);
    const paging = { cursors: { before: cursor(from.answers, taken[0]?.id), after } };
    if (end < items.length) {
      const next = new URL(url.pathname, `http://${host}`);
      next.search = new URLSearchParams({ access_token: bearer, ...query, limit: String(limit), after }).toString();
      paging.next = next.toString();
    }
    return answer({ data: taken.map(item => pick(item, ['id', ...fields])), paging });
  }

  // What a Page's token may do: asked with the app's own token, "<id>|<secret>".
  function debugToken({ secret, bearer, refuse, answer }) {
    if (!app.id || !app.secret || bearer !== `${app.id}|${app.secret}`) return refuse(ERRORS.app_token);
    if (!secret.input_token) return refuse(invalid('The parameter input_token is required.'));
    const grant = tokens.get(secret.input_token);
    if (!grant) return answer({ data: { is_valid: false, scopes: [], error: { code: 190, message: 'Invalid OAuth access token.' } } });
    const failure = failing.get(`${grant.page.id}/debug_token`);
    if (failure) return refuse(ERRORS[failure]);
    const { page, scopes, targets, is_valid: isValid, data_access_expires_at: dataAccess } = grant;
    return answer({
      data: {
        app_id: app.id, type: 'PAGE', application: 'E2E', profile_id: page.id, is_valid: isValid, expires_at: 0, data_access_expires_at: dataAccess, scopes,
        granular_scopes: scopes.map(scope => ({ scope, target_ids: targets[scope] ?? ownTarget(scope, page) })),
        ...(!isValid && { error: { code: 190, subcode: 460, message: ERRORS.token.message } }),
      },
    });
  }

  function subscribedApps(call, id) {
    const { grant, error } = reader(call, id);
    if (error) return call.refuse(error);
    if (grant.page.id !== id) return call.refuse(ERRORS.unknown_object);
    const writes = call.method === 'POST';
    const failure = failing.get(`${id}/${writes ? 'subscribe' : 'subscribed_apps'}`);
    if (failure) return call.refuse(failure === 'permission' ? lacking('pages_manage_metadata', 'feed') : ERRORS[failure]);
    if (!grant.scopes.includes('pages_manage_metadata')) return call.refuse(lacking('pages_manage_metadata', 'feed'));
    if (!writes) {
      // Another app of the Page stands in the same list.
      const own = { category: 'Business', link: 'https://example.com/', name: 'E2E', id: app.id, subscribed_fields: grant.page.fields };
      return call.answer({ data: [{ category: 'Business', name: 'Another app', id: '118000000000001', subscribed_fields: ['leadgen'] }, ...(grant.page.fields.length ? [own] : [])] });
    }
    const fields = String(call.form.subscribed_fields ?? call.query.subscribed_fields ?? '').split(',').map(field => field.trim()).filter(Boolean);
    const stranger = fields.find(field => !PAGE_FIELDS.includes(field));
    if (!fields.length || stranger) return call.refuse(invalid(`Param subscribed_fields must be one of {${PAGE_FIELDS.join(', ')}} - got "${stranger ?? ''}".`));
    // One field the token has no permission for, and nothing is subscribed.
    if (fields.includes('messages') && !grant.scopes.includes('pages_messaging')) return call.refuse(lacking('pages_messaging', 'messages'));
    grant.page.fields = [...new Set(fields)];
    return call.answer({ success: true });
  }

  function exchange({ query, secret, refuse, answer }) {
    if (query.grant_type !== 'fb_exchange_token') return refuse(invalid('Missing or invalid grant_type.'));
    if (!app.secret || query.client_id !== app.id || secret.client_secret !== app.secret) return refuse(ERRORS.client_secret);
    const login = logins.get(secret.fb_exchange_token);
    return login ? answer({ access_token: login.lasting, token_type: 'bearer', expires_in: LASTING }) : refuse(ERRORS.token);
  }

  function accounts(call) {
    const login = [...logins.values()].find(one => one.lasting === call.bearer);
    if (!login) return call.refuse(ERRORS.token);
    const items = login.tokens.filter(token => tokens.has(token)).map(token => {
      const { page } = tokens.get(token);
      return { id: page.id, name: page.name, access_token: token, instagram_business_account: page.instagram_id ? { id: page.instagram_id } : undefined };
    });
    return paged(call, { items, sizes: items.map(() => 1) }, ACCOUNT_FIELDS);
  }

  const PLAYED = new Map([['debug_token', debugToken], ['oauth/access_token', exchange], ['me/accounts', accounts]]);

  // --- the control API -------------------------------------------------------

  function control(request, url, raw, response) {
    const data = parse(raw) || {};
    const route = `${request.method} ${url.pathname}`;
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'GET /__e2e/status') return send(response, 200, { pages: [...pages.keys()], configured: Boolean(app.secret) });
    if (route === 'POST /__e2e/pages') {
      if (!ID.test(String(data.id)) || !data.token) return bad('a Page needs an id of digits and a token');
      if (data.instagram_id && !ID.test(String(data.instagram_id))) return bad('an Instagram account has an id of digits');
      const page = {
        id: String(data.id), name: data.name || `Page ${data.id}`, fields: [...MESSAGING_FIELDS],
        instagram_id: data.instagram_id ? String(data.instagram_id) : null, username: data.username || 'example.store',
      };
      for (const [token, grant] of tokens) if (grant.page.id === page.id) tokens.delete(token);
      pages.set(page.id, page);
      tokens.set(String(data.token), grantOf(page));
      return send(response, 201, { id: page.id });
    }
    if (route === 'POST /__e2e/grants') {
      const grant = tokens.get(String(data.token));
      if (!grant || !isGrant(data)) return bad('a grant needs the token of a Page and lists of permissions');
      tokens.set(String(data.token), grantOf(grant.page, data));
      return send(response, 200, { id: grant.page.id });
    }
    if (route === 'POST /__e2e/logins') {
      const chosen = Array.isArray(data.pages) ? data.pages : null;
      if (!data.user_token || !chosen?.every(one => pages.has(String(one?.id)) && one.token && isGrant(one))) return bad('a login needs a token and known Pages, each with a token');
      for (const one of chosen) tokens.set(String(one.token), grantOf(pages.get(String(one.id)), one));
      logins.set(String(data.user_token), { lasting: `lasting-${randomBytes(12).toString('hex')}`, tokens: chosen.map(one => String(one.token)) });
      return send(response, 201, { pages: chosen.length });
    }
    if (route === 'GET /__e2e/subscriptions') return send(response, 200, Object.fromEntries([...pages.values()].map(page => [page.id, page.fields])));
    if (route === 'POST /__e2e/subscriptions') {
      if (!pages.has(String(data.id)) || !Array.isArray(data.fields) || !data.fields.every(field => PAGE_FIELDS.includes(field))) return bad('a subscription needs a known Page and its fields');
      pages.get(String(data.id)).fields = data.fields;
      return send(response, 200, { fields: data.fields });
    }
    const known = Object.hasOwn(LISTS, data.list) && [...pages.values()].some(page => (LISTS[data.list].owner === 'page' ? page.id : page.instagram_id) === String(data.id));
    const key = `${data.id}/${data.list}`;
    if (route === 'POST /__e2e/lists') {
      if (!known) return bad('a list needs a known Page or Instagram account and one of its lists');
      const { date } = LISTS[data.list];
      if (!Array.isArray(data.items) || !data.items.every(item => item?.id && Number.isFinite(moment(item[date])))) return bad(`every item needs an id and ${date}`);
      if (new Set(data.items.map(item => item.id)).size !== data.items.length) return bad('an id stands twice');
      lists.set(key, { items: [...data.items].sort((a, b) => moment(b[date]) - moment(a[date])), sizes: data.sizes || [] });
      return send(response, 200, { items: data.items.length });
    }
    if (route === 'POST /__e2e/failing') {
      if (!known && !(CALLS.includes(data.list) && pages.has(String(data.id)))) return bad('a failure needs a known Page or Instagram account and one of its lists or calls');
      if (data.answer !== null && !FAILURES.includes(data.answer)) return bad(`answer is one of ${FAILURES.join(', ')} or null`);
      if (data.answer) failing.set(key, data.answer);
      else failing.delete(key);
      return send(response, 200, { answer: data.answer });
    }
    if (route === 'GET /__e2e/requests') return send(response, 200, { requests, methods });
    if (route === 'DELETE /__e2e/log') {
      requests = [];
      methods = {};
      comments.forget();
      return send(response, 200, {});
    }
    return Promise.resolve(comments.control(route, data, url.searchParams))
      .then(given => (given ? send(response, ...given) : send(response, 404, { error: 'not_found' })));
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const url = new URL(request.url, 'http://stand-in');
      const raw = Buffer.concat(chunks).toString('utf8');
      const failed = error => {
        say(`a request failed: ${error.name}`);
        if (!response.headersSent) send(response, 500, { error: { message: 'An unknown error occurred.', type: 'OAuthException', code: 1 } });
      };
      try {
        if (url.pathname.startsWith('/__e2e/')) control(request, url, raw, response)?.catch(failed);
        else if (url.pathname.startsWith('/images/')) picture(url.pathname, response);
        else graph(request, url, raw, response);
      } catch (error) {
        failed(error);
      }
    });
  });

  return { server };
}

// What a Page's token may do; without `scopes`, what Chatwoot's login gives.
const grantOf = (page, { scopes = LOGIN_PERMISSIONS, targets = {}, is_valid: isValid = true, data_access_expires_at: dataAccess = 0 } = {}) =>
  ({ page, scopes, targets, is_valid: isValid, data_access_expires_at: dataAccess });
const isGrant = ({ scopes, targets }) =>
  (scopes === undefined || Array.isArray(scopes)) && (targets === undefined || Object.values(targets).every(Array.isArray));
// Whom a permission holds for when a test does not say. One that names nobody
// (undefined, which JSON leaves out) holds for everything.
const ownTarget = (scope, page) => {
  if (scope.startsWith('pages_')) return [page.id];
  return scope.startsWith('instagram_') && page.instagram_id ? [page.instagram_id] : undefined;
};

// A cursor holds how many answers came before it and the last item given, so
// that a list a test adds to on top goes on from the same item. The rest makes
// it as long as Meta's own of a Page's posts, 687 characters on 23 December 2026.
const CURSOR_BYTES = 515;
const cursor = (answers, lastId) => {
  const place = JSON.stringify([answers, lastId ?? null]);
  return Buffer.from(place.padEnd(CURSOR_BYTES)).toString('base64url');
};

// Where an answer starts: { answers, start }; null for a cursor that names no item.
function position(after, items) {
  if (after === undefined) return { answers: 0, start: 0 };
  const given = parse(Buffer.from(after, 'base64url').toString('utf8'));
  if (!Array.isArray(given) || !Number.isInteger(given[0])) return null;
  const [answers, lastId] = given;
  const last = items.findIndex(item => item.id === lastId);
  if (lastId !== null && last === -1) return null;
  return { answers, start: last + 1 };
}

// The fields a call asks for, without what it asks of each: `from{id,name}` is `from`.
function askedFields(query, known) {
  let names = query.fields || 'id';
  while (/\([^{}()]*\)|\{[^{}()]*\}/.test(names)) names = names.replace(/(?:\.\w+)?\([^{}()]*\)|\{[^{}()]*\}/g, '');
  const fields = names.split(',').map(field => field.trim());
  if (fields.some(field => OF_OTHER_PEOPLE.test(field))) return { error: ERRORS.other_people };
  const stranger = fields.find(field => !known.includes(field));
  return stranger === undefined ? { fields } : { error: invalid(`Tried accessing nonexisting field (${stranger})`) };
}

const pick = (item, names) => Object.fromEntries(names.filter(name => item[name] !== undefined).map(name => [name, item[name]]));

function picture(path, response) {
  const [, name] = path.match(/^\/images\/([\w-]+)\.svg$/) || [];
  if (!name || name.startsWith('gone')) return send(response, 404, { error: 'not_found' });
  const hue = createHash('sha256').update(name).digest().readUInt16BE(0) % 360;
  response.writeHead(200, { 'Content-Type': 'image/svg+xml' });
  return response.end(`<svg xmlns="http://www.w3.org/2000/svg" width="320" height="320"><rect width="320" height="320" fill="hsl(${hue} 55% 70%)"/><circle cx="160" cy="160" r="80" fill="hsl(${hue} 60% 45%)"/></svg>`);
}

function parse(text) {
  try {
    return JSON.parse(text);
  } catch (error) {
    return null;
  }
}

function send(response, status, body) {
  response.writeHead(status, { 'Content-Type': 'application/json' });
  response.end(JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8093);
  createStandIn().server.listen(port, () => console.log(`stand-in meta: listening on ${port}`));
}
