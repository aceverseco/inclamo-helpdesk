import { mount } from '@vue/test-utils';
import TikTokShopPage from '../components/TikTokShopPage.vue';
import settingsPages from '../settingsPages';
import { tiktokShopApi } from '../tiktokShop';
import { setLanguage } from '../i18n';
import { stubs, flush } from './helpers';

const { route, replace } = vi.hoisted(() => ({ route: { params: { accountId: 1 }, query: {} }, replace: vi.fn() }));
vi.mock('vue-router', () => ({ useRoute: () => route, useRouter: () => ({ replace }) }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', async () => ({ default: (await import('./helpers')).SettingsLayoutStub }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));
vi.mock('../components/AiAgentPage.vue', () => ({ default: { __name: 'AiAgentPage' } }));
vi.mock('../tiktokShop', () => ({
  tiktokShopApi: { connections: vi.fn(), connect: vi.fn(), disconnect: vi.fn() },
}));

const inAYear = new Date(Date.now() + 365 * 86400000).toISOString();
const shop = (overrides = {}) => ({
  id: 3,
  shop_id: '7495000000000000101',
  shop_name: 'Example TikTok Shop',
  shop_region: 'GB',
  status: 'connected',
  reason: null,
  inbox_id: 9,
  inbox_name: 'TikTok Shop · Example TikTok Shop',
  ai_agent: true,
  connected_at: '2026-12-21T10:00:00Z',
  disconnected_at: null,
  authorization_expires_at: inAYear,
  ...overrides,
});
const answer = (connections = [shop()], overrides = {}) => ({ data: { configured: true, encryption_configured: true, connections, ...overrides } });
const show = async () => {
  const wrapper = mount(TikTokShopPage, { global: { stubs } });
  await flush();
  return wrapper;
};
const find = (wrapper, id) => wrapper.find(`[data-testid="inclamo-tiktok-shop-${id}"]`);

describe('TikTokShopPage', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    route.query = {};
    tiktokShopApi.connections.mockResolvedValue(answer());
  });
  afterEach(() => setLanguage('en'));

  it('is a settings page for administrators only', async () => {
    const page = settingsPages.find(entry => entry.path === 'tiktok-shop');

    expect(page.name).toBe('inclamo_tiktok_shop');
    expect(page.permissions).toEqual(['administrator']);
    expect(page.label()).toBe('TikTok Shop');
    expect((await page.component()).default.__name).toBe('TikTokShopPage');
  });

  it('lists the connected shops with their inbox and who answers there', async () => {
    tiktokShopApi.connections.mockResolvedValue(answer([shop(), shop({ id: 4, shop_name: 'Second Example Shop', ai_agent: false })]));
    const wrapper = await show();

    const rows = wrapper.findAll('[data-testid="inclamo-tiktok-shop-connection"]');
    expect(rows).toHaveLength(2);
    expect(rows[0].text()).toContain('Example TikTok Shop');
    expect(rows[0].text()).toContain('Connected');
    expect(rows[0].text()).toContain('Inbox: TikTok Shop · Example TikTok Shop');
    expect(rows[0].find('[data-testid="inclamo-tiktok-shop-ai-agent"]').exists()).toBe(true);
    expect(rows[1].find('[data-testid="inclamo-tiktok-shop-team"]').text()).toContain('Give this inbox to the AI agent');
    expect(rows[1].find('a').attributes('data-route')).toBe('inclamo_ai_agent');
    expect(find(wrapper, 'expires').exists()).toBe(false);
  });

  it("opens TikTok Shop's authorization page in this tab, with no code to copy", async () => {
    const open = vi.spyOn(window, 'open').mockImplementation(() => null);
    tiktokShopApi.connect.mockResolvedValue({ data: { authorize_url: 'https://services.tiktokshop.com/open/authorize?service_id=1&state=s' } });
    const wrapper = await show();

    await find(wrapper, 'connect').trigger('click');
    await flush();

    expect(open).toHaveBeenCalledWith('https://services.tiktokshop.com/open/authorize?service_id=1&state=s', '_self');
    expect(wrapper.find('input').exists()).toBe(false);
    open.mockRestore();
  });

  it("says why Connect failed in the interface's language, by the server's code and never in the server's words", async () => {
    tiktokShopApi.connect.mockRejectedValue({ response: { data: { error: 'encryption_not_configured', message: "The server's words." } } });
    const wrapper = await show();

    await find(wrapper, 'connect').trigger('click');
    await flush();
    expect(find(wrapper, 'error').text()).toBe('Encryption must be configured on this helpdesk before a TikTok Shop can be connected. Ask its operator.');
    expect(find(wrapper, 'connect').element.disabled).toBe(false);

    setLanguage('uk');
    await find(wrapper, 'connect').trigger('click');
    await flush();
    expect(find(wrapper, 'error').text()).toBe(
      'Щоб підключити TikTok Shop, у цьому хелпдеску має бути налаштоване шифрування. Зверніться до його оператора.'
    );
  });

  it('says in general words that Connect failed when it does not know the code, or got none', async () => {
    const wrapper = await show();

    for (const failure of [{ response: { data: { error: 'something_new', message: "The server's words." } } }, new Error('offline')]) {
      tiktokShopApi.connect.mockRejectedValue(failure);
      await find(wrapper, 'connect').trigger('click');
      await flush();
      expect(find(wrapper, 'error').text()).toBe("TikTok Shop's authorization page could not be opened. Try again.");
    }
  });

  it('says why Disconnect failed the same way', async () => {
    const wrapper = await show();
    await find(wrapper, 'disconnect').trigger('click');

    tiktokShopApi.disconnect.mockRejectedValue({ response: { data: { error: 'forbidden', message: "The server's words." } } });
    await find(wrapper, 'disconnect-yes').trigger('click');
    await flush();
    expect(find(wrapper, 'error').text()).toBe('Only an administrator can connect or disconnect a TikTok Shop.');

    tiktokShopApi.disconnect.mockRejectedValue({ response: { status: 500, data: { message: "The server's words." } } });
    await find(wrapper, 'disconnect-yes').trigger('click');
    await flush();
    expect(find(wrapper, 'error').text()).toBe('The shop could not be disconnected. Try again.');
  });

  it('disconnects a shop after a confirmation, and shows it stopped', async () => {
    tiktokShopApi.disconnect.mockResolvedValue({});
    const wrapper = await show();

    await find(wrapper, 'disconnect').trigger('click');
    expect(find(wrapper, 'disconnect-confirm').text()).toContain('Disconnect Example TikTok Shop?');
    expect(tiktokShopApi.disconnect).not.toHaveBeenCalled();

    tiktokShopApi.connections.mockResolvedValue(answer([shop({ status: 'disconnected', reason: 'disconnected', ai_agent: false, authorization_expires_at: null })]));
    await find(wrapper, 'disconnect-yes').trigger('click');
    await flush();

    expect(tiktokShopApi.disconnect).toHaveBeenCalledWith(3);
    expect(find(wrapper, 'status').text()).toBe('Disconnected');
    expect(find(wrapper, 'stopped').exists()).toBe(true);
    expect(find(wrapper, 'connect-again').exists()).toBe(true);
    expect(find(wrapper, 'disconnect').exists()).toBe(false);
  });

  it('shows a shop whose authorization TikTok cancelled as stopped, to connect again', async () => {
    tiktokShopApi.connections.mockResolvedValue(answer([shop({ status: 'revoked', reason: 'seller_deauthorization', authorization_expires_at: null })]));
    const wrapper = await show();

    expect(find(wrapper, 'status').text()).toBe('Authorization cancelled or refused by TikTok');
    expect(find(wrapper, 'connect-again').exists()).toBe(true);
  });

  it("warns before TikTok's authorization of a shop ends", async () => {
    const soon = new Date(Date.now() + 10 * 86400000).toISOString();
    tiktokShopApi.connections.mockResolvedValue(answer([shop({ authorization_expires_at: soon })]));
    const wrapper = await show();

    expect(find(wrapper, 'expires').text()).toContain('Connect it again before then');
  });

  it('shows what the authorization came back with, once', async () => {
    route.query = { result: 'connected', connected: '2', elsewhere: '1' };
    const wrapper = await show();

    expect(find(wrapper, 'result').attributes('role')).toBe('status');
    expect(find(wrapper, 'result').text()).toContain('Shops connected now: 2.');
    expect(find(wrapper, 'result-elsewhere').text()).toContain('connected to another account of this helpdesk: 1');
    expect(replace).toHaveBeenCalledWith({ query: {} });
  });

  it('says the shop is connected elsewhere', async () => {
    route.query = { result: 'connected_elsewhere', elsewhere: '1' };
    tiktokShopApi.connections.mockResolvedValue(answer([]));
    const wrapper = await show();

    expect(find(wrapper, 'result').attributes('role')).toBe('alert');
    expect(find(wrapper, 'result').text()).toContain('already connected to another account of this helpdesk');
    expect(find(wrapper, 'none').exists()).toBe(true);
  });

  it('ignores a result it does not know', async () => {
    route.query = { result: '<b>made up</b>' };
    const wrapper = await show();

    expect(find(wrapper, 'result').exists()).toBe(false);
  });

  it('offers nothing to connect on an installation without TikTok Shop or without encryption', async () => {
    tiktokShopApi.connections.mockResolvedValue(answer([], { configured: false }));
    let wrapper = await show();
    expect(find(wrapper, 'not-configured').exists()).toBe(true);
    expect(find(wrapper, 'connect').exists()).toBe(false);

    tiktokShopApi.connections.mockResolvedValue(answer([shop({ status: 'expired', authorization_expires_at: null })], { encryption_configured: false }));
    wrapper = await show();
    expect(find(wrapper, 'no-encryption').exists()).toBe(true);
    expect(find(wrapper, 'connect').exists()).toBe(false);
    expect(find(wrapper, 'connect-again').exists()).toBe(false);
  });

  it('says when the shops could not be loaded', async () => {
    tiktokShopApi.connections.mockRejectedValue(new Error('offline'));
    const wrapper = await show();

    expect(find(wrapper, 'failed').exists()).toBe(true);
  });
});
