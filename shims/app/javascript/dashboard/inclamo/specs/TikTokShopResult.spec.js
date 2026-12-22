import { mount, flushPromises } from '@vue/test-utils';
import { createRouter, createMemoryHistory } from 'vue-router';
import settings from 'dashboard/routes/dashboard/settings/settings.routes';
import { tiktokShopApi } from '../tiktokShop';
import { stubs } from './helpers';

// The page inside Chatwoot's own settings frame and a real router: the frame
// builds a page anew when its address changes, and this one clears its address.
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', async () => ({ default: (await import('./helpers')).SettingsLayoutStub }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));
vi.mock('../components/OrderRolesPage.vue', () => ({ default: { template: '<p />' } }));
vi.mock('../tiktokShop', () => ({ tiktokShopApi: { connections: vi.fn(), connect: vi.fn(), disconnect: vi.fn() } }));

const PAGE = '/app/accounts/1/settings/tiktok-shop';

const openAt = async address => {
  const router = createRouter({ history: createMemoryHistory(), routes: settings.routes });
  router.push(address);
  await router.isReady();
  const { RouterLink, ...frame } = stubs;
  const wrapper = mount({ template: '<router-view />' }, { global: { plugins: [router], stubs: frame } });
  await flushPromises();
  return { router, wrapper };
};
const result = wrapper => wrapper.find('[data-testid="inclamo-tiktok-shop-result"]');

describe("the result of TikTok Shop's authorization in the settings", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    tiktokShopApi.connections.mockResolvedValue({ data: { configured: true, encryption_configured: true, connections: [] } });
  });

  it('stays on the page once the address is cleared', async () => {
    const { router, wrapper } = await openAt(`${PAGE}?elsewhere=1&result=connected_elsewhere`);

    expect(router.currentRoute.value.fullPath).toBe(PAGE);
    expect(result(wrapper).text()).toContain('already connected to another account of this helpdesk');
    expect(tiktokShopApi.connections).toHaveBeenCalledTimes(1);
  });

  it('is gone when the administrator comes back from another settings page', async () => {
    const { router, wrapper } = await openAt(`${PAGE}?connected=1&result=connected`);
    expect(result(wrapper).exists()).toBe(true);

    await router.push('/app/accounts/1/settings/order-actions');
    await flushPromises();
    await router.push(PAGE);
    await flushPromises();

    expect(wrapper.find('[data-testid="inclamo-tiktok-shop-page"]').exists()).toBe(true);
    expect(result(wrapper).exists()).toBe(false);
  });
});
