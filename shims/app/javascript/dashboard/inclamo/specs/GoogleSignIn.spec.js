import { mount, flushPromises } from '@vue/test-utils';
import { createRouter, createMemoryHistory } from 'vue-router';
import { createStore } from 'vuex';
import { useAlert } from 'dashboard/composables';
import Login from 'v3/views/login/Index.vue';
import routes from 'v3/views/routes';
import { setLanguage } from '../i18n';
import { googleSignInMessage, secondFactorToken } from '../googleSignIn';

// The login page with "Sign in with Google" (docs/behavior/google-sign-in): the
// button only where the operator set it up, the line for a person the helpdesk
// sent back, and the code form for a user with a second factor. The page is
// drawn by Chatwoot's own route, so its address says what it is given.
vi.mock('dashboard/composables', async original => ({ ...(await original()), useAlert: vi.fn() }));

const CodeForm = { name: 'MfaVerification', props: ['mfaToken'], emits: ['verified', 'cancel'], template: '<form data-testid="code-form" />' };
const Field = { name: 'FormInput', template: '<label><slot /></label>' };

const openAt = async address => {
  const router = createRouter({ history: createMemoryHistory(), routes: routes.filter(route => route.name === 'login') });
  router.push(address);
  await router.isReady();
  const store = createStore({ modules: { globalConfig: { namespaced: true, getters: { get: () => ({ installationName: 'Inclamo' }) } } } });
  const wrapper = mount({ template: '<router-view />' }, {
    global: {
      plugins: [router, store],
      stubs: { MfaVerification: CodeForm, FormInput: Field, NextButton: true, RouterLink: true, Icon: true },
    },
  });
  await flushPromises();
  // The page shows its line in the next tick and clears the address when idle.
  await new Promise(resolve => { setTimeout(resolve, 0); });
  await flushPromises();
  return { router, page: wrapper.findComponent(Login) };
};
const button = page => page.find('[data-testid="inclamo-google-sign-in"]');
const codeForm = page => page.findComponent(CodeForm);
// Whatever the page would fetch by itself: pictures, scripts, frames, styles.
const loaded = page =>
  page.findAll('img, script, iframe, link, source, object, embed').map(element => element.attributes('src') || element.attributes('href') || element.attributes('data'));

describe('Sign in with Google on the login page', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    setLanguage('en');
    window.chatwootConfig = { signupEnabled: 'false', allowedLoginMethods: ['email', 'google_oauth'] };
    window.globalConfig = { INCLAMO_GOOGLE_SIGN_IN: true };
  });
  afterEach(() => {
    delete window.globalConfig;
    delete window.chatwootConfig;
  });

  it('leads to the address of the helpdesk that goes on to Google, and loads nothing from outside', async () => {
    const { page } = await openAt('/app/login');

    expect(button(page).text()).toBe('Sign in with Google');
    expect(button(page).attributes('href')).toBe('/inclamo/sign-in/google');
    expect(page.find('form').exists()).toBe(true);
    expect(loaded(page)).toEqual(['/brand-assets/inclamo-logo-combined.jpg']);
    expect(page.html()).not.toMatch(/https?:/);
  });

  it('speaks Ukrainian where the interface does', async () => {
    setLanguage('uk');
    const { page } = await openAt('/app/login?error=google-no-account');

    expect(button(page).text()).toBe('Увійти через Google');
    expect(useAlert).toHaveBeenCalledWith('Акаунта з цією поштою немає.', { duration: 6000 });
  });

  it.each([undefined, {}, { INCLAMO_GOOGLE_SIGN_IN: false }, { INCLAMO_GOOGLE_SIGN_IN: 'true' }])(
    'is not there where the operator did not set it up (%o), and the page is as it was',
    async config => {
      window.globalConfig = config;
      const { page, router } = await openAt('/app/login#mfa_token=a-token');

      expect(button(page).exists()).toBe(false);
      expect(page.findComponent({ name: 'SimpleDivider' }).exists()).toBe(false);
      expect(page.find('section.mt-15').classes()).toContain('mb-8');
      expect(codeForm(page).exists()).toBe(false);
      expect(router.currentRoute.value.fullPath).toBe('/app/login#mfa_token=a-token');
      expect(loaded(page)).toEqual(['/brand-assets/inclamo-logo-combined.jpg']);
      expect(page.html()).not.toMatch(/https?:|google/i);
    }
  );

  it.each([
    ['google-no-account', 'There is no account with this email.'],
    ['google-other-mailbox', 'Google does not run the mailbox of this address. Please sign in with your password.'],
    ['google-failed', 'That did not work. Please try again.'],
  ])('says why nobody was signed in, once: %s', async (code, text) => {
    const { page, router } = await openAt(`/app/login?error=${code}`);

    expect(useAlert.mock.calls).toEqual([[text, { duration: 6000 }]]);
    expect(router.currentRoute.value.fullPath).toBe('/app/login');
    expect(button(page).exists()).toBe(true);
  });

  it('leaves the lines of Chatwoot\'s own errors to Chatwoot', async () => {
    await openAt('/app/login?error=no-account-found');

    expect(useAlert).toHaveBeenCalledTimes(1);
    expect(useAlert.mock.calls[0][0]).not.toBe('There is no account with this email.');
    expect(['no-account-found', 'constructor', '', undefined].map(googleSignInMessage)).toEqual([undefined, undefined, undefined, undefined]);
  });

  it('asks a user with a second factor for the code, and takes the token out of the address', async () => {
    const { page, router } = await openAt('/app/login#mfa_token=header.payload.signature');

    expect(codeForm(page).props('mfaToken')).toBe('header.payload.signature');
    expect(button(page).exists()).toBe(false);
    expect(router.currentRoute.value.fullPath).toBe('/app/login');
    expect(router.options.history.location).toBe('/app/login');
    expect(useAlert).not.toHaveBeenCalled();
  });

  it('goes back to the password and the button when they give the code up', async () => {
    const { page } = await openAt('/app/login#mfa_token=a-token');

    codeForm(page).vm.$emit('cancel');
    await flushPromises();

    expect(codeForm(page).exists()).toBe(false);
    expect(button(page).exists()).toBe(true);
  });

  it('is the ordinary page for an address without a token', async () => {
    const { page, router } = await openAt('/app/login#something-else');

    expect(codeForm(page).exists()).toBe(false);
    expect(router.currentRoute.value.hash).toBe('#something-else');
    expect(['', undefined, '#', '#mfa_token='].map(hash => secondFactorToken(hash) || null)).toEqual([null, null, null, null]);
  });
});
