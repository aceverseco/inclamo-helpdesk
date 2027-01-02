// The marketplaces page over the helpdesk's answers, in the shapes it gives them.
import { h, KeepAlive, reactive, ref } from 'vue';
import { mount } from '@vue/test-utils';
import { routeLocationKey, routerKey } from 'vue-router';
import MarketplacesPage from '../components/MarketplacesPage.vue';
import { flush, RouterLinkStub, SettingsHeaderStub, SettingsLayoutStub } from './helpers';
import { byId, dialogStubs, teachDialog } from './publicationHelpers';

export const KEY = 'example-key-1';
const token = { name: 'token', kind: 'text', secret: true, required: true };

export const prom = (overrides = {}) => ({
  key: 'prom',
  title: 'Prom.ua',
  offered: true,
  counterpart: 'buyer',
  oauth: false,
  credential_fields: [token, { name: 'credential_expires_on', kind: 'date', secret: false, required: false }],
  ...overrides,
});
// A marketplace this page has never heard of: only its fields say what to ask for.
export const other = (overrides = {}) => ({
  key: 'example',
  title: 'Example Market',
  offered: true,
  counterpart: 'platform_operator',
  oauth: false,
  credential_fields: [{ name: 'login', kind: 'text', secret: false, required: true }, token, { name: 'valid_until', kind: 'date', secret: false, required: true }],
  ...overrides,
});
// A marketplace whose own operator writes, with words of its own for it.
export const epicentr = (overrides = {}) => ({
  key: 'epicentr',
  title: 'Epicentr',
  offered: true,
  counterpart: 'platform_operator',
  oauth: false,
  credential_fields: [token],
  ...overrides,
});
// A marketplace with a sign-in of its own: no key to ask for, and a site in
// each country the operator has an application for.
export const olx = (overrides = {}) => ({
  key: 'olx',
  title: 'OLX',
  offered: true,
  counterpart: 'buyer',
  oauth: true,
  credential_fields: [],
  countries: [{ code: 'ua', title: 'OLX.ua' }],
  ...overrides,
});
export const shop = (overrides = {}) => ({
  id: 5,
  platform: 'prom',
  title: 'Prom.ua',
  name: 'Example Lamps',
  status: 'connected',
  problem: null,
  problem_at: null,
  problem_until: null,
  problem_right: null,
  problem_dialog: null,
  problem_site: null,
  sites: [],
  counterpart: 'buyer',
  inbox_id: 9,
  inbox_name: 'Prom.ua · Example Lamps',
  credential_expires_on: null,
  key_ends_in_days: null,
  connected_at: '2026-12-01T10:00:00Z',
  disconnected_at: null,
  last_success_at: null,
  country: null,
  ...overrides,
});
// The two sites one key of a Prom shop opens, with the state of each.
export const sites = (prom, bigl, since = null) => [
  { key: 'prom', title: 'Prom.ua', state: prom, since: null },
  { key: 'bigl', title: 'Bigl', state: bigl, since },
];
export const olxAccount = (overrides = {}) =>
  shop({ id: 7, platform: 'olx', title: 'OLX', name: 'Example Workshop', inbox_id: 11, inbox_name: 'OLX · Example Workshop', country: 'ua', ...overrides });
export const answer = (connections = [shop()], overrides = {}) => ({ data: { encryption_configured: true, platforms: [prom()], connections, ...overrides } });

// Every request goes through `axios`, so nothing the page asks for passes unseen.
export const startHelpdesk = () => {
  const axios = { get: vi.fn(async () => answer()), post: vi.fn(), put: vi.fn(), delete: vi.fn() };
  vi.stubGlobal('axios', axios);
  const writes = () =>
    ['post', 'put', 'delete'].flatMap(method => axios[method].mock.calls.map(([url, ...body]) => [method, url.replace(/^.*\/inclamo\//, ''), ...body]));
  return { ...axios, writes };
};

// The page as the settings frame holds it, at an address with the given query;
// `shown` leaves it for another page.
export const showPage = async (query = {}) => {
  teachDialog();
  const route = reactive({ query });
  const router = { replace: vi.fn(to => Object.assign(route, to)) };
  const shown = ref(true);
  const frame = { render: () => h(KeepAlive, null, { default: () => (shown.value ? h(MarketplacesPage) : h('p')) }) };
  const wrapper = mount(frame, {
    attachTo: document.body,
    global: {
      provide: { [routeLocationKey]: route, [routerKey]: router },
      stubs: { ...dialogStubs, SettingsLayout: SettingsLayoutStub, BaseSettingsHeader: SettingsHeaderStub, RouterLink: RouterLinkStub },
    },
  });
  await flush();
  const find = id => byId(wrapper, `inclamo-marketplaces-${id}`);
  // As a person does: the pressed button has the focus.
  const press = async id => {
    const { element } = find(id);
    element.focus();
    element.click();
    await flush();
  };
  const fill = async (field, value) => {
    await find(`field-${field}`).setValue(value);
  };
  const show = async value => {
    shown.value = value;
    await flush();
  };
  return { wrapper, route, find, press, fill, show, value: field => find(`field-${field}`).element.value };
};
