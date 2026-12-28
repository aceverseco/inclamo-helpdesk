// The comments page as the helpdesk and Meta leave it, in the shapes the
// helpdesk gives. Every request goes through `axios`, so nothing a press
// sends can pass unseen.
import { mount } from '@vue/test-utils';
import CommentsPage from '../comments/CommentsPage.vue';
import { flush, RouterLinkStub, SettingsHeaderStub } from './helpers';
import { dialogStubs, FACEBOOK, INSTAGRAM } from './publicationHelpers';

export const access = (overrides = {}) => ({ status: 'ok', missing: [], receive: true, answer: true, private_messages: true, ...overrides });
export const REFUSED = { status: 'permission', missing: ['pages_read_user_content', 'pages_manage_engagement'], receive: false, answer: false, private_messages: true };
export const RECEIVES_ONLY = { status: 'permission', missing: ['pages_manage_engagement'], receive: true, answer: false, private_messages: true };
export const DEAD = { status: 'reconnect', missing: [], receive: false, answer: false, private_messages: false };
export const unread = status => ({ status, missing: [], receive: null, answer: null, private_messages: null });

export const setup = ({ modes, subscription, ...overrides } = {}) => ({
  activated_at: '2026-12-01T10:00:00Z',
  activated_by: { id: 5, name: 'Maya Example' },
  modes: { product_question: 'draft', link_request: 'draft', complaint: 'staff', criticism: 'staff', insult: 'staff', team_request: 'staff', spam: 'skip', ...modes },
  no_answer: 'staff',
  subscription: { status: 'active', problem: null, checked_at: '2026-12-23T09:00:00Z', ...subscription },
  ...overrides,
});

export const facebook = (overrides = {}) => ({ id: FACEBOOK, network: 'facebook', inbox_id: 3, name: 'Example Lamps', access: access(), setup: null, ...overrides });
export const instagram = (overrides = {}) => ({ ...facebook(), id: INSTAGRAM, network: 'instagram', ...overrides });
export const comments = (sources, overrides = {}) => ({ data: { app: true, receiver: true, ai: true, sources, ...overrides } });
// What nobody reads where the AI is off for comments.
export const OF_THE_AI = /\bAI\b|draft|by itself|without a check|no answer/i;

export const startHelpdesk = () => {
  const axios = { get: vi.fn(), post: vi.fn(), put: vi.fn(), patch: vi.fn(), delete: vi.fn() };
  vi.stubGlobal('axios', axios);
  // What was changed, or asked to be: [the address below meta/, what was sent].
  const writes = () => ['post', 'put', 'patch', 'delete'].flatMap(method => axios[method].mock.calls.map(([url, body]) => [url.replace(/^.*\/inclamo\/meta\//, ''), body]));
  // Each reading of the page: whether Meta itself was asked.
  const readings = () => axios.get.mock.calls.map(([, { params }]) => Boolean(params.fresh));
  return { axios, writes, readings };
};

export const showPage = async (options = {}) => {
  const wrapper = mount(CommentsPage, { global: { stubs: { ...dialogStubs, SettingsLayout: false, BaseSettingsHeader: SettingsHeaderStub, RouterLink: RouterLinkStub, WootLoadingState: true } }, attachTo: document.body, ...options });
  await flush();
  return wrapper;
};
export const row = (wrapper, id) => wrapper.find(`[data-testid="comments-source"][data-source="${id}"]`);
// The words as they are read, with a space between what stands apart.
export const textOf = one => {
  const words = [];
  const texts = document.createTreeWalker(one.element, NodeFilter.SHOW_TEXT);
  while (texts.nextNode()) words.push(texts.currentNode.textContent.trim());
  return words.filter(Boolean).join(' ');
};
export const buttonsOf = one => one.findAll('button').map(button => button.text());
// The name a screen reader says, from the elements that make it up.
export const nameOf = element =>
  element
    .attributes('aria-labelledby')
    .split(' ')
    .map(id => document.getElementById(id).textContent.trim())
    .join(' ');
