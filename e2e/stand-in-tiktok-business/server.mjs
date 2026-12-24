// A stand-in for TikTok API for Business, for the end-to-end tests of comments
// under a store's own TikTok videos (docs/social-comments.md). It plays TikTok's
// side of every call the helpdesk makes, as the pages of the Accounts API
// describe them, so that the section runs without TikTok:
//
//   - the authorization of a TikTok account's owner ("Accounts API:
//     Authentication"): POST /open_api/v1.3/tt_user/oauth2/token/ exchanges a code
//     once, .../refresh_token/ renews both tokens and makes the access token before
//     them worthless, .../revoke/ ends the authorization; each checks the app's id
//     and secret in the body;
//   - the account's profile, posts and comments, with the token in Access-Token and
//     the account in business_id: business/get, business/video/list and
//     business/comment/{list, reply/list, reply/create, hide, like, delete};
//   - the app's one address for comment events: business/webhook/{update, list, delete};
//   - the webhook ("Webhook verification", event "comment.update"): events are
//     POSTed to that address, signed in Tiktok-Signature with HMAC-SHA256 of the
//     time, a dot and the body, the app's secret as the key; the ids in `content`
//     are numbers. The helpdesk's own replies and what it hides are told of too.
//
// TikTok's sign-in page is never opened: a test answers the browser's visit to it
// with the callback address this stand-in gives (POST /__e2e/authorize).
//
// Where the pages are silent the stand-in takes the conservative choice: a comment
// the account did not write is not deleted (40001), a reply to a hidden comment is
// refused (40002), and an event is sent once.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET    /__e2e/status      { configured, app_id, callback_url }
//   POST   /__e2e/accounts    { username, display_name? }: a TikTok account: { open_id }
//   POST   /__e2e/authorize   { url, open_id, scopes?, deny? }: the owner answered on
//                             the sign-in page at `url`: { location } is the helpdesk's
//                             callback with a new code and the state
//   POST   /__e2e/videos      { open_id, caption?, media_type?, create_time? }: { item_id }
//   POST   /__e2e/comments    { item_id, text, username?, display_name?, parent_comment_id?,
//                             owner?, create_time?, image_url?, status?, deliver? }: a comment,
//                             told of on the webhook unless deliver is false: { comment_id, status }
//   POST   /__e2e/change      { comment_id, action, deliver?, at? }: delete, set_to_hidden,
//                             set_to_friends_only or set_to_public, as a person or TikTok does it;
//                             with `at` (milliseconds) only the event of a change of that time
//                             comes, late, and the comment stays as it is
//   POST   /__e2e/redeliver   { comment_id }: the comment's last event again, signed anew
//   POST   /__e2e/publishing  { public?: true | false, refuse?: { code, message, count } | null }
//                             whether TikTok makes the helpdesk's next replies public (false:
//                             it takes them for spam and says nothing), and the next `count`
//                             actions refused with TikTok's code and message
//   POST   /__e2e/revoke      { open_id }: the owner took the authorization back in TikTok
//   GET    /__e2e/comments?item_id=   the comments of a post as TikTok has them
//   GET    /__e2e/requests    the calls received: method, path, account, code (never a token)
//   GET    /__e2e/webhooks    the events sent and the helpdesk's answers
//   DELETE /__e2e/log         forgets the two lists above
//
// It never logs a token or the app's secret, and answers a token only to the token
// calls. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const BASE = '/open_api/v1.3';
export const WEBHOOK_PATH = '/inclamo/comments/tiktok/webhook';
export const SCOPES = ['user.info.basic', 'user.info.username', 'video.list', 'comment.list', 'comment.list.manage'];
// TikTok's return codes ("Appendix: Return codes").
export const CODES = {
  NO_PERMISSION: 40001,
  PARAMETER: 40002,
  NOT_FOUND: 40007,
  TOO_MANY: 40100,
  ACCESS_TOKEN: 40105,
  REFRESH_TOKEN: 40107,
  AUTH_CODE: 40110,
  APP: 40131,
};
const LIMITS = { REPLY: 1200, VIDEOS: 20, COMMENTS: 30, REPLIES_ALONG: 3 };
const LIFETIME_S = { code: 3600, access: 24 * 3600, refresh: 365 * 24 * 3600 };
// What TikTok's list says of a comment after each change. It knows only two
// states, so one that only friends see is hidden there.
const CHANGES = { delete: null, set_to_hidden: 'HIDDEN', set_to_friends_only: 'HIDDEN', set_to_public: 'PUBLIC' };

// The header of an event ("Webhook verification").
export function signEvent({ body, secret, time }) {
  return `t=${time},s=${createHmac('sha256', secret).update(`${time}.`).update(body).digest('hex')}`;
}

const same = (given, wanted) => {
  const a = Buffer.from(String(given || ''));
  const b = Buffer.from(String(wanted || ''));
  return a.length === b.length && timingSafeEqual(a, b);
};

class Refusal extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}
const refuse = (code, message) => {
  throw new Refusal(code, message);
};
// A wrong call of a test to the control API.
const bad = message => ({ refused: message });

export function createStandIn({ appId, appSecret, fetchImpl = fetch, quiet = false, now = () => Date.now() } = {}) {
  const configured = Boolean(appId && appSecret);
  // Ids look like TikTok's: digits, 19 of them, unique for this process.
  let sequence = 7_300_000_000_000_000_000n + BigInt(now()) * 1000n;
  const nextId = () => String((sequence += 1n));
  const state = {
    accounts: new Map(), // open_id -> { open_id, username, display_name }
    codes: new Map(), // code -> { open_id, scopes, redirect_uri, issued_at, used }
    grants: [], // { open_id, scopes, access_token, access_expires, refresh_token, refresh_expires, revoked }
    videos: new Map(), // item_id -> post
    comments: new Map(), // comment_id -> comment, with its account beside TikTok's fields
    callbackUrl: null,
    itemList: null,
    publicReplies: true,
    refuse: null,
    lastEvents: new Map(), // comment_id -> event
    requests: [],
    webhooks: [],
  };
  const say = (...args) => quiet || console.log('stand-in tiktok business:', ...args);
  const seconds = () => Math.floor(now() / 1000);
  const keep = (list, entry, limit = 2000) => {
    list.push({ at: new Date(now()).toISOString(), ...entry });
    if (list.length > limit) list.shift();
  };
  const requestId = () => randomBytes(12).toString('hex').toUpperCase();

  // --- the webhook -----------------------------------------------------------

  async function deliver(event) {
    // Ids are numbers no JavaScript number holds, so their quotes are taken off here.
    const content = JSON.stringify(event.content).replace(/"(comment_id|video_id|parent_comment_id)":"(\d+)"/g, '"$1":$2');
    const body = JSON.stringify({ client_key: appId, event: 'comment.update', create_time: seconds(), user_openid: event.open_id, content });
    let status = null;
    try {
      const response = await fetchImpl(state.callbackUrl, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'Tiktok-Signature': signEvent({ body, secret: appSecret, time: seconds() }) },
        body,
      });
      status = response.status;
      await response.text();
    } catch (error) {
      say(`an event was not delivered: ${error.name}`);
    }
    keep(state.webhooks, { comment_id: event.content.comment_id, action: event.content.comment_action, status });
    return status;
  }

  // Told only of accounts whose owner allowed the app to see comments, of the posts
  // the app asked about, and only where the app gave an address.
  async function tell(comment, action, at = now()) {
    const live = state.grants.some(grant => grant.open_id === comment.open_id && !grant.revoked && grant.scopes.includes('comment.list'));
    if (!live || !state.callbackUrl || (state.itemList && !state.itemList.includes(comment.video_id))) return null;
    const event = {
      open_id: comment.open_id,
      content: {
        comment_id: comment.comment_id,
        video_id: comment.video_id,
        ...(comment.parent_comment_id ? { parent_comment_id: comment.parent_comment_id } : {}),
        comment_type: comment.parent_comment_id ? 'reply' : 'comment',
        comment_action: action,
        timestamp: at,
        unique_identifier: comment.unique_identifier,
        text: comment.text,
      },
    };
    state.lastEvents.set(comment.comment_id, event);
    return deliver(event);
  }

  // --- comments as TikTok holds them -----------------------------------------

  const repliesOf = comment => [...state.comments.values()].filter(one => one.parent_comment_id === comment.comment_id);
  const shown = comment => {
    const { open_id: _account, ...fields } = comment;
    return { ...fields, replies: comment.parent_comment_id ? 0 : repliesOf(comment).length };
  };

  function addComment(video, { text, username, displayName, parent, owner = false, createTime, imageUrl, status = 'PUBLIC' }) {
    const account = state.accounts.get(video.open_id);
    const name = owner ? account.username : username || 'jamie.example';
    const comment = {
      comment_id: nextId(),
      video_id: video.item_id,
      open_id: video.open_id,
      unique_identifier: `+${createHash('sha256').update(name).digest('base64')}`.slice(0, 40),
      username: name,
      display_name: owner ? account.display_name : displayName || 'Jamie Example',
      create_time: String(createTime || seconds()),
      text,
      likes: 0,
      liked: false,
      pinned: false,
      owner,
      status,
      ...(parent ? { parent_comment_id: parent } : {}),
      ...(imageUrl ? { image_url: imageUrl } : {}),
    };
    state.comments.set(comment.comment_id, comment);
    return comment;
  }

  function remove(comment) {
    repliesOf(comment).forEach(remove);
    state.comments.delete(comment.comment_id);
  }

  // --- the token calls and the webhook's address -----------------------------

  const checkApp = (id, secret) => (configured && same(id, appId) && same(secret, appSecret)) || refuse(CODES.APP, 'The app_id or secret is incorrect.');

  function grantAnswer(grant) {
    grant.access_token = `act.${randomBytes(24).toString('base64url')}`;
    grant.refresh_token = `rft.${randomBytes(24).toString('base64url')}`;
    grant.access_expires = seconds() + LIFETIME_S.access;
    return {
      access_token: grant.access_token,
      token_type: 'Bearer',
      scope: grant.scopes.join(','),
      expires_in: LIFETIME_S.access,
      refresh_token: grant.refresh_token,
      refresh_token_expires_in: grant.refresh_expires - seconds(),
      open_id: grant.open_id,
    };
  }

  const TOKEN_CALLS = {
    token(body) {
      const code = state.codes.get(body.auth_code);
      if (body.grant_type !== 'authorization_code') refuse(CODES.PARAMETER, 'grant_type must be authorization_code.');
      if (!code || code.used || seconds() - code.issued_at > LIFETIME_S.code) refuse(CODES.AUTH_CODE, 'The auth_code is invalid, used or expired.');
      if (code.redirect_uri !== body.redirect_uri) refuse(CODES.PARAMETER, 'redirect_uri is not the one of the authorization.');
      code.used = true;
      const grant = { open_id: code.open_id, scopes: code.scopes, refresh_expires: seconds() + LIFETIME_S.refresh, revoked: false };
      state.grants.push(grant);
      return grantAnswer(grant);
    },
    refresh_token(body) {
      if (body.grant_type !== 'refresh_token') refuse(CODES.PARAMETER, 'grant_type must be refresh_token.');
      const grant = state.grants.find(one => same(one.refresh_token, body.refresh_token));
      if (!grant || grant.revoked || grant.refresh_expires < seconds()) refuse(CODES.REFRESH_TOKEN, 'The refresh token is invalid or expired.');
      return grantAnswer(grant);
    },
    revoke(body) {
      const grant = state.grants.find(one => same(one.access_token, body.access_token));
      if (!grant || grant.revoked) refuse(CODES.ACCESS_TOKEN, 'Access token is incorrect or has been revoked.');
      grant.revoked = true;
      return {};
    },
  };

  const registration = () => ({
    app_id: appId,
    event_type: 'COMMENT',
    ...(state.callbackUrl ? { callback_url: state.callbackUrl } : {}),
    ...(state.itemList ? { item_list: state.itemList } : {}),
  });
  const WEBHOOK_CALLS = {
    list: registration,
    update(body) {
      if (!/^https?:\/\//.test(body.callback_url || '')) refuse(CODES.PARAMETER, 'callback_url is required.');
      state.callbackUrl = body.callback_url;
      // Posts listed once stay listed, with a new list and without one: only a
      // deletion takes them away.
      const listed = Array.isArray(body.item_list) ? body.item_list.map(String) : [];
      if (listed.length) state.itemList = [...new Set([...(state.itemList || []), ...listed])];
      return registration();
    },
    delete() {
      const last = registration();
      state.callbackUrl = null;
      state.itemList = null;
      return last;
    },
  };

  // --- the calls about an account --------------------------------------------

  const jsonOf = (text, name) => (text === undefined ? undefined : parse(text) ?? refuse(CODES.PARAMETER, `${name} is not valid JSON.`));
  const page = (list, { cursor, max_count: size }, { standard, most }) => {
    const count = Number(size || standard);
    if (!Number.isInteger(count) || count < 1 || count > most) refuse(CODES.PARAMETER, `max_count must be between 1 and ${most}.`);
    const start = Number(cursor || 0);
    const items = list.slice(start, start + count);
    return [items, { cursor: start + items.length, has_more: start + count < list.length }];
  };
  const videoOf = (grant, id) => {
    const video = state.videos.get(String(id));
    return video && video.open_id === grant.open_id ? video : refuse(CODES.NOT_FOUND, 'The video does not exist.');
  };
  const commentOf = (grant, id) => {
    const comment = state.comments.get(String(id));
    return comment && comment.open_id === grant.open_id ? comment : refuse(CODES.NOT_FOUND, 'The comment does not exist.');
  };
  const sorted = (comments, { sort_field: field = 'create_time', sort_order: order = 'desc' }) => {
    const by = field === 'likes' ? 'likes' : 'create_time';
    const later = (a, b) => Number(a[by]) - Number(b[by]) || (BigInt(a.comment_id) < BigInt(b.comment_id) ? -1 : 1);
    return comments.sort((a, b) => later(a, b) * (order === 'asc' ? 1 : -1));
  };
  const only = (fields, record) => Object.fromEntries(fields.filter(field => field in record).map(field => [field, record[field]]));

  // Each needs a scope of the authorization. A reading answers the data; an action
  // [data, comment, ...what the webhook tells of it afterwards].
  const CALLS = {
    'GET business/get/': ['user.info.basic', (grant, query) => only(jsonOf(query.fields, 'fields') || ['display_name'], state.accounts.get(grant.open_id))],
    'GET business/video/list/': ['video.list', (grant, query) => {
      const fields = jsonOf(query.fields, 'fields');
      if (!Array.isArray(fields)) refuse(CODES.PARAMETER, 'fields is required.');
      const ids = jsonOf(query.filters, 'filters')?.video_ids?.map(String);
      const own = [...state.videos.values()].filter(video => video.open_id === grant.open_id && (!ids || ids.includes(video.item_id)))
        .sort((a, b) => Number(b.create_time) - Number(a.create_time));
      const [videos, next] = page(own, query, { standard: 10, most: LIMITS.VIDEOS });
      return { videos: videos.map(video => only(fields, video)), ...next };
    }],
    'GET business/comment/list/': ['comment.list', (grant, query) => {
      const video = videoOf(grant, query.video_id);
      const ids = jsonOf(query.comment_ids, 'comment_ids')?.map(String);
      const wanted = [...state.comments.values()]
        .filter(comment => comment.video_id === video.item_id && (ids ? ids.includes(comment.comment_id) : !comment.parent_comment_id));
      const [comments, next] = page(sorted(wanted, query), query, { standard: 20, most: LIMITS.COMMENTS });
      const along = comment => (query.include_replies === 'true' && !comment.parent_comment_id
        ? { reply_list: sorted(repliesOf(comment), {}).slice(0, LIMITS.REPLIES_ALONG).map(shown) }
        : {});
      return { comments: comments.map(comment => ({ ...shown(comment), ...along(comment) })), ...next };
    }],
    'GET business/comment/reply/list/': ['comment.list', (grant, query) => {
      videoOf(grant, query.video_id);
      const comment = commentOf(grant, query.comment_id);
      if (comment.status === 'HIDDEN') refuse(CODES.PARAMETER, 'The replies to a hidden comment are not listed.');
      const [replies, next] = page(sorted(repliesOf(comment), query), query, { standard: 20, most: LIMITS.COMMENTS });
      return { comments: replies.map(shown), ...next };
    }],
    'POST business/comment/reply/create/': ['comment.list.manage', (grant, body) => {
      const video = videoOf(grant, body.video_id);
      const comment = commentOf(grant, body.comment_id);
      if (typeof body.text !== 'string' || !body.text || [...body.text].length > LIMITS.REPLY) refuse(CODES.PARAMETER, `text holds 1 to ${LIMITS.REPLY} characters.`);
      if (comment.status === 'HIDDEN') refuse(CODES.PARAMETER, 'The comment is hidden.');
      const reply = addComment(video, { text: body.text, owner: true, parent: comment.parent_comment_id || comment.comment_id });
      return [shown(reply), reply, 'insert', ...(state.publicReplies ? ['set_to_public'] : [])];
    }],
    'POST business/comment/hide/': ['comment.list.manage', (grant, body) => {
      videoOf(grant, body.video_id);
      const comment = commentOf(grant, body.comment_id);
      const status = { HIDE: 'HIDDEN', UNHIDE: 'PUBLIC' }[body.action] || refuse(CODES.PARAMETER, 'action must be HIDE or UNHIDE.');
      if (comment.status === status) return [{}, comment];
      comment.status = status;
      return [{}, comment, status === 'HIDDEN' ? 'set_to_hidden' : 'set_to_public'];
    }],
    'POST business/comment/like/': ['comment.list.manage', (grant, body) => {
      const comment = commentOf(grant, body.comment_id);
      const liked = { LIKE: true, UNLIKE: false }[body.action] ?? refuse(CODES.PARAMETER, 'action must be LIKE or UNLIKE.');
      if (comment.liked !== liked) comment.likes += liked ? 1 : -1;
      comment.liked = liked;
      return [{}, comment];
    }],
    'POST business/comment/delete/': ['comment.list.manage', (grant, body) => {
      const comment = commentOf(grant, body.comment_id);
      if (!comment.owner) refuse(CODES.NO_PERMISSION, 'Only the comments of the account itself can be deleted.');
      remove(comment);
      return [{}, comment, 'delete'];
    }],
  };

  // Whoever asked for refused actions gets them before anything is done.
  function refuseIfAsked() {
    if (!state.refuse || state.refuse.count <= 0) return;
    state.refuse.count -= 1;
    refuse(state.refuse.code, state.refuse.message);
  }

  function answerTo(request, name, input) {
    const tokenCall = name.match(/^tt_user\/oauth2\/(token|refresh_token|revoke)\/$/)?.[1];
    if (tokenCall && request.method === 'POST') {
      checkApp(input.client_id, input.client_secret);
      return [TOKEN_CALLS[tokenCall](input)];
    }
    const webhookCall = name.match(/^business\/webhook\/(update|list|delete)\/$/)?.[1];
    if (webhookCall && request.method === (webhookCall === 'list' ? 'GET' : 'POST')) {
      checkApp(input.app_id, input.secret);
      if (input.event_type !== 'COMMENT') refuse(CODES.PARAMETER, 'event_type must be COMMENT.');
      return [WEBHOOK_CALLS[webhookCall](input)];
    }
    const [scope, handler] = CALLS[`${request.method} ${name}`] || refuse(CODES.NOT_FOUND, 'The endpoint does not exist.');
    const token = request.headers['access-token'];
    const grant = token && state.grants.find(one => same(one.access_token, token));
    if (!grant || grant.revoked || grant.access_expires < seconds()) refuse(CODES.ACCESS_TOKEN, 'Access token is incorrect or has been revoked.');
    if (input.business_id !== grant.open_id) refuse(CODES.NO_PERMISSION, 'The access token is not of this business_id.');
    if (!grant.scopes.includes(scope)) refuse(CODES.NO_PERMISSION, `The authorization does not include ${scope}.`);
    if (request.method === 'GET') return [handler(grant, input)];
    refuseIfAsked();
    return handler(grant, input);
  }

  async function openApi(request, url, raw, response) {
    const name = url.pathname.slice(BASE.length + 1);
    const input = request.method === 'GET' ? Object.fromEntries(url.searchParams) : parse(raw.toString('utf8')) || {};
    const answered = (code, message, data) => {
      keep(state.requests, { method: request.method, path: name, account: input.business_id ?? null, code });
      send(response, 200, { code, message, request_id: requestId(), data });
    };
    try {
      const [data, comment, ...actions] = answerTo(request, name, input);
      answered(0, 'OK', data);
      // In order, once the call has been answered.
      for (const action of actions) await tell(comment, action);
    } catch (error) {
      if (!(error instanceof Refusal)) throw error;
      answered(error.code, error.message, {});
    }
  }

  // --- the tests' control API ------------------------------------------------

  const CONTROL = {
    'GET status': () => ({ configured, app_id: appId || null, callback_url: state.callbackUrl }),
    'POST accounts': data => {
      const account = { open_id: `-000${randomBytes(24).toString('base64url')}`, username: data.username || 'example.store', display_name: data.display_name || 'Example Store' };
      state.accounts.set(account.open_id, account);
      return account;
    },
    'POST authorize': data => {
      const asked = new URL(String(data.url)).searchParams;
      if (asked.get('client_key') !== appId || asked.get('response_type') !== 'code') return bad('the sign-in page was opened for another app');
      const back = new URL(asked.get('redirect_uri'));
      const given = asked.get('state') || '';
      if (data.deny) {
        back.search = new URLSearchParams({ error: 'access_denied', state: given }).toString();
        return { location: back.toString() };
      }
      if (!state.accounts.has(data.open_id)) return bad('the account must be known first');
      const code = randomBytes(24).toString('base64url');
      const scopes = data.scopes || (asked.get('scope') || '').split(',').filter(scope => SCOPES.includes(scope));
      state.codes.set(code, { open_id: data.open_id, scopes, redirect_uri: asked.get('redirect_uri'), issued_at: seconds(), used: false });
      back.search = new URLSearchParams({ code, scopes: scopes.join(','), state: given }).toString();
      return { location: back.toString() };
    },
    'POST videos': data => {
      const account = state.accounts.get(data.open_id);
      if (!account) return bad('a post needs a known account');
      const id = nextId();
      state.videos.set(id, {
        item_id: id,
        open_id: account.open_id,
        media_type: data.media_type || 'VIDEO',
        caption: data.caption ?? 'An end-to-end video',
        create_time: String(data.create_time || seconds()),
        share_url: `https://www.tiktok.com/@${account.username}/video/${id}`,
        thumbnail_url: `https://tiktok-images.example.test/${id}.jpg`,
      });
      return { item_id: id };
    },
    'POST comments': async data => {
      const video = state.videos.get(String(data.item_id));
      const parent = data.parent_comment_id ? state.comments.get(String(data.parent_comment_id)) : null;
      if (!video || (data.parent_comment_id && parent?.video_id !== video.item_id)) return bad('a comment needs a known post, and a reply a comment under it');
      const comment = addComment(video, {
        text: String(data.text ?? ''),
        username: data.username,
        displayName: data.display_name,
        parent: parent && (parent.parent_comment_id || parent.comment_id),
        owner: data.owner === true,
        createTime: data.create_time,
        imageUrl: data.image_url,
        status: data.status,
      });
      return { comment_id: comment.comment_id, status: data.deliver === false ? null : await tell(comment, 'insert') };
    },
    'POST change': async data => {
      const comment = state.comments.get(String(data.comment_id));
      if (!comment || !(data.action in CHANGES)) return bad('a change needs a known comment and an action of TikTok');
      if (data.at) return { status: await tell(comment, data.action, Number(data.at)) };
      if (data.action === 'delete') remove(comment);
      else comment.status = CHANGES[data.action];
      return { status: data.deliver === false ? null : await tell(comment, data.action) };
    },
    'POST redeliver': async data => {
      const event = state.lastEvents.get(String(data.comment_id));
      return event && state.callbackUrl ? { status: await deliver(event) } : bad('no event of this comment was sent');
    },
    'POST publishing': data => {
      if (data.public !== undefined) state.publicReplies = data.public === true;
      if (data.refuse !== undefined) state.refuse = data.refuse && { code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.'), count: Number(data.refuse.count || 1) };
      return { public: state.publicReplies, refuse: state.refuse };
    },
    'POST revoke': data => {
      const grants = state.grants.filter(grant => grant.open_id === data.open_id && !grant.revoked);
      grants.forEach(grant => (grant.revoked = true));
      return { revoked: grants.length };
    },
    'GET comments': (_data, url) => ({ comments: [...state.comments.values()].filter(comment => comment.video_id === url.searchParams.get('item_id')).map(shown) }),
    'GET requests': () => ({ requests: state.requests }),
    'GET webhooks': () => ({ webhooks: state.webhooks }),
    'DELETE log': () => {
      state.requests = [];
      state.webhooks = [];
      return {};
    },
  };

  async function control(request, url, raw, response) {
    const handler = CONTROL[`${request.method} ${url.pathname.slice('/__e2e/'.length)}`];
    if (!handler) return send(response, 404, { error: 'not_found' });
    const answer = await handler(parse(raw.toString('utf8')) || {}, url);
    return answer.refused ? send(response, 400, { error: 'invalid', message: answer.refused }) : send(response, 200, answer);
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
          if (url.pathname.startsWith(`${BASE}/`)) return openApi(request, url, raw, response);
          return send(response, 404, { error: 'not_found' });
        })
        .catch(error => {
          say(`a request failed: ${error.name}`);
          if (!response.headersSent) send(response, 500, { code: 50000, message: 'Internal error.', request_id: requestId() });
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
  response.writeHead(status, { 'Content-Type': 'application/json' });
  response.end(JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8094);
  const standIn = createStandIn({ appId: process.env.TIKTOK_BUSINESS_APP_ID, appSecret: process.env.TIKTOK_BUSINESS_APP_SECRET });
  if (!process.env.TIKTOK_BUSINESS_APP_SECRET) console.log('stand-in tiktok business: no app secret: every call is refused');
  standIn.server.listen(port, () => console.log(`stand-in tiktok business: listening on ${port}`));
}
