// The code of a website inbox's chat: the same in setup and on the widget's
// settings page, copied by a button, and selected when the browser refuses.
import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import SetupPage from '../components/SetupPage.vue';
import WebsiteWidgetPage from '../website-widget/WebsiteWidgetPage.vue';
import ChatCode from '../website-widget/ChatCode.vue';
import { chatCode, chatLink } from '../website-widget/chatCode';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { stubs, flush } from './helpers';

const TOKEN = 'website-token-1';
const { route, dashboard } = vi.hoisted(() => ({ route: { params: { accountId: '1' }, query: {} }, dashboard: {} }));
vi.mock('vue-router', () => ({
  useRoute: () => route, useRouter: () => ({ replace: vi.fn() }), onBeforeRouteLeave: vi.fn(), onBeforeRouteUpdate: vi.fn(),
}));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', () => ({ default: { template: '<div><slot name="header" /><slot name="body" /></div>' } }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', () => ({ default: { template: '<div />' } }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: dashboard.accountId }) }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: () => dashboard.inboxes }));

const slotOnly = { template: '<div><slot /></div>' };
const setup = { checks: { channels: true }, ready: true, complete: false, without_store: true, ai_connected: false, channels: [{ id: 3, name: 'example.com' }], members_count: 1, order_actions: [], review_digests: {} };

// What each page asks the helpdesk for. The widget page asks for its settings
// and its preview, setup for its overview; both ask whether there is a store.
const answer = (withoutStore, token) => async url => {
  if (url.endsWith('/status')) return { data: { without_store: withoutStore } };
  if (url.endsWith('/setup')) return { data: { ...setup, website: { inbox_id: 3, address: 'https://example.com', website_token: token } } };
  if (url.endsWith('/preview')) return { data: '<html></html>' };
  return { data: { settings: {}, native: {}, website_token: token, revision: 1 } };
};

const PAGES = { setup: SetupPage, widget: WebsiteWidgetPage };
let wrapper;
const open = async (page, { account = '1', withoutStore = true, token = TOKEN } = {}) => {
  route.params.accountId = account;
  dashboard.accountId = ref(account);
  dashboard.inboxes = ref([{ id: 3, name: 'example.com', channel_type: 'Channel::WebWidget' }]);
  window.history.replaceState({}, '', `/app/accounts/${account}/settings/setup`);
  vi.stubGlobal('axios', { get: vi.fn().mockImplementation(answer(withoutStore, token)) });
  wrapper = mount(PAGES[page], {
    attachTo: document.body,
    global: { stubs: { ...stubs, ConnectDialog: true, Appearance: true, HomeEditor: true, Behavior: true, Preview: true, Tabs: slotOnly, TabsList: slotOnly, TabsTrigger: slotOnly, TabsContent: slotOnly } },
  });
  await flush();
};
const code = () => wrapper.find('[data-testid="chat-code"]').text();
const button = () => wrapper.find('[data-testid="chat-code-copy"]');
const refusal = () => wrapper.find('[data-testid="chat-code-refused"]');
const press = async () => {
  await button().trigger('click');
  await flush();
};
const clipboard = value => vi.stubGlobal('navigator', Object.create(window.navigator, { clipboard: { value, configurable: true } }));

beforeEach(() => {
  setLanguage('en');
  window.getSelection().removeAllRanges();
});
afterEach(() => {
  wrapper?.unmount();
  wrapper = null;
  vi.unstubAllGlobals();
  setLanguage('en');
});

describe('the code of the website chat', () => {
  it('is the same in setup and on the widget\'s settings page', async () => {
    await open('widget');
    const shown = code();
    wrapper.unmount();
    await open('setup');

    expect(code()).toBe(shown);
    expect(shown).toBe(chatCode(TOKEN));
    expect(shown).toContain(`websiteToken:"${TOKEN}"`);
    expect(shown).toContain(`var base="${window.location.origin}"`);
    expect(shown.startsWith('<script>')).toBe(true);
    expect(shown.endsWith('</script>')).toBe(true);
  });

  it.each(['setup', 'widget'])('is copied whole, and the button says so (%s)', async page => {
    const writeText = vi.fn().mockResolvedValue();
    clipboard({ writeText });
    await open(page);
    expect(button().text()).toBe('Copy installation code');

    await press();

    expect(writeText.mock.calls).toEqual([[code()]]);
    expect(button().text()).toBe('Copied');
    expect(refusal().exists()).toBe(false);
  });

  describe.each([['en', en], ['uk', uk]])('when it cannot be copied (%s)', (language, words) => {
    it.each([
      ['setup', 'refuses', () => ({ writeText: vi.fn().mockRejectedValue(new Error('NotAllowedError')) })],
      ['setup', 'has no clipboard', () => undefined],
      ['widget', 'refuses', () => ({ writeText: vi.fn().mockRejectedValue(new Error('NotAllowedError')) })],
      ['widget', 'has no clipboard', () => undefined],
    ])('is selected, and the page says that nothing was copied (%s, the browser %s)', async (page, _, make) => {
      setLanguage(language);
      clipboard(make());
      await open(page);

      await press();

      expect(refusal().text()).toBe(words.WEBSITE_WIDGET.CODE_NOT_COPIED);
      expect(window.getSelection().toString()).toBe(code());
      expect(button().text()).toBe(words.WEBSITE_WIDGET.COPY_INSTALLATION_CODE);
    });
  });

  it('says so after an earlier copy too, and no longer once a copy succeeds', async () => {
    const writeText = vi.fn().mockResolvedValueOnce().mockRejectedValueOnce(new Error('no')).mockResolvedValueOnce();
    clipboard({ writeText });
    await open('setup');

    await press();
    await press();
    expect(button().text()).toBe('Copy installation code');
    expect(refusal().exists()).toBe(true);
    await press();
    expect(button().text()).toBe('Copied');
    expect(refusal().exists()).toBe(false);
  });

  // The words are for an account without a store; the settings page of every
  // other account selects the code and says what it said.
  it('is selected without words on the settings page of an account with a store', async () => {
    clipboard(undefined);
    await open('widget', { account: '2', withoutStore: false });

    await press();

    expect(refusal().exists()).toBe(false);
    expect(window.getSelection().toString()).toBe(code());
    expect(button().text()).toBe('Copy installation code');
  });

  it('of another website is not called copied', async () => {
    clipboard({ writeText: vi.fn().mockResolvedValue() });
    wrapper = mount(ChatCode, { props: { websiteToken: TOKEN } });
    await press();
    expect(button().text()).toBe('Copied');

    await wrapper.setProps({ websiteToken: 'website-token-2' });

    expect(button().text()).toBe('Copy installation code');
    expect(code()).toBe(chatCode('website-token-2'));
  });
});

// A chat with no site around it, for a place that takes a link and no code.
describe('the link of the website chat', () => {
  const link = () => wrapper.find('[data-testid="chat-link"]');

  it('stands beside the code of an account without a store, in setup and on the settings page', async () => {
    await open('widget');
    expect(link().attributes('href')).toBe(`${window.location.origin}/widget?website_token=${TOKEN}`);
    expect(link().text()).toBe(link().attributes('href'));
    wrapper.unmount();

    await open('setup');
    expect(link().attributes('href')).toBe(chatLink(TOKEN));
  });

  it('is not shown to an account with a store', async () => {
    await open('widget', { account: '3', withoutStore: false });

    expect(button().exists()).toBe(true);
    expect(link().exists()).toBe(false);
  });

  it('holds any token as one value of its address', () => {
    expect(new URL(chatLink('a&b=c#d')).searchParams.get('website_token')).toBe('a&b=c#d');
  });
});

// The code goes into a page of somebody's site, where it is read as HTML first.
describe('a token of quotes and tags', () => {
  const HOSTILE = '"});alert(1)//</script><script>alert(2)</script>\\';

  it('stays a string of the code', () => {
    const page = new DOMParser().parseFromString(`<body>${chatCode(HOSTILE)}<p>after</p></body>`, 'text/html');
    const scripts = [...page.querySelectorAll('script')];
    expect(scripts).toHaveLength(1);
    expect(page.querySelector('p').textContent).toBe('after');

    // Run as a browser would, with a page that only takes the script in.
    const run = vi.fn();
    const added = [];
    const document = { createElement: () => ({}), head: { appendChild: script => added.push(script) } };
    const alert = vi.fn();
    // eslint-disable-next-line no-new-func
    new Function('document', 'window', 'alert', scripts[0].textContent)(document, { chatwootSDK: { run } }, alert);
    added[0].onload();

    expect(added.map(script => script.src)).toEqual([`${window.location.origin}/packs/js/sdk.js`]);
    expect(run.mock.calls).toEqual([[{ baseUrl: window.location.origin, websiteToken: HOSTILE }]]);
    expect(alert).not.toHaveBeenCalled();
  });

  it('and such an address are shown as text by setup', async () => {
    await open('setup', { token: HOSTILE });

    expect(wrapper.element.querySelector('script')).toBeNull();
    expect(code()).toBe(chatCode(HOSTILE));
  });
});
