// A stand-in for Meta's Graph API, for the end-to-end tests of the gallery of
// published posts (docs/posts-and-reels.md). It plays the three lists the
// helpdesk reads, as Meta's reference pages describe them, so that the gallery
// runs without Meta:
//
//   GET /v25.0/{page}/published_posts        a Page's published posts
//   GET /v25.0/{page}/video_reels            a Page's Reels
//   GET /v25.0/{instagram account}/media     the Instagram account's posts and Reels
//
// An answer holds the fields that were asked for and `id`, newest first, at
// most `limit` items, and paging: { cursors, next }. As Meta says, an answer
// may hold fewer items than asked, or none, while there are more: only a
// missing `next` ends the list. `next` is a whole address with the access
// token in it, as Meta's is.
//
// Nothing else is played: every other path, and every method but GET, is
// refused as Meta refuses it and recorded, so a test can say that the
// helpdesk only ever read these lists.
//
// Stricter than Meta on purpose: the access token is taken only from the
// Authorization header. Meta also takes it from the address, where logs keep
// it; here such a call is refused and recorded as `token_in_url`, and so is
// one that follows `next`. The stack has no Meta app secret, so an
// appsecret_proof is neither expected nor checked.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET  /__e2e/status    { pages: [id] }: the Pages it was told of
//   POST /__e2e/pages     { id, token, instagram_id? }: a Page, its access token and
//                         the Instagram account linked to it, read with the same token
//   POST /__e2e/lists     { id, list, items, sizes? }: the whole of a list ('published_posts',
//                         'video_reels' or 'media') in Meta's own shape. `sizes` is how many
//                         items the first answers hold, e.g. [2, 0]: two, none, then as asked
//   POST /__e2e/failing   { id, list, answer }: the list is answered from now on with an error:
//                         'token' (190), 'permission' (100), 'rate_limit' (80001) or
//                         'outage' (HTTP 500); null answers it again
//   GET  /__e2e/requests  { requests: [{ at, method, path, query, outcome, code? }], methods }:
//                         the latest calls, never a token, and how many calls of each
//                         method there were since the start
//
// GET /images/<name>.svg is a small picture for the previews, one colour per
// name; a name that starts with "gone" is answered 404, as an expired address.
// Pictures are asked for by the browser and are not recorded.
//
// It never logs a token. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const VERSION = 'v25.0';
const LIMIT_MAX = 100; // "limit above 100 returns an error" (published_posts)
const LIMIT_DEFAULT = 25;
const KEPT_REQUESTS = 2000;

// The lists, whose id each is asked by, the field that dates an item and the
// fields of the reference pages the stand-in knows.
const LISTS = {
  published_posts: {
    owner: 'page',
    date: 'created_time',
    fields: ['id', 'message', 'created_time', 'permalink_url', 'full_picture', 'status_type', 'is_published', 'updated_time'],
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
// Fields that hold what other people wrote. They need pages_read_user_content,
// which the helpdesk's tokens do not have, and Meta then refuses the whole call.
const OF_OTHER_PEOPLE = /^(comments|likes|reactions)\b/;

const ERRORS = {
  token: { status: 400, code: 190, subcode: 460, message: 'Error validating access token: The session has been invalidated.' },
  // Meta's own answer for a Page the token may not read (23 December 2026): the code of any invalid parameter, and no subcode.
  permission: { status: 400, code: 100, message: "(#100) Object does not exist, cannot be loaded due to missing permission or reviewable feature, or does not support this operation. This endpoint requires the 'pages_read_engagement' permission or the 'Page Public Content Access' feature or the 'Page Public Metadata Access' feature." },
  other_people: { status: 403, code: 10, message: "(#10) This endpoint requires the 'pages_read_user_content' permission." },
  rate_limit: { status: 400, code: 80001, message: '(#80001) There have been too many calls to this Page account. Wait a bit and try again.' },
  outage: { status: 500, code: 1, message: 'An unknown error occurred.' },
  unknown_object: { status: 400, code: 100, subcode: 33, type: 'GraphMethodException', message: 'Unsupported get request. The object does not exist, cannot be loaded due to missing permissions, or does not support this operation.' },
};
const invalid = message => ({ status: 400, code: 100, message: `(#100) ${message}` });
const FAILURES = ['token', 'permission', 'rate_limit', 'outage'];
const ID = /^[0-9]{1,32}$/;

const same = (given, wanted) => {
  const a = Buffer.from(String(given || ''));
  const b = Buffer.from(String(wanted || ''));
  return a.length === b.length && timingSafeEqual(a, b);
};
// Meta gives a time as ISO 8601 or, for some videos, as unix seconds.
const moment = value => (typeof value === 'number' ? value * 1000 : Date.parse(value));

export function createStandIn({ quiet = false } = {}) {
  const pages = new Map(); // page id -> { id, token, instagram_id }
  const lists = new Map(); // "<id>/<list>" -> { items, sizes }
  const failing = new Map(); // "<id>/<list>" -> one of FAILURES
  const requests = [];
  const methods = {};
  const say = (...args) => quiet || console.log('stand-in meta:', ...args);

  // --- the Graph API ---------------------------------------------------------

  function graph(request, url, response) {
    const query = Object.fromEntries(url.searchParams);
    const tokenInUrl = 'access_token' in query;
    delete query.access_token;
    delete query.appsecret_proof;
    methods[request.method] = (methods[request.method] || 0) + 1;
    const record = (outcome, extra = {}) => {
      requests.push({ at: new Date().toISOString(), method: request.method, path: url.pathname, query, outcome, ...extra });
      if (requests.length > KEPT_REQUESTS) requests.shift();
    };
    const refuse = (error, outcome = 'refused') => {
      record(outcome, { code: error.code });
      return send(response, error.status, {
        error: { message: error.message, type: error.type || 'OAuthException', code: error.code, ...(error.subcode && { error_subcode: error.subcode }), fbtrace_id: randomBytes(8).toString('base64url') },
      });
    };

    const [, version, id, name] = url.pathname.match(/^\/([^/]+)\/([^/]+)\/([^/]+)$/) || [];
    const list = version === VERSION && Object.hasOwn(LISTS, name) ? LISTS[name] : null;
    if (!list) return refuse(ERRORS.unknown_object, 'unknown');
    if (request.method !== 'GET') return refuse(invalid(`Unsupported ${request.method.toLowerCase()} request.`));
    if (tokenInUrl) return refuse(ERRORS.token, 'token_in_url');
    const page = [...pages.values()].find(one => (list.owner === 'page' ? one.id : one.instagram_id) === id);
    const [, token] = String(request.headers.authorization || '').match(/^Bearer (.+)$/) || [];
    if (!token || ![...pages.values()].some(one => same(token, one.token))) return refuse(ERRORS.token);
    // A Page's token reads that Page and its Instagram account, nothing else.
    if (!page || !same(token, page.token)) return refuse(ERRORS.unknown_object);
    const failure = failing.get(`${id}/${name}`);
    if (failure) return refuse(ERRORS[failure]);

    const fields = (query.fields || 'id').split(',').map(field => field.trim());
    if (fields.some(field => OF_OTHER_PEOPLE.test(field))) return refuse(ERRORS.other_people);
    const stranger = fields.find(field => !list.fields.includes(field));
    if (stranger !== undefined) return refuse(invalid(`Tried accessing nonexisting field (${stranger})`));
    const limit = query.limit === undefined ? LIMIT_DEFAULT : Number(query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > LIMIT_MAX) return refuse(invalid(`Param limit must be a number between 1 and ${LIMIT_MAX}`));

    const { items, sizes } = lists.get(`${id}/${name}`) || { items: [], sizes: [] };
    const from = position(query.after, items);
    if (!from) return refuse(invalid('The After Cursor specified is invalid.'));
    const taken = items.slice(from.start, from.start + Math.min(limit, sizes[from.answers] ?? limit));
    const end = from.start + taken.length;
    const after = cursor(from.answers + 1, items[end - 1]?.id);
    const paging = { cursors: { before: cursor(from.answers, taken[0]?.id), after } };
    if (end < items.length) {
      const next = new URL(url.pathname, `http://${request.headers.host}`);
      next.search = new URLSearchParams({ access_token: token, ...query, limit: String(limit), after }).toString();
      paging.next = next.toString();
    }
    record('answered');
    return send(response, 200, { data: taken.map(item => pick(item, ['id', ...fields])), paging });
  }

  // --- the control API -------------------------------------------------------

  function control(request, url, raw, response) {
    const data = parse(raw) || {};
    const route = `${request.method} ${url.pathname}`;
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'GET /__e2e/status') return send(response, 200, { pages: [...pages.keys()] });
    if (route === 'POST /__e2e/pages') {
      if (!ID.test(String(data.id)) || !data.token) return bad('a Page needs an id of digits and a token');
      if (data.instagram_id && !ID.test(String(data.instagram_id))) return bad('an Instagram account has an id of digits');
      pages.set(String(data.id), { id: String(data.id), token: String(data.token), instagram_id: data.instagram_id ? String(data.instagram_id) : null });
      return send(response, 201, { id: String(data.id) });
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
      if (!known) return bad('a failure needs a known Page or Instagram account and one of its lists');
      if (data.answer !== null && !FAILURES.includes(data.answer)) return bad(`answer is one of ${FAILURES.join(', ')} or null`);
      if (data.answer) failing.set(key, data.answer);
      else failing.delete(key);
      return send(response, 200, { answer: data.answer });
    }
    if (route === 'GET /__e2e/requests') return send(response, 200, { requests, methods });
    return send(response, 404, { error: 'not_found' });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const url = new URL(request.url, 'http://stand-in');
      try {
        if (url.pathname.startsWith('/__e2e/')) control(request, url, Buffer.concat(chunks).toString('utf8'), response);
        else if (url.pathname.startsWith('/images/')) picture(url.pathname, response);
        else graph(request, url, response);
      } catch (error) {
        say(`a request failed: ${error.name}`);
        if (!response.headersSent) send(response, 500, { error: { message: 'An unknown error occurred.', type: 'OAuthException', code: 1 } });
      }
    });
  });

  return { server };
}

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
