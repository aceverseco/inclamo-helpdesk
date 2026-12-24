// An administrator connects a WhatsApp number in Chatwoot's setup by hand: what
// the overlay adds to it, from the first step to the last.
import { flushPromises, mount } from '@vue/test-utils';
import WhatsappManualSetup from 'dashboard/routes/dashboard/settings/inbox/channels/WhatsappManualSetup.vue';
import en from '../locale/en.json';
import { later, refusal } from './publicationHelpers';

vi.mock('vuex', async original => ({ ...(await original()), useStore: () => ({ dispatch: vi.fn() }) }));
vi.mock('vue-router', () => ({ useRoute: () => ({ name: 'here', params: {} }), useRouter: () => ({ push: vi.fn(), replace: vi.fn() }) }));
vi.mock('shared/composables/useBranding', () => ({ useBranding: () => ({ replaceInstallationName: text => text }) }));

const TOKEN = 'test-token-of-a-shop';
const SECRET = 'test-app-secret';
const TEXTS = en.WHATSAPP;
const PREVIEW = { display_phone_number: '+15550001111', verified_name: 'Example Lamps', phone_number_id: '200', waba_id: '100', suggested_inbox_name: 'Example Lamps WhatsApp' };

let axios;
let wrapper;

const press = async label => {
  await wrapper.findAll('button').find(button => button.text() === `INBOX_MGMT.ADD.WHATSAPP.MANUAL_SETUP.ACTIONS.${label}`).trigger('click');
  await flushPromises();
};
const tokenField = () => wrapper.find('input[aria-describedby="inclamo-whatsapp-token-error"]');
const secretBlock = () => wrapper.find('[data-testid="whatsapp-app-secret"]');
const secretField = () => secretBlock().find('input');
const alerts = () => wrapper.findAll('[role="alert"]').map(alert => alert.text());
const sent = path => axios.post.mock.calls.filter(([url]) => url.endsWith(path)).map(([, body]) => body);
const toCredentials = async () => {
  await press('APP_READY');
  const [number, account] = wrapper.findAll('input');
  await number.setValue('200');
  await account.setValue('100');
  await press('NEXT');
};
const check = async (secret = SECRET) => {
  await tokenField().setValue(` ${TOKEN} `);
  await secretField().setValue(secret);
  await press('VERIFY_DETAILS');
};

beforeEach(async () => {
  Element.prototype.scrollIntoView = vi.fn();
  axios = { get: vi.fn(async () => ({ data: {} })), post: vi.fn(async url => ({ data: url.endsWith('/preview') ? PREVIEW : { id: 7, number_access: true, template_access: true } })) };
  vi.stubGlobal('axios', axios);
  wrapper = mount(WhatsappManualSetup, { attachTo: document.body, global: { stubs: { I18nT: true } } });
});
afterEach(() => {
  wrapper.unmount();
  vi.unstubAllGlobals();
});

describe('connecting a WhatsApp number by hand', () => {
  it('says from the start who bills the messages and which number to take', () => {
    const notice = wrapper.find('[data-testid="whatsapp-setup-notice"]');

    expect(notice.text()).toContain('Meta bills your business directly for WhatsApp messages. Add a payment method in WhatsApp Manager.');
    expect(notice.text()).toContain('Use a number that is not used in the WhatsApp Business app.');
    expect(notice.find('a').attributes()).toMatchObject({ target: '_blank', rel: 'noopener noreferrer' });
  });

  it('asks for the App secret beside the token, in a field that shows and keeps nothing', async () => {
    await toCredentials();

    expect(secretBlock().find('label').text()).toBe(TEXTS.APP_SECRET);
    expect(secretBlock().find('label').attributes('for')).toBe(secretField().attributes('id'));
    expect(secretBlock().text()).toContain('App settings > Basic');
    [tokenField(), secretField()].forEach(field => expect(field.attributes()).toMatchObject({ type: 'password', autocomplete: 'off' }));
  });

  it('sends the secret with the check and again with the connection', async () => {
    await toCredentials();
    await check(` ${SECRET} `);
    await press('CONNECT');

    expect(sent('/manual/preview')).toEqual([{ waba_id: '100', phone_number_id: '200', access_token: TOKEN, app_secret: SECRET }]);
    expect(sent('/manual/connect')).toEqual([{ waba_id: '100', phone_number_id: '200', access_token: TOKEN, app_secret: SECRET, inbox_name: 'Example Lamps WhatsApp' }]);
  });

  it.each(['app_secret_required', 'app_secret_mismatch'])('says %s at the field of the secret and nowhere else', async code => {
    axios.post.mockRejectedValue(refusal(422, { error: code, message: 'words of the server' }));
    await toCredentials();
    await check(code === 'app_secret_required' ? '' : 'of-another-app');

    expect(alerts()).toEqual([TEXTS.ERRORS[code]]);
    expect(secretBlock().find('[role="alert"]').exists()).toBe(true);
    expect([secretField(), tokenField()].map(field => field.attributes('aria-invalid'))).toEqual(['true', 'false']);
    expect(secretField().attributes('aria-describedby')).toContain(secretBlock().find('[role="alert"]').attributes('id'));
    expect(document.activeElement).toBe(secretField().element);

    await secretField().setValue(SECRET);
    expect(alerts()).toEqual([]);
  });

  it('goes back to the field when the secret is refused only at the last press', async () => {
    await toCredentials();
    await check();
    axios.post.mockRejectedValue(refusal(422, { error: 'app_secret_mismatch', message: 'words of the server' }));
    await press('CONNECT');

    expect(alerts()).toEqual([TEXTS.ERRORS.app_secret_mismatch]);
    expect(document.activeElement).toBe(secretField().element);
  });

  it.each([
    [{ error: 'number_in_business_app', message: 'words of the server' }, 'This number is used in the WhatsApp Business app. Use another number.'],
    [{ message: 'The token can access the number but cannot access message templates.' }, 'The token can access the number but cannot access message templates.'],
  ])('says any other refusal in full under the token', async (answer, words) => {
    axios.post.mockRejectedValue(refusal(422, answer));
    await toCredentials();
    await check();

    expect(alerts()).toEqual([words]);
    expect(wrapper.find('#inclamo-whatsapp-token-error').text()).toBe(words);
    expect(wrapper.find('#inclamo-whatsapp-token-error').classes()).not.toContain('truncate');
    expect(tokenField().attributes('aria-invalid')).toBe('true');
  });

  it('keeps neither the token nor the secret once the number is connected', async () => {
    await toCredentials();
    await check();
    const held = () => JSON.stringify(wrapper.vm.$.setupState.form);
    expect(held()).toContain(TOKEN);

    const answer = later();
    axios.post.mockReturnValue(answer.promise);
    await press('CONNECT');
    answer.resolve({ data: { id: 7, number_access: true, template_access: true } });
    await flushPromises();

    expect(wrapper.text()).toContain('INBOX_MGMT.ADD.WHATSAPP.MANUAL_SETUP.VERIFY.TITLE');
    expect(held()).not.toContain(TOKEN);
    expect(held()).not.toContain(SECRET);
    expect(wrapper.html()).not.toContain(TOKEN);
  });

  it('keeps what was typed when the connection failed, so that it can be tried again', async () => {
    await toCredentials();
    await check();
    axios.post.mockRejectedValueOnce(refusal(422, { message: 'This WhatsApp number is already connected to another inbox.' }));
    await press('CONNECT');
    await press('CONNECT');

    expect(sent('/manual/connect').map(body => body.app_secret)).toEqual([SECRET, SECRET]);
  });
});
