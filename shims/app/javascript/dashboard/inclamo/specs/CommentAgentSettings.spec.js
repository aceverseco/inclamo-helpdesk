import { mount } from '@vue/test-utils';
import { nextTick } from 'vue';
import CommentsWorkspace from '../comments/CommentsWorkspace.vue';
import conversationRoutes from '../../routes/dashboard/conversation/conversation.routes.js';
import en from '../locale/en.json';
import { commentsApi } from '../comments/api';
import { loadComments } from '../comments/state';
import { COMMENTS_AGENT_ROUTE, COMMENTS_DRAFTS_ROUTE } from '../routes';
import { DialogStub, flush } from './helpers';
import { agentMode, agentOverview, proposal, refusal } from './commentFixtures';

const role = vi.hoisted(() => ({ admin: true }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ subscribeAction: () => () => {} }), useMapGetter: vi.fn(), useStoreGetters: vi.fn() }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: { value: 1 }, accountScopedRoute: (name, params) => ({ name, params }) }) }));
vi.mock('dashboard/composables/useAdmin', async () => {
  const { computed } = await import('vue');
  return { useAdmin: () => ({ isAdmin: computed(() => role.admin) }) };
});
vi.mock('../comments/PageSignIn', () => ({ default: { template: '<i />' } }));
vi.mock('../../routes/dashboard/conversation/conversation.routes.chatwoot', () => ({ default: { routes: [] } }));

const RouterLink = { props: ['to'], template: '<a :data-route="to.name"><slot /></a>' };
const stubs = { RouterLink, Dialog: DialogStub, Avatar: true, Spinner: true };
const answers = data => Promise.resolve({ data });
const page = { has_more: false, cursor: null };
const tiktok = { id: 7, platform: 'tiktok', name: 'example.store', inbox_id: 31, enabled: true, receiving: true, where_to_buy: null };
const pause = {
  id: 9,
  kind: 'platform_suppressed',
  started_at: '2026-12-20T10:00:00Z',
  ends_at: '2026-12-21T10:00:00Z',
  comments: 4,
  comment_account: { id: 7, platform: 'tiktok', name: 'example.store' },
  post: null,
  liftable: true,
  lifted_at: null,
};

describe("the AI agent's settings in the Comments section", () => {
  let wrapper;
  const at = name => wrapper.find(`[data-testid="${name}"]`);
  const all = name => wrapper.findAll(`[data-testid="${name}"]`);
  const text = name => at(name).text();
  const press = async name => {
    await at(name).trigger('click');
    await flush();
  };
  const mode = category => wrapper.find(`[data-testid="inclamo-ai-mode"][data-category="${category}"]`);
  const part = (category, name) => mode(category).find(`[data-testid="inclamo-ai-mode-${name}"]`);
  const show = async (overview = agentOverview(), props = { view: 'agent' }) => {
    commentsApi.agent.mockImplementation(() => answers(overview));
    wrapper = mount(CommentsWorkspace, { props: { accountId: 1, ...props }, global: { stubs } });
    await flush();
  };

  beforeEach(async () => {
    role.admin = true;
    window.globalConfig = { INCLAMO_COMMENTS: true };
    vi.spyOn(commentsApi, 'accounts').mockImplementation(() => answers({ accounts: [tiktok] }));
    vi.spyOn(commentsApi, 'posts').mockImplementation(() => answers({ posts: [], page }));
    vi.spyOn(commentsApi, 'drafts').mockImplementation(() => answers({ drafts: [proposal()], page: { has_more: true, cursor: '31' } }));
    vi.spyOn(commentsApi, 'agent');
    await loadComments(1);
  });
  afterEach(() => {
    wrapper?.unmount();
    vi.restoreAllMocks();
    delete window.globalConfig;
  });

  it('has addresses of its own', () => {
    const views = conversationRoutes.routes.filter(route => route.props).map(route => [route.name, route.props({ params: { accountId: 1 }, query: {} }).view]);
    expect(views).toContainEqual([COMMENTS_DRAFTS_ROUTE, 'drafts']);
    expect(views).toContainEqual([COMMENTS_AGENT_ROUTE, 'agent']);
  });

  it('stands above the posts with its state and the number of drafts', async () => {
    await show(agentOverview(), {});
    expect(at('inclamo-ai-settings').exists()).toBe(false);
    expect(text('inclamo-ai-drafts-count')).toBe('1+');
    expect(at('inclamo-ai-drafts-link').attributes('data-route')).toBe(COMMENTS_DRAFTS_ROUTE);
    expect(text('inclamo-ai-state')).toBe('On');
    wrapper.unmount();
    await show(agentOverview({ stops: [pause] }), {});
    expect(text('inclamo-ai-state')).toBe('On, but held back');
    wrapper.unmount();
    await show(agentOverview(), { view: 'drafts' });
    expect(all('inclamo-ai-draft-row')).toHaveLength(1);
    expect(at('inclamo-ai-drafts-link').attributes('aria-current')).toBe('page');
  });

  it('turns the agent on, and says why when it cannot', async () => {
    const off = agentOverview({ enabled: false, changed_by: null, changed_at: null });
    vi.spyOn(commentsApi, 'switchAgent').mockRejectedValueOnce(refusal('The AI agent did not answer, so it was not given the comments. Try again.', { error: 'agent_not_answered' }, 502));
    await show(off);
    expect(text('inclamo-ai-switch-state')).toBe('Off');
    expect(text('inclamo-ai-switch-note')).toContain('The team answers every comment.');
    expect(at('inclamo-ai-turns').exists()).toBe(false);
    expect(at('inclamo-ai-switch-changed').exists()).toBe(false);

    await at('inclamo-ai-switch').setValue(true);
    await flush();
    expect(text('inclamo-ai-switch-problem')).toBe('The AI agent did not answer, so it was not given the comments. Try again.');
    expect(at('inclamo-ai-switch').element.checked).toBe(false);

    commentsApi.switchAgent.mockImplementation(() => answers(agentOverview()));
    await at('inclamo-ai-switch').setValue(true);
    await flush();
    expect(commentsApi.switchAgent).toHaveBeenLastCalledWith(true);
    expect(at('inclamo-ai-switch').element.checked).toBe(true);
    expect(text('inclamo-ai-switch-changed')).toMatch(/^Last change: Nora Example, Dec 19, 2026/);
    expect(at('inclamo-ai-switch-problem').exists()).toBe(false);
  });

  it('says that no agent is connected, and where to connect one', async () => {
    await show(agentOverview({ available: false, enabled: false }));
    expect(text('inclamo-ai-not-connected')).toContain('No AI agent is connected');
    expect(at('inclamo-ai-connect').attributes('data-route')).toBe('inclamo_ai_agent');
    expect(at('inclamo-ai-switch').exists()).toBe(false);
    expect(text('inclamo-ai-state')).toBe('Not connected');
  });

  it('shows what holds the agent back, and lets it go on', async () => {
    const limit = { ...pause, id: 10, kind: 'replies_post', post: { id: 5, caption: 'Three lamps' }, liftable: false, comments: 0 };
    vi.spyOn(commentsApi, 'liftStop').mockImplementation(() => answers(agentOverview({ stops: [limit] })));
    await show(agentOverview({ stops: [pause, limit] }));

    const [first, second] = all('inclamo-ai-stop');
    ['example.store', "TikTok does not show several of the AI agent's last replies", 'Dec 21, 2026', 'Comments left to the team because of this: 4'].forEach(words => expect(first.text()).toContain(words));
    expect(second.text()).toContain('Post: Three lamps');
    expect(second.find('[data-testid="inclamo-ai-stop-lift"]').exists()).toBe(false);

    await press('inclamo-ai-stop-lift');
    expect(commentsApi.liftStop).toHaveBeenCalledWith(9);
    expect(all('inclamo-ai-stop')).toHaveLength(1);
  });

  it('shows the turns used against the limits', async () => {
    await show();
    expect(all('inclamo-ai-turn').map(one => one.text())).toEqual(['In the last hour: 12 of 100', 'In the last 24 hours: 80 of 500']);
    expect(text('inclamo-ai-stops-none')).toBe('Nothing holds it back.');
  });

  it('changes what is done with a kind of comment, and goes back when that fails', async () => {
    vi.spyOn(commentsApi, 'setMode').mockRejectedValueOnce(new Error('offline'));
    await show();
    expect(part('praise', 'wait').text()).toBe('Its public replies still wait for your decision.');
    expect(part('spam', 'progress').exists()).toBe(false);
    expect(part('complaint', 'does').text()).toBe('It does nothing here. The team answers.');

    await part('praise', 'choice').setValue('team_only');
    await flush();
    expect(part('praise', 'problem').text()).toBe('This was not saved. Try again.');
    expect(part('praise', 'choice').element.value).toBe('auto');

    const changed = agentMode({ category: 'praise', mode: 'team_only', changed_by: { id: 2, name: 'Omar Example' }, changed_at: '2026-12-20T12:00:00Z' });
    commentsApi.setMode.mockImplementation(() => answers(agentOverview({ modes: [changed] })));
    await part('praise', 'choice').setValue('team_only');
    await flush();
    expect(commentsApi.setMode).toHaveBeenLastCalledWith('praise', { mode: 'team_only' });
    expect(part('praise', 'choice').element.value).toBe('team_only');
    expect(part('praise', 'changed').text()).toMatch(/^Last change: Omar Example, Dec 20, 2026/);
  });

  it('shows the way to automatic replies, offers them once earned, and takes them back', async () => {
    const earned = agentMode({ category: 'product_question', mode: 'draft', drafts: { decided: 50, unedited: 48, needed: 50 }, automatic_replies_offered: true });
    const on = agentMode({ category: 'product_question', automatic_replies: true });
    vi.spyOn(commentsApi, 'setMode').mockImplementation((_category, { automatic_replies: automatic }) => answers(agentOverview({ modes: [automatic ? on : earned] })));
    await show();
    expect(part('praise', 'progress').text()).toBe('Decided drafts: 20 of 50. Published without a change: 18.');
    wrapper.unmount();

    await show(agentOverview({ modes: [earned] }));
    expect(part('product_question', 'offer').text()).toContain('48 of the last 50 drafts');
    await press('inclamo-ai-mode-accept');
    expect(commentsApi.setMode).toHaveBeenLastCalledWith('product_question', { automatic_replies: true });
    expect(part('product_question', 'automatic').text()).toContain('without asking');
    await press('inclamo-ai-mode-stop-automatic');
    expect(commentsApi.setMode).toHaveBeenLastCalledWith('product_question', { automatic_replies: false });
    expect(part('product_question', 'offer').exists()).toBe(true);
  });

  it('is read only for a member who is no administrator', async () => {
    role.admin = false;
    const earned = agentMode({ category: 'product_question', mode: 'draft', automatic_replies_offered: true });
    await show(agentOverview({ stops: [pause], modes: [earned] }));

    expect(text('inclamo-ai-read-only')).toBe('Only an administrator can change this page.');
    expect(wrapper.find('[data-testid="inclamo-ai-settings"]').findAll('button, select, input')).toHaveLength(0);
    expect(part('product_question', 'name').text()).toBe('Asks the team first');
    expect(part('product_question', 'offer').text()).toContain('An administrator can turn this on.');
    expect(text('inclamo-ai-stop')).toContain('An administrator can let it go on earlier.');
  });

  it('can be asked again when it could not be loaded', async () => {
    commentsApi.agent.mockRejectedValue(new Error('offline'));
    wrapper = mount(CommentsWorkspace, { props: { accountId: 2, view: 'agent' }, global: { stubs } });
    await nextTick();
    expect(at('inclamo-ai-settings').attributes('data-state')).toBe('loading');
    await flush();
    expect(text('inclamo-ai-settings-failed')).toContain('could not be loaded');
    commentsApi.agent.mockImplementation(() => answers(agentOverview()));
    await press('inclamo-ai-settings-retry');
    expect(at('inclamo-ai-settings').attributes('data-state')).toBe('ready');
  });

  it('asks where to buy for a TikTok account', async () => {
    vi.spyOn(commentsApi, 'setWhereToBuy').mockImplementation(() => answers({}));
    await show();
    expect(text('inclamo-ai-where-to-buy')).toContain('Not chosen yet: example.store.');
    await press('inclamo-comment-accounts-toggle');
    expect(text('inclamo-where-to-buy-note')).toBe('Until you choose, its replies name the price only.');

    commentsApi.accounts.mockImplementation(() => answers({ accounts: [{ ...tiktok, where_to_buy: 'basket' }] }));
    await at('inclamo-where-to-buy').setValue('basket');
    await flush();
    expect(commentsApi.setWhereToBuy).toHaveBeenCalledWith(7, 'basket');
    expect(at('inclamo-where-to-buy').element.value).toBe('basket');
    expect(at('inclamo-where-to-buy-note').exists()).toBe(false);
    expect(at('inclamo-ai-where-to-buy').exists()).toBe(false);

    await at('inclamo-where-to-buy').setValue('');
    await flush();
    expect(commentsApi.setWhereToBuy).toHaveBeenLastCalledWith(7, null);
  });

  it('asks nothing about where to buy for a TikTok account that is not connected', async () => {
    commentsApi.accounts.mockImplementation(() => answers({ accounts: [{ ...tiktok, receiving: false, stopped_reason: 'disconnected' }] }));
    await show();
    expect(at('inclamo-comment-account').exists()).toBe(true);
    expect(at('inclamo-where-to-buy').exists()).toBe(false);
    expect(at('inclamo-ai-where-to-buy').exists()).toBe(false);
  });

  it('has words for every kind of comment, mode and stop the helpdesk knows', () => {
    const { CATEGORIES, SETTINGS, STOPS } = en.SOCIAL_COMMENTS.AI;
    const categories = [
      'spam', 'scam', 'abuse', 'wants_to_buy', 'product_question', 'praise', 'order_question',
      'personal_data', 'complaint', 'threat', 'competitor', 'other_language', 'other',
    ];
    expect(Object.keys(CATEGORIES).sort()).toEqual([...categories].sort());
    expect(Object.keys(SETTINGS.DOES).sort()).toEqual([...categories].sort());
    expect(Object.keys(STOPS.KINDS)).toEqual(['turns_hour', 'turns_day', 'replies_post', 'replies_account', 'platform_blocked', 'platform_suppressed']);
  });
});
