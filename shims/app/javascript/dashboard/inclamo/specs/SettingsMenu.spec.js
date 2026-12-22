import { mount } from '@vue/test-utils';
import Sidebar from 'dashboard/components-next/sidebar/Sidebar.vue';
import settingsRoutes from 'dashboard/routes/dashboard/settings/settings.routes';
import WorkspaceNavigation from '../workspace/Navigation.vue';
import settingsPages from '../settingsPages';

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vuex', () => ({ useStore: () => ({ dispatch: vi.fn() }) }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const values = { getCurrentAccountId: 1, getCurrentUserID: 1, 'accounts/isRTL': false, 'globalConfig/isACustomBrandedInstance': true };
  const lists = ['inboxes/getInboxes', 'labels/getLabelsOnSidebar', 'teams/getMyTeams', 'customViews/getContactCustomViews', 'customViews/getConversationCustomViews'];
  return {
    useMapGetter: name => {
      if (name in values) return ref(values[name]);
      return ref(lists.includes(name) ? [] : () => undefined);
    },
  };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ isOnChatwootCloud: ref(false), accountScopedRoute: name => ({ name, params: { accountId: 1 } }) }) };
});
vi.mock('dashboard/composables/useConfig', () => ({ useConfig: () => ({ isEnterprise: false }) }));
vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref } = await import('vue');
  return { useUISettings: () => ({ uiSettings: ref({}), updateUISettings: vi.fn() }) };
});
vi.mock('dashboard/components-next/sidebar/useSidebarKeyboardShortcuts', () => ({ useSidebarKeyboardShortcuts: vi.fn() }));
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('dashboard/routes/dashboard/settings/SettingsWrapper.vue', () => ({ default: { name: 'SettingsWrapper' } }));

// The overlay's lines of the menu, as the navigation receives them.
const menu = () => {
  const wrapper = mount(Sidebar, { shallow: true });
  const settings = wrapper.findComponent(WorkspaceNavigation).props('items').find(item => item.name === 'Settings');
  wrapper.unmount();
  return settings.children.map(item => item.to?.name).filter(name => settingsPages.some(page => page.name === name));
};
const allButTiktokShop = settingsPages.map(page => page.name).filter(name => name !== 'inclamo_tiktok_shop');

describe('the settings menu', () => {
  const globalConfig = window.globalConfig;
  afterEach(() => {
    window.globalConfig = globalConfig;
  });

  it('offers TikTok Shop on an installation with its app', () => {
    window.globalConfig = { INCLAMO_TIKTOK_SHOP: true };

    expect(menu()).toEqual([...allButTiktokShop, 'inclamo_tiktok_shop']);
  });

  it.each([[{ INCLAMO_TIKTOK_SHOP: false }], [{}], [undefined]])('does not offer TikTok Shop on an installation without it (%o), and offers every other page', config => {
    window.globalConfig = config;

    expect(menu()).toEqual(allButTiktokShop);
  });

  // Opened there, the page itself says TikTok Shop is not set up (TikTokShopPage.spec.js).
  it('keeps the address of the TikTok Shop page either way', () => {
    const page = settingsRoutes.routes.find(route => route.path.endsWith('/settings/tiktok-shop'));

    expect(page.children[0].name).toBe('inclamo_tiktok_shop');
  });
});
