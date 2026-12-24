// Chatwoot's pages right before and right after the setup of a WhatsApp number:
// they must not promise less work than there is, nor ask for work that is done.
import { createStore } from 'vuex';
import { flushPromises, mount, RouterLinkStub } from '@vue/test-utils';
// First, as in the application: these pages and the router import each other.
import 'dashboard/routes';
import Whatsapp from 'dashboard/routes/dashboard/settings/inbox/channels/Whatsapp.vue';
import ChatwootWhatsapp from 'dashboard/routes/dashboard/settings/inbox/channels/Whatsapp.chatwoot.vue';
import FinishSetup from 'dashboard/routes/dashboard/settings/inbox/FinishSetup.vue';
import ChatwootFinishSetup from 'dashboard/routes/dashboard/settings/inbox/FinishSetup.chatwoot.vue';
import { byId, refusal } from './publicationHelpers';

const at = vi.hoisted(() => ({ route: {}, push: null }));
vi.mock('vue-router', async original => ({ ...(await original()), useRoute: () => at.route, useRouter: () => ({ push: (...given) => at.push(...given) }) }));
vi.mock('qrcode', () => ({ default: { toDataURL: async () => 'data:image/png;base64,qr' } }));

const NUMBER = {
  id: 7,
  channel_type: 'Channel::Whatsapp',
  provider: 'whatsapp_cloud',
  phone_number: '+15550001111',
  callback_webhook_url: 'https://desk.example.com/webhooks/whatsapp/+15550001111',
  provider_config: { source: 'manual_setup_v2', webhook_verify_token: 'verify-me' },
};

let axios;
let wrapper;

const show = (component, { inbox = {}, restricted = false } = {}) => {
  const store = createStore({
    getters: {
      'accounts/getAccount': () => () => ({ id: 1 }),
      'accounts/isFeatureEnabledonAccount': () => () => false,
      'globalConfig/isOnChatwootCloud': () => false,
      'globalConfig/isMetaInboxCreationDisabled': () => restricted,
      'globalConfig/isMetaMessageSendingDisabled': () => false,
      'inboxes/getInbox': () => () => inbox,
      'inboxes/getInboxById': () => () => inbox,
      'inboxes/getFacebookInboxByInstagramId': () => () => undefined,
    },
  });
  wrapper = mount(component, {
    shallow: true,
    global: {
      plugins: [store],
      mocks: { $route: at.route, $t: key => key },
      renderStubDefaultSlot: true,
      stubs: { ChannelSelector: false, EmptyState: false, RouterLink: RouterLinkStub, 'woot-code': true },
    },
  });
  return flushPromises();
};

beforeEach(() => {
  at.route = { name: 'here', params: { accountId: 1, inbox_id: 7 }, query: {} };
  at.push = vi.fn();
  axios = { get: vi.fn(async () => ({ data: { callback_configured: true, subscription_verified: true } })) };
  vi.stubGlobal('axios', axios);
});
afterEach(() => {
  wrapper.unmount();
  vi.unstubAllGlobals();
});

describe('the choice of a provider', () => {
  it('says that the number is set up by hand where Embedded Signup is not offered', async () => {
    await show(Whatsapp);

    expect(wrapper.text()).toContain('SELECT_PROVIDER.RESTRICTION_DESCRIPTION');
    expect(wrapper.text()).toContain('PROVIDERS.WHATSAPP_CLOUD_MANUAL_SETUP_DESC');
    expect(wrapper.text()).not.toContain('PROVIDERS.WHATSAPP_CLOUD_DESC');

    await byId(wrapper, 'whatsapp-provider-cloud').trigger('click');
    expect(at.push.mock.calls).toEqual([[{ name: 'here', params: at.route.params, query: { provider: 'whatsapp' } }]]);
  });

  it.each([
    ['Embedded Signup is offered', { whatsappAppId: '900' }, {}, {}],
    ['a provider is chosen', undefined, { provider: 'whatsapp' }, {}],
    ['Meta restricts new numbers', undefined, {}, { restricted: true }],
  ])("is Chatwoot's page when %s", async (_, config, query, options) => {
    vi.stubGlobal('chatwootConfig', config);
    at.route.query = query;
    await show(Whatsapp, options);

    expect(wrapper.findComponent(ChatwootWhatsapp).exists()).toBe(true);
    expect(byId(wrapper, 'whatsapp-provider-choice').exists()).toBe(false);
  });
});

describe('the end of the setup', () => {
  it('asks for nothing more when Meta already sends the messages here', async () => {
    await show(FinishSetup, { inbox: NUMBER });

    expect(axios.get.mock.calls).toEqual([[expect.stringMatching(/\/whatsapp\/manual\/7\/webhook_status$/)]]);
    expect(byId(wrapper, 'whatsapp-ready').text()).toContain('INBOX_MGMT.FINISH.TITLE');
    expect(wrapper.find('img').attributes('src')).toBe('data:image/png;base64,qr');
    expect(wrapper.findAllComponents(RouterLinkStub).map(link => link.props('to'))).toEqual([
      { name: 'settings_inbox_show', params: { inboxId: 7 } },
      { name: 'inbox_dashboard', params: { inboxId: 7 } },
    ]);
    expect(wrapper.findComponent(ChatwootFinishSetup).exists()).toBe(false);
  });

  it.each([
    ['is not set', async () => ({ data: { callback_configured: true, subscription_verified: false } })],
    ['cannot be read', async () => Promise.reject(refusal(422, { message: 'words' }))],
  ])('shows how to set the webhook by hand when it %s', async (_, answer) => {
    axios.get.mockImplementation(answer);
    await show(FinishSetup, { inbox: NUMBER });

    expect(wrapper.findComponent(ChatwootFinishSetup).exists()).toBe(true);
  });

  it("leaves every other inbox to Chatwoot's page", async () => {
    await show(FinishSetup, { inbox: { id: 7, channel_type: 'Channel::Email' } });

    expect(axios.get).not.toHaveBeenCalled();
    expect(wrapper.findComponent(ChatwootFinishSetup).exists()).toBe(true);
  });
});
