import { mount, flushPromises } from '@vue/test-utils';
import { createRouter, createMemoryHistory } from 'vue-router';
import { createStore } from 'vuex';
import Login from 'v3/views/login/Index.vue';
import routes from 'v3/views/routes';

// The login page's link to the helpdesk's own sign-up page
// (docs/behavior/website-sign-up): only while the operator has it open. The
// page itself is drawn by the server.
const open = async config => {
  window.globalConfig = config;
  const router = createRouter({ history: createMemoryHistory(), routes: routes.filter(route => ['login', 'auth_signup'].includes(route.name)) });
  router.push('/app/login');
  await router.isReady();
  const store = createStore({ modules: { globalConfig: { namespaced: true, getters: { get: () => ({ installationName: 'Inclamo' }) } } } });
  const wrapper = mount({ template: '<router-view />' }, {
    global: { plugins: [router, store], stubs: { FormInput: true, NextButton: true, Icon: true } },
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
