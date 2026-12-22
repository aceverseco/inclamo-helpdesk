// Made-up posts, comments and answers of the Comments section.
export const post = (overrides = {}) => ({
  id: 5,
  platform: 'facebook',
  comment_account_id: 3,
  external_id: '100_5',
  ad: false,
  caption: 'Three lamps for a long evening',
  media_type: 'photo',
  permalink: 'https://www.facebook.com/example/posts/5',
  preview_url: 'https://cdn.example.com/5.jpg',
  posted_at: '2026-12-01T10:00:00Z',
  active_at: '2026-12-20T10:00:00Z',
  product: null,
  counts: { waiting: 2, received: 7, hidden: 1, older: 0 },
  ...overrides,
});

export const lamp = {
  id: 'gid://shopify/Product/11',
  title: 'Desk lamp',
  url: 'https://example-store.com/products/desk-lamp',
  image_url: null,
  confirmed_at: '2026-12-02T10:00:00Z',
  confirmed_by: { id: 1, name: 'Nora Example' },
};

export const comment = (overrides = {}) => ({
  id: 7,
  message_id: 70,
  own: false,
  author_name: 'Maya Example',
  text: 'How much is the lamp?',
  attachment_type: null,
  written_at: '2026-12-20T10:00:00Z',
  edited_at: null,
  state: 'visible',
  liked: false,
  from_ad: false,
  private_message: null,
  actions: ['public_reply', 'private_message', 'hide', 'like', 'delete'],
  refusals: { show: { code: 'not_hidden', message: 'This comment is not hidden.' }, unlike: { code: 'not_liked', message: 'This comment is not liked.' } },
  ...overrides,
});

export const card = (overrides = {}) => ({
  post: post(),
  comments: [comment()],
  private_message: { text_limit: 2000, text_unit: 'characters', button: true },
  ...overrides,
});

export const conversation = (overrides = {}) => ({
  id: 12,
  status: 'open',
  assignee: null,
  commenter: { id: 40, name: 'Maya Example', thumbnail: null },
  comments: 1,
  hidden: 0,
  last_comment: comment(),
  ...overrides,
});

export const draft = (overrides = {}) => ({
  text: 'Hello! Here is the product you asked about: Desk lamp, $49.00.',
  link: 'https://example-store.com/products/desk-lamp',
  text_unit: 'characters',
  text_limit: 1800,
  product: { id: 'gid://shopify/Product/11', title: 'Desk lamp', image_url: null, price: { amount: '49.0', currency: 'USD', from: false }, available_for_sale: true },
  ...overrides,
});

export const refusal = (message, extra = {}, status = 422) => Object.assign(new Error('refused'), { response: { status, data: { error: 'code', message, ...extra } } });
