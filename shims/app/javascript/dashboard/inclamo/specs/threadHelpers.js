// Threads of comments in the shapes the helpdesk gives them, and the page that
// shows them. Every request goes through `axios`, so nothing a press sends can
// pass unseen.
import { mount } from '@vue/test-utils';
import CommentThreadsPage from '../comments/threads/CommentThreadsPage.vue';
import { flush, RouterLinkStub } from './helpers';
import { byId, choice, dialogStubs, FACEBOOK, INSTAGRAM, publication } from './publicationHelpers';

export const source = (overrides = {}) => ({ id: FACEBOOK, network: 'facebook', name: 'Example Lamps', inbox_id: 3, refreshed_at: '2026-12-23T09:00:00Z', problem: null, ...overrides });
export const instagramSource = (overrides = {}) => source({ id: INSTAGRAM, network: 'instagram', ...overrides });

export const comment = (id, overrides = {}) => ({
  id,
  kind: 'question',
  own: false,
  author_name: 'Maya Example',
  text: `Question ${id}`,
  attachment_type: null,
  permalink: `https://www.facebook.com/comment/${id}`,
  written_at: `2026-12-23T09:${String(id).padStart(2, '0')}:00Z`,
  state: 'visible',
  answered_at: null,
  parent_id: null,
  reply_place: { under_id: id, prefix: null, hidden: false },
  sent_by: null,
  pending: null,
  ...overrides,
});
export const storeReply = (id, overrides = {}) =>
  comment(id, { kind: 'store', own: true, author_name: 'Example Lamps', text: `Answer ${id}`, sent_by: { id: 5, name: 'Olena Example' }, ...overrides });

const lastOf = comments => {
  const { text = null, attachment_type: attachment = null, own = false, state = 'visible' } = comments.at(-1) || {};
  return { text, attachment_type: attachment, own, state };
};
export const summary = (id, overrides = {}) => ({
  id,
  source: FACEBOOK,
  network: 'facebook',
  account_name: 'Example Lamps',
  author: { name: 'Maya Example' },
  status: 'needs_reply',
  last_comment: lastOf([comment(id)]),
  last_comment_at: `2026-12-23T09:${String(id).padStart(2, '0')}:00Z`,
  post: { ref: 'ref-p1', publication: publication('p1', { binding: choice() }) },
  ...overrides,
});
export const detail = (id, comments, overrides = {}) => ({ ...summary(id, { last_comment: lastOf(comments) }), comments, answer: { allowed: true, problem: null }, ...overrides });

// A thread of an account with an AI service, and what the AI has drafted in it.
// Whatever else a thread is made of goes in as `overrides`.
export const MARKER = '(AI assistant)';
export const aiDraft = (targetId, overrides = {}) => ({
  turn_id: 70 + targetId,
  target_id: targetId,
  text: 'It is 40 cm high.',
  marker: MARKER,
  category: 'product_question',
  state: 'draft',
  due_at: null,
  problem: null,
  ...overrides,
});
export const withAi = (overrides = {}) => ({
  ai: { available: true, problem: null },
  owner: { kind: 'ai', id: null, name: null },
  urgent: false,
  handoff_reason: null,
  ai_left: null,
  draft: null,
  ...overrides,
});
export const heldBy = (id, name) => ({ owner: { kind: 'person', id, name } });

export const counts = (overrides = {}) => ({ all: 0, needs_reply: 0, drafts: 0, handed: 0, answered: 0, hidden: 0, ...overrides });
export const page = (threads, overrides = {}) => ({ data: { threads, counts: counts({ all: threads.length }), next: null, sources: [source()], ...overrides } });
export const onNetwork = (network, id) => ({ network, source: network === 'instagram' ? INSTAGRAM : FACEBOOK, post: { ref: `ref-${id}`, publication: publication(id, { network }) } });

// A refusal in the helpdesk's own words.
export const refused = (status, error, message = `Said by the helpdesk: ${error}`) => Object.assign(new Error(error), { response: { status, data: { error, message } } });

// Meta's answer to a refresh. `readAt` is when the comments were read last:
// the time of the list means that they were not read this time.
export const refreshed = (readAt, overrides = {}) => ({ data: { sources: [source, instagramSource].map(one => one({ refreshed_at: readAt, ...overrides })) } });

export const startHelpdesk = () => {
  const reads = { list: vi.fn(), thread: vi.fn(), binding: vi.fn() };
  const refresh = vi.fn().mockResolvedValue(refreshed('2026-12-23T09:59:00Z'));
  const act = vi.fn();
  const axios = {
    get: vi.fn((url, { params } = {}) => {
      const [, id] = url.match(/\/comment-threads\/(\d+)$/) || [];
      if (id) return reads.thread(Number(id));
      return url.endsWith('/binding') ? reads.binding(params) : reads.list(JSON.parse(JSON.stringify(params)));
    }),
    // act(what, the comment, thread or draft, what was sent): what it answers is the action's answer.
    post: vi.fn((url, body) => {
      if (url.endsWith('/comment-threads/refresh')) return refresh(body.source);
      const [, id, what] = url.match(/\/comment-(?:items|threads|turns)\/(\d+)\/(replies|hide|show|take|return|draft|approve|reject)$/) || [];
      return act(what, Number(id), body && JSON.parse(JSON.stringify(body)));
    }),
    delete: vi.fn(url => act('delete', Number(url.match(/\/comment-items\/(\d+)$/)[1]))),
    put: vi.fn(),
    patch: vi.fn(),
  };
  vi.stubGlobal('axios', axios);
  return { ...reads, refresh, act, axios };
};

export const showPage = async () => {
  const wrapper = mount(CommentThreadsPage, { global: { stubs: { ...dialogStubs, RouterLink: RouterLinkStub } }, attachTo: document.body });
  await flush();
  return wrapper;
};

export const item = (wrapper, id) => wrapper.find(`[data-testid="comment-item"][data-comment="${id}"]`);
export const press = async one => {
  one.element.focus();
  one.element.click();
  await flush();
};
export const pressIn = (wrapper, id, button) => press(byId(item(wrapper, id), button));
export const write = async (wrapper, text) => {
  await byId(wrapper, 'comment-text').setValue(text);
};
export const written = wrapper => byId(wrapper, 'comment-text').element.value;
// What the helpdesk has now, as the next reading of the thread finds it.
export const becomes = async (helpdesk, thread) => {
  helpdesk.thread.mockResolvedValue({ data: thread });
  document.dispatchEvent(new Event('visibilitychange'));
  await flush();
};
