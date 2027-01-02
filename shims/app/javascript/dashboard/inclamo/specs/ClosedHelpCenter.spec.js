import { mount } from '@vue/test-utils';
import { computed, reactive } from 'vue';
import ArticlesPage from 'dashboard/routes/dashboard/helpcenter/pages/PortalsArticlesIndexPage.vue';
import InclamoAPI from '../api';
import { flush } from './helpers';

// The page of the articles with the line above Chatwoot's list, which is not drawn here.

vi.mock('../api', () => ({ default: { getStatus: vi.fn() } }));
vi.mock('vue-router', async importOriginal => ({ ...(await importOriginal()), useRoute: () => ({ params: { accountId: '7', portalSlug: 'help-7' } }) }));
const portals = reactive({});
vi.mock('dashboard/composables/store.js', () => ({ useMapGetter: () => computed(() => slug => portals[slug]) }));

const open = async () => {
  const wrapper = mount(ArticlesPage, { global: { stubs: { ChatwootArticles: { template: '<div id="articles" />' } } } });
  await flush();
  expect(wrapper.find('#articles').exists()).toBe(true);
  return wrapper;
};
const shown = async (portal, status) => {
  portals['help-7'] = portal;
  InclamoAPI.getStatus.mockImplementation(status);
  return (await open()).text();
};

beforeEach(() => vi.clearAllMocks());

it('says who reads the articles of a closed help center of a website, until it is open', async () => {
  const website = async () => ({ data: { website_account: true } });
  expect(await shown({ archived: true }, website)).toBe('Your help center is closed: only your team can open these articles.');
  expect(InclamoAPI.getStatus).toHaveBeenCalledWith('7');

  vi.clearAllMocks();
  expect(await shown({ archived: false }, website)).toBe('');
  expect(InclamoAPI.getStatus).not.toHaveBeenCalled();
});

it('says it also when the help center becomes known after the page', async () => {
  delete portals['help-7'];
  InclamoAPI.getStatus.mockResolvedValue({ data: { website_account: true } });
  const wrapper = await open();
  expect(wrapper.text()).toBe('');

  portals['help-7'] = { archived: true };
  await flush();
  expect(wrapper.text()).not.toBe('');
});

it('says nothing of any other account, nor of one that is not known', async () => {
  expect(await shown({ archived: true }, async () => ({ data: { website_account: false } }))).toBe('');
  expect(await shown({ archived: true }, async () => Promise.reject(new Error('500')))).toBe('');
});
