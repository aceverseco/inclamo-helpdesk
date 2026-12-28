import { mount, enableAutoUnmount } from '@vue/test-utils';
import OrdersSection from '../components/OrdersSection.vue';
import TiktokShopSection from '../components/TiktokShopSection.vue';
import InclamoAPI from '../api';
import { tiktokShopApi } from '../tiktokShop';
import { externalSection, channelOf } from '../externalChannels';
import { clearCommerce } from '../widgets/commerce';
import { stubs, agent, flush } from './helpers';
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
  it('names the section of a channel, and none for a channel it does not know', () => {
    expect(externalSection('tiktok_shop')).toBe(TiktokShopSection);
    ['matched', 'not_connected', 'whatsapp', 'constructor', '', null, undefined].forEach(value => expect(externalSection(value)).toBeNull());
  });

  it('reads the channel a conversation says it came by', () => {
    expect(channelOf(conversationOf('tiktok_shop'))).toBe('tiktok_shop');
    [conversationOf(null), {}, null, undefined].forEach(conversation => expect(channelOf(conversation)).toBeNull());
  });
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
