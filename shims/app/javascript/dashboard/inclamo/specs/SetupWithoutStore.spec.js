// Setup of an account without a store: three steps and no store in any of
// them. Setup of every other account: SetupPage.spec.js; the code itself:
// ChatCode.spec.js.
import { reactive } from 'vue';
import { mount } from '@vue/test-utils';
import SetupPage from '../components/SetupPage.vue';
import InclamoAPI from '../api';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { flush } from './helpers';

const { page } = vi.hoisted(() => ({ page: { route: null } }));
vi.mock('vue-router', () => ({
  useRoute: () => page.route,
  useRouter: () => ({ replace: ({ query }) => { page.route.query = query; } }),
}));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', () => ({ default: { template: '<div><slot name="header" /><slot name="body" /></div>' } }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', () => ({
  default: { props: ['title', 'description'], template: '<p data-testid="intro">{{ description }}</p>' },
}));
vi.mock('../api', () => ({ default: { getStatus: vi.fn(), getSetup: vi.fn(), getWebsiteAgent: vi.fn(), completeSetup: vi.fn() } }));

const website = { inbox_id: 3, address: 'https://example.com', website_token: 'website-token-1' };
const without = (overrides = {}) => ({
  checks: { channels: true }, ready: true, complete: false, completed_at: null, store: null, channels: [{ id: 3, name: 'example.com' }], members_count: 1,
  ai_connected: false, ai_state: null, without_store: true, website, managed_by_app: false, through_app: false, order_actions: [],
  review_digests: { staff: 'staff-v1', ai: 'ai-v1' }, ...overrides,
});
// What the page of the AI agent says of the account.
const agentIs = status => InclamoAPI.getWebsiteAgent.mockResolvedValue({ data: { status } });
const withStore = () => without({
  without_store: false, website: null, ready: false, checks: { store: true, channels: true, staff: false, ai: false }, store: { domain: 'example-store.myshopify.com' },
});

let wrapper;
const open = async (data, step) => {
  page.route = reactive({ params: { accountId: '1' }, query: step ? { step } : {} });
  InclamoAPI.getSetup.mockResolvedValue({ data });
  wrapper = mount(SetupPage, {
    global: {
      stubs: {
        ConnectDialog: true, StaffPermissionsEditor: true, AiPolicyEditor: true,
        RouterLink: { props: ['to'], template: '<a :href="to"><slot /></a>' },
      },
    },
  });
  await flush();
};
const find = id => wrapper.find(`[data-testid="${id}"]`);
const steps = () => wrapper.findAll('nav button').map(button => button.attributes('data-testid').replace('setup-step-', ''));
const current = () => wrapper.find('nav button[aria-current="step"]').attributes('data-testid').replace('setup-step-', '');
const press = async (parent, words) => {
  await parent.findAll('button').find(button => button.text() === words).trigger('click');
  await flush();
};

beforeEach(() => {
  vi.resetAllMocks();
  InclamoAPI.getStatus.mockReturnValue(new Promise(() => {}));
  agentIs('no_article');
});
afterEach(() => {
  wrapper.unmount();
  setLanguage('en');
});

describe.each([['en', en], ['uk', uk]])('setup of an account without a store (%s)', (language, words) => {
  const { SETUP } = words;
  beforeEach(() => setLanguage(language));

  it('has three steps, says nothing of a store and ticks what it can check', async () => {
    await open(without());

    expect(steps()).toEqual(['website', 'channels', 'verify']);
    expect(wrapper.findAll('nav button').map(button => button.text())).toEqual([`1. ${SETUP.STEPS.website}`, `2. ${SETUP.STEPS.channels} ✓`, `3. ${SETUP.STEPS.verify}`]);
    expect(find('intro').text()).toBe(SETUP.WEBSITE.INTRO);
    expect(wrapper.text()).not.toContain('Shopify');
  });

  it('gives the code for the address of the site, and leads to that address and to the other websites', async () => {
    await open(without());

    expect(current()).toBe('website');
    expect(find('setup-website-code').text()).toBe(SETUP.WEBSITE.CODE.replace('{address}', 'https://example.com'));
    expect(find('chat-code').text()).toContain('websiteToken:"website-token-1"');
    expect(find('setup-website').text()).toContain(SETUP.WEBSITE.NOT_CHECKED);
    expect(find('setup-website-address').text()).toBe(SETUP.WEBSITE.CHANGE_ADDRESS);
    expect(find('setup-website-address').attributes('href')).toBe('/app/accounts/1/settings/inboxes/3');
    expect(find('setup-website-widget').attributes('href')).toBe('/app/accounts/1/settings/website-widget');
    expect(find('chat-link').attributes('href')).toBe(`${window.location.origin}/widget?website_token=website-token-1`);
  });

  it('says in its first step what the AI needs to answer, until it is connected', async () => {
    for (const site of [website, { ...website, address: null }]) {
      await open(without({ website: site }));
      expect(find('setup-website-no-ai').text()).toBe(SETUP.WEBSITE.NO_AI_ARTICLE);
      wrapper.unmount();
    }
    InclamoAPI.getWebsiteAgent.mockClear();
    await open(without({ ai_connected: true, ai_state: 'connected' }));
    expect(find('setup-website-no-ai').exists()).toBe(false);
    expect(InclamoAPI.getWebsiteAgent).not.toHaveBeenCalled();
  });

  it.each(['website', 'verify'])('asks for no article where one would not start the AI (%s)', async step => {
    const said = () => find(step === 'website' ? 'setup-website-no-ai' : 'setup-no-ai').text();
    // The app does not serve the account, the agent is being connected, nothing is known.
    for (const status of ['off', 'starting', null]) {
      agentIs(status);
      await open(without(), step);
      expect(said()).toBe(SETUP.WEBSITE.NO_AI);
      wrapper.unmount();
    }

    agentIs('disconnected');
    await open(without(), step);
    expect(said()).toBe(SETUP.WEBSITE.NO_AI_DISCONNECTED);
  });

  it('waits for no answer about the AI, and says what holds without one', async () => {
    let answered;
    InclamoAPI.getWebsiteAgent.mockReturnValue(new Promise(resolve => { answered = resolve; }));
    await open(without());
    expect(find('setup-website-no-ai').text()).toBe(SETUP.WEBSITE.NO_AI);
    answered({ data: { status: 'no_article' } });
    await flush();
    expect(find('setup-website-no-ai').text()).toBe(SETUP.WEBSITE.NO_AI_ARTICLE);
    wrapper.unmount();

    InclamoAPI.getWebsiteAgent.mockRejectedValue(new Error('500'));
    await open(without());
    expect(find('setup-website-no-ai').text()).toBe(SETUP.WEBSITE.NO_AI);
    expect(find('inclamo-setup-error').exists()).toBe(false);
  });

  it('gives an account without a site the link of its chat and no code, and nothing to do on a site', async () => {
    const none = without({ website: { ...website, address: null } });
    await open(none);

    expect(find('intro').text()).toBe(SETUP.WEBSITE.INTRO_NO_SITE);
    expect(find('chat-link').text()).toBe(`${window.location.origin}/widget?website_token=website-token-1`);
    expect(find('setup-website').text()).toContain(words.WEBSITE_WIDGET.CHAT_LINK);
    expect(find('chat-code').exists()).toBe(false);
    expect(find('setup-website').text()).not.toContain(SETUP.WEBSITE.NOT_CHECKED);
    expect(find('setup-website-address').attributes('href')).toBe('/app/accounts/1/settings/inboxes/3');
    wrapper.unmount();

    await open(none, 'verify');
    expect(find('chat-link').exists()).toBe(true);
    expect(find('setup-verification').text()).not.toContain(SETUP.WEBSITE.TEST_OPEN);
    expect(find('setup-not-checked').exists()).toBe(false);
    expect(find('setup-no-actions').exists()).toBe(false);
  });

  it('gives no code without a website chat, says so and leads to the channels', async () => {
    await open(without({ website: null, checks: { channels: false }, channels: [], ready: false }));

    expect(find('chat-code').exists()).toBe(false);
    expect(find('chat-code-copy').exists()).toBe(false);
    expect(find('setup-no-website').text()).toBe(SETUP.WEBSITE.NO_CHAT);
    expect(find('setup-website').findAll('a').map(link => [link.text(), link.attributes('href')])).toEqual([[SETUP.CHANNEL_SETTINGS, '/app/accounts/1/settings/inboxes/list']]);
    // The words name that link.
    expect(SETUP.WEBSITE.NO_CHAT).toContain(SETUP.CHANNEL_SETTINGS);
  });

  it('tells in the last step where the conversation is when the AI answers first', async () => {
    await open(without({ ai_connected: true, ai_state: 'connected' }), 'verify');

    expect(find('setup-verification').findAll('ol li').map(item => item.text())).toEqual([SETUP.WEBSITE.TEST_OPEN, SETUP.WEBSITE.TEST_REPLY_AI, SETUP.WEBSITE.TEST_SEEN]);
  });

  it('is finished in the last step, which says what was not checked and that the AI is not connected', async () => {
    await open(without(), 'verify');
    const section = find('setup-verification');
    expect(section.findAll('ul li').map(item => item.text())).toEqual([`${SETUP.STEPS.channels}: ${SETUP.CHECK_OK}`]);
    expect(section.findAll('ol li').map(item => item.text())).toEqual([SETUP.WEBSITE.TEST_OPEN, SETUP.WEBSITE.TEST_REPLY, SETUP.WEBSITE.TEST_SEEN]);
    expect(find('setup-no-ai').text()).toBe(SETUP.WEBSITE.NO_AI_ARTICLE);
    expect(find('setup-not-checked').text()).toBe(SETUP.WEBSITE.NOT_CHECKED);
    expect(find('setup-no-actions').exists()).toBe(false);
    expect(section.text()).not.toContain('Shopify');

    InclamoAPI.completeSetup.mockResolvedValue({});
    InclamoAPI.getSetup.mockResolvedValue({ data: without({ complete: true }) });
    await find('setup-finish').trigger('click');
    await flush();

    expect(InclamoAPI.completeSetup).toHaveBeenCalledTimes(1);
    expect(find('setup-complete').exists()).toBe(true);
    expect(wrapper.findAll('nav button').at(-1).text()).toBe(`3. ${SETUP.STEPS.verify} ✓`);
  });
});

describe('the steps of an account without a store', () => {
  it('follow each other, without the reviews of order rights', async () => {
    await open(without());

    await press(find('setup-website'), en.SETUP.NEXT);
    expect(current()).toBe('channels');
    await press(wrapper, en.SETUP.NEXT);
    expect(current()).toBe('verify');
    expect(wrapper.findComponent({ name: 'StaffPermissionsEditor' }).exists()).toBe(false);
    expect(wrapper.findComponent({ name: 'AiPolicyEditor' }).exists()).toBe(false);
  });

  it.each(['store', 'staff', 'ai', 'anything'])('start with the website at the address of a step that is not there (%s)', async step => {
    await open(without(), step);

    expect(current()).toBe('website');
    expect(find('setup-website').exists()).toBe(true);
    expect(find('setup-connect').exists()).toBe(false);
  });

  it('do not say that the AI is not connected once it is', async () => {
    await open(without({ ai_connected: true, ai_state: 'connected' }), 'verify');

    expect(find('setup-no-ai').exists()).toBe(false);
    expect(wrapper.text()).not.toMatch(/AI( agent)? is/);
  });

  it('cannot be finished without a channel, and ask for one', async () => {
    const none = without({ website: null, checks: { channels: false }, channels: [], ready: false });
    await open(none, 'verify');
    expect(find('setup-finish').element.disabled).toBe(true);
    expect(find('setup-verification').text()).toContain(en.SETUP.CHECK_MISSING);
    wrapper.unmount();

    await open(none, 'channels');
    expect(wrapper.text()).toContain(en.SETUP.NO_CHANNEL);
  });

  it('become the five of a store once the account has one', async () => {
    await open(without({ complete: true }), 'channels');
    expect(steps()).toEqual(['website', 'channels', 'verify']);

    InclamoAPI.getSetup.mockResolvedValue({ data: withStore() });
    await press(wrapper, en.SETUP.RELOAD);

    expect(steps()).toEqual(['store', 'channels', 'staff', 'ai', 'verify']);
    expect(current()).toBe('channels');
    expect(find('setup-complete').exists()).toBe(false);
    expect(find('intro').text()).toBe(en.SETUP.INTRO);
    await press(wrapper, en.SETUP.NEXT);
    expect(current()).toBe('staff');
  });
});

describe('setup of an account with a store', () => {
  it('has its five steps, starts with the store and says nothing of a website', async () => {
    await open(withStore());

    expect(InclamoAPI.getWebsiteAgent).not.toHaveBeenCalled();
    expect(steps()).toEqual(['store', 'channels', 'staff', 'ai', 'verify']);
    expect(current()).toBe('store');
    expect(find('intro').text()).toBe(en.SETUP.INTRO);
    expect(find('chat-code').exists()).toBe(false);
  });

  it('is what an answer without the new field means', async () => {
    const data = withStore();
    delete data.without_store;
    delete data.website;
    await open(data, 'website');

    expect(steps()).toEqual(['store', 'channels', 'staff', 'ai', 'verify']);
    expect(current()).toBe('store');
  });

  it('lists its four checks and what Shopify accepted in the last step', async () => {
    await open(withStore(), 'verify');

    expect(find('setup-verification').findAll('ul li').map(item => item.text().split(':')[0]))
      .toEqual([en.SETUP.STEPS.store, en.SETUP.STEPS.channels, en.SETUP.STEPS.staff, en.SETUP.STEPS.ai]);
    expect(find('setup-verification').text()).toContain(en.SETUP.AI_OPTIONAL);
    expect(find('setup-no-actions').exists()).toBe(true);
    expect(find('setup-not-checked').exists()).toBe(false);
  });
});
