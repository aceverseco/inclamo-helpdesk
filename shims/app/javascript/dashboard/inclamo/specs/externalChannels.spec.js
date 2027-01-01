import { mount, enableAutoUnmount } from '@vue/test-utils';
import OrdersSection from '../components/OrdersSection.vue';
import MarketplaceSection from '../components/MarketplaceSection.vue';
import TiktokShopSection from '../components/TiktokShopSection.vue';
import InclamoAPI from '../api';
import { tiktokShopApi } from '../tiktokShop';
import { channelOf, earlySection, externalSection } from '../externalChannels';
import { clearCommerce } from '../widgets/commerce';
import { stubs, agent, flush } from './helpers';
import { byId, later } from './publicationHelpers';
enableAutoUnmount(afterEach);

vi.mock('../tiktokShop', () => ({ tiktokShopApi: { panel: vi.fn(), order: vi.fn(), products: vi.fn(), sendCard: vi.fn() } }));
vi.mock('../api', () => ({
  default: { getPanel: vi.fn(), lookup: vi.fn(), chooseCustomer: vi.fn(), markOrder: vi.fn(), clearOrder: vi.fn() },
}));

// The dashboard's store, reduced to the one conversation it holds.
const dashboard = { conversation: null };
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ getters: { getConversationById: id => (dashboard.conversation?.id === id ? dashboard.conversation : null) } }),
}));

const TIKTOK = '[data-testid="inclamo-tiktok-shop-section"]';
const STORE = '[data-testid="inclamo-orders-section"]';
const conversationOf = channel => ({ id: 12, custom_attributes: channel ? { inclamo_channel: channel } : {} });
const show = async () => {
  const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs } });
  await flush();
  return wrapper;
};

describe('externalChannels', () => {
  it('names the section of a state the panel answers, and none for one it does not know', () => {
    expect([externalSection('tiktok_shop'), externalSection('marketplace')]).toEqual([TiktokShopSection, MarketplaceSection]);
    ['matched', 'not_connected', 'whatsapp', 'constructor', '', null, undefined].forEach(value => expect(externalSection(value)).toBeNull());
  });

  it('reads the channel a conversation says it came by', () => {
    expect(channelOf(conversationOf('tiktok_shop'))).toBe('tiktok_shop');
    [conversationOf(null), {}, null, undefined].forEach(conversation => expect(channelOf(conversation)).toBeNull());
  });
});

it('shows a section before the panel has answered only where it reads its own data', () => {
  expect(earlySection(conversationOf('tiktok_shop'))).toBe(TiktokShopSection);
  ['prom', 'marketplace', null].forEach(channel => expect(earlySection(conversationOf(channel))).toBeNull());
});

describe('OrdersSection of an external channel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    clearCommerce();
    dashboard.conversation = null;
    tiktokShopApi.panel.mockResolvedValue({ data: { state: 'ready', connection: { status: 'connected' }, orders: [], card_order: null } });
  });

  it("shows the platform's section when the panel names it, with nothing written on the conversation", async () => {
    dashboard.conversation = conversationOf(null);
    InclamoAPI.getPanel.mockResolvedValue({ data: { state: 'tiktok_shop', viewer: agent, connection: { connected: true } } });
    const wrapper = await show();

    expect(wrapper.find(TIKTOK).exists()).toBe(true);
    expect(wrapper.find(STORE).exists()).toBe(false);
  });

  it("goes by the attribute until the panel answers, then by the panel: one written by hand hides the store's orders no longer", async () => {
    dashboard.conversation = conversationOf('tiktok_shop');
    let answer;
    InclamoAPI.getPanel.mockReturnValue(new Promise(resolve => { answer = resolve; }));
    const wrapper = await show();
    expect(wrapper.find(TIKTOK).exists()).toBe(true);

    answer({ data: { state: 'none', viewer: agent, connection: { connected: true }, candidates: [] } });
    await flush();

    expect(wrapper.find(TIKTOK).exists()).toBe(false);
    expect(wrapper.find(STORE).attributes('data-state')).toBe('none');
  });

  it("shows the store's orders for a channel this dashboard does not know", async () => {
    dashboard.conversation = conversationOf('another_platform');
    InclamoAPI.getPanel.mockResolvedValue({ data: { state: 'none', viewer: agent, connection: { connected: true }, candidates: [] } });
    const wrapper = await show();

    expect(wrapper.find(STORE).exists()).toBe(true);
    expect(tiktokShopApi.panel).not.toHaveBeenCalled();
  });
});

describe('moving between conversations', () => {
  const SECTION = 'inclamo-marketplace-section';
  const about = id => ({
    data: {
      state: 'marketplace',
      viewer: agent,
      connection: { connected: true },
      marketplace: { platform: 'prom', title: 'Prom.ua', counterpart: 'buyer', subject: { type: 'order', id, title: null, url: `https://my.prom.ua/cms/order/edit/${id}` } },
    },
  });
  const ofStore = { data: { state: 'none', viewer: agent, connection: { connected: true }, candidates: [] } };
  const ofTiktok = { data: { state: 'tiktok_shop', viewer: agent, connection: { connected: true } } };
  // What the helpdesk answers for each conversation: an answer, or a promise of one.
  const start = async answers => {
    InclamoAPI.getPanel.mockImplementation(async id => answers[id]);
    const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs }, attachTo: document.body });
    await flush();
    const go = async conversationId => {
      await wrapper.setProps({ conversationId });
      await flush();
    };
    return { wrapper, go };
  };

  beforeEach(() => {
    vi.clearAllMocks();
    clearCommerce();
    dashboard.conversation = null;
    tiktokShopApi.panel.mockResolvedValue({ data: { state: 'ready', connection: { status: 'connected' }, orders: [], card_order: null } });
  });

  it('never shows the late answer of the conversation left', async () => {
    const [first, second] = [later(), later()];
    const { wrapper, go } = await start({ 12: first.promise, 13: second.promise });
    await go(13);
    first.resolve(about('1012'));
    await flush();
    expect(wrapper.text()).not.toContain('1012');

    second.resolve(about('1013'));
    await flush();
    expect(byId(wrapper, SECTION).text()).toBe('Prom.ua: order 1013');
  });

  it('shows nothing of the conversation left while the next one is read', async () => {
    const { wrapper, go } = await start({ 12: about('1012'), 13: new Promise(() => {}) });
    expect(byId(wrapper, SECTION).text()).toBe('Prom.ua: order 1012');
    await go(13);

    expect(wrapper.text()).not.toContain('1012');
    expect(wrapper.find(STORE).attributes('data-state')).toBe('loading');
  });

  it('has a section of its own for each conversation, also when both are read already', async () => {
    const { wrapper, go } = await start({ 12: about('1012'), 13: about('1013') });
    await go(13);
    await go(12);
    // The keyboard is on the link to order 1012: it must not find itself on another order's.
    byId(wrapper, 'inclamo-marketplace-subject').element.focus();
    await go(13);

    expect(byId(wrapper, SECTION).text()).toBe('Prom.ua: order 1013');
    expect(document.activeElement).toBe(document.body);
  });

  it("changes between the marketplace's section, TikTok Shop's and the store's", async () => {
    const { wrapper, go } = await start({ 12: about('1012'), 13: ofStore, 14: ofTiktok });
    const shown = () => [byId(wrapper, SECTION).exists(), wrapper.find(STORE).exists(), wrapper.find(TIKTOK).exists()];
    const seen = [shown()];
    // eslint-disable-next-line no-restricted-syntax
    for (const id of [13, 14, 12]) {
      // eslint-disable-next-line no-await-in-loop
      await go(id);
      seen.push(shown());
    }

    expect(seen).toEqual([[true, false, false], [false, true, false], [false, false, true], [true, false, false]]);
    // Only a marketplace's section is given what the panel says of one.
    expect(wrapper.html()).not.toContain('[object Object]');
  });
});
