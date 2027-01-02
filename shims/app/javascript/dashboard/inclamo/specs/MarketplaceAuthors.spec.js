// Who writes in a conversation on a marketplace that does not say whose side an
// author is on, in the section beside it and in both languages: what an
// administrator can correct and an agent only sees.
import { mount, enableAutoUnmount } from '@vue/test-utils';
import OrdersSection from '../components/OrdersSection.vue';
import InclamoAPI from '../api';
import { clearCommerce } from '../widgets/commerce';
import { setLanguage } from '../i18n';
import { stubs, admin, agent, flush } from './helpers';
import { allById, byId, later, refusal } from './publicationHelpers';
enableAutoUnmount(afterEach);

vi.mock('../api', () => ({ default: { getPanel: vi.fn() } }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ getters: {} }) }));

const OPERATOR = { message_id: 71, name: 'Olena Operator', shop: false };
const COLLEAGUE = { message_id: 72, name: 'Kim Colleague', shop: true };
const AUTHORS = 'marketplaces/connections/5/authors';

let put;
const panelOf = (authors, viewer) => ({
  data: {
    state: 'marketplace',
    viewer,
    connection: { connected: false },
    marketplace: {
      platform: 'epicentr',
      title: 'Epicentr',
      counterpart: 'platform_operator',
      subject: { type: 'order', id: '1047', title: null, url: null },
      ...(authors && { connection_id: 5, authors }),
    },
  },
});
const show = async (authors, viewer = admin) => {
  InclamoAPI.getPanel.mockResolvedValue(panelOf(authors, viewer));
  const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs }, attachTo: document.body });
  await flush();
  const all = id => allById(wrapper, `inclamo-marketplace-${id}`);
  return {
    wrapper,
    find: id => byId(wrapper, `inclamo-marketplace-${id}`),
    sides: () => all('author-side').map(one => one.text()),
    marks: () => all('author-mark').map(one => one.text()),
    press: async index => {
      const { element } = all('author-mark')[index];
      element.focus();
      element.click();
      await flush();
    },
  };
};
const written = () => put.mock.calls.map(([url, body]) => [url.replace(/^.*\/inclamo\//, ''), body]);

beforeEach(() => {
  vi.clearAllMocks();
  clearCommerce();
  put = vi.fn().mockResolvedValue({ data: {} });
  vi.stubGlobal('axios', { put });
});
afterEach(() => {
  setLanguage('en');
  vi.unstubAllGlobals();
});

const WORDS = {
  en: {
    subject: 'Epicentr: order 1047',
    counterpart: "An operator of Epicentr's call centre writes here, not the buyer. The buyer does not see your replies: the operator passes on what is needed.",
    title: 'Who writes here',
    sides: ['Olena Operator is the operator', 'Kim Colleague is from our shop'],
    others: ['Olena Operator is from our shop', 'Kim Colleague is the operator'],
    done: "From now on comments by Olena Operator are shown as the shop's.",
    failed: 'The change was not saved.',
  },
  uk: {
    subject: 'Епіцентр: замовлення 1047',
    counterpart: 'Тут пише оператор кол-центру Епіцентру, а не покупець. Покупець не бачить ваших відповідей: потрібне йому передає оператор.',
    title: 'Хто тут пише',
    sides: ['Olena Operator оператор', 'Kim Colleague з нашого магазину'],
    others: ['Olena Operator з нашого магазину', 'Kim Colleague оператор'],
    done: 'Відтепер коментарі Olena Operator показуємо як відповіді магазину.',
    failed: 'Зміну не збережено.',
  },
};

describe.each(Object.entries(WORDS))('who writes here (%s)', (language, words) => {
  beforeEach(() => setLanguage(language));

  it('is said of everybody, and an administrator can say otherwise', async () => {
    const section = await show([OPERATOR, COLLEAGUE]);

    expect([section.find('subject').text(), section.find('counterpart').text()]).toEqual([words.subject, words.counterpart]);
    expect(document.getElementById(section.find('authors').attributes('aria-labelledby')).textContent).toBe(words.title);
    expect([section.sides(), section.marks()]).toEqual([words.sides, words.others]);
  });

  it('is only shown to an agent', async () => {
    const section = await show([OPERATOR, COLLEAGUE], agent);

    expect([section.sides(), section.marks()]).toEqual([words.sides, []]);
  });

  it('is marked by a message, and says what follows from it', async () => {
    const section = await show([OPERATOR, COLLEAGUE]);
    InclamoAPI.getPanel.mockResolvedValue(panelOf([{ ...OPERATOR, message_id: 75, shop: true }, COLLEAGUE], admin));

    await section.press(0);

    expect(written()).toEqual([[AUTHORS, { message_id: 71, shop: true }]]);
    expect(section.sides()).toEqual([words.others[0], words.sides[1]]);
    expect(section.find('authors').find('[role="status"]').text()).toBe(words.done);
    expect(document.activeElement.dataset.testid).toBe('inclamo-marketplace-author-mark');
  });

  it('says that a change was not saved, and shows things as they are', async () => {
    const section = await show([OPERATOR]);
    put.mockRejectedValue(refusal(404));

    await section.press(0);

    expect([section.find('authors-failed').text(), section.find('authors-done').exists()]).toEqual([words.failed, false]);
    expect(section.sides()).toEqual([words.sides[0]]);
  });
});

it('takes a mark back', async () => {
  const section = await show([OPERATOR, COLLEAGUE]);

  await section.press(1);

  expect(written()).toEqual([[AUTHORS, { message_id: 72, shop: false }]]);
  expect(section.find('authors-done').exists()).toBe(false);
});

it('sends one change at a time', async () => {
  const section = await show([OPERATOR, COLLEAGUE]);
  const answer = later();
  put.mockReturnValue(answer.promise);

  await section.press(0);
  await section.press(1);
  expect(written()).toHaveLength(1);
  answer.resolve({ data: {} });
  await flush();
  await section.press(1);

  expect(written()).toHaveLength(2);
});

it.each([
  ['the marketplace says it', undefined],
  ['nobody has written', []],
])('is no question where %s', async (_, authors) => {
  expect((await show(authors)).find('authors').exists()).toBe(false);
});
