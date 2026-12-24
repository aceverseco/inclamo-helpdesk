// A stand-in for Meta's Graph API, for the end-to-end tests of the gallery of
// published posts (docs/posts-and-reels.md) and of the comments under them
// (docs/meta-comments.md). It plays what the helpdesk asks, as Meta's
// reference pages describe it and, for comments, as Meta itself answered on
// 24 December 2026, so that both run without Meta:
//
//   GET  /v25.0/{page}/published_posts       a Page's published posts
//   GET  /v25.0/{page}/video_reels           a Page's Reels
//   GET  /v25.0/{instagram account}/media    the Instagram account's posts and Reels
//   GET  /v25.0/debug_token                  what a Page's token may do (input_token)
//   GET  /v25.0/{page}/subscribed_apps       what the Page sends to which app
//   POST /v25.0/{page}/subscribed_apps       the same for our app (subscribed_fields)
//   GET  /v25.0/oauth/access_token           a login's token exchanged for a lasting one
//   GET  /v25.0/me/accounts                  the Pages of that login, one in an answer
//   GET  /v25.0/{post, media or comment}     one of them by its id
//   GET  /v25.0/{post or media}/comments     the comments under one
//   GET  /v25.0/{instagram comment}/replies  the replies under one
//   POST /v25.0/{facebook comment}/comments  a public reply (message), and
//   POST /v25.0/{instagram comment}/replies  the same on Instagram
//   POST /v25.0/{comment}                    hides or shows it (is_hidden, on Instagram hide)
//   DELETE /v25.0/{comment}                  deletes it with its replies
//
// Comments also stand in the lists of posts and media, as a field with options
// and fields of its own: comments.limit(25){id,from{id,name}}. A post without
// comments has no such field. Something deleted answers 100 with subcode 33.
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
//     gives for the token of the browser expire within hours;
//   - without a filter Facebook gives first-level comments alone, and without an
//     order the oldest first, so that whoever forgets to ask misses comments.
//     Not seen at Meta either: that a post of a Page without comments has no such
//     field, that on Facebook too a deleted comment takes its replies along, and
//     the order of the replies on Instagram.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET    /__e2e/status    { pages: [id] }: the Pages it was told of
//   POST   /__e2e/pages     { id, token, instagram_id?, name?, username? }: a Page anew, its access
//                           token and the Instagram account linked to it, read with the same
//                           token. The token holds the permissions of Chatwoot's login, and the
//                           Page sends our app the fields Chatwoot subscribes to. `name` and
//                           `username` are what the two write their own comments under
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
//                           subscriptions and what is written), 'rate_limit' (80001) or 'outage'
//                           (HTTP 500); null answers it again. For a Page or an Instagram account
//                           also 'comments' (any reading of them), 'reply', 'hide' and 'delete',
//                           which can besides be 'refused' (100) or 'lost': carried out, and the
//                           connection ends without an answer
//   POST   /__e2e/comments  { on, text?, by?, under?, written_at?, attachment?, names? }: a comment
//                           written at Meta under the publication `on`: `by` a person { id, name },
//                           by 'store' from another application, or by someone Meta does not name;
//                           `under` a comment; `names` the people its text addresses. Answers { id }
//   GET    /__e2e/comments?on=  { comments: [{ id, under, by, text, hidden }] }: what stands there now
//   POST   /__e2e/comments/change { id, text?, hidden? } and
//   POST   /__e2e/comments/remove { id }: the same comment edited, hidden or deleted at Meta
//   POST   /__e2e/deliveries { id, verb?, sent_at?, source?, signed? }: tells the helpdesk of that
//                           comment as Meta's webhooks do, and answers { status }, the helpdesk's
//                           own. `verb` is Meta's word on Facebook ('add'); `source` another Page
//                           or account than the comment's; `signed` 'right', 'wrong', 'empty' (with
//                           an empty secret) or 'not'
//   GET    /__e2e/requests  { requests: [{ at, method, path, query, form?, access?, outcome, code? }],
//                           methods }: the latest calls and how many calls of each method there
//                           were. Never a token: `access` is a short digest of the one the call was
//                           made with or about, by which a test knows it
//   DELETE /__e2e/log       forgets those calls
//
// GET /images/<name>.svg is a small picture for the previews, one colour per
// name; a name that starts with "gone" is answered 404, as an expired address.
// Pictures are asked for by the browser and are not recorded.
//
// It never logs a token. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { withWhatsapp } from './whatsapp.mjs';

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
// The calls about a Page that a test can make fail, beside its lists, and those
// about the comments of a Page or an Instagram account.
const CALLS = ['debug_token', 'subscribed_apps', 'subscribe'];
const COMMENT_CALLS = ['comments', 'reply', 'hide', 'delete'];

// The fields of an object by their names; one that is an object or a list of
// its own has the fields of that.
const plain = (...names) => Object.fromEntries(names.map(name => [name, null]));
const ACCOUNT = { ...plain('id', 'name', 'access_token'), instagram_business_account: plain('id') };
const PERSON = plain('id', 'name');
const COMMENT = {
  facebook: {
    ...plain('id', 'message', 'created_time', 'is_hidden', 'permalink_url', 'message_tags'),
    from: PERSON, parent: { ...plain('id', 'message', 'created_time'), from: PERSON }, attachment: plain('type'),
  },
  instagram: { ...plain('id', 'text', 'username', 'timestamp', 'hidden', 'parent_id'), from: plain('id', 'username'), media: plain('id') },
};
COMMENT.instagram.replies = COMMENT.instagram;

// The lists, whose id each is asked by, the field that dates an item and the
// fields of the reference pages the stand-in knows.
const LISTS = {
  published_posts: {
    owner: 'page',
    date: 'created_time',
    fields: { ...plain('id', 'message', 'created_time', 'permalink_url', 'full_picture', 'status_type', 'is_published', 'updated_time'), comments: COMMENT.facebook },
  },
  video_reels: {
    owner: 'page',
    date: 'created_time',
    fields: plain('id', 'post_id', 'title', 'description', 'picture', 'created_time', 'updated_time', 'permalink_url', 'published', 'length'),
  },
  media: {
    owner: 'instagram',
    date: 'timestamp',
    fields: { ...plain('id', 'caption', 'media_type', 'media_product_type', 'media_url', 'thumbnail_url', 'permalink', 'shortcode', 'timestamp', 'username'), comments: COMMENT.instagram },
  },
};
// Fields that hold what other people wrote. They need a permission Chatwoot's
// login does not ask for, and without it Meta refuses the whole call.
const OF_OTHER_PEOPLE = ['comments', 'likes', 'reactions'];
const READS = { facebook: 'pages_read_user_content', instagram: 'instagram_manage_comments' };
const WRITES = { facebook: 'pages_manage_engagement', instagram: 'instagram_manage_comments' };
const HIDES = { facebook: 'is_hidden', instagram: 'hide' }; // the parameter that does
const LONGEST = { facebook: 8000, instagram: 2200 }; // characters of a comment

const ERRORS = {
  token: { status: 400, code: 190, subcode: 460, message: 'Error validating access token: The session has been invalidated.' },
  // Meta's own answer for a Page the token may not read (23 December 2026): the code of any invalid parameter, and no subcode.
  permission: { status: 400, code: 100, message: "(#100) Object does not exist, cannot be loaded due to missing permission or reviewable feature, or does not support this operation. This endpoint requires the 'pages_read_engagement' permission or the 'Page Public Content Access' feature or the 'Page Public Metadata Access' feature." },
  refused: { status: 400, code: 100, message: '(#100) This action cannot be performed on this comment.' },
  rate_limit: { status: 400, code: 80001, message: '(#80001) There have been too many calls to this Page account. Wait a bit and try again.' },
  outage: { status: 500, code: 1, message: 'An unknown error occurred.' },
  // A wrong secret of the app looks like a dead token: the same code, but of the call itself.
  app_token: { status: 401, code: 190, message: 'Invalid OAuth access token signature.' },
  client_secret: { status: 400, code: 1, message: 'Error validating client secret.' },
  unknown_object: { status: 400, code: 100, subcode: 33, type: 'GraphMethodException', message: 'Unsupported get request. The object does not exist, cannot be loaded due to missing permissions, or does not support this operation.' },
};
const invalid = message => ({ status: 400, code: 100, message: `(#100) ${message}` });
const TOO_MANY = invalid(`Param limit must be a number between 1 and ${LIMIT_MAX}`);
const isLimit = value => Number.isInteger(Number(value)) && Number(value) >= 1 && Number(value) <= LIMIT_MAX;
const lacking = (permission, field) => ({ status: 403, code: 200, message: `(#200) To subscribe to the ${field} field, one of these permissions is needed: ${permission}` });
const unreadable = network => ({ status: 403, code: 10, message: `(#10) This endpoint requires the '${READS[network]}' permission.` });
const unwritable = network => ({ status: 403, code: 200, message: `(#200) If posting to a page, requires the ${WRITES[network]} permission` });
const FAILURES = ['token', 'permission', 'rate_limit', 'outage'];
const WRITE_FAILURES = [...FAILURES, 'refused', 'lost'];
const ID = /^[0-9]{1,32}$/;
const OBJECT_ID = /^[0-9_]{1,65}$/;
// Never kept: a token, the app's secret or the proof of it.
const SECRETS = ['access_token', 'appsecret_proof', 'input_token', 'fb_exchange_token', 'client_secret'];

// By which a test knows a token in the record of the calls.
export const digest = token => createHash('sha256').update(String(token)).digest('hex').slice(0, 12);
// Meta gives a time as ISO 8601 or, for some videos, as unix seconds.
const moment = value => (typeof value === 'number' ? value * 1000 : Date.parse(value));
// Meta dates a comment by the second.
const metaTime = time => `${new Date(time).toISOString().slice(0, 19)}+0000`;
const HELPDESK = (process.env.HELPDESK_URL || 'http://rails:3000').replace(/\/$/, '');

export function createStandIn({ quiet = false, app = { id: process.env.FB_APP_ID, secret: process.env.FB_APP_SECRET }, helpdesk = HELPDESK } = {}) {
  const pages = new Map(); // page id -> { id, instagram_id, name, username, fields }
  const tokens = new Map(); // a Page's token -> { page, scopes, targets, is_valid, data_access_expires_at }
  const logins = new Map(); // a person's token -> { lasting, tokens }: what it is exchanged for, and the Page tokens
  const lists = new Map(); // "<id>/<list>" -> { items, sizes }
  const failing = new Map(); // "<id>/<list or call>" -> one of WRITE_FAILURES
  // Oldest first: comment id -> { id, network, owner, publication, under, by, text, written, hidden, attachment, names, gone }
  const comments = new Map();
  let sequence = 0;
  let requests = [];
  let methods = {};
  const say = (...args) => quiet || console.log('stand-in meta:', ...args);

  // --- the Graph API ---------------------------------------------------------

  function graph(request, url, raw, response) {
    const given = Object.fromEntries(url.searchParams);
    const isForm = String(request.headers['content-type']).startsWith('application/x-www-form-urlencoded');
    const form = Object.fromEntries(new URLSearchParams(isForm ? raw : ''));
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
    // Carried out, and nobody hears of it.
    const lose = () => {
      record('lost');
      return response.destroy();
    };
    const call = { method: request.method, url, query: given, form, secret, bearer, host: request.headers.host, refuse, answer, lose };

    const [, version, path] = url.pathname.match(/^\/([^/]+)\/(.+)$/) || [];
    const [, id, name] = String(path).match(/^([^/]+)(?:\/([^/]+))?$/) || [];
    const play = PLAYED.get(path) || EDGES.get(name) || (Object.hasOwn(LISTS, name) && list) || (name === undefined && OBJECT_ID.test(id) && object);
    if (version !== VERSION || !play) return refuse(ERRORS.unknown_object, 'unknown');
    if (!(TAKES.get(play) || ['GET']).includes(request.method)) return refuse(invalid(`Unsupported ${request.method.toLowerCase()} request.`));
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

  function list(call, id, name) {
    const known = LISTS[name];
    const { grant, error } = reader(call, id);
    if (error) return call.refuse(error);
    if ((known.owner === 'page' ? grant.page.id : grant.page.instagram_id) !== id) return call.refuse(ERRORS.unknown_object);
    const failure = failing.get(`${id}/${name}`);
    if (failure) return call.refuse(ERRORS[failure]);
    return paged(call, lists.get(`${id}/${name}`) || { items: [], sizes: [] }, known.fields, { grant, owner: id });
  }

  // One answer of a list, as Meta gives lists.
  function paged(call, { items, sizes }, known, whose) {
    const asked = fieldsOf(call.query.fields || 'id');
    const error = wrong(asked, known, whose);
    if (error) return call.refuse(error);
    const page = pageOf(items, call.query, { path: call.url.pathname, sizes, ...call });
    return page.error ? call.refuse(page.error) : call.answer({ data: page.taken.map(item => shown(item, asked, call)), paging: page.paging });
  }

  // What stands in the way of a call that asks for these fields; nothing when it
  // is undefined. Without the permission for what other people wrote, or with a
  // field that does not exist, the whole call is refused.
  function wrong(asked, known, { grant, owner } = {}) {
    if (!asked) return invalid('Syntax error in the fields.');
    for (const { name, options, fields } of asked) {
      const refusal = OF_OTHER_PEOPLE.includes(name) && grant && closed(grant, owner);
      if (refusal) return refusal;
      if (!Object.hasOwn(known, name) || (fields && !known[name])) return invalid(`Tried accessing nonexisting field (${name})`);
      const inside = (options.limit !== undefined && !isLimit(options.limit) && TOO_MANY) || (fields && wrong(fields, known[name]));
      if (inside) return inside;
    }
    return undefined;
  }

  // The same for what other people wrote to a Page or an Instagram account.
  function closed(grant, owner) {
    const network = networkOf(grant.page, owner);
    return allows(grant, READS[network]) ? ERRORS[failing.get(`${owner}/comments`)] : unreadable(network);
  }

  // The items an answer holds and its paging, or { error }.
  function pageOf(items, { limit: wanted = LIMIT_DEFAULT, after: given, ...options }, { path, sizes = [], bearer, host }) {
    if (!isLimit(wanted)) return { error: TOO_MANY };
    const limit = Number(wanted);
    const from = position(given, items);
    if (!from) return { error: invalid('The After Cursor specified is invalid.') };
    const taken = items.slice(from.start, from.start + Math.min(limit, sizes[from.answers] ?? limit));
    const end = from.start + taken.length;
    const after = cursor(from.answers + 1, items[end - 1]?.id);
    const paging = { cursors: { before: cursor(from.answers, taken[0]?.id), after } };
    if (end < items.length) {
      const next = new URL(path, `http://${host}`);
      next.search = new URLSearchParams({ access_token: bearer, ...options, limit: String(limit), after }).toString();
      paging.next = next.toString();
    }
    return { taken, paging };
  }

  // --- comments ---------------------------------------------------------------

  const networkOf = (page, owner) => (page.id === owner ? 'facebook' : 'instagram');
  const pageWith = owner => [...pages.values()].find(page => owner && [page.id, page.instagram_id].includes(owner));
  // Whether a token has the permission for this Page and its Instagram account.
  const allows = ({ page, scopes, targets }, permission) =>
    scopes.includes(permission) && (targets[permission] ?? [page.id]).some(id => [page.id, page.instagram_id].includes(id));

  // The publication `id` as its owner lists it. A Reel is listed by its video's
  // id, and Meta reports its comments by its post's.
  function publicationOf(id) {
    for (const [key, { items }] of lists) {
      const [owner, name] = key.split('/');
      const item = items.find(one => (name === 'video_reels' ? `${owner}_${one.post_id}` : one.id) === id);
      if (item && name !== 'video_reels') return { id, owner, item, known: LISTS[name].fields };
      if (item) return { id, owner, item: { ...pick(item, ['created_time', 'permalink_url']), id, message: item.description, full_picture: item.picture }, known: LISTS.published_posts.fields };
    }
    return null;
  }

  // Those under a publication, or under a comment, oldest first.
  const commentsOf = (publication, under) =>
    [...comments.values()].filter(one => !one.gone && one.publication === publication && (under === undefined || one.under === under)).sort((a, b) => a.written - b.written);

  // A comment in Meta's own shape. Whoever Meta does not name is left out of it.
  function inMetasShape(comment) {
    const { id, network, publication, under, by, text, written, hidden, attachment, names } = comment;
    if (network === 'instagram') {
      return { id, text, username: by?.name, from: by ? { id: by.id, username: by.name } : undefined, timestamp: metaTime(written), hidden, parent_id: under ?? undefined, media: { id: publication } };
    }
    const parent = comments.get(under);
    const tags = names.map(({ id: whom, name }) => ({ id: whom, name, type: 'user', offset: text.indexOf(name), length: name.length }));
    return {
      id, message: text, from: by ?? undefined, created_time: metaTime(written), is_hidden: hidden, attachment: attachment && { type: attachment },
      permalink_url: `https://www.facebook.com/${publication}?comment_id=${id.split('_')[1]}`, message_tags: tags.length ? tags : undefined,
      parent: parent && { id: parent.id, message: parent.text, created_time: metaTime(parent.written), from: parent.by ?? undefined },
    };
  }

  // Those a list of comments holds, newest first or, among the replies of an
  // Instagram comment, oldest first. Instagram gives first-level comments and
  // their replies apart; Facebook does with its default filter.
  function listed(network, publication, under, { filter = 'toplevel', order = 'chronological' } = {}) {
    if (network === 'instagram') return under ? commentsOf(publication, under) : commentsOf(publication, null).reverse();
    const found = commentsOf(publication, filter === 'stream' && !under ? undefined : under);
    return order === 'reverse_chronological' ? found.reverse() : found;
  }

  // An object with the fields that were asked for, and its id. A list inside it
  // has its own options and fields, and is left out when it is empty.
  function shown(item, asked, call) {
    const answer = {};
    for (const { name, options, fields, text } of [{ name: 'id' }, ...asked]) {
      const value = item[name];
      if (name === 'comments' || name === 'replies') {
        const [publication, under] = name === 'replies' ? [comments.get(item.id).publication, item.id] : [item.id, null];
        // Only a Page's post has the Page's id and an underscore in its own.
        const found = listed(publication.includes('_') ? 'facebook' : 'instagram', publication, under, options).map(inMetasShape);
        const page = found.length > 0 && pageOf(found, { ...options, fields: text }, { ...call, path: `/${VERSION}/${item.id}/${name}` });
        if (page) answer[name] = { data: page.taken.map(one => shown(one, fields || [], call)), paging: page.paging };
      } else if (value !== undefined) answer[name] = fields ? shown(value, fields, call) : value;
    }
    return answer;
  }

  // One comment, post or media by its id: read, or a comment hidden or deleted.
  function object(call, id) {
    const { grant, found, error } = target(call, id);
    if (error) return call.refuse(error);
    if (call.method !== 'GET') return found.item ? call.refuse(invalid(`Unsupported ${call.method.toLowerCase()} request.`)) : moderate(call, grant, found);
    const asked = fieldsOf(call.query.fields || 'id');
    const refusal = (!found.item && closed(grant, found.owner)) || wrong(asked, found.known || COMMENT[found.network], { grant, owner: found.owner });
    return refusal ? call.refuse(refusal) : call.answer(shown(found.item || inMetasShape(found), asked, call));
  }

  // The comments under a publication, or a reply to a Facebook comment.
  function commentsEdge(call, id) {
    const { grant, found, error } = target(call, id);
    if (error) return call.refuse(error);
    const network = networkOf(grant.page, found.owner);
    if (call.method === 'POST') return found.item || network === 'instagram' ? call.refuse(ERRORS.refused) : reply(call, grant, found);
    if (!found.item && network === 'instagram') return call.refuse(invalid('Tried accessing nonexisting field (comments)'));
    const under = found.item ? null : found.id;
    return readComments(call, grant, found, listed(network, found.item ? id : found.publication, under, call.query));
  }

  // The replies under an Instagram comment, or one more. A reply takes none.
  function repliesEdge(call, id) {
    const { grant, found, error } = target(call, id);
    if (error) return call.refuse(error);
    if (found.item || found.network !== 'instagram') return call.refuse(invalid('Tried accessing nonexisting field (replies)'));
    if (call.method === 'POST') return found.under ? call.refuse(ERRORS.refused) : reply(call, grant, found);
    return readComments(call, grant, found, listed('instagram', found.publication, id));
  }

  function readComments(call, grant, { owner }, found) {
    const refusal = closed(grant, owner);
    if (refusal) return call.refuse(refusal);
    if (!found.length && !call.query.after) return call.answer({ data: [] });
    return paged(call, { items: found.map(inMetasShape) }, COMMENT[networkOf(grant.page, owner)], { grant, owner });
  }

  // Whom a call about an object was made for, and the object, or the error. A
  // token learns nothing of what belongs to another Page.
  function target({ bearer }, id) {
    const grant = tokens.get(bearer);
    if (!grant?.is_valid) return { error: ERRORS.token };
    const comment = comments.get(id);
    const found = comment ? !comment.gone && comment : publicationOf(id);
    return found && [grant.page.id, grant.page.instagram_id].includes(found.owner) ? { grant, found } : { error: ERRORS.unknown_object };
  }

  // Whatever is written goes through here: the permission, what a test told to
  // fail, and what `carry` does and answers.
  function write(call, grant, { owner }, name, carry) {
    const network = networkOf(grant.page, owner);
    const failure = failing.get(`${owner}/${name}`);
    if (failure === 'permission' || !allows(grant, WRITES[network])) return call.refuse(unwritable(network));
    if (failure && failure !== 'lost') return call.refuse(ERRORS[failure]);
    const answer = carry();
    return failure ? call.lose() : call.answer(answer);
  }

  function reply(call, grant, comment) {
    const text = String(call.form.message ?? call.query.message ?? '');
    if (!text.trim() || text.length > LONGEST[comment.network]) return call.refuse(invalid('Param message must be a text of a permitted length.'));
    return write(call, grant, comment, 'reply', () => ({ id: written({ on: comment.publication, owner: comment.owner, text, by: 'store', under: comment.id }).id }));
  }

  function moderate(call, grant, comment) {
    if (call.method === 'DELETE') return write(call, grant, comment, 'delete', () => remove(comment));
    const wanted = call.form[HIDES[comment.network]] ?? call.query[HIDES[comment.network]];
    if (!['true', 'false'].includes(wanted)) return call.refuse(invalid(`The parameter ${HIDES[comment.network]} is required.`));
    return write(call, grant, comment, 'hide', () => {
      comment.hidden = wanted === 'true';
      return { success: true };
    });
  }

  function remove(comment) {
    for (const one of [comment, ...commentsOf(comment.publication, comment.id)]) one.gone = true;
    return { success: true };
  }

  // A comment that stands at Meta from now on. A comment's id begins with the
  // short id of its post on Facebook, which does not name the Page.
  function written({ on, owner, text = '', by, under = null, written_at: at, attachment, names = [] }) {
    const page = pageWith(owner);
    const network = networkOf(page, owner);
    const number = `${Date.now()}${String((sequence += 1)).padStart(5, '0')}`;
    const own = { id: owner, name: network === 'facebook' ? page.name : page.username };
    const comment = {
      id: network === 'facebook' ? `${on.split('_')[1]}_${number}` : number, network, owner, publication: on, under, by: by === 'store' ? own : by ?? null,
      text, written: at === undefined ? Date.now() : Date.parse(at), hidden: false, attachment, names, gone: false,
    };
    comments.set(comment.id, comment);
    return comment;
  }

  // --- webhooks ---------------------------------------------------------------

  // Tells the helpdesk of a comment, signed as Meta signs: Messenger's address
  // is checked by the older of the two signatures.
  async function deliver(comment, { verb = 'add', sent_at: at, source = comment.owner, signed = 'right' }) {
    const time = Math.floor((at === undefined ? Date.now() : Date.parse(at)) / 1000);
    const body = JSON.stringify({ object: comment.network === 'facebook' ? 'page' : 'instagram', entry: [{ id: source, time, changes: [change(comment, verb, time)] }] });
    const sign = kind => `${kind}=${createHmac(kind, { right: app.secret || '', wrong: 'another secret', empty: '' }[signed]).update(body).digest('hex')}`;
    const response = await fetch(`${helpdesk}${comment.network === 'facebook' ? '/bot' : '/webhooks/instagram'}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...(signed !== 'not' && { 'X-Hub-Signature': sign('sha1'), 'X-Hub-Signature-256': sign('sha256') }) },
      body,
    });
    return { status: response.status };
  }

  // On Facebook the parent of a first-level comment is its post, and a notice of
  // a deletion has no text. Instagram tells of new comments only.
  function change({ id, network, publication, under, by, text }, verb, time) {
    if (network === 'instagram') {
      return { field: 'comments', value: { id, from: by ? { id: by.id, username: by.name } : undefined, media: { id: publication, media_product_type: 'FEED' }, text, parent_id: under ?? undefined } };
    }
    const removed = verb === 'remove' || verb === 'delete';
    return { field: 'feed', value: { item: 'comment', verb, comment_id: id, post_id: publication, parent_id: under ?? publication, from: by ?? undefined, created_time: time, message: removed ? undefined : text } };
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
    return paged(call, { items, sizes: items.map(() => 1) }, ACCOUNT);
  }

  const PLAYED = new Map([['debug_token', debugToken], ['oauth/access_token', exchange], ['me/accounts', accounts]]);
  const EDGES = new Map([['subscribed_apps', subscribedApps], ['comments', commentsEdge], ['replies', repliesEdge]]);
  const TAKES = new Map([[subscribedApps, ['GET', 'POST']], [commentsEdge, ['GET', 'POST']], [repliesEdge, ['GET', 'POST']], [object, ['GET', 'POST', 'DELETE']]]);

  // --- the control API -------------------------------------------------------

  function control(request, url, raw, response) {
    const data = parse(raw) || {};
    const route = `${request.method} ${url.pathname}`;
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'GET /__e2e/status') return send(response, 200, { pages: [...pages.keys()] });
    if (route === 'POST /__e2e/pages') {
      if (!ID.test(String(data.id)) || !data.token) return bad('a Page needs an id of digits and a token');
      if (data.instagram_id && !ID.test(String(data.instagram_id))) return bad('an Instagram account has an id of digits');
      const page = {
        id: String(data.id), instagram_id: data.instagram_id ? String(data.instagram_id) : null,
        name: data.name || `Page ${data.id}`, username: data.username || `page.${data.id}`, fields: [...MESSAGING_FIELDS],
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
      const call = (CALLS.includes(data.list) && pages.has(String(data.id))) || (COMMENT_CALLS.includes(data.list) && pageWith(String(data.id)));
      if (!known && !call) return bad('a failure needs a known Page or Instagram account and one of its lists or calls');
      const answers = COMMENT_CALLS.includes(data.list) && data.list !== 'comments' ? WRITE_FAILURES : FAILURES;
      if (data.answer !== null && !answers.includes(data.answer)) return bad(`answer is one of ${answers.join(', ')} or null`);
      if (data.answer) failing.set(key, data.answer);
      else failing.delete(key);
      return send(response, 200, { answer: data.answer });
    }
    if (route === 'GET /__e2e/comments') {
      const found = commentsOf(url.searchParams.get('on'));
      return send(response, 200, { comments: found.map(({ id, under, by, text, hidden }) => ({ id, under, by: by?.id ?? null, text, hidden })) });
    }
    if (route === 'POST /__e2e/comments') {
      const publication = publicationOf(String(data.on));
      if (!publication) return bad('a comment needs a publication that is listed');
      const under = data.under === undefined ? undefined : comments.get(data.under);
      if (data.under !== undefined && (!under || under.gone || under.publication !== publication.id)) return bad('an answer needs a comment under the same publication');
      if (under?.under && under.network === 'instagram') return bad('on Instagram every reply stands under a first-level comment');
      if (data.by !== undefined && data.by !== 'store' && !(data.by?.id && data.by.name)) return bad('an author has an id and a name');
      if (data.written_at !== undefined && !Number.isFinite(Date.parse(data.written_at))) return bad('written_at is a time');
      return send(response, 201, { id: written({ ...data, on: publication.id, owner: publication.owner }).id });
    }
    const comment = comments.get(data.id);
    if (route === 'POST /__e2e/comments/change' || route === 'POST /__e2e/comments/remove') {
      if (!comment || comment.gone) return bad('there is no such comment');
      if (route.endsWith('remove')) remove(comment);
      else Object.assign(comment, pick(data, ['text', 'hidden']));
      return send(response, 200, { id: comment.id });
    }
    if (route === 'POST /__e2e/deliveries') {
      if (!comment || !['right', 'wrong', 'empty', 'not', undefined].includes(data.signed)) return bad('a delivery needs a comment, and signed is right, wrong, empty or not');
      return deliver(comment, data).then(told => send(response, 200, told));
    }
    if (route === 'GET /__e2e/requests') return send(response, 200, { requests, methods });
    if (route === 'DELETE /__e2e/log') {
      requests = [];
      methods = {};
      return send(response, 200, {});
    }
    return send(response, 404, { error: 'not_found' });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const url = new URL(request.url, 'http://stand-in');
      const raw = Buffer.concat(chunks).toString('utf8');
      const play = () => {
        if (url.pathname.startsWith('/__e2e/')) return control(request, url, raw, response);
        if (url.pathname.startsWith('/images/')) return picture(url.pathname, response);
        return graph(request, url, raw, response);
      };
      Promise.resolve().then(play).catch(error => {
        say(`a request failed: ${error.name}`);
        if (!response.headersSent) send(response, 500, { error: { message: 'An unknown error occurred.', type: 'OAuthException', code: 1 } });
      });
    });
  });

  // WhatsApp's calls are played in a file of their own.
  return { server: withWhatsapp(server, { digest, send }) };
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

// The fields of a call, 'id,comments.limit(25){id,from{id}}', as [{ name,
// options, fields, text }]: `fields` those inside, null when none were named,
// and `text` the same as it was written. Null for what cannot be read.
export function fieldsOf(written) {
  const text = written.replace(/\s/g, '');
  let at = 0;
  const take = pattern => {
    const [found] = text.slice(at).match(pattern) || [];
    at += found?.length ?? 0;
    return found;
  };
  const one = () => {
    const field = { name: take(/^\w+/), options: {}, fields: null, text: '' };
    for (let option = take(/^\.\w+\([^)]*\)/); option; option = take(/^\.\w+\([^)]*\)/)) {
      const [, name, value] = option.match(/^\.(\w+)\((.*)\)$/);
      field.options[name] = value;
    }
    if (take(/^\{/)) {
      const from = at;
      field.fields = several();
      field.text = text.slice(from, at);
      if (!field.fields || !take(/^\}/)) return null;
    }
    return field.name ? field : null;
  };
  const several = () => {
    const found = [one()];
    while (take(/^,/)) found.push(one());
    return found.includes(null) ? null : found;
  };
  const fields = several();
  return at === text.length ? fields : null;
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
