import { mount } from '@vue/test-utils';
import Sidebar from 'dashboard/components-next/sidebar/Sidebar.vue';
import Navigation from '../workspace/Navigation.vue';
import WorkspaceHeader from '../components/WorkspaceHeader.vue';
import { RouterLinkStub } from './helpers';
import { byId } from './publicationHelpers';

const { route, inboxes } = vi.hoisted(() => ({ route: { name: 'home', path: '/app/accounts/1/dashboard', params: {}, query: {} }, inboxes: { list: [] } }));
vi.mock('vue-router', () => ({ useRoute: () => route, useRouter: () => ({ push: () => {} }) }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vuex', () => ({ useStore: () => ({ dispatch: () => {} }) }));
vi.mock('../api', () => ({ default: {} }));
vi.mock('../workspace/useQueueCounts', async () => {
  const { ref } = await import('vue');
  return { useQueueCounts: () => ref(null) };
});
vi.mock('dashboard/components-next/sidebar/provider', async original => ({
  ...(await original()),
  useSidebarContext: () => ({ isAllowed: () => true, resolvePath: () => '' }),
}));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const values = { getCurrentAccountId: 1, getCurrentUserID: 1, getCurrentUser: { id: 1, accounts: [{ id: 1, role: 'agent' }] }, 'accounts/isRTL': false, 'globalConfig/isACustomBrandedInstance': true };
  const lists = ['labels/getLabelsOnSidebar', 'teams/getMyTeams', 'customViews/getContactCustomViews', 'customViews/getConversationCustomViews'];
  return {
    useStore: () => ({}),
    useMapGetter: name => {
      if (name in values) return ref(values[name]);
      if (name === 'inboxes/getInboxes') return ref(inboxes.list);
      return ref(lists.includes(name) ? [] : () => undefined);
    },
  };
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
// The settings pages lead back to the sidebar through Chatwoot's routes.
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('dashboard/routes/dashboard/settings/SettingsWrapper.vue', () => ({ default: { name: 'SettingsWrapper' } }));

const page = { id: 1, name: 'Example Lamps', channel_type: 'Channel::FacebookPage' };
const chat = { id: 2, name: 'Shop chat', channel_type: 'Channel::WebWidget' };

// The menu as Chatwoot's sidebar gives it to the navigation, and the navigation of it.
const items = list => {
  inboxes.list = list;
  return mount(Sidebar, { shallow: true }).findComponent(Navigation).props('items');
};
// The menu of everything else is shown opened.
const opened = Object.fromEntries(['DropdownMenu', 'DropdownMenuTrigger', 'DropdownMenuContent', 'DropdownMenuItem', 'DropdownMenuLabel'].map(name => [name, { template: '<div><slot /></div>' }]));
const show = list => mount(Navigation, { props: { items: items(list) }, global: { stubs: { ...opened, RouterLink: RouterLinkStub } } });
const row = list => byId(show(list), 'inclamo-nav-publications');

beforeEach(() => Object.assign(route, { name: 'home', path: '/app/accounts/1/dashboard' }));

describe('the way to the publications', () => {
  it('stands in the navigation of a member with a Facebook Page inbox, and not in the menu of everything else too', () => {
    const wrapper = show([chat, page]);

    expect(byId(wrapper, 'inclamo-nav-publications').text()).toBe('Posts & Reels');
    expect(wrapper.text()).toContain('SIDEBAR.SETTINGS');
    expect(wrapper.findAll('[data-route="inclamo_publications"]')).toHaveLength(1);
  });

  it('is not there without such an inbox', () => {
    expect(row([chat]).exists()).toBe(false);
    expect(row([]).exists()).toBe(false);
  });

  it('is marked while the page is open, and only then', () => {
    expect(row([page]).attributes('aria-current')).toBeUndefined();

    Object.assign(route, { name: 'inclamo_publications', path: '/app/accounts/1/posts' });
    expect(row([page]).attributes('aria-current')).toBe('page');
    expect(row([page]).classes()).toContain('selected');
  });

  it('is named in the header of the page', () => {
    Object.assign(route, { name: 'inclamo_publications', path: '/app/accounts/1/posts' });
    const header = mount(WorkspaceHeader, { global: { stubs: { Avatar: true, WorkspaceTools: true, WidgetHost: true, SupportLauncher: true } } });

    expect(header.find('.inclamo-workspace-breadcrumb').text()).toContain('Posts & Reels');
    expect(header.find('.inclamo-workspace-breadcrumb').text()).not.toContain('All conversations');
  });
});
