// The settings of one WhatsApp number, as Chatwoot's page with our tabs in it:
// what is missing is said whichever tab is open, and a new access is seen on
// all of them.
import { createStore } from 'vuex';
import { flushPromises, mount, RouterLinkStub } from '@vue/test-utils';
import { router } from 'dashboard/routes';
import en from '../locale/en.json';
import { byId, refusal } from './publicationHelpers';

// The page the address of an inbox's settings opens.
const InboxSettings = router.getRoutes().find(({ name }) => name === 'settings_inbox_show').components.default;

const TEXTS = en.WHATSAPP;
const number = ({ provider_config: config = {}, ...inbox } = {}) => ({
  id: 7,
  name: 'Example Lamps WhatsApp',
  channel_type: 'Channel::Whatsapp',
  provider: 'whatsapp_cloud',
  provider_config: { source: 'manual_setup_v2', phone_number_id: '200', business_account_id: '100', api_key_saved: true, app_secret_saved: true, ...config },
  ...inbox,
});
const HEALTHY = { data: { health_status: { can_send_message: 'AVAILABLE', entities: [] } } };

let axios;
let wrapper;

const open = async (inbox, { tab, features = [] } = {}) => {
  const store = createStore({
    state: { inboxes: [inbox] },
    getters: {
      getCurrentAccountId: () => 1,
      'accounts/isFeatureEnabledonAccount': () => (_, feature) => features.includes(feature),
      'globalConfig/isOnChatwootCloud': () => false,
      'globalConfig/isMetaMessageSendingDisabled': () => false,
      'inboxes/getUIFlags': () => ({}),
      'inboxes/getInbox': state => id => state.inboxes.find(one => one.id === Number(id)) || {},
      'inboxes/getInstagramInboxByInstagramId': () => () => undefined,
      'portals/allPortals': () => [],
    },
    mutations: {
      'inboxes/EDIT_INBOXES': (state, saved) => {
        state.inboxes = [saved];
      },
    },
    actions: Object.fromEntries(['agents/get', 'teams/get', 'labels/get', 'portals/index'].map(name => [name, () => {}])),
  });
  wrapper = mount(InboxSettings, {
    attachTo: document.body,
    global: {
      plugins: [store],
      mocks: { $route: { params: { accountId: 1, inboxId: 7, tab }, query: {} } },
      stubs: {
        // Chatwoot's first tab, which is not looked at here.
        ...Object.fromEntries(['SettingsFieldSection', 'SettingsToggleSection', 'SettingsAccordion', 'Avatar', 'NextButton', 'WhatsappManualMigrationDialog'].map(name => [name, true])),
        RouterLink: RouterLinkStub,
        'woot-tabs': { emits: ['change'], template: '<nav><slot /></nav>' },
        'woot-tabs-item': { props: ['index', 'name'], template: '<button type="button" :data-tab="name" @click="$parent.$emit(\'change\', index)">{{ name }}</button>' },
        'woot-code': true,
      },
    },
  });
  await flushPromises();
};
const goTo = async tab => {
  await wrapper.find(`[data-tab="INBOX_MGMT.TABS.${tab}"]`).trigger('click');
  await flushPromises();
};
const notice = () => byId(wrapper, 'whatsapp-access-notice');
const healthReads = () => axios.get.mock.calls.filter(([url]) => url.endsWith('/inboxes/7/health')).length;

beforeEach(() => {
  axios = { get: vi.fn(async () => HEALTHY), patch: vi.fn(), post: vi.fn(async () => ({ data: {} })) };
  vi.stubGlobal('axios', axios);
  vi.spyOn(window.history, 'replaceState').mockImplementation(() => {});
});
afterEach(() => {
  wrapper.unmount();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('the settings of a WhatsApp number', () => {
  it('says on every tab that incoming messages are refused, and leads to where the App secret is entered', async () => {
    await open(number({ provider_config: { app_secret_saved: false } }));
    expect(notice().text()).toContain(TEXTS.NO_APP_SECRET);

    await goTo('ACCOUNT_HEALTH');
    expect(byId(wrapper, 'whatsapp-health').text()).toBe(TEXTS.HEALTH.SENDING.AVAILABLE);
    expect(notice().text()).toContain(TEXTS.NO_APP_SECRET);

    await notice().find('button').trigger('click');
    await flushPromises();
    expect(byId(wrapper, 'whatsapp-configuration').exists()).toBe(true);
    // Said once, beside the field.
    expect(notice().exists()).toBe(false);
    expect(byId(wrapper, 'whatsapp-no-app-secret').text()).toBe(TEXTS.NO_APP_SECRET);
  });

  it.each([
    ['a number that has everything', number()],
    ['another channel', { id: 7, name: 'Mail', channel_type: 'Channel::Email' }],
  ])('has nothing to add for %s', async (_, inbox) => {
    await open(inbox);

    expect(notice().exists()).toBe(false);
    expect(wrapper.text()).toContain(inbox.name);
  });

  it('shows the health with the new access, without a reload', async () => {
    axios.get.mockRejectedValue(refusal(422, { error: { type: 'authorization', message: 'The session has expired.' } }));
    axios.patch.mockResolvedValue({ data: number() });
    await open(number());
    await goTo('ACCOUNT_HEALTH');
    expect(wrapper.text()).toContain('The session has expired.');

    await goTo('CONFIGURATION');
    axios.get.mockResolvedValue(HEALTHY);
    await byId(wrapper, 'whatsapp-token').find('input').setValue('test-token-of-a-shop');
    await byId(wrapper, 'whatsapp-configuration').find('form').trigger('submit');
    await flushPromises();
    await goTo('ACCOUNT_HEALTH');

    expect(healthReads()).toBe(2);
    expect(wrapper.text()).not.toContain('The session has expired.');
    expect(byId(wrapper, 'whatsapp-health').text()).toBe(TEXTS.HEALTH.SENDING.AVAILABLE);
  });

  describe('connected through Embedded Signup', () => {
    const lost = number({ reauthorization_required: true, provider_config: { source: 'embedded_signup' } });
    const reconnect = () => wrapper.findAllComponents({ name: 'InboxReconnectionRequired' });
    const chatwoots = () => wrapper.html().includes('INBOX_MGMT.CLICK_TO_RECONNECT') || wrapper.html().includes('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_MANUAL_MIGRATION');

    // Chatwoot's way back leads through Meta's window, or a form without an App secret.
    it('is given its own access where Embedded Signup is not offered', async () => {
      axios.get.mockResolvedValue({ data: { ...HEALTHY.data, is_on_biz_app: false } });
      await open(lost, { features: ['whatsapp_manual_transfer'] });

      expect(notice().text()).toContain(TEXTS.ACCESS_LOST);
      expect(chatwoots()).toBe(false);
      expect(reconnect()).toHaveLength(0);
      await notice().find('button').trigger('click');
      await flushPromises();
      expect(byId(wrapper, 'whatsapp-configuration').exists()).toBe(true);
    });

    it("is left to Chatwoot's banner where it is offered", async () => {
      vi.stubGlobal('chatwootConfig', { whatsappAppId: '900' });
      await open(lost);

      expect(notice().exists()).toBe(false);
      expect(chatwoots()).toBe(true);
    });
  });
});
