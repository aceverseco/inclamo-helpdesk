// The comments side of the stand-in Meta (server.mjs), for the end-to-end tests
// of the Comments section (docs/social-comments.md): the calls about a post's
// comments, as Meta's reference pages describe them, and the webhooks Meta sends
// for them:
//
//   - Facebook: a post, the comments under a post or a comment, a comment, the
//     public reply, hide and show again, like and unlike, delete;
//   - Instagram, with the token of the linked Page: the account's name, a media,
//     its comments with their replies, a comment, the replies under it, the
//     public reply, hide and show again, like and unlike, delete;
//   - the private reply of both, once per comment and within 7 days;
//   - the webhooks: a Page's to the helpdesk's /bot, signed in X-Hub-Signature
//     (SHA-1) as the Messenger library reads it, an Instagram account's to
//     /webhooks/instagram, signed in X-Hub-Signature-256: a comment written,
//     edited, hidden or removed, the Page's own ones too, the echo of a private
//     reply and the person's answer to it. A Page that does not send its `feed`
//     to the app sends no comment either.
//
// Every one of these calls needs the permission Meta names for it, and an
// appsecret_proof. Where the pages are silent the stand-in takes the
// conservative choice: the codes of a refused private reply, and that Instagram
// takes no reply to a reply and none under a hidden comment.
//
// A test drives it through the control API of server.mjs:
//
//   POST   /__e2e/posts      { account_id, id?, text?, is_published? }: a post of a Page, or a media
//                            of an Instagram account, on top of its list: { id }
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
//                            posts and comments are refused whoever reads them, until it is lifted
//   GET    /__e2e/comments?post_id=   the comments as Meta has them now, with the private reply each got
//   GET    /__e2e/webhooks   the events sent and the helpdesk's answers
import { createHmac } from 'node:crypto';

export const CODES = {
  NO_PERMISSION: 10,
  INVALID_PARAMETER: 100, // with subcode 33: no such object, or no permission for it
  // This stand-in's choice, see above.
  ALREADY_REPLIED: 10900,
  TOO_LATE: 10901,
};
const FACEBOOK = 'facebook';
const INSTAGRAM = 'instagram';
// The longest private reply: characters on Messenger, bytes on Instagram.
const PRIVATE_LIMIT = 2000;
const PRIVATE_BYTES = 1000;
const PRIVATE_WINDOW_MS = 7 * 24 * 3600 * 1000;
const ID = /^[A-Za-z0-9_-]{1,128}$/;
const KEPT_WEBHOOKS = 2000;

// The permission of each kind of call.
const PERMISSIONS = {
  [FACEBOOK]: { read: 'pages_read_user_content', answer: 'pages_manage_engagement', like: 'pages_manage_engagement', message: 'pages_messaging' },
  [INSTAGRAM]: { read: 'instagram_manage_comments', answer: 'instagram_manage_comments', like: 'instagram_manage_engagement', message: 'instagram_manage_messages' },
};
const COMMENT_FIELDS = {
  [FACEBOOK]: ['id', 'message', 'created_time', 'from', 'parent', 'is_hidden', 'user_likes', 'attachment'],
  [INSTAGRAM]: ['id', 'text', 'timestamp', 'username', 'from', 'hidden', 'parent_id', 'replies'],
};

export const signatureOf = (body, secret, hash = 'sha256') => `${hash}=${createHmac(hash, secret).update(body).digest('hex')}`;

// A refusal as Meta writes it.
class Refused extends Error {
  constructor(code, message, { subcode, status = 400 } = {}) {
    super(message);
    Object.assign(this, { code, subcode, status });
  }
}
const noObject = () => new Refused(CODES.INVALID_PARAMETER, 'Unsupported request. The object does not exist or cannot be loaded due to missing permissions.', { subcode: 33 });

// `pages` and `lists` are the ones server.mjs holds, `listFields` the fields of
// a list, `paged` and `picked` how it answers a list and one object. `app` is
// { id, secret }.
export function createComments({ app, helpdeskUrl, fetchImpl, now, say, pages, lists, listFields, paged, picked }) {
  let sequence = BigInt(now()) * 1000n;
  const nextId = () => String((sequence += 1n));
  const posts = new Map(); // id -> { id, platform, account_id, page_id, text, is_published, created_at }
  const comments = new Map(); // id -> { id, post, parent_id, from, own, text, created_at, hidden, liked, private_reply }
  const state = { refuse: null, silent: 0, untold: false, unreadable: null };
  let webhooks = [];
  const seconds = ms => Math.floor(ms / 1000);
  const graphTime = ms => new Date(ms).toISOString().replace(/\.\d{3}Z$/, '+0000');

  // --- the webhooks ----------------------------------------------------------

  async function notify(platform, entry, about) {
    const body = JSON.stringify({ object: platform === FACEBOOK ? 'page' : 'instagram', entry: [{ time: now(), ...entry }] });
    let status = null;
    try {
      const response = await fetchImpl(`${helpdeskUrl}${platform === FACEBOOK ? '/bot' : '/webhooks/instagram'}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Hub-Signature': signatureOf(body, app.secret, 'sha1'), 'X-Hub-Signature-256': signatureOf(body, app.secret) },
        body,
      });
      status = response.status;
      await response.text();
    } catch (error) {
      say(`an event was not delivered: ${error.name}`);
    }
    webhooks.push({ at: new Date(now()).toISOString(), platform, ...about, status });
    if (webhooks.length > KEPT_WEBHOOKS) webhooks.shift();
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
    if (!pages.get(post.page_id).fields.includes('feed')) return null;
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
    const content = { mid: message.id, text: message.text, ...(echo ? { is_echo: true, app_id: app.id } : {}) };
    const messaging = [{ sender: { id: sender }, recipient: { id: recipient }, timestamp: now(), message: content }];
    return notify(post.platform, { id: post.account_id, messaging }, { message_id: message.id, echo });
  }

  // An event of what a call did comes after the call's answer.
  function later(tellIt) {
    if (!state.untold) setTimeout(tellIt, 50);
  }

  // --- what Meta holds -------------------------------------------------------

  const permalink = post => `https://social.example.test/${post.platform}/${post.id}`;
  const under = post => [...comments.values()].filter(one => one.post === post);
  const repliesOf = comment => [...comments.values()].filter(one => one.parent_id === comment.id);
  const newestFirst = list => [...list].sort((a, b) => b.created_at - a.created_at);

  function authorOf(post) {
    const page = pages.get(post.page_id);
    return post.platform === FACEBOOK ? { id: page.id, name: page.name } : { id: page.instagram_id, name: page.username };
  }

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
    comments.set(comment.id, comment);
    return comment;
  }

  function erase(comment) {
    repliesOf(comment).forEach(erase);
    comments.delete(comment.id);
  }

  function asPost(post) {
    const created = graphTime(post.created_at);
    if (post.platform === FACEBOOK) {
      return { id: post.id, message: post.text, created_time: created, updated_time: created, permalink_url: permalink(post), status_type: 'added_photos', is_published: post.is_published };
    }
    return { id: post.id, caption: post.text, media_type: 'IMAGE', media_product_type: 'FEED', permalink: permalink(post), timestamp: created, username: authorOf(post).name };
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

  // --- the Graph API ---------------------------------------------------------

  // [method, pattern, handler, whether it is an action a test may have refused or left unanswered]
  const ROUTES = [
    ['GET', /^([^/]+)$/, readObject, false],
    ['GET', /^([^/]+)\/comments$/, commentList, false],
    ['GET', /^([^/]+)\/replies$/, replyList, false],
    ['POST', /^([^/]+)\/(comments|replies)$/, reply, true],
    ['POST', /^([^/]+)\/messages$/, privateReply, true],
    ['POST', /^([^/]+)\/likes$/, like, true],
    ['DELETE', /^([^/]+)\/likes$/, like, true],
    ['POST', /^([^/]+)$/, hide, true],
    ['DELETE', /^([^/]+)$/, remove, true],
  ];

  // What plays this call of server.mjs, or undefined when it is none of these:
  // (call, grant) => …, where `grant` says what the token of the call may do.
  function routeOf(method, path) {
    const route = ROUTES.find(([its, pattern]) => its === method && pattern.test(path));
    if (!route) return undefined;
    const [, pattern, handler, action] = route;
    const [, id, edge] = path.match(pattern);
    return (call, grant) => play(call, grant, { id, edge, handler, action });
  }

  // A handler answers what Meta does, or undefined when it answered the call itself.
  function play(call, grant, { id, edge, handler, action }) {
    try {
      if (!call.secret.appsecret_proof || !app.secret) throw new Refused(CODES.INVALID_PARAMETER, 'API calls from the server require an appsecret_proof argument');
      if (action && state.refuse) refuseNow();
      if (!action && state.unreadable) throw new Refused(state.unreadable.code, state.unreadable.message);
      state.untold = action && state.silent > 0;
      const answer = handler({ page: grant.page, scopes: grant.scopes, id, edge, call, query: call.query, form: call.form, method: call.method });
      if (state.untold) {
        state.silent -= 1;
        return call.drop();
      }
      return answer && call.answer(answer);
    } catch (error) {
      if (!(error instanceof Refused)) throw error;
      return call.refuse(error);
    } finally {
      state.untold = false;
    }
  }

  function refuseNow() {
    const { code, message } = state.refuse;
    state.refuse.count -= 1;
    if (state.refuse.count <= 0) state.refuse = null;
    throw new Refused(code, message);
  }

  function permitted(scopes, platform, kind) {
    const permission = PERMISSIONS[platform][kind];
    if (!scopes.includes(permission)) throw new Refused(CODES.NO_PERMISSION, `(#10) This endpoint requires the '${permission}' permission.`, { status: 403 });
  }

  const postOf = (page, id) => {
    const post = posts.get(id);
    return post?.page_id === page.id ? post : null;
  };
  const commentOf = (page, id) => {
    const comment = comments.get(String(id));
    if (comment?.post.page_id !== page.id) throw noObject();
    return comment;
  };

  function readObject({ page, scopes, id, call }) {
    if (id === page.instagram_id) return picked(call, { id, username: page.username }, ['id', 'username']);
    const post = postOf(page, id);
    if (post) return picked(call, asPost(post), listFields(post.platform === FACEBOOK ? 'published_posts' : 'media'));
    const comment = commentOf(page, id);
    permitted(scopes, comment.post.platform, 'read');
    return picked(call, asComment(comment), COMMENT_FIELDS[comment.post.platform]);
  }

  // Facebook: everything under a post with filter=stream, else its first level;
  // or what stands under a comment. Instagram: the first level with its replies.
  function commentList({ page, scopes, id, query, call }) {
    const post = postOf(page, id);
    const { platform } = post || commentOf(page, id).post;
    permitted(scopes, platform, 'read');
    if (!post) return given(call, newestFirst(repliesOf(commentOf(page, id))).map(asComment), platform);
    const all = newestFirst(under(post));
    if (platform === FACEBOOK && query.filter === 'stream') return given(call, all.map(asComment), platform);
    return given(call, all.filter(one => !one.parent_id).map(platform === FACEBOOK ? asComment : withReplies), platform);
  }

  function replyList({ page, scopes, id, call }) {
    const comment = commentOf(page, id);
    if (comment.post.platform !== INSTAGRAM) throw noObject();
    permitted(scopes, INSTAGRAM, 'read');
    return given(call, repliesOf(comment).map(asComment), INSTAGRAM);
  }

  const given = (call, items, platform) => paged(call, { items, sizes: [] }, COMMENT_FIELDS[platform]);

  // A reply to a reply stands under the first-level comment on Facebook.
  function reply({ page, scopes, id, edge, form }) {
    const comment = commentOf(page, id);
    const { platform } = comment.post;
    if (edge !== (platform === FACEBOOK ? 'comments' : 'replies')) throw noObject();
    permitted(scopes, platform, 'answer');
    if (!form.message) throw new Refused(CODES.INVALID_PARAMETER, 'A comment needs a message.');
    if (platform === INSTAGRAM && (comment.parent_id || comment.hidden)) throw new Refused(CODES.INVALID_PARAMETER, 'Only a visible comment of the first level can be replied to.');
    const written = write(comment.post, { parentId: comment.parent_id || comment.id, text: form.message });
    later(() => tell(written, 'add'));
    return { id: written.id };
  }

  function privateReply({ page, scopes, id, form }) {
    if (id !== page.id) throw noObject();
    const comment = commentOf(page, form.recipient?.comment_id);
    permitted(scopes, comment.post.platform, 'message');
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
  function like({ page, scopes, id, query, method }) {
    const atAccount = id === page.instagram_id;
    const comment = commentOf(page, atAccount ? query.comment_id : id);
    if ((comment.post.platform === INSTAGRAM) !== atAccount) throw noObject();
    permitted(scopes, comment.post.platform, 'like');
    comment.liked = method === 'POST';
    return { success: true };
  }

  function hide({ page, scopes, id, query, form }) {
    const comment = commentOf(page, id);
    permitted(scopes, comment.post.platform, 'answer');
    const value = String(comment.post.platform === FACEBOOK ? form.is_hidden : query.hide);
    if (!['true', 'false'].includes(value)) throw new Refused(CODES.INVALID_PARAMETER, 'Nothing to change.');
    if (comment.own) throw new Refused(CODES.INVALID_PARAMETER, "The account's own comment cannot be hidden.");
    comment.hidden = value === 'true';
    later(() => tell(comment, comment.hidden ? 'hide' : 'unhide'));
    return { success: true };
  }

  function remove({ page, scopes, id }) {
    const comment = commentOf(page, id);
    permitted(scopes, comment.post.platform, 'answer');
    erase(comment);
    later(() => tell(comment, 'remove'));
    return { success: true };
  }

  // --- the control API -------------------------------------------------------

  // [status, body] of a call of these, a promise of it, or undefined for any other.
  function control(route, data, params) {
    const bad = message => [400, { error: 'invalid', message }];
    if (route === 'POST /__e2e/posts') {
      const account = String(data.account_id);
      const page = [...pages.values()].find(one => one.id === account || one.instagram_id === account);
      if (!page) return bad('a post needs a known Page or Instagram account');
      const platform = page.id === account ? FACEBOOK : INSTAGRAM;
      const id = String(data.id || (platform === FACEBOOK ? `${page.id}_${nextId()}` : nextId()));
      if (!ID.test(id) || posts.has(id)) return bad('a post needs an id of its own');
      const post = { id, platform, account_id: account, page_id: page.id, text: data.text || 'A post', is_published: data.is_published !== false, created_at: now() };
      posts.set(id, post);
      if (post.is_published) {
        const key = `${account}/${platform === FACEBOOK ? 'published_posts' : 'media'}`;
        const list = lists.get(key) || { items: [], sizes: [] };
        lists.set(key, { ...list, items: [asPost(post), ...list.items] });
      }
      return [201, { id }];
    }
    if (route === 'POST /__e2e/comments') {
      const post = posts.get(String(data.post_id));
      if (!post || !data.text) return bad('a comment needs a known post and a text');
      const parentId = data.parent_id ? String(data.parent_id) : null;
      if (parentId && comments.get(parentId)?.post !== post) return bad('no such comment to answer');
      const comment = write(post, { id: data.id && String(data.id), parentId, from: data.from, text: data.text, createdAt: data.created_at ? Date.parse(data.created_at) : now() });
      return told(201, data.deliver === false ? null : tell(comment, 'add'), { id: comment.id });
    }
    if (route === 'POST /__e2e/actions') {
      if (data.refuse !== undefined) state.refuse = data.refuse && { code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.'), count: Number(data.refuse.count || 1) };
      if (data.silent !== undefined) state.silent = Number(data.silent) || 0;
      return [200, { refuse: state.refuse, silent: state.silent }];
    }
    if (route === 'POST /__e2e/reading') {
      state.unreadable = data.refuse ? { status: 400, code: Number(data.refuse.code), message: String(data.refuse.message || 'Refused.') } : null;
      return [200, { refuse: state.unreadable }];
    }
    if (route === 'GET /__e2e/comments') {
      const post = posts.get(params.get('post_id'));
      if (!post) return bad('no such post');
      const shown = ({ id, parent_id, from, own, text, hidden, liked, private_reply }) => ({ id, parent_id, from, own, text, hidden, liked, private_reply });
      return [200, { comments: under(post).map(shown) }];
    }
    if (route === 'GET /__e2e/webhooks') return [200, { webhooks }];
    return ofComment(route, data, bad);
  }

  // What happens to a comment on Meta's side.
  function ofComment(route, data, bad) {
    if (!['redeliver', 'edit', 'remove', 'answers'].some(name => route === `POST /__e2e/${name}`)) return undefined;
    const comment = comments.get(String(data.comment_id));
    if (!comment) return bad('no such comment');
    if (route === 'POST /__e2e/redeliver') return told(200, tell(comment, 'add', data.ad));
    if (route === 'POST /__e2e/remove') {
      erase(comment);
      return told(200, tell(comment, 'remove'));
    }
    if (!data.text) return bad('a text is needed');
    if (route === 'POST /__e2e/edit') {
      comment.text = data.text;
      return told(200, tell(comment, 'edited'));
    }
    if (!comment.private_reply) return bad('the comment got no private reply to answer');
    const message = { id: `m_${nextId()}`, text: data.text };
    return told(201, tellMessage(comment, message, { echo: false }), { message_id: message.id });
  }

  const told = async (code, delivery, about = {}) => [code, { ...about, status: await delivery }];

  return {
    routeOf,
    control,
    // Why posts cannot be read now: an error of server.mjs, or null.
    unreadable: () => state.unreadable,
    forget: () => { webhooks = []; },
  };
}
