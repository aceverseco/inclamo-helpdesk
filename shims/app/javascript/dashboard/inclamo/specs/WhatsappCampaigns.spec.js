import { mount } from '@vue/test-utils';
import { createMemoryHistory, createRouter } from 'vue-router';
import Sidebar from 'dashboard/components-next/sidebar/Sidebar.vue';
import campaigns from 'dashboard/routes/dashboard/campaigns/campaigns.routes';
import Navigation from '../workspace/Navigation.vue';

vi.mock('vue-router', async original => ({
  ...(await original()),
  useRoute: () => ({ name: 'home', path: '/app/accounts/1/dashboard', params: {}, query: {} }),
  useRouter: () => ({ push: () => {} }),
}));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vuex', () => ({ useStore: () => ({ dispatch: () => {} }) }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const values = { getCurrentAccountId: 1, getCurrentUserID: 1, getCurrentUser: { id: 1, accounts: [{ id: 1, role: 'administrator' }] }, 'accounts/isRTL': false };
  const lists = ['inboxes/getInboxes', 'labels/getLabelsOnSidebar', 'teams/getMyTeams', 'customViews/getContactCustomViews', 'customViews/getConversationCustomViews'];
  return { useStore: () => ({}), useMapGetter: name => (name in values ? ref(values[name]) : ref(lists.includes(name) ? [] : () => undefined)) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ accountId: ref(1), isOnChatwootCloud: ref(false), accountScopedRoute: name => ({ name, params: { accountId: 1 } }) }) };
});
vi.mock('dashboard/composables/useConfig', () => ({ useConfig: () => ({ isEnterprise: false }) }));
vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref } = await import('vue');
  return { useUISettings: () => ({ uiSettings: ref({}), updateUISettings: () => {} }) };
});
vi.mock('dashboard/components-next/sidebar/useSidebarKeyboardShortcuts', () => ({ useSidebarKeyboardShortcuts: () => {} }));
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('dashboard/routes/dashboard/settings/SettingsWrapper.vue', () => ({ default: { name: 'SettingsWrapper' } }));
// The pages themselves are Chatwoot's; only the way to them is looked at.
vi.mock('dashboard/routes/dashboard/campaigns/pages/CampaignsPageRouteView.vue', () => ({ default: { template: '<router-view />' } }));
['LiveChatCampaignsPage', 'SMSCampaignsPage', 'WhatsAppCampaignsPage', 'WhatsAppCampaignFormPage', 'WhatsAppCampaignAnalyticsPage'].forEach(name =>
  vi.doMock(`dashboard/routes/dashboard/campaigns/pages/${name}.vue`, () => ({ default: { name, template: '<div />' } }))
);

const OPEN = { INCLAMO_WHATSAPP_CAMPAIGNS: true };
// What a page may say that is not a clear yes.
const CLOSED = [undefined, {}, { INCLAMO_WHATSAPP_CAMPAIGNS: false }, { INCLAMO_WHATSAPP_CAMPAIGNS: 'false' }];

afterEach(() => {
  delete window.globalConfig;
});

describe('campaigns over WhatsApp', () => {
  const shown = config => {
    window.globalConfig = config;
    const items = mount(Sidebar, { shallow: true }).findComponent(Navigation).props('items');
    return items.find(item => item.name === 'Campaigns').children.map(item => item.to.name);
  };
  const opened = async (config, path) => {
    window.globalConfig = config;
    const router = createRouter({ history: createMemoryHistory(), routes: campaigns.routes });
    await router.push(`/app/accounts/7/campaigns/${path}`);
    return router.currentRoute.value;
  };

  it('are in the menu only where the page says that the account has them', () => {
    CLOSED.forEach(config => expect(shown(config)).toEqual(['campaigns_livechat_index', 'campaigns_sms_index']));
    expect(shown(OPEN)).toEqual(['campaigns_livechat_index', 'campaigns_sms_index', 'campaigns_whatsapp_index']);
  });

  it.each([
    ['whatsapp', 'campaigns_whatsapp_index'],
    ['whatsapp/new', 'campaigns_whatsapp_new'],
    ['whatsapp/3', 'campaigns_whatsapp_edit'],
    ['whatsapp/3/analytics', 'campaigns_whatsapp_analytics'],
  ])('lead from %s to the live chat campaigns of the same account elsewhere', async (path, name) => {
    expect((await opened(OPEN, path)).name).toBe(name);
    const results = await Promise.all(CLOSED.map(config => opened(config, path)));
    results.forEach(route => expect(route).toMatchObject({ name: 'campaigns_livechat_index', params: { accountId: '7' } }));
  });

  it('do not touch the campaigns of live chat and SMS', async () => {
    expect((await opened({}, 'live_chat')).name).toBe('campaigns_livechat_index');
    expect((await opened({}, 'sms')).name).toBe('campaigns_sms_index');
    expect((await opened({}, 'one_off')).name).toBe('campaigns_sms_index');
  });
});
