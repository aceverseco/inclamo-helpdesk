import { mount } from '@vue/test-utils';
import Sidebar from 'dashboard/components-next/sidebar/Sidebar.vue';
import Navigation from '../workspace/Navigation.vue';
import WorkspaceHeader from '../components/WorkspaceHeader.vue';
import accountPages from '../accountPages';
import settingsPages from '../settingsPages';
import { flush, RouterLinkStub } from './helpers';
import { byId } from './publicationHelpers';

const { route, inboxes, access } = vi.hoisted(() => ({
  route: { name: 'home', path: '/app/accounts/1/dashboard', params: {}, query: {} },
  inboxes: { list: [] },
  access: { isAllowed: () => true },
}));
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
  useSidebarContext: () => ({ isAllowed: to => access.isAllowed(to), resolvePath: () => '' }),
}));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const values = { getCurrentAccountId: 1, getCurrentUserID: 1, getCurrentUser: { id: 1, accounts: [{ id: 1, role: 'agent' }] }, 'accounts/isRTL': false, 'globalConfig/isACustomBrandedInstance': true };
  const lists = ['labels/getLabelsOnSidebar', 'teams/getMyTeams', 'customViews/getContactCustomViews', 'customViews/getConversationCustomViews'];
  return {
    useStore: () => ({}),
    useMapGetter: name => {
      if (name in values) return ref(values[name]);
      if (name === 'inboxes/getInboxes') {
        inboxes.ref = ref(inboxes.list);
        return inboxes.ref;
      }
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

describe('the way to the comments', () => {
  const { globalConfig } = window;
  let get;

  // The menu once the helpdesk has said whether comments are offered, for a
  // member whose routes are those of the role. As in the application, the
  // account's inboxes arrive after the sidebar.
  const showFor = async (role, list = [page]) => {
    access.isAllowed = to => [...accountPages, ...settingsPages].find(one => one.name === to.name)?.permissions.includes(role) ?? true;
    inboxes.list = [];
    const sidebar = mount(Sidebar, { shallow: true });
    inboxes.ref.value = list;
    await flush();
    return mount(Navigation, { props: { items: sidebar.findComponent(Navigation).props('items') }, global: { stubs: { ...opened, RouterLink: RouterLinkStub } } });
  };
  const linesOf = wrapper => ['inclamo_comments', 'inclamo_meta_comments'].filter(name => wrapper.find(`[data-route="${name}"]`).exists());

  beforeEach(() => {
    window.globalConfig = { INCLAMO_META_COMMENTS: true };
    get = vi.fn().mockResolvedValue({ data: { meta_comments: true } });
    vi.stubGlobal('axios', { get });
  });
  afterEach(() => {
    access.isAllowed = () => true;
    window.globalConfig = globalConfig;
    vi.unstubAllGlobals();
  });

  it('stands under the posts for everyone, and the way to their settings only for an administrator', async () => {
    const wrapper = await showFor('administrator');
    expect(linesOf(wrapper)).toEqual(['inclamo_comments', 'inclamo_meta_comments']);
    expect(byId(wrapper, 'inclamo-nav-comments').text()).toBe('Comments');
    expect(byId(wrapper, 'inclamo-nav-publications').element.nextElementSibling).toBe(byId(wrapper, 'inclamo-nav-comments').element);

    expect(linesOf(await showFor('agent'))).toEqual(['inclamo_comments']);
  });

  it('comes into a sidebar that had the inboxes from the start, which goes on changing with them', async () => {
    inboxes.list = [chat, page];
    const sidebar = mount(Sidebar, { shallow: true });
    const lines = () => sidebar.findComponent(Navigation).props('items').map(line => line.name).filter(name => name.startsWith('inclamo_'));
    await flush();
    expect(lines()).toEqual(['inclamo_publications', 'inclamo_comments']);

    // Together with a change of the sidebar itself, and drawn once more after it.
    inboxes.ref.value = [chat, { ...chat, id: 3 }, { ...chat, id: 4 }];
    await sidebar.setProps({ isMobileSidebarOpen: true });
    await sidebar.setProps({ isMobileSidebarOpen: false });
    expect(lines()).toEqual([]);
    expect(sidebar.find('aside').exists()).toBe(true);
  });

  it('is not there for an account that comments are not offered to, nor in the menu of everything else', async () => {
    get.mockResolvedValue({ data: { meta_comments: false } });

    expect(linesOf(await showFor('administrator'))).toEqual([]);
  });

  it('is not there without a Facebook Page inbox', async () => {
    expect(linesOf(await showFor('agent', [chat]))).toEqual([]);
    expect(get).not.toHaveBeenCalled();
  });

  it('is marked while the page is open, and named in its header', async () => {
    expect(byId(await showFor('agent'), 'inclamo-nav-comments').attributes('aria-current')).toBeUndefined();

    Object.assign(route, { name: 'inclamo_comments', path: '/app/accounts/1/comments' });
    const line = byId(await showFor('agent'), 'inclamo-nav-comments');
    expect(line.attributes('aria-current')).toBe('page');
    expect(line.classes()).toContain('selected');
    const header = mount(WorkspaceHeader, { global: { stubs: { Avatar: true, WorkspaceTools: true, WidgetHost: true, SupportLauncher: true } } });
    expect(header.find('.inclamo-workspace-breadcrumb').text()).toMatch(/Comments$/);
  });
});

describe('the way to the questions and reviews', () => {
  const { globalConfig } = window;
  const shop = { id: 5, name: 'Example Shop', channel_type: 'Channel::Api' };
  const showLine = async config => {
    window.globalConfig = config;
    inboxes.list = [chat, shop];
    const sidebar = mount(Sidebar, { shallow: true });
    await flush();
    return byId(mount(Navigation, { props: { items: sidebar.findComponent(Navigation).props('items') }, global: { stubs: { ...opened, RouterLink: RouterLinkStub } } }), 'inclamo-nav-public-texts');
  };

  beforeEach(() => vi.stubGlobal('axios', { get: vi.fn().mockResolvedValue({ data: { marketplace_public_texts: true } }) }));
  afterEach(() => {
    window.globalConfig = globalConfig;
    vi.unstubAllGlobals();
  });

  it('is there only where the operator has switched them on, is marked while the page is open, and is named in its header', async () => {
    expect((await showLine({ INCLAMO_MARKETPLACE_PUBLIC: false })).exists()).toBe(false);
    expect((await showLine({ INCLAMO_MARKETPLACE_PUBLIC: true })).text()).toBe('Questions and reviews');

    Object.assign(route, { name: 'inclamo_public_texts', path: '/app/accounts/1/questions-and-reviews' });
    expect((await showLine({ INCLAMO_MARKETPLACE_PUBLIC: true })).attributes('aria-current')).toBe('page');
    const header = mount(WorkspaceHeader, { global: { stubs: { Avatar: true, WorkspaceTools: true, WidgetHost: true, SupportLauncher: true } } });
    expect(header.find('.inclamo-workspace-breadcrumb').text()).toMatch(/Questions and reviews$/);
  });
});
