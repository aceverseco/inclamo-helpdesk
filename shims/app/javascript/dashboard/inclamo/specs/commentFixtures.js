// Made-up posts, comments and answers of the Comments section.

// What is chosen for a post, as its publication keeps it.
const unbound = { revision: 0, product: null, url: null, updated_at: null, updated_by: null };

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
  binding: unbound,
  counts: { waiting: 2, received: 7, hidden: 1, older: 0 },
  ...overrides,
});

export const lamp = {
  id: 'gid://shopify/Product/11',
  title: 'Desk lamp',
  online_store_url: 'https://example-store.com/products/desk-lamp',
  image_url: null,
  state: 'active',
};

export const bound = (choice = { product: lamp }) => ({
  ...unbound,
  revision: 1,
  updated_at: '2026-12-02T10:00:00Z',
  updated_by: { id: 1, name: 'Nora Example' },
  ...choice,
});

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
  private_message: { text_limit: 2000, text_unit: 'characters' },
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

// --- the AI agent in the comments ---

export const proposal = (overrides = {}) => ({
  id: 31,
  state: 'draft',
  action: 'reply',
  category: 'product_question',
  language: 'en',
  comment_id: 7,
  message_id: 70,
  conversation_id: 12,
  platform: 'facebook',
  post: { id: 5, caption: 'Three lamps for a long evening' },
  author_name: 'Maya Example',
  comment: { text: 'How much is the lamp?', attachment_type: null, written_at: '2026-12-20T10:00:00Z' },
  text: 'It is £49 and in stock.',
  sent_text: null,
  edited: false,
  introduction: null,
  marker: '(AI assistant)',
  product: null,
  reason: null,
  refusal: null,
  decided_by: null,
  decided_at: null,
  created_at: '2026-12-20T10:01:00Z',
  ...overrides,
});

export const agentMode = (overrides = {}) => ({
  category: 'praise',
  mode: 'auto',
  automatic_replies: false,
  drafts: { decided: 20, unedited: 18, needed: 50 },
  automatic_replies_offered: false,
  changed_by: null,
  changed_at: null,
  ...overrides,
});

export const agentOverview = (overrides = {}) => ({
  enabled: true,
  available: true,
  changed_by: { id: 1, name: 'Nora Example' },
  changed_at: '2026-12-19T10:00:00Z',
  modes: [agentMode({ category: 'spam' }), agentMode(), agentMode({ category: 'complaint', mode: 'team_only' })],
  turns: [
    { kind: 'turns_hour', used: 12, limit: 100 },
    { kind: 'turns_day', used: 80, limit: 500 },
  ],
  stops: [],
  ...overrides,
});
