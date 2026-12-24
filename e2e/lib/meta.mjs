// Meta's side of the end-to-end tests: the stand-in for the Graph API of
// e2e/stand-in-meta/server.mjs, told of the Pages e2e/setup.rb or a test
// connected, of what is published on them, of the comments people write there
// and of what the tokens may do; Facebook's login window; and builders of posts,
// Reels and Instagram media in Meta's own shape.
import { LOGIN_PERMISSIONS, MESSAGING_FIELDS, digest } from '../stand-in-meta/server.mjs';

export { LOGIN_PERMISSIONS, MESSAGING_FIELDS, digest };
// What the comments page asks for beside them.
export const COMMENT_PERMISSIONS = ['pages_read_user_content', 'pages_manage_engagement', 'instagram_manage_comments'];
export const ALL_PERMISSIONS = [...LOGIN_PERMISSIONS, ...COMMENT_PERMISSIONS];

const metaUrl = () => process.env.E2E_META_URL || 'http://stand-in-meta:8093';

async function control(method, path, body) {
  const response = await fetch(`${metaUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in Meta answered ${response.status} to ${path}: ${await response.text()}`);
  return response.json();
}

// The Pages of the "E2E Meta" account (e2e/setup.rb): the agent works in the
// inbox of the first; only the administrator sees the second.
export const LAMPS = { page: '118000000000901', instagram: '17841400000000901', username: 'e2e.lamps' };
export const OUTLET = { page: '118000000000902' };
// A source as the helpdesk names it.
export const facebook = ({ page }) => `facebook:${page}`;
export const instagram = account => `instagram:${account.instagram}`;

// The lists Meta keeps of them, and what is published there: "<id>/<list>" -> { items, sizes }.
const LISTS = [
  [LAMPS.page, 'published_posts'],
  [LAMPS.page, 'video_reels'],
  [LAMPS.instagram, 'media'],
  [OUTLET.page, 'published_posts'],
  [OUTLET.page, 'video_reels'],
];
const published = new Map();

export const meta = {
  // Tells the stand-in of the Pages, with nothing published on them, and forgets
  // the calls of an earlier file. `sizes`: how many posts of the first Page Meta
  // gives in its first answers.
  async start({ sizes = [] } = {}) {
    for (const { page, instagram: account } of [LAMPS, OUTLET]) await control('POST', 'pages', { id: page, token: `e2e-page-token-${page}`, instagram_id: account });
    for (const [id, list] of LISTS) {
      published.set(`${id}/${list}`, { items: [], sizes: id === LAMPS.page && list === 'published_posts' ? sizes : [] });
      await control('POST', 'lists', { id, list, items: [] });
      await meta.answers(id, list, null);
    }
    await meta.forget();
  },
  // Adds what the builders below made to the lists Meta shows it in.
  async publish(...made) {
    const changed = new Map();
    for (const { id, list, item } of made.flatMap(one => one.lists)) {
      const key = `${id}/${list}`;
      if (!published.has(key)) published.set(key, { items: [] });
      published.get(key).items.push(item);
      changed.set(key, { id, list });
    }
    for (const [key, place] of changed) await control('POST', 'lists', { ...place, ...published.get(key) });
  },
  // How a list, or a call about a Page ('debug_token', 'subscribed_apps',
  // 'subscribe') or about comments ('comments', 'reply', 'hide', 'delete'), is
  // answered from now on: 'token', 'permission', 'rate_limit', 'outage', or null
  // for what is published and true. What is written can also be 'refused', or
  // 'lost': it is done, and no answer comes.
  answers: (id, list, answer) => control('POST', 'failing', { id, list, answer }),
  // { requests: [{ method, path, query, form, access, outcome, code }], methods: { GET: n } }
  requests: () => control('GET', 'requests'),
  forget: () => control('DELETE', 'log'),

  // A new Page with an Instagram account linked to it, and its first token.
  async page(name) {
    const page = { name: `${name} ${stamp}`, page: `118${nextId()}`, instagram: `1784${nextId()}`, username: `e2e.shop.${nextId()}`, token: nextToken('page') };
    await control('POST', 'pages', { id: page.page, token: page.token, instagram_id: page.instagram, name: page.name, username: page.username });
    return page;
  },

  // A comment under a publication, from another application than the helpdesk:
  // { by, text, under, written_at, attachment, names }, `by` a person(), 'store'
  // or, left out, someone Meta does not name. Answers its id. Meta dates a
  // comment by the second, so one written now waits for the next: it is newer
  // than everything that happened before it.
  async comment({ id: on }, { by, ...comment }) {
    if (!comment.written_at) await new Promise(resolve => setTimeout(resolve, 1_005 - (Date.now() % 1_000)));
    return (await control('POST', 'comments', { on, by, ...comment })).id;
  },
  // What stands under a publication now: [{ id, under, by, text, hidden }], the oldest first.
  comments: async ({ id }) => (await control('GET', `comments?on=${id}`)).comments,
  change: (id, changes) => control('POST', 'comments/change', { id, ...changes }),
  remove: id => control('POST', 'comments/remove', { id }),
  // Meta's notice of that comment to the helpdesk: { verb, sent_at, source,
  // signed }. Answers the status the helpdesk gave.
  notify: async (id, notice = {}) => (await control('POST', 'deliveries', { id, ...notice })).status,
  // What a Page's token may do from now on: { scopes, targets, is_valid }.
  grant: (token, grants) => control('POST', 'grants', { token, ...grants }),
  // What a person's Facebook login gives, Page by Page: { on, scopes, targets,
  // token }; a Page gets a new token unless one is named. Answers
  // { user_token, tokens }: the person's token and those of the Pages.
  async login(...pages) {
    const user_token = nextToken('person');
    const given = pages.map(({ on, scopes, targets, token = nextToken('page') }) => ({ id: on.page, token, scopes, targets }));
    await control('POST', 'logins', { user_token, pages: given });
    return { user_token, tokens: given.map(one => one.token) };
  },
  // The fields the Page sends the app, and what makes it send others.
  fields: async ({ page }) => (await control('GET', 'subscriptions'))[page],
  subscribe: ({ page }, fields) => control('POST', 'subscriptions', { id: page, fields }),
};

// Facebook's own script and its login window, for `page`: the window answers at
// once with what `gives` last named, a person's token or null for a window that
// was closed. `asked` is what the page asked it for.
export async function facebookLogin(page) {
  const login = { asked: [], token: null, gives: token => { login.token = token; } };
  await page.exposeFunction('e2eFacebookLogin', options => {
    login.asked.push(options);
    return login.token;
  });
  await page.route('https://connect.facebook.net/**', route =>
    route.fulfill({ contentType: 'application/javascript', headers: { 'Access-Control-Allow-Origin': '*' }, body: FACEBOOK_SCRIPT })
  );
  return login;
}
const FACEBOOK_SCRIPT = `window.FB = {
  init() { window.FB.ready = true; },
  AppEvents: { logPageView() {} },
  login(callback, { scope, auth_type }) {
    window.e2eFacebookLogin({ scope: scope.split(','), auth_type }).then(accessToken =>
      callback(accessToken ? { status: 'connected', authResponse: { accessToken } } : { status: 'unknown', authResponse: null }));
  },
};
if (window.fbAsyncInit) window.fbAsyncInit();`;

// Meta's ids are long numbers; these are made up, and unique in the run.
const stamp = String(Date.now()).slice(-9);
let sequence = 0;
const nextId = () => `7${stamp}${String((sequence += 1)).padStart(4, '0')}`;
const nextToken = whose => `e2e-${whose}-token-${nextId()}`;
// Someone who comments. Two of one name are two people.
export const person = name => ({ id: `24${nextId()}`, name });
// Published a moment after the one made before, all within the last hour.
const start = Date.now() - 3_600_000;
let moments = 0;
const nextDate = () => new Date(start + (moments += 1) * 1000);
const metaTime = date => `${date.toISOString().slice(0, 19)}+0000`;
const picture = name => `${metaUrl()}/images/${name}.svg`;

// Each builder returns { key, source, id, caption, link, lists }: `key` is
// "<source>/<publication id>" as the helpdesk names the publication, `link`
// the original's address, `lists` where Meta lists it.

export function facebookPost({ caption, image = 'post', on = LAMPS, date = nextDate() }) {
  const id = `${on.page}_${nextId()}`;
  const link = `https://www.facebook.com/${on.page}/posts/${id.split('_')[1]}`;
  const item = { id, message: caption, created_time: metaTime(date), permalink_url: link, full_picture: image ? picture(image) : undefined };
  return { key: `${facebook(on)}/${id}`, source: facebook(on), id, caption, link, lists: [{ id: on.page, list: 'published_posts', item }] };
}

// A Reel has two ids: the video's, by which it is listed, and its post's,
// which Meta gives without the Page. `alsoPost` lists it among the posts too;
// `postId: null` is a Reel whose post id Meta has not given yet.
export function reel({ caption, image = 'reel', on = LAMPS, published: isPublished = true, alsoPost = false, postId = nextId() }) {
  const video = nextId();
  const id = postId ? `${on.page}_${postId}` : video;
  const created = metaTime(nextDate());
  const path = `/reel/${video}/`;
  const link = `https://www.facebook.com${path}`;
  const item = { id: video, post_id: postId ?? undefined, description: caption, picture: picture(image), created_time: created, permalink_url: path, published: isPublished };
  const lists = [{ id: on.page, list: 'video_reels', item }];
  if (alsoPost) lists.push({ id: on.page, list: 'published_posts', item: { id, message: caption, created_time: created, permalink_url: link, full_picture: picture(image) } });
  return { key: `${facebook(on)}/${id}`, source: facebook(on), id, caption, link, lists };
}

// `product` is Meta's media_product_type: FEED, REELS, STORY or AD.
export function instagramPost({ caption, image = 'photo', on = LAMPS, product = 'FEED', date = nextDate() }) {
  const id = `1790${nextId()}`;
  const link = `https://www.instagram.com/p/e2e${id}/`;
  const item = {
    id, caption, media_type: 'IMAGE', media_product_type: product, media_url: picture(image), permalink: link, timestamp: metaTime(date), username: on.username,
  };
  return { key: `${instagram(on)}/${id}`, source: instagram(on), id, caption, link, lists: [{ id: on.instagram, list: 'media', item }] };
}
