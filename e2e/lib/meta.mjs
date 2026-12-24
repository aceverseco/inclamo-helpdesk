// Meta's side of the end-to-end tests: the stand-in for the Graph API of
// e2e/stand-in-meta/server.mjs, told of the Pages e2e/setup.rb connected and
// of what is published on them, and builders of posts, Reels and Instagram
// media in Meta's own shape.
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
export const LAMPS = { page: '118000000000901', instagram: '17841400000000901' };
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
  // Tells the stand-in of the Pages, with nothing published on them. `sizes`:
  // how many posts of the first Page Meta gives in its first answers.
  async start({ sizes = [] } = {}) {
    for (const { page, instagram: account } of [LAMPS, OUTLET]) await control('POST', 'pages', { id: page, token: `e2e-page-token-${page}`, instagram_id: account });
    for (const [id, list] of LISTS) {
      published.set(`${id}/${list}`, { items: [], sizes: id === LAMPS.page && list === 'published_posts' ? sizes : [] });
      await control('POST', 'lists', { id, list, items: [] });
      await meta.answers(id, list, null);
    }
  },
  // Adds what the builders below made to the lists Meta shows it in.
  async publish(...made) {
    const changed = new Set();
    for (const { id, list, item } of made.flatMap(one => one.lists)) {
      published.get(`${id}/${list}`).items.push(item);
      changed.add(`${id}/${list}`);
    }
    for (const [id, list] of LISTS.filter(entry => changed.has(entry.join('/')))) await control('POST', 'lists', { id, list, ...published.get(`${id}/${list}`) });
  },
  // How a list is answered from now on: 'token', 'permission', 'rate_limit',
  // 'outage', or null for what is published.
  answers: (id, list, answer) => control('POST', 'failing', { id, list, answer }),
  // { requests: [{ method, path, query, outcome, code }], methods: { GET: n } }
  requests: () => control('GET', 'requests'),
};

// Meta's ids are long numbers; these are made up, and unique in the run.
const stamp = String(Date.now()).slice(-9);
let sequence = 0;
const nextId = () => `7${stamp}${String((sequence += 1)).padStart(4, '0')}`;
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
export function instagramPost({ caption, image = 'photo', on = LAMPS, product = 'FEED' }) {
  const id = `1790${nextId()}`;
  const link = `https://www.instagram.com/p/e2e${id}/`;
  const item = {
    id, caption, media_type: 'IMAGE', media_product_type: product, media_url: picture(image), permalink: link, timestamp: metaTime(nextDate()), username: 'e2e.lamps',
  };
  return { key: `${instagram(on)}/${id}`, source: instagram(on), id, caption, link, lists: [{ id: on.instagram, list: 'media', item }] };
}
