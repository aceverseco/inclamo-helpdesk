// Whether the account is one without a store, as the dashboard learns it, and
// the AI agent page, which shows no order rights to one. The menu:
// SettingsMenu.spec.js; a conversation: CustomerPane.spec.js; the widget
// layout: LayoutWithoutStore.spec.js.
import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import { noteWithoutStore, useWithoutStore } from '../withoutStore';
import AiAgentPage from '../components/AiAgentPage.vue';
import InclamoAPI from '../api';
import { stubs, flush } from './helpers';
import { later } from './publicationHelpers';

const { route } = vi.hoisted(() => ({ route: { params: {} } }));
vi.mock('vue-router', () => ({ useRoute: () => route }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', () => ({ default: { template: '<div><slot name="header" /><slot name="body" /></div>' } }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', () => ({ default: { template: '<div />' } }));
vi.mock('../api', () => ({ default: { getStatus: vi.fn(), getAiConnection: vi.fn(), getAiPersonas: vi.fn() } }));

// What was learnt of an account stays for as long as the dashboard is open, so
// every example has accounts of its own.
let last = 0;
const newAccount = () => {
  last += 1;
  return last;
};
const wrappers = [];
const asking = async accountId => {
  let answer;
  wrappers.push(mount({
    setup() {
      answer = useWithoutStore(accountId);
      return () => null;
    },
  }));
  await flush();
  return answer;
};

beforeEach(() => {
  vi.resetAllMocks();
});
afterEach(() => wrappers.splice(0).forEach(wrapper => wrapper.unmount()));

describe('whether the account is one without a store', () => {
  it.each([
    ['yes', { without_store: true }, true],
    ['no', { without_store: false }, false],
    ['nothing of it, as an older helpdesk does', { overlay_version: '0.1.0' }, false],
  ])('is what the helpdesk says: %s', async (_, data, expected) => {
    const account = newAccount();
    InclamoAPI.getStatus.mockResolvedValue({ data });

    const answer = await asking(ref(account));

    expect(InclamoAPI.getStatus.mock.calls).toEqual([[account]]);
    expect(answer.value).toBe(expected);
  });

  it('is no until the helpdesk has answered, and is asked once for an account, whoever wants to know', async () => {
    const account = newAccount();
    const answered = later();
    InclamoAPI.getStatus.mockReturnValue(answered.promise);
    const answers = [await asking(ref(account)), await asking(ref(String(account)))];
    expect(answers.map(answer => answer.value)).toEqual([false, false]);

    answered.resolve({ data: { without_store: true } });
    await flush();
    answers.push(await asking(ref(account)));

    expect(answers.map(answer => answer.value)).toEqual([true, true, true]);
    expect(InclamoAPI.getStatus).toHaveBeenCalledTimes(1);
  });

  it('is no after a failed question, and is asked again by what opens next', async () => {
    const account = newAccount();
    InclamoAPI.getStatus.mockRejectedValueOnce(new Error('offline'));
    const first = await asking(ref(account));
    expect(first.value).toBe(false);

    InclamoAPI.getStatus.mockResolvedValue({ data: { without_store: true } });
    await asking(ref(account));

    expect(InclamoAPI.getStatus).toHaveBeenCalledTimes(2);
    expect(first.value).toBe(true);
  });

  it('is each account\'s own in one tab, also when an answer comes after the account was left', async () => {
    const [website, store] = [newAccount(), newAccount()];
    const answered = later();
    InclamoAPI.getStatus.mockReturnValueOnce(answered.promise).mockResolvedValueOnce({ data: { without_store: false } });
    const accountId = ref(website);
    const answer = await asking(accountId);

    accountId.value = store;
    await flush();
    answered.resolve({ data: { without_store: true } });
    await flush();
    expect(answer.value).toBe(false);

    accountId.value = website;
    await flush();
    expect(answer.value).toBe(true);
    expect(InclamoAPI.getStatus.mock.calls).toEqual([[website], [store]]);
  });

  it('is what setup said later, whatever the first answer was', async () => {
    const account = newAccount();
    const answered = later();
    InclamoAPI.getStatus.mockReturnValue(answered.promise);
    const answer = await asking(ref(account));

    noteWithoutStore(account, false);
    answered.resolve({ data: { without_store: true } });
    await flush();
    expect(answer.value).toBe(false);

    noteWithoutStore(account, true);
    expect(answer.value).toBe(true);
    noteWithoutStore(account, undefined);
    expect(answer.value).toBe(true);
  });

  it('is asked of nobody without an account', async () => {
    const answer = await asking(ref(undefined));

    expect(InclamoAPI.getStatus).not.toHaveBeenCalled();
    expect(answer.value).toBe(false);
  });
});

describe('the AI agent page', () => {
  const page = async data => {
    route.params = { accountId: String(newAccount()) };
    InclamoAPI.getStatus.mockImplementation(data);
    InclamoAPI.getAiPersonas.mockResolvedValue({ data: { supported: false, agents: [] } });
    InclamoAPI.getAiConnection.mockResolvedValue({
      data: { connected: false, state: 'never_connected', encryption_configured: true, get_agent_url: 'https://ai.example.com/get', inboxes: [], connection: null, last_disconnection: null },
    });
    const wrapper = mount(AiAgentPage, { global: { stubs: { ...stubs, AiPolicyEditor: true } } });
    wrappers.push(wrapper);
    await flush();
    return { rights: wrapper.findComponent({ name: 'AiPolicyEditor' }).exists(), agent: wrapper.find('[data-testid="inclamo-ai-about"]').exists() };
  };

  it('has no order rights in an account without a store, and is otherwise the same', async () => {
    expect(await page(async () => ({ data: { without_store: true } }))).toEqual({ rights: false, agent: true });
  });

  it.each([
    ['an account with a store', async () => ({ data: { without_store: false } })],
    ['an account nothing is known of', async () => { throw new Error('offline'); }],
    ['an account being asked about', () => new Promise(() => {})],
  ])('has them in %s', async (_, status) => {
    expect(await page(status)).toEqual({ rights: true, agent: true });
  });
});
