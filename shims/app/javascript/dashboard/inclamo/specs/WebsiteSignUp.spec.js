import { mount, flushPromises } from '@vue/test-utils';
import { createRouter, createMemoryHistory } from 'vue-router';
import { createStore } from 'vuex';
import { useAlert } from 'dashboard/composables';
import Login from 'v3/views/login/Index.vue';
import routes from 'v3/views/routes';
import { setLanguage } from '../i18n';
import { websiteSignUpMessage } from '../websiteSignUp';

// The login page's link to the helpdesk's own sign-up page
// (docs/behavior/website-sign-up): only while the operator has it open; and the
// line for a person whom the link of a letter sent there. The sign-up page
// itself is drawn by the server.
vi.mock('dashboard/composables', async original => ({ ...(await original()), useAlert: vi.fn() }));

const Field = { name: 'FormInput', template: '<label><slot /></label>' };

const open = async (config, address = '/app/login') => {
  window.globalConfig = config;
  const pages = ['login', 'auth_signup', 'auth_reset_password'];
  const router = createRouter({ history: createMemoryHistory(), routes: routes.filter(route => pages.includes(route.name)) });
  router.push(address);
  await router.isReady();
  const store = createStore({ modules: { globalConfig: { namespaced: true, getters: { get: () => ({ installationName: 'Inclamo' }) } } } });
  const wrapper = mount({ template: '<router-view />' }, {
    global: { plugins: [router, store], stubs: { FormInput: Field, NextButton: true, Icon: true } },
  });
  await flushPromises();
  return wrapper.findComponent(Login);
};
const ours = page => page.find('[data-testid="inclamo-website-sign-up"]');
const chatwoots = page => page.find('a[href="/app/auth/signup"]');

describe('The way to the sign-up page on the login page', () => {
  beforeEach(() => {
    window.chatwootConfig = { signupEnabled: 'false', allowedLoginMethods: ['email'] };
  });
  afterEach(() => {
    delete window.globalConfig;
    delete window.chatwootConfig;
  });

  it('is there while sign-up is open, and loads nothing of the captcha', async () => {
    const page = await open({ INCLAMO_WEBSITE_SIGN_UP: true });

    expect(ours(page).attributes('href')).toBe('/inclamo/sign-up');
    expect(chatwoots(page).exists()).toBe(false);
    expect(page.findAll('script, iframe')).toHaveLength(0);
    expect(page.html()).not.toMatch(/captcha/i);
  });

  it.each([undefined, {}, { INCLAMO_WEBSITE_SIGN_UP: false }, { INCLAMO_WEBSITE_SIGN_UP: 'true' }])(
    'is not there while it is closed (%o)',
    async config => {
      const page = await open(config);

      expect(ours(page).exists()).toBe(false);
      expect(page.html()).not.toContain('sign-up');
    }
  );

  it("takes the place of Chatwoot's own, which an installation that opened that one keeps", async () => {
    window.chatwootConfig.signupEnabled = 'true';

    const chatwootsOnly = await open({ INCLAMO_WEBSITE_SIGN_UP: false });
    expect(chatwoots(chatwootsOnly).exists()).toBe(true);
    expect(ours(chatwootsOnly).exists()).toBe(false);

    const both = await open({ INCLAMO_WEBSITE_SIGN_UP: true });
    expect(ours(both).exists()).toBe(true);
    expect(chatwoots(both).exists()).toBe(false);
  });
});

describe('The line for a person whose account is ready', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    window.chatwootConfig = { signupEnabled: 'false', allowedLoginMethods: ['email'] };
  });
  afterEach(() => {
    setLanguage('en');
    delete window.globalConfig;
    delete window.chatwootConfig;
  });

  // "Forgot your password?" stands there for one who has none, and Google's button
  // for one who always came that way.
  it.each([
    ['en', false, 'Your account is ready. Sign in with your password.'],
    ['uk', false, 'Ваш акаунт готовий. Увійдіть із паролем.'],
    ['en', true, 'Your account is ready. Sign in with your password or with Google.'],
    ['uk', true, 'Ваш акаунт готовий. Увійдіть із паролем або через Google.'],
  ])('names the ways the page has beside the ordinary form (%s, with Google: %s)', async (language, google, text) => {
    setLanguage(language);
    const page = await open({ INCLAMO_WEBSITE_SIGN_UP: true, INCLAMO_GOOGLE_SIGN_IN: google }, '/app/login?error=account-ready');

    expect(useAlert.mock.calls).toEqual([[text, { duration: 6000 }]]);
    expect(page.find('form').exists()).toBe(true);
    expect(page.find('a[href="/app/auth/reset/password"]').exists()).toBe(true);
  });

  it('is said for nothing else', () => {
    expect(['no-account-found', 'google-failed', 'constructor', '', undefined].map(websiteSignUpMessage)).toEqual(Array(5).fill(undefined));
  });
});
