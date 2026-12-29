// The section beside a conversation on a marketplace, as the panel's answer
// chooses and fills it, in both languages. Which section stands where:
// externalChannels.spec.js.
import { mount, enableAutoUnmount } from '@vue/test-utils';
import OrdersSection from '../components/OrdersSection.vue';
import InclamoAPI from '../api';
import { clearCommerce } from '../widgets/commerce';
import { setLanguage } from '../i18n';
import { stubs, agent, flush } from './helpers';
import { byId } from './publicationHelpers';
enableAutoUnmount(afterEach);

vi.mock('../api', () => ({ default: { getPanel: vi.fn() } }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ getters: {} }) }));

const ORDER = { type: 'order', id: '1047', title: null, url: 'https://my.prom.ua/cms/order/edit/1047' };
const PRODUCT = { type: 'product', id: '88', title: 'Example Lamp', url: null };
const ADVERT = { type: 'advert', id: '6101', title: 'Example Lamp', url: 'https://www.olx.ua/d/uk/obyavlenie/example-lamp-ID6101.html' };
const ON_OLX = { platform: 'olx', title: 'OLX' };

const show = async (subject, marketplace = {}) => {
  InclamoAPI.getPanel.mockResolvedValue({
    data: {
      state: 'marketplace',
      viewer: agent,
      connection: { connected: true, status: 'working' },
      marketplace: { platform: 'prom', title: 'Prom.ua', counterpart: 'buyer', subject, ...marketplace },
    },
  });
  const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs } });
  await flush();
  const section = byId(wrapper, 'inclamo-marketplace-section');
  return { section, subject: byId(section, 'inclamo-marketplace-subject'), counterpart: byId(section, 'inclamo-marketplace-counterpart') };
};

beforeEach(() => {
  vi.clearAllMocks();
  clearCommerce();
});
afterEach(() => setLanguage('en'));

const WORDS = {
  en: {
    order: 'Prom.ua: order 1047',
    product: 'Prom.ua: product Example Lamp',
    productNumber: 'Prom.ua: product 88',
    advert: 'OLX: advert "Example Lamp"',
    advertNumber: 'OLX: advert 6101',
    platform_operator: "The marketplace's operator writes here, not the buyer.",
    platform_support: "The marketplace's support writes here, not the buyer.",
    refused: 'Prom.ua no longer accepts the key. Messages do not come in and replies do not leave until an administrator enters a new one.',
    ends: {
      14: 'The Prom.ua key ends in 14 days. An administrator should replace it.',
      2: 'The Prom.ua key ends in 2 days. An administrator should replace it.',
      1: 'The Prom.ua key ends tomorrow. An administrator should replace it.',
      0: 'The Prom.ua key ends today. An administrator should replace it.',
      '-1': 'By the date entered with it, the Prom.ua key has ended. An administrator should replace it.',
    },
  },
  uk: {
    order: 'Prom.ua: замовлення 1047',
    product: 'Prom.ua: товар Example Lamp',
    productNumber: 'Prom.ua: товар 88',
    advert: 'OLX: оголошення «Example Lamp»',
    advertNumber: 'OLX: оголошення 6101',
    platform_operator: 'Тут пише оператор маркетплейсу, а не покупець.',
    platform_support: 'Тут пише підтримка маркетплейсу, а не покупець.',
    refused: 'Prom.ua більше не приймає ключ. Повідомлення не надходять і відповіді не надсилаються, доки адміністратор не введе новий.',
    ends: {
      14: 'Ключ Prom.ua діє ще 14 днів. Адміністратору слід його замінити.',
      2: 'Ключ Prom.ua діє ще 2 дні. Адміністратору слід його замінити.',
      1: 'Термін дії ключа Prom.ua закінчується завтра. Адміністратору слід його замінити.',
      0: 'Термін дії ключа Prom.ua закінчується сьогодні. Адміністратору слід його замінити.',
      '-1': 'За вказаною датою термін дії ключа Prom.ua минув. Адміністратору слід його замінити.',
    },
  },
};

describe.each(Object.entries(WORDS))('the section of a marketplace conversation (%s)', (language, words) => {
  beforeEach(() => setLanguage(language));

  it('names the marketplace and the order, and opens the order there in a new tab', async () => {
    const { section, subject } = await show(ORDER);

    expect([section.attributes('data-platform'), section.text()]).toEqual(['prom', words.order]);
    expect(subject.element.tagName).toBe('A');
    expect(subject.attributes()).toMatchObject({ href: ORDER.url, target: '_blank' });
    expect(subject.attributes('rel').split(' ')).toContain('noopener');
  });

  it('names a product by its title, else by its number, as plain text where the marketplace has no address for it', async () => {
    const titled = await show(PRODUCT);
    expect([titled.section.text(), titled.section.find('a').exists()]).toEqual([words.product, false]);

    clearCommerce();
    expect((await show({ ...PRODUCT, title: null })).section.text()).toBe(words.productNumber);
  });

  it('names an advert by its title and opens it, else by its number', async () => {
    const titled = await show(ADVERT, ON_OLX);
    expect([titled.section.text(), titled.subject.attributes('href')]).toEqual([words.advert, ADVERT.url]);

    clearCommerce();
    const deleted = await show({ ...ADVERT, title: null, url: null }, ON_OLX);
    expect([deleted.section.text(), deleted.section.find('a').exists()]).toEqual([words.advertNumber, false]);
  });

  it('names the site of a marketplace that has several, with a subject and without one', async () => {
    const about = await show(ORDER, { title: 'Bigl' });
    expect([about.section.attributes('data-platform'), about.section.text()]).toEqual(['prom', words.order.replace('Prom.ua', 'Bigl')]);

    clearCommerce();
    expect((await show(null, { title: 'Bigl' })).section.text()).toBe('Bigl');
  });

  it.each(['platform_operator', 'platform_support'])('says that the buyer is not on the other side: %s', async counterpart => {
    expect((await show(ORDER, { counterpart })).counterpart.text()).toBe(words[counterpart]);
  });

  it.each(Object.keys(WORDS.en.ends))('says when the key of the shop ends: in %s days', async days => {
    const { section } = await show(ORDER, { key_ends_in_days: Number(days) });

    expect(byId(section, 'inclamo-marketplace-key').text()).toBe(words.ends[days]);
  });

  it('says that the marketplace refuses the key, and no more of its end', async () => {
    const { section } = await show(ORDER, { key_refused: true });

    expect(byId(section, 'inclamo-marketplace-key').text()).toBe(words.refused);
    expect(section.text()).toContain(words.order);
  });
});

it('shows nothing of the store and offers nothing to do', async () => {
  const { section } = await show(ORDER);

  expect(section.findAll('button, input')).toEqual([]);
  expect(section.element.parentElement.querySelector('[data-testid="inclamo-orders-section"]')).toBeNull();
  expect(InclamoAPI.getPanel).toHaveBeenCalledTimes(1);
});

it.each([
  ['nothing', null],
  ['a kind alone', { type: 'order', id: null, title: null, url: null }],
  ['an address alone', { type: 'order', id: null, title: null, url: ORDER.url }],
])('names only the marketplace when it knows of the subject: %s', async (_, subject) => {
  const { section } = await show(subject);

  expect([section.text(), section.find('a').exists()]).toEqual(['Prom.ua', false]);
});

it.each(['http://my.prom.ua/cms/order/edit/1047', 'javascript:alert(1)', '//my.prom.ua/1047', '/cms/order/edit/1047', ''])('does not follow the address "%s"', async url => {
  const { section } = await show({ ...ORDER, url });

  expect([section.text(), section.find('a').exists()]).toEqual(['Prom.ua: order 1047', false]);
});

it('names what it has no word for as the marketplace does', async () => {
  expect((await show({ type: 'something_new', id: '5', title: 'Example Lamp, almost new', url: null })).section.text()).toBe('Prom.ua: Example Lamp, almost new');
  clearCommerce();
  expect((await show({ type: 'something_new', id: '5', title: null, url: null })).section.text()).toBe('Prom.ua: 5');
});

it('shows a title as it was written, markup and braces included', async () => {
  const { section } = await show({ ...PRODUCT, title: '<img src=x> {platform}' });

  expect(section.text()).toBe('Prom.ua: product <img src=x> {platform}');
  expect(section.find('img').exists()).toBe(false);
});
