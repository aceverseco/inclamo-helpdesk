// The orders of a store in the customer panel of a conversation: the widgets
// of its sidebar, and Manage, which has the orders while the layout does not.
import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import CustomerPane from '../workspace/CustomerPane.vue';
import { productLayout } from '../widgets/registry';
import { clearCommerce } from '../widgets/commerce';
import { noteWithoutStore } from '../withoutStore';
import InclamoAPI from '../api';
import { flush } from './helpers';
import { later } from './publicationHelpers';

const { route, dashboard } = vi.hoisted(() => ({ route: { params: { accountId: '1' } }, dashboard: { conversations: [], layout: null } }));
vi.mock('vue-router', () => ({ useRoute: () => route }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('../api', () => ({
  default: {
    get url() {
      return `/api/v1/accounts/${route.params.accountId}/inclamo`;
    },
    getPanel: vi.fn(),
    getStatus: vi.fn(),
  },
}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ getters: { getConversationById: id => dashboard.conversations.find(one => one.id === Number(id)) } }),
}));
vi.mock('../widgets/layoutState', () => ({ useWorkspaceLayout: () => ({ state: dashboard.layout, save: vi.fn(), refresh: vi.fn() }) }));

const SIDEBAR = 'conversation-sidebar';
const WEBSITE = { id: 7, custom_attributes: {} };
const TIKTOK_SHOP = { id: 8, custom_attributes: { inclamo_channel: 'tiktok_shop' } };
const slotOnly = { template: '<div><slot /></div>' };

let wrapper;
const open = async (conversation, { hidden = [] } = {}) => {
  const layout = productLayout();
  layout.placements[SIDEBAR] = layout.placements[SIDEBAR].filter(entry => !hidden.includes(entry.id));
  dashboard.layout = ref({ layout, revision: 'one' });
  dashboard.conversations = [conversation];
  wrapper = mount(CustomerPane, {
    props: { conversationId: conversation.id, contactId: 9 },
    slots: { profile: '<i data-in="profile" />', commerce: '<i data-in="orders" />', manage: '<i data-in="chatwoot" />', labels: '<i data-in="labels" />' },
    global: {
      stubs: {
        PersonalLayout: true, WidgetBoundary: true, Tabs: slotOnly, TabsList: slotOnly, TabsTrigger: slotOnly,
        TabsContent: { props: ['value'], template: '<div :data-tab="value"><slot /></div>' },
      },
    },
  });
  await flush();
};
const widgets = () => wrapper.findAll('[data-widget]').map(widget => widget.attributes('data-widget'));
const manage = () => wrapper.findAll('[data-tab="manage"] [data-in]').map(part => part.attributes('data-in'));

beforeEach(() => {
  clearCommerce();
  InclamoAPI.getPanel.mockReset().mockResolvedValue({ data: { state: 'not_connected' } });
  InclamoAPI.getStatus.mockReset().mockReturnValue(new Promise(() => {}));
});
afterEach(() => wrapper.unmount());

describe('a conversation in an account without a store', () => {
  beforeEach(() => {
    route.params.accountId = '1';
    noteWithoutStore('1', true);
  });

  it('has no orders and no purchase statistics, and keeps the customer, the labels and Manage', async () => {
    await open(WEBSITE);

    expect(widgets()).toEqual(['customer-profile']);
    expect(manage()).toEqual(['chatwoot']);
    expect(wrapper.find('[data-tab="details"] [data-in="labels"]').exists()).toBe(true);
  });

  it('has none under Manage either when the layout has no order widget', async () => {
    await open(WEBSITE, { hidden: ['customer-profile', 'purchase-statistics', 'orders'] });

    expect(widgets()).toEqual([]);
    expect(manage()).toEqual(['profile', 'chatwoot']);
  });

  it.each(['tiktok_shop', 'marketplace'])('has the section of another platform, without the statistics of a store (%s)', async state => {
    InclamoAPI.getPanel.mockResolvedValue({ data: { state } });

    await open(WEBSITE);
    expect(widgets()).toEqual(['customer-profile', 'orders']);
    expect(manage()).toEqual(['chatwoot']);
    wrapper.unmount();

    await open(WEBSITE, { hidden: ['orders'] });
    expect(widgets()).toEqual(['customer-profile']);
    expect(manage()).toEqual(['orders', 'chatwoot']);
  });

  it('has the orders of a TikTok Shop conversation before the panel has answered, and no longer when it says otherwise', async () => {
    const answered = later();
    InclamoAPI.getPanel.mockReturnValue(answered.promise);
    await open(TIKTOK_SHOP);
    expect(widgets()).toEqual(['customer-profile', 'orders']);

    answered.resolve({ data: { state: 'not_connected' } });
    await flush();
    expect(widgets()).toEqual(['customer-profile']);
  });

  it('has all of them once the account gets a store', async () => {
    await open(WEBSITE);

    noteWithoutStore('1', false);
    await flush();

    expect(widgets()).toEqual(['customer-profile', 'purchase-statistics', 'orders']);
  });
});

// The dashboard asked once what the account is, and it was one without a store.
// What tells it of a store that came since is the answer about the orders.
describe('a store that comes while the page is open', () => {
  const ALL = ['customer-profile', 'purchase-statistics', 'orders'];
  const NO_STORE = { state: 'not_connected', connection: { connected: false, managed_by_app: false } };
  const CONNECTED = { state: 'no_identifier', connection: { connected: true, status: 'working', managed_by_app: false } };
  const answer = data => InclamoAPI.getPanel.mockResolvedValue({ data });
  // What is learnt of an account stays, so every example has its own.
  let account = 10;

  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'Date'] });
    account += 1;
    route.params.accountId = String(account);
    InclamoAPI.getStatus.mockResolvedValue({ data: { without_store: true } });
    answer(NO_STORE);
  });
  afterEach(() => vi.useRealTimers());

  it('is there with the next answer about the open conversation', async () => {
    await open(WEBSITE);
    expect(widgets()).toEqual(['customer-profile']);

    answer(CONNECTED);
    await vi.advanceTimersByTimeAsync(60_000);
    await flush();

    expect(widgets()).toEqual(ALL);
    expect(InclamoAPI.getStatus).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['connected', CONNECTED],
    ['connected, and broken since', { state: 'broken', connection: { connected: true, status: 'broken', managed_by_app: false } }],
    ['tied to the account, and not connected yet', { state: 'not_connected', connection: { connected: false, managed_by_app: true } }],
  ])('is there with the next conversation that is opened, being %s', async (_, panel) => {
    await open(WEBSITE);
    expect(widgets()).toEqual(['customer-profile']);
    wrapper.unmount();

    answer(panel);
    await open({ id: 9, custom_attributes: {} });

    expect(widgets()).toEqual(ALL);
  });

  it('is only of the account it came to, also when the answer comes after that account was left', async () => {
    const answered = later();
    InclamoAPI.getPanel.mockReturnValueOnce(answered.promise);
    await open(WEBSITE);
    wrapper.unmount();
    const left = route.params.accountId;
    account += 1;
    route.params.accountId = String(account);

    await open(WEBSITE);
    answered.resolve({ data: CONNECTED });
    await flush();
    expect(widgets()).toEqual(['customer-profile']);
    wrapper.unmount();

    route.params.accountId = left;
    await open(WEBSITE);
    expect(widgets()).toEqual(ALL);
  });
});

describe('a conversation in every other account', () => {
  it.each([
    ['with a store', '2', () => Promise.resolve({ data: { without_store: false } })],
    ['being asked about', '3', () => new Promise(() => {})],
    ['nothing is known of', '4', () => Promise.reject(new Error('offline'))],
  ])('has the orders, in the sidebar or under Manage (%s)', async (_, account, status) => {
    route.params.accountId = account;
    InclamoAPI.getStatus.mockImplementation(status);
    await open(WEBSITE);
    expect(widgets()).toEqual(['customer-profile', 'purchase-statistics', 'orders']);
    expect(manage()).toEqual(['chatwoot']);
    wrapper.unmount();

    await open(WEBSITE, { hidden: ['orders'] });
    expect(widgets()).toEqual(['customer-profile', 'purchase-statistics']);
    expect(manage()).toEqual(['orders', 'chatwoot']);
  });
});
