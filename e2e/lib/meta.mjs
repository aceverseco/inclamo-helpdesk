// Meta's side of the end-to-end tests: the stand-in Meta of
// e2e/stand-in-meta/server.mjs, which answers the Comments section's calls with
// the Page, posts and comments a test gives it, sends its webhook events signed
// with the stack's app secret, and tells what stands under a post. The store of
// these tests and its connected Page are made by e2e/setup.rb: Meta's sign-in
// window, which connects a Page, is never opened.
const metaUrl = () => process.env.E2E_META_URL || 'http://stand-in-meta:8093';

// The same ids and token as in e2e/setup.rb; all made up.
export const COMMENTS_ACCOUNT = 'E2E Comments';
export const PAGE = {
  id: '100000000000990',
  name: 'E2E Comments Page',
  access_token: 'e2e-page-token',
  instagram: { id: '17840000000000990', username: 'e2e.comments' },
};

async function control(method, path, body) {
  const response = await fetch(`${metaUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in Meta answered ${response.status} to ${path}: ${await response.text()}`);
  return response.status === 204 ? null : response.json();
}

export const meta = {
  // { configured }: whether the stand-in holds the stack's app secret.
  status: () => control('GET', 'status'),
  page: () => control('POST', 'pages', PAGE),
  // A post of the Page, or a media of its Instagram account; `ad` was never published as a post: its id.
  post: async (platform, text, { ad = false } = {}) =>
    (await control('POST', 'posts', { account_id: platform === 'facebook' ? PAGE.id : PAGE.instagram.id, text, is_published: !ad })).id,
  // A comment under it: { id, status }. The account's own without `from`;
  // options: parent_id, created_at, deliver (false: only a poll finds it).
  comment: (postId, from, text, options = {}) => control('POST', 'comments', { post_id: postId, from, text, ...options }),
  // The same event again; `ad` ({ id, media_id }) as Instagram sends it for a post that runs as an ad.
  redeliver: (commentId, ad) => control('POST', 'redeliver', { comment_id: commentId, ad }),
  // Its author deleted it.
  remove: commentId => control('POST', 'remove', { comment_id: commentId }),
  // The person answered the private message.
  answers: (commentId, text) => control('POST', 'answers', { comment_id: commentId, text }),
  // How actions are taken from now on: { refuse: { code, message, count } | null, silent: number }.
  actions: setting => control('POST', 'actions', setting),
  // Whether the account can be read and subscribed: { code, message } of the refusal, or null.
  reading: refuse => control('POST', 'reading', { refuse }),
  // What stands under a post now: [{ id, parent_id, from, own, text, hidden, liked, private_reply }].
  comments: async postId => (await control('GET', `comments?post_id=${postId}`)).comments,
  // The calls the helpdesk made: [{ method, path, outcome, code }], never a token.
  requests: async () => (await control('GET', 'requests')).requests,
};

// People are ids on Meta; these are made up, and unique in the run.
const stamp = String(Date.now()).slice(-9);
let sequence = 0;
export const person = name => ({ id: `5${stamp}${String((sequence += 1)).padStart(5, '0')}`, name });
