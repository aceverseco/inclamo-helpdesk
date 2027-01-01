import { mount } from '@vue/test-utils';
import Sidebar from 'dashboard/components-next/sidebar/Sidebar.vue';
import settingsRoutes from 'dashboard/routes/dashboard/settings/settings.routes';
import WorkspaceNavigation from '../workspace/Navigation.vue';
import settingsPages from '../settingsPages';
import { flush } from './helpers';

const { store } = vi.hoisted(() => ({ store: {} }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vuex', () => ({ useStore: () => ({ dispatch: vi.fn() }) }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const values = { getCurrentUserID: 1, getCurrentRole: 'administrator', 'accounts/isRTL': false, 'globalConfig/isACustomBrandedInstance': true };
  const lists = ['labels/getLabelsOnSidebar', 'teams/getMyTeams', 'customViews/getContactCustomViews', 'customViews/getConversationCustomViews'];
  return {
    useMapGetter: name => {
      if (name in values) return ref(values[name]);
      if (name === 'getCurrentAccountId') return ref(store.accountId || 1);
      if (name === 'inboxes/getInboxes') {
        store.inboxes = ref([]);
        return store.inboxes;
      }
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
// As in the application, the account's inboxes arrive after the sidebar.
const menu = async (inboxes = []) => {
  const wrapper = mount(Sidebar, { shallow: true });
  store.inboxes.value = inboxes;
  await flush();
  const settings = wrapper.findComponent(WorkspaceNavigation).props('items').find(item => item.name === 'Settings');
  wrapper.unmount();
  return settings.children.map(item => item.to?.name).filter(name => settingsPages.some(page => page.name === name));
};
const always = settingsPages.map(page => page.name).filter(name => !['inclamo_tiktok_shop', 'inclamo_marketplaces', 'inclamo_meta_comments'].includes(name));

describe('the settings menu', () => {
  const globalConfig = window.globalConfig;
  afterEach(() => {
    window.globalConfig = globalConfig;
    store.accountId = undefined;
    vi.unstubAllGlobals();
  });

  it('offers TikTok Shop on an installation with its app', async () => {
    window.globalConfig = { INCLAMO_TIKTOK_SHOP: true };

    expect(await menu()).toEqual([...always, 'inclamo_tiktok_shop']);
  });

  it('offers the marketplaces on an installation that has any', async () => {
    window.globalConfig = { INCLAMO_MARKETPLACES: true };

    expect(await menu()).toEqual([...always, 'inclamo_marketplaces']);
  });

  it.each([[{ INCLAMO_TIKTOK_SHOP: false, INCLAMO_MARKETPLACES: false }], [{}], [undefined]])('offers neither TikTok Shop nor the marketplaces on an installation without them (%o), and offers every other page', async config => {
    window.globalConfig = config;

    expect(await menu()).toEqual(always);
  });

  // When it is asked for: CommentsMenu.spec.js.
  it('offers comments to an account that has them', async () => {
    window.globalConfig = { INCLAMO_META_COMMENTS: true };
    vi.stubGlobal('axios', { get: vi.fn().mockResolvedValue({ data: { meta_comments: true } }) });

    expect(await menu([{ id: 3, channel_type: 'Channel::FacebookPage' }])).toEqual([...always, 'inclamo_meta_comments']);
  });

  // Each account is asked about once, so every example has its own.
  describe('about the orders of a store', () => {
    const orders = ['inclamo_order_roles', 'inclamo_rule_presets', 'inclamo_discount_codes'];
    const opened = async (accountId, status) => {
      const get = vi.fn().mockImplementation(status);
      vi.stubGlobal('axios', { get });
      store.accountId = accountId;
      const lines = await menu();
      expect(get.mock.calls).toEqual([[`/api/v1/accounts/${accountId}/inclamo/status`]]);
      return lines;
    };

    it('is not offered to an account without a store, which has every other page', async () => {
      const lines = await opened(21, async () => ({ data: { without_store: true } }));

      expect(lines).toEqual(always.filter(name => !orders.includes(name)));
      expect(always).toEqual(expect.arrayContaining(orders));
    });

    it.each([
      ['with a store', 22, async () => ({ data: { without_store: false } })],
      ['being asked about', 23, () => new Promise(() => {})],
      ['nothing is known of', 24, async () => { throw new Error('offline'); }],
    ])('is offered to an account %s', async (_, accountId, status) => {
      expect(await opened(accountId, status)).toEqual(always);
    });

    it('keeps its addresses either way', () => {
      const names = settingsRoutes.routes.flatMap(route => (route.children || []).map(child => child.name));

      expect(names).toEqual(expect.arrayContaining(orders));
    });
  });

  // Opened there, the page itself says TikTok Shop is not set up (TikTokShopPage.spec.js).
  it('keeps the address of the TikTok Shop page either way', () => {
    const page = settingsRoutes.routes.find(route => route.path.endsWith('/settings/tiktok-shop'));

    expect(page.children[0].name).toBe('inclamo_tiktok_shop');
  });
});
