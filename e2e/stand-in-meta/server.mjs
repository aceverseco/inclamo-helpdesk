// A stand-in for Meta, for the end-to-end tests of the comments under Facebook
// and Instagram posts (docs/social-comments.md). It plays Meta's side of every
// Graph API call the Comments section makes, as Meta's reference pages describe
// them, so that the section runs without Meta:
//
//   - every call goes to /{version}/{path} with the Page's token in
//     `access_token` and `appsecret_proof`, HMAC-SHA256 of the token with the
//     app's secret; a call without either is refused;
//   - Facebook: the Page's subscribed_apps and published_posts, a post, the
//     comments under a post or a comment, a comment, the public reply, hide and
//     show again, like and unlike, delete;
//   - Instagram, with the token of the linked Page: the account's name and
//     media, a media, its comments with their replies, a comment, the replies
//     under it, the public reply, hide and show again, like and unlike, delete;
//   - the private reply of both, once per comment and within 7 days;
//   - the webhooks: a Page's to the helpdesk's /bot, signed in X-Hub-Signature
//     (SHA-1) as the Messenger library reads it, an Instagram account's to
//     /webhooks/instagram, signed in X-Hub-Signature-256: a comment written,
//     edited, hidden or removed, the Page's own ones too, the echo of a private
//     reply and the person's answer to it.
//
// Where the pages are silent the stand-in takes the conservative choice: the
// codes of a refused private reply, and that Instagram takes no reply to a
// reply and none under a hidden comment.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET    /__e2e/status     { configured }: whether it holds the app's secret
//   POST   /__e2e/pages      { id, name?, access_token, instagram?: { id, username } }: a Page Meta knows,
//                            or changes; its posts stay
//   POST   /__e2e/posts      { account_id, id?, text?, is_published? }: a post of a Page, or a media
//                            of an Instagram account: { id }
//   POST   /__e2e/comments   { post_id, id?, parent_id?, from?: { id, name }, text, created_at?, deliver? }
//                            a comment under it (the account's own without `from`), delivered on the
//                            webhook unless `deliver` is false: { id, status }
//   POST   /__e2e/redeliver  { comment_id, ad?: { id, media_id } }: the same event again; with `ad`,
//                            the second event Instagram sends for a post that runs as an ad
//   POST   /__e2e/edit       { comment_id, text }: its author changed it (told on Facebook only)
//   POST   /__e2e/remove     { comment_id }: its author deleted it (told on Facebook only)
//   POST   /__e2e/answers    { comment_id, text }: the person answered the private reply in their messages
//   POST   /__e2e/actions    { refuse?: { code, message, count } | null, silent?: number }
//                            the next `count` actions are refused with Meta's code and message; the
//                            next `silent` ones are done, and neither answered nor told on the webhook
//   POST   /__e2e/reading    { refuse: { code, message } | null }
//                            whatever is no action, the subscription too, is refused until it is lifted
//   GET    /__e2e/comments?post_id=   the comments as Meta has them now, with the private reply each got
//   GET    /__e2e/requests   the calls received: method, path, outcome (never a token)
//   GET    /__e2e/webhooks   the events sent and the helpdesk's answers
//   DELETE /__e2e/log        forgets the two lists above
//
// It never logs or answers a token or the app's secret. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const CODES = {
  INVALID_PARAMETER: 100, // with subcode 33: no such object, or no permission for it
  INVALID_TOKEN: 190,
  UNKNOWN_PATH: 2500,
  // This stand-in's choice, see above.
  ALREADY_REPLIED: 10900,
  TOO_LATE: 10901,
};
const NO_OBJECT = 33;
const FACEBOOK = 'facebook';
const INSTAGRAM = 'instagram';
// The longest private reply: characters on Messenger, bytes on Instagram.
const PRIVATE_LIMIT = 2000;
const PRIVATE_BYTES = 1000;
const PRIVATE_WINDOW_MS = 7 * 24 * 3600 * 1000;
const PAGE_LIMIT = 100;
const ID = /^[A-Za-z0-9_-]{1,128}$/;

export const proofOf = (token, secret) => createHmac('sha256', secret).update(token).digest('hex');
export const signatureOf = (body, secret, hash = 'sha256') => `${hash}=${createHmac(hash, secret).update(body).digest('hex')}`;

const same = (given, wanted) => {
  const a = Buffer.from(String(given || ''));
  const b = Buffer.from(String(wanted || ''));
  return a.length === b.length && timingSafeEqual(a, b);
};

// A refusal as Meta writes it.
class Refused extends Error {
  constructor(code, message, { subcode, status = 400 } = {}) {
    super(message);
    Object.assign(this, { code, subcode, status });
  }
}
const noObject = () => new Refused(CODES.INVALID_PARAMETER, 'Unsupported request. The object does not exist or cannot be loaded due to missing permissions.', { subcode: NO_OBJECT });

export function createStandIn({ appId, appSecret, helpdeskUrl, fetchImpl = fetch, quiet = false, now = () => Date.now() } = {}) {
  let sequence = BigInt(now()) * 1000n;
  const nextId = () => String((sequence += 1n));
  const state = {
    pages: new Map(), // id -> { id, name, token, instagram: { id, username } | null, fields: [] }
    posts: new Map(), // id -> { id, platform, account_id, page, text, is_published, created_at }
    comments: new Map(), // id -> { id, post, parent_id, from, own, text, created_at, hidden, liked, private_reply }
    refuse: null,
    silent: 0,
    untold: false,
    unreadable: null,
    requests: [],
    webhooks: [],
  };
  const say = (...args) => quiet || console.log('stand-in meta:', ...args);
  const keep = (list, entry, limit = 2000) => {
    list.push({ at: new Date(now()).toISOString(), ...entry });
    if (list.length > limit) list.shift();
  };
  const seconds = ms => Math.floor(ms / 1000);
  const graphTime = ms => new Date(ms).toISOString().replace(/\.\d{3}Z$/, '+0000');

  // --- the webhooks ----------------------------------------------------------

  async function notify(platform, entry, about) {
    const body = JSON.stringify({ object: platform === FACEBOOK ? 'page' : 'instagram', entry: [{ time: now(), ...entry }] });
    let status = null;
    try {
      const response = await fetchImpl(`${helpdeskUrl}${platform === FACEBOOK ? '/bot' : '/webhooks/instagram'}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Hub-Signature': signatureOf(body, appSecret, 'sha1'), 'X-Hub-Signature-256': signatureOf(body, appSecret) },
        body,
      });
      status = response.status;
      await response.text();
    } catch (error) {
      say(`an event was not delivered: ${error.name}`);
    }
    keep(state.webhooks, { platform, ...about, status });
    return status;
  }

  // A comment's event. Instagram has one, for a comment just written.
  function tell(comment, verb, ad = null) {
    const { post } = comment;
    const about = { comment_id: comment.id, verb };
    if (post.platform === INSTAGRAM) {
      if (verb !== 'add') return null;
      const media = ad ? { id: ad.media_id, ad_id: ad.id, original_media_id: post.id, media_product_type: 'AD' } : { id: post.id, media_product_type: 'FEED' };
      const value = { id: comment.id, text: comment.text, from: { id: comment.from.id, username: comment.from.name }, media };
      if (comment.parent_id) value.parent_id = comment.parent_id;
      return notify(INSTAGRAM, { id: post.account_id, changes: [{ field: 'comments', value }] }, about);
    }
    const value = {
      item: 'comment',
      verb,
      comment_id: comment.id,
      post_id: post.id,
      parent_id: comment.parent_id || post.id,
      from: comment.from,
      created_time: seconds(verb === 'add' ? comment.created_at : now()),
      post: { id: post.id, status_type: 'added_photos', is_published: post.is_published, permalink_url: permalink(post) },
    };
    if (verb !== 'remove') value.message = comment.text;
    return notify(FACEBOOK, { id: post.account_id, changes: [{ field: 'feed', value }] }, about);
  }

  // A direct message between a person and the account: the account's own as an echo.
  function tellMessage(comment, message, { echo }) {
    const { post } = comment;
    const [sender, recipient] = echo ? [post.account_id, comment.from.id] : [comment.from.id, post.account_id];
    const content = { mid: message.id, text: message.text, ...(echo ? { is_echo: true, app_id: appId } : {}) };
    const messaging = [{ sender: { id: sender }, recipient: { id: recipient }, timestamp: now(), message: content }];
    return notify(post.platform, { id: post.account_id, messaging }, { message_id: message.id, echo });
  }

  // An event of what a call did comes after the call's answer.
  function later(tellIt) {
    if (!state.untold) setTimeout(tellIt, 50);
  }

  // --- what Meta holds -------------------------------------------------------

  const permalink = post => `https://social.example.test/${post.platform}/${post.id}`;
  const under = post => [...state.comments.values()].filter(one => one.post === post);
  const repliesOf = comment => [...state.comments.values()].filter(one => one.parent_id === comment.id);
  const newestFirst = list => [...list].sort((a, b) => b.created_at - a.created_at);
  const authorOf = post => (post.platform === FACEBOOK ? { id: post.page.id, name: post.page.name } : { id: post.page.instagram.id, name: post.page.instagram.username });

  function write(post, { id, parentId = null, from, text, createdAt = now() }) {
    const comment = {
      id: id || (post.platform === FACEBOOK ? `${post.id.split('_').at(-1)}_${nextId()}` : nextId()),
      post,
      parent_id: parentId,
      from: from || authorOf(post),
      own: !from,
      text,
      created_at: createdAt,
      hidden: false,
      liked: false,
      private_reply: null,
    };
    state.comments.set(comment.id, comment);
    return comment;
  }

  function erase(comment) {
    repliesOf(comment).forEach(erase);
    state.comments.delete(comment.id);
  }

  function asPost(post) {
    const created = graphTime(post.created_at);
    if (post.platform === FACEBOOK) {
      return { id: post.id, message: post.text, created_time: created, updated_time: created, permalink_url: permalink(post), status_type: 'added_photos', is_published: post.is_published };
    }
    return { id: post.id, caption: post.text, media_type: 'IMAGE', media_product_type: 'FEED', permalink: permalink(post), timestamp: created, comments_count: under(post).length };
  }

  function asComment(comment) {
    const created = graphTime(comment.created_at);
    if (comment.post.platform === FACEBOOK) {
      const parent = comment.parent_id ? { parent: { id: comment.parent_id } } : {};
      return { id: comment.id, message: comment.text, created_time: created, from: comment.from, is_hidden: comment.hidden, user_likes: comment.liked, ...parent };
    }
    const from = { id: comment.from.id, username: comment.from.name };
    const parent = comment.parent_id ? { parent_id: comment.parent_id } : {};
    return { id: comment.id, text: comment.text, timestamp: created, username: from.username, from, hidden: comment.hidden, ...parent };
  }

  function withReplies(comment) {
    const replies = repliesOf(comment);
    return { ...asComment(comment), ...(replies.length ? { replies: { data: replies.map(asComment) } } : {}) };
  }

  // A page of a list: `after` is the cursor, `next` is left out on the last one.
  function pageOf(list, query) {
    const limit = Math.min(Number(query.limit) || 25, PAGE_LIMIT);
    const start = Number(query.after || 0) || 0;
    const data = list.slice(start, start + limit);
    if (!data.length) return { data };
    const paging = { cursors: { before: String(start), after: String(start + data.length) } };
    if (start + limit < list.length) paging.next = 'https://social.example.test/next';
    return { data, paging };
  }

  // --- the Graph API ---------------------------------------------------------

  // [method, pattern, handler, whether it is an action a test may have refused or left unanswered]
  const ROUTES = [
    ['GET', /^([^/]+)$/, readObject, false],
    ['GET', /^([^/]+)\/subscribed_apps$/, subscription, false],
    ['POST', /^([^/]+)\/subscribed_apps$/, subscribe, false],
    ['GET', /^([^/]+)\/(published_posts|media)$/, postList, false],
    ['GET', /^([^/]+)\/comments$/, commentList, false],
    ['GET', /^([^/]+)\/replies$/, replyList, false],
    ['POST', /^([^/]+)\/(comments|replies)$/, reply, true],
    ['POST', /^([^/]+)\/messages$/, privateReply, true],
    ['POST', /^([^/]+)\/likes$/, like, true],
    ['DELETE', /^([^/]+)\/likes$/, like, true],
    ['POST', /^([^/]+)$/, hide, true],
    ['DELETE', /^([^/]+)$/, remove, true],
  ];

  function graph(request, url, raw, response) {
    const path = url.pathname.match(/^\/v\d+\.\d+\/(.+)$/)?.[1] ?? '';
    const entry = { method: request.method, path };
    try {
      const query = Object.fromEntries(url.searchParams);
      const page = authorized(query);
      const route = ROUTES.find(([method, pattern]) => method === request.method && pattern.test(path));
      if (!route) throw new Refused(CODES.UNKNOWN_PATH, 'Unknown path components.');
      const [, pattern, handler, action] = route;
      if (action && state.refuse) refuseNow();
      if (!action && state.unreadable) throw new Refused(state.unreadable.code, state.unreadable.message);
      const [, id, edge] = path.match(pattern);
      state.untold = action && state.silent > 0;
      const answer = handler({ page, id, edge, query, form: formOf(request, raw), method: request.method });
      if (state.untold) {
        state.silent -= 1;
        keep(state.requests, { ...entry, outcome: 'silent' });
        return response.socket.destroy();
      }
      keep(state.requests, { ...entry, outcome: 'answered' });
      return send(response, 200, answer);
    } catch (error) {
      if (!(error instanceof Refused)) throw error;
      keep(state.requests, { ...entry, outcome: 'refused', code: error.code });
      const subcode = error.subcode ? { error_subcode: error.subcode } : {};
      return send(response, error.status, { error: { message: error.message, type: 'OAuthException', code: error.code, ...subcode, fbtrace_id: `trace${nextId()}` } });
    }
  }

  // The Page whose token the call carries.
  function authorized(query) {
    const page = query.access_token && [...state.pages.values()].find(one => same(one.token, query.access_token));
    if (!page) throw new Refused(CODES.INVALID_TOKEN, 'Invalid OAuth access token.', { status: 401 });
    if (!appSecret || !same(query.appsecret_proof, proofOf(page.token, appSecret))) throw new Refused(CODES.INVALID_PARAMETER, 'Invalid appsecret_proof provided in the API argument');
    return page;
  }

  function refuseNow() {
    const { code, message } = state.refuse;
    state.refuse.count -= 1;
    if (state.refuse.count <= 0) state.refuse = null;
    throw new Refused(code, message);
  }

  const postOf = (page, id) => {
    const post = state.posts.get(id);
    return post && post.page === page ? post : null;
  };
  const commentOf = (page, id) => {
    const comment = state.comments.get(String(id));
    if (!comment || comment.post.page !== page) throw noObject();
    return comment;
  };

  function readObject({ page, id }) {
    if (id === page.id || id === 'me') return { id: page.id, name: page.name };
    if (id === page.instagram?.id) return { id, username: page.instagram.username };
    const post = postOf(page, id);
    return post ? asPost(post) : asComment(commentOf(page, id));
  }

  function subscription({ page, id }) {
    if (id !== page.id) throw noObject();
    return { data: page.fields.length ? [{ id: appId, name: 'Stand-in app', subscribed_fields: page.fields }] : [] };
  }

  function subscribe({ page, id, form }) {
    if (id !== page.id) throw noObject();
    page.fields = String(form.subscribed_fields || '').split(',').filter(Boolean);
    return { success: true };
  }

  function postList({ page, id, edge, query }) {
    if (id !== (edge === 'media' ? page.instagram?.id : page.id)) throw noObject();
    const list = [...state.posts.values()].filter(post => post.account_id === id && post.is_published);
    return pageOf(newestFirst(list).map(asPost), query);
  }

  // Facebook: everything under a post with filter=stream, else its first level;
  // or what stands under a comment. Instagram: the first level with its replies.
  function commentList({ page, id, query }) {
    const post = postOf(page, id);
    if (!post) return pageOf(newestFirst(repliesOf(commentOf(page, id))).map(asComment), query);
    const all = newestFirst(under(post));
    if (post.platform === FACEBOOK && query.filter === 'stream') return pageOf(all.map(asComment), query);
    return pageOf(all.filter(one => !one.parent_id).map(post.platform === FACEBOOK ? asComment : withReplies), query);
  }

  function replyList({ page, id, query }) {
    return pageOf(repliesOf(commentOf(page, id)).map(asComment), query);
  }

  // A reply to a reply stands under the first-level comment on Facebook.
  function reply({ page, id, edge, form }) {
    const comment = commentOf(page, id);
    const { platform } = comment.post;
    if (edge !== (platform === FACEBOOK ? 'comments' : 'replies')) throw noObject();
    if (!form.message) throw new Refused(CODES.INVALID_PARAMETER, 'A comment needs a message.');
    if (platform === INSTAGRAM && (comment.parent_id || comment.hidden)) throw new Refused(CODES.INVALID_PARAMETER, 'Only a visible comment of the first level can be replied to.');
    const written = write(comment.post, { parentId: comment.parent_id || comment.id, text: form.message });
    later(() => tell(written, 'add'));
    return { id: written.id };
  }

  function privateReply({ page, id, form }) {
    if (id !== page.id) throw noObject();
    const comment = commentOf(page, form.recipient?.comment_id);
    const text = String(form.message?.text ?? '');
    const long = comment.post.platform === FACEBOOK ? text.length > PRIVATE_LIMIT : Buffer.byteLength(text) > PRIVATE_BYTES;
    if (!text || long) throw new Refused(CODES.INVALID_PARAMETER, 'The message has no text, or it is too long.');
    if (comment.own) throw new Refused(CODES.INVALID_PARAMETER, "The comment is the account's own.");
    if (comment.private_reply) throw new Refused(CODES.ALREADY_REPLIED, 'Activity already replied to');
    if (now() - comment.created_at > PRIVATE_WINDOW_MS) throw new Refused(CODES.TOO_LATE, 'The comment is too old for a private reply.');
    comment.private_reply = { id: `m_${nextId()}`, text };
    later(() => tellMessage(comment, comment.private_reply, { echo: true }));
    return { recipient_id: comment.from.id, message_id: comment.private_reply.id };
  }

  // Facebook likes at the comment; Instagram at the account, which names it.
  function like({ page, id, query, method }) {
    const atAccount = id === page.instagram?.id;
    const comment = commentOf(page, atAccount ? query.comment_id : id);
    if ((comment.post.platform === INSTAGRAM) !== atAccount) throw noObject();
    comment.liked = method === 'POST';
    return { success: true };
  }

  function hide({ page, id, query, form }) {
    const comment = commentOf(page, id);
    const value = String(comment.post.platform === FACEBOOK ? form.is_hidden : query.hide);
    if (!['true', 'false'].includes(value)) throw new Refused(CODES.INVALID_PARAMETER, 'Nothing to change.');
    if (comment.own) throw new Refused(CODES.INVALID_PARAMETER, "The account's own comment cannot be hidden.");
    comment.hidden = value === 'true';
    later(() => tell(comment, comment.hidden ? 'hide' : 'unhide'));
    return { success: true };
  }

  function remove({ page, id }) {
    const comment = commentOf(page, id);
    erase(comment);
    later(() => tell(comment, 'remove'));
    return { success: true };
  }

  // --- the tests' control API ------------------------------------------------

  async function control(request, url, raw, response) {
    const data = parse(raw.toString('utf8')) || {};
    const route = `${request.method} ${url.pathname}`;
    const bad = message => send(response, 400, { error: 'invalid', message });
    if (route === 'GET /__e2e/status') return send(response, 200, { configured: Boolean(appSecret) });
    if (route === 'POST /__e2e/pages') {
      if (!ID.test(String(data.id)) || !data.access_token || (data.instagram && !ID.test(String(data.instagram.id)))) return bad('a Page needs an id and an access_token');
      const instagram = data.instagram ? { id: String(data.instagram.id), username: data.instagram.username || 'example.store' } : null;
      const known = state.pages.get(String(data.id)) || { fields: [] };
      state.pages.set(String(data.id), Object.assign(known, { id: String(data.id), name: data.name || 'Example Store', token: data.access_token, instagram }));
      return send(response, 201, { id: String(data.id) });
    }
    if (route === 'POST /__e2e/posts') {
      const account = String(data.account_id);
      const page = [...state.pages.values()].find(one => one.id === account || one.instagram?.id === account);
      if (!page) return bad('a post needs a known Page or Instagram account');
      const platform = page.id === account ? FACEBOOK : INSTAGRAM;
      const id = String(data.id || (platform === FACEBOOK ? `${page.id}_${nextId()}` : nextId()));
      state.posts.set(id, { id, platform, account_id: account, page, text: data.text || 'A post', is_published: data.is_published !== false, created_at: now() });
      return send(response, 201, { id });
    }
    if (route === 'POST /__e2e/comments') {
      const post = state.posts.get(String(data.post_id));
      if (!post || !data.text) return bad('a comment needs a known post and a text');
      const parentId = data.parent_id ? String(data.parent_id) : null;
      if (parentId && state.comments.get(parentId)?.post !== post) return bad('no such comment to answer');
      const comment = write(post, { id: data.id && String(data.id), parentId, from: data.from, text: data.text, createdAt: data.created_at ? Date.parse(data.created_at) : now() });
      const status = data.deliver === false ? null : await tell(comment, 'add');
      return send(response, 201, { id: comment.id, status });
    }
    if (route === 'POST /__e2e/actions') {
      if (data.refuse !== undefined) state.refuse = data.refuse && { code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.'), count: Number(data.refuse.count || 1) };
      if (data.silent !== undefined) state.silent = Number(data.silent) || 0;
      return send(response, 200, { refuse: state.refuse, silent: state.silent });
    }
    if (route === 'POST /__e2e/reading') {
      state.unreadable = data.refuse ? { code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.') } : null;
      return send(response, 200, { refuse: state.unreadable });
    }
    if (route === 'GET /__e2e/comments') {
      const post = state.posts.get(url.searchParams.get('post_id'));
      if (!post) return bad('no such post');
      const shown = ({ id, parent_id, from, own, text, hidden, liked, private_reply }) => ({ id, parent_id, from, own, text, hidden, liked, private_reply });
      return send(response, 200, { comments: under(post).map(shown) });
    }
    if (route === 'GET /__e2e/requests') return send(response, 200, { requests: state.requests });
    if (route === 'GET /__e2e/webhooks') return send(response, 200, { webhooks: state.webhooks });
    if (route === 'DELETE /__e2e/log') {
      state.requests = [];
      state.webhooks = [];
      return send(response, 204);
    }
    return ofComment(route, data, response, bad);
  }

  // What happens to a comment on Meta's side.
  async function ofComment(route, data, response, bad) {
    const comment = state.comments.get(String(data.comment_id));
    if (!['redeliver', 'edit', 'remove', 'answers'].some(name => route === `POST /__e2e/${name}`)) return send(response, 404, { error: 'not_found' });
    if (!comment) return bad('no such comment');
    if (route === 'POST /__e2e/redeliver') return send(response, 200, { status: await tell(comment, 'add', data.ad) });
    if (route === 'POST /__e2e/remove') {
      erase(comment);
      return send(response, 200, { status: await tell(comment, 'remove') });
    }
    if (!data.text) return bad('a text is needed');
    if (route === 'POST /__e2e/edit') {
      comment.text = data.text;
      return send(response, 200, { status: await tell(comment, 'edited') });
    }
    if (!comment.private_reply) return bad('the comment got no private reply to answer');
    const message = { id: `m_${nextId()}`, text: data.text };
    return send(response, 201, { message_id: message.id, status: await tellMessage(comment, message, { echo: false }) });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks);
      const url = new URL(request.url, 'http://stand-in');
      Promise.resolve()
        .then(() => (url.pathname.startsWith('/__e2e/') ? control(request, url, raw, response) : graph(request, url, raw, response)))
        .catch(error => {
          say(`a request failed: ${error.name}`);
          if (!response.headersSent) send(response, 500, { error: { message: 'An unknown error occurred', type: 'OAuthException', code: 1 } });
        });
    });
  });

  return { server, state };
}

// A body as the helpdesk sends it: JSON for a message, a form for the rest.
function formOf(request, raw) {
  const text = raw.toString('utf8');
  if (/^application\/json/i.test(String(request.headers['content-type'] || ''))) return parse(text) || {};
  return Object.fromEntries(new URLSearchParams(text));
}

function parse(text) {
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
  const port = Number(process.env.PORT || 8093);
  const standIn = createStandIn({
    appId: process.env.FB_APP_ID,
    appSecret: process.env.FB_APP_SECRET,
    helpdeskUrl: (process.env.HELPDESK_URL || 'http://rails:3000').replace(/\/$/, ''),
  });
  if (!process.env.FB_APP_SECRET) console.log('stand-in meta: no app secret: every call is refused');
  standIn.server.listen(port, () => console.log(`stand-in meta: listening on ${port}`));
}
