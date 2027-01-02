// Public questions and reviews in the shapes the helpdesk gives them, and the page
// that shows them. Every request goes through `axios`, so nothing a press sends
// can pass unseen.
import { mount } from '@vue/test-utils';
import PublicTextsPage from '../publicTexts/PublicTextsPage.vue';
import { flush, RouterLinkStub } from './helpers';
import { dialogStubs } from './publicationHelpers';

export const shop = (overrides = {}) => ({ id: 7, name: 'Example Shop', platform: 'rozetka', title: 'Rozetka', inbox_id: 3, status: 'connected', right_missing: false, problems: [], ...overrides });

export const question = (id, overrides = {}) => ({
  id,
  kind: 'question',
  shop: { id: 7, name: 'Example Shop', platform: 'rozetka', title: 'Rozetka', inbox_id: 3 },
  subject: { id: '501', title: 'Brass lamp', url: 'https://rozetka.com.ua/ua/501/p501/' },
  waits: true,
  author_name: 'Pat Example',
  text: `Question ${id}`,
  details: {},
  written_at: '2026-12-28T09:00:00Z',
  last_written_at: '2026-12-28T09:00:00Z',
  answer_state: null,
  ...overrides,
});
export const shopReview = (id, overrides = {}) => question(id, { kind: 'shop_review', subject: null, text: `Review ${id}`, ...overrides });

export const said = (id, overrides = {}) => ({
  id,
  author: 'buyer',
  author_name: 'Pat Example',
  here: false,
  erased: false,
  text: `Text ${id}`,
  details: {},
  state: 'published',
  reason: null,
  written_at: '2026-12-28T09:00:00Z',
  ...overrides,
});
export const answered = (id, overrides = {}) => said(id, { author: 'shop', author_name: 'Mary Example', here: true, text: `Answer ${id}`, state: 'in_review', ...overrides });

// Stands for the texts as they are shown: here one can read what it says.
const seen = texts => texts.map(({ id, state }) => `${id} ${state}`).join(', ');

// An entry with its texts; `problem` is why it cannot be answered.
export const opened = (row, texts, { problem = null, ...overrides } = {}) => ({ ...row, texts, answer: { allowed: !problem, problem }, seen: seen(texts), ...overrides });

export const page = (entries, overrides = {}) => ({ data: { entries, waiting: entries.filter(({ waits }) => waits).length, next: null, shops: [shop()], ...overrides } });

// A refusal in the helpdesk's own words.
export const refused = (status, error, data = {}) => Object.assign(new Error(error), { response: { status, data: { error, message: `Said by the helpdesk: ${error}`, ...data } } });

export const startHelpdesk = () => {
  const list = vi.fn();
  const entry = vi.fn();
  const answer = vi.fn();
  const axios = {
    get: vi.fn((url, { params } = {}) => {
      const [, id] = url.match(/\/public-texts\/(\d+)$/) || [];
      return id ? entry(Number(id)) : list(JSON.parse(JSON.stringify(params)));
    }),
    post: vi.fn((url, body) => answer(Number(url.match(/\/public-texts\/(\d+)\/answers$/)[1]), JSON.parse(JSON.stringify(body)))),
  };
  vi.stubGlobal('axios', axios);
  return { list, entry, answer };
};

export const showPage = async () => {
  const wrapper = mount(PublicTextsPage, { global: { stubs: { ...dialogStubs, RouterLink: RouterLinkStub } }, attachTo: document.body });
  await flush();
  return wrapper;
};
