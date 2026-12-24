// The Configuration tab of a WhatsApp number connected with the shop's own Meta
// app: the token and the App secret go in and never come out.
import { flushPromises, mount, RouterLinkStub } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import ConfigurationPage from 'dashboard/routes/dashboard/settings/inbox/settingsPage/ConfigurationPage.vue';
import ChatwootConfigurationPage from 'dashboard/routes/dashboard/settings/inbox/settingsPage/ConfigurationPage.chatwoot.vue';
import NumberConfiguration from '../whatsapp/NumberConfiguration.vue';
import { READ_HEALTH } from '../whatsapp/numbers';
import en from '../locale/en.json';
import { byId, later, refusal } from './publicationHelpers';

const store = vi.hoisted(() => ({ commit: vi.fn(), dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => store }));

const TOKEN = 'test-token-of-a-shop';
const SECRET = 'test-app-secret';
const TEXTS = en.WHATSAPP;

const number = ({ provider_config: config = {}, ...inbox } = {}) => ({
  id: 7,
  channel_type: 'Channel::Whatsapp',
  provider: 'whatsapp_cloud',
  callback_webhook_url: 'https://desk.example.com/webhooks/whatsapp/+15550001111',
  provider_config: { source: 'manual_setup_v2', phone_number_id: '200', business_account_id: '100', webhook_verify_token: 'verify-me', api_key_saved: true, app_secret_saved: true, ...config },
  ...inbox,
});

let axios;
let wrapper;
let toasts;
let readHealth;

const show = inbox => {
  wrapper = mount(ConfigurationPage, {
    props: { inbox },
    attachTo: document.body,
    global: {
      provide: { [READ_HEALTH]: readHealth },
      stubs: { RouterLink: RouterLinkStub, 'woot-code': { props: ['script'], template: '<code>{{ script }}</code>' } },
    },
  });
};
const field = id => byId(wrapper, id).find('input');
const save = async () => {
  await wrapper.find('form').trigger('submit');
  await flushPromises();
};
const alerts = () => wrapper.findAll('[role="alert"]').map(alert => alert.text());

beforeEach(() => {
  readHealth = vi.fn();
  axios = { patch: vi.fn(async () => ({ data: number({ provider_config: { app_secret_saved: true } }) })), post: vi.fn(async () => ({ data: { templates: [] } })) };
  vi.stubGlobal('axios', axios);
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  vi.unstubAllGlobals();
  vi.clearAllMocks();
});

describe('the configuration of a WhatsApp number', () => {
  it('says what is saved, and shows only what Meta needs to be told', () => {
    show(number());

    expect(byId(wrapper, 'whatsapp-token').text()).toContain(TEXTS.SAVED);
    expect(byId(wrapper, 'whatsapp-app-secret').text()).toContain(TEXTS.SAVED);
    expect(byId(wrapper, 'whatsapp-callback-url').find('code').text()).toBe('https://desk.example.com/webhooks/whatsapp/+15550001111');
    expect(byId(wrapper, 'whatsapp-verify-token').find('code').text()).toBe('verify-me');
    expect(byId(wrapper, 'whatsapp-no-app-secret').exists()).toBe(false);
    ['whatsapp-token', 'whatsapp-app-secret'].forEach(id => {
      expect(field(id).attributes()).toMatchObject({ type: 'password', autocomplete: 'off' });
      expect(field(id).element.value).toBe('');
    });
  });

  // An older copy of the inbox may still hold them.
  it('does not print a token or a secret it is given all the same', () => {
    show(number({ provider_config: { api_key: TOKEN, app_secret: SECRET } }));

    expect(wrapper.html()).not.toContain(TOKEN);
    expect(wrapper.html()).not.toContain(SECRET);
  });

  it('warns when incoming messages are refused for want of the App secret', () => {
    show(number({ provider_config: { app_secret_saved: false } }));

    expect(byId(wrapper, 'whatsapp-no-app-secret').text()).toBe(TEXTS.NO_APP_SECRET);
    expect(byId(wrapper, 'whatsapp-app-secret').text()).toContain(TEXTS.NOT_SET);
  });

  it('sends only what was entered, and keeps nothing of it', async () => {
    show(number({ provider_config: { app_secret_saved: false } }));
    await field('whatsapp-app-secret').setValue(` ${SECRET} `);
    await save();

    expect(axios.patch).toHaveBeenCalledTimes(1);
    const [url, body] = axios.patch.mock.calls[0];
    expect(url).toMatch(/\/inboxes\/7$/);
    expect(body).toEqual({ channel: { provider_config: { source: 'manual_setup_v2', phone_number_id: '200', business_account_id: '100', webhook_verify_token: 'verify-me', app_secret: SECRET } } });
    expect(field('whatsapp-app-secret').element.value).toBe('');
    expect(store.commit.mock.calls).toEqual([['inboxes/EDIT_INBOXES', number({ provider_config: { app_secret_saved: true } })]]);
    expect(toasts).toEqual([TEXTS.CONFIGURATION.SAVED]);
  });

  it('takes both at once, for a number that moved to another Meta app', async () => {
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await field('whatsapp-app-secret').setValue(SECRET);
    await save();

    expect(axios.patch.mock.calls[0][1].channel.provider_config).toMatchObject({ api_key: TOKEN, app_secret: SECRET });
    expect([field('whatsapp-token'), field('whatsapp-app-secret')].map(one => one.element.value)).toEqual(['', '']);
  });

  // The app of the new token sends nothing until it is given the address again.
  it('sets up incoming messages anew once the access is saved, and has the health read again', async () => {
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await save();

    expect(axios.post.mock.calls).toEqual([[expect.stringMatching(/\/inboxes\/7\/register_webhook$/)]]);
    expect(axios.patch.mock.invocationCallOrder[0]).toBeLessThan(axios.post.mock.invocationCallOrder[0]);
    expect(toasts).toEqual([TEXTS.CONFIGURATION.SAVED]);
    expect(alerts()).toEqual([]);
    expect(readHealth).toHaveBeenCalledTimes(1);
  });

  it('says that messages will not arrive when that failed, why, and tries again', async () => {
    axios.post.mockRejectedValue(refusal(422, { error: 'Webhook setup failed: This app has no permission.' }));
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await save();

    expect(alerts()).toHaveLength(1);
    [TEXTS.CONFIGURATION.RECEIVING_FAILED, 'Webhook setup failed: This app has no permission.'].forEach(words => expect(alerts()[0]).toContain(words));
    expect(toasts).toEqual([]);
    expect(field('whatsapp-token').element.value).toBe('');
    expect(store.commit).toHaveBeenCalledTimes(1);
    expect(readHealth).toHaveBeenCalledTimes(1);

    axios.post.mockRejectedValue(new Error('no answer'));
    await byId(wrapper, 'whatsapp-receiving-retry').trigger('click');
    await flushPromises();
    expect(alerts()[0]).toContain(TEXTS.ERRORS.no_answer);

    axios.post.mockResolvedValue({ data: {} });
    await byId(wrapper, 'whatsapp-receiving-retry').trigger('click');
    await flushPromises();
    expect(alerts()).toEqual([]);
    expect(toasts).toEqual([TEXTS.CONFIGURATION.RECEIVING_SET]);
    expect(axios.patch).toHaveBeenCalledTimes(1);
    expect(readHealth).toHaveBeenCalledTimes(3);
  });

  it('says it on whatever tab the administrator has gone to meanwhile', async () => {
    const answer = later();
    axios.post.mockReturnValue(answer.promise);
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await save();
    wrapper.unmount();
    answer.reject(refusal(422, { error: 'words of Meta' }));
    await flushPromises();

    expect(toasts).toEqual([TEXTS.CONFIGURATION.RECEIVING_FAILED]);
  });

  it('asks for something to save, at the field that is needed', async () => {
    show(number({ provider_config: { app_secret_saved: false } }));
    await save();

    expect(axios.patch).not.toHaveBeenCalled();
    expect(alerts()).toEqual([TEXTS.CONFIGURATION.NOTHING_ENTERED]);
    expect(document.activeElement).toBe(field('whatsapp-app-secret').element);
  });

  it.each([
    ['whatsapp-app-secret', { error: 'app_secret_mismatch', message: 'words' }, TEXTS.ERRORS.app_secret_mismatch],
    ['whatsapp-token', { message: 'Provider config Invalid Credentials', attributes: ['provider_config'] }, TEXTS.ERRORS.invalid_token],
    ['whatsapp-token', { error: 'meta_unavailable', message: 'words' }, TEXTS.ERRORS.meta_unavailable],
  ])('says a refusal at %s and leaves what was typed', async (id, data, words) => {
    axios.patch.mockRejectedValue(refusal(422, data));
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await field('whatsapp-app-secret').setValue(SECRET);
    await save();

    expect(alerts()).toEqual([words]);
    expect(byId(wrapper, id).find('[role="alert"]').exists()).toBe(true);
    expect(document.activeElement).toBe(field(id).element);
    expect(field('whatsapp-token').element.value).toBe(TOKEN);
    expect(store.commit).not.toHaveBeenCalled();
  });

  // The token that is saved is checked at every save, whatever was entered.
  it('asks for a new token too when only the App secret was entered and the saved token is refused', async () => {
    axios.patch.mockRejectedValue(refusal(422, { message: 'Provider config Invalid Credentials', attributes: ['provider_config'] }));
    show(number({ provider_config: { app_secret_saved: false } }));
    await field('whatsapp-app-secret').setValue(SECRET);
    await save();

    expect(alerts()).toEqual([TEXTS.ERRORS.saved_token_refused]);
    expect(byId(wrapper, 'whatsapp-token').find('[role="alert"]').exists()).toBe(true);
    expect(document.activeElement).toBe(field('whatsapp-token').element);
    expect(field('whatsapp-app-secret').element.value).toBe(SECRET);
  });

  it('saves once however often it is pressed', async () => {
    const answer = later();
    axios.patch.mockReturnValue(answer.promise);
    show(number());
    await field('whatsapp-token').setValue(TOKEN);
    await save();
    await save();
    answer.resolve({ data: number() });
    await flushPromises();

    expect(axios.patch).toHaveBeenCalledTimes(1);
  });

  it('leads to the page where templates are created and deleted', () => {
    show(number());

    expect(wrapper.findComponent(RouterLinkStub).props('to')).toEqual({ name: 'settings_templates' });
  });

  it('reads the templates again, and says so when Meta does not answer', async () => {
    show(number());
    await byId(wrapper, 'whatsapp-refresh-templates').trigger('click');
    await flushPromises();
    expect(axios.post.mock.calls[0]).toEqual([expect.stringMatching(/\/inclamo\/whatsapp_templates\/refresh$/), { inbox_id: 7 }]);
    expect(toasts).toEqual([TEXTS.TEMPLATES.REFRESHED]);

    axios.post.mockRejectedValue(refusal(502, { error: 'unavailable', message: 'words' }));
    await byId(wrapper, 'whatsapp-refresh-templates').trigger('click');
    await flushPromises();
    expect(byId(wrapper, 'whatsapp-refresh-failure').text()).toBe(TEXTS.TEMPLATES.NOT_REFRESHED);
  });

  // Meta's own window, where such a number would be connected again, is not offered.
  it('takes the access of the own Meta app for a number of Embedded Signup that cannot be connected there again', async () => {
    show(number({ reauthorization_required: true, provider_config: { source: 'embedded_signup' } }));
    expect(byId(wrapper, 'whatsapp-no-app-secret').text()).toBe(TEXTS.ACCESS_LOST);
    await field('whatsapp-token').setValue(TOKEN);
    await field('whatsapp-app-secret').setValue(SECRET);
    await save();

    expect(axios.patch.mock.calls[0][1].channel.provider_config).toEqual({ phone_number_id: '200', business_account_id: '100', webhook_verify_token: 'verify-me', api_key: TOKEN, app_secret: SECRET });
  });

  it.each([
    ['an email inbox', { channel_type: 'Channel::Email' }],
    ['a number of Embedded Signup where that is offered', number({ provider_config: { source: 'embedded_signup' } })],
    ['a 360dialog number', number({ provider: 'default' })],
  ])("leaves %s to Chatwoot's page", (_, inbox) => {
    vi.stubGlobal('chatwootConfig', { whatsappAppId: '900' });
    wrapper = mount(ConfigurationPage, { props: { inbox }, shallow: true });

    expect(wrapper.findComponent(NumberConfiguration).exists()).toBe(false);
    expect(wrapper.findComponent(ChatwootConfigurationPage).props('inbox')).toEqual(inbox);
  });
});
