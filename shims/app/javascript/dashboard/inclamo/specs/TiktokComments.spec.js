import { mount, flushPromises } from '@vue/test-utils';
import { createMemoryHistory, createRouter } from 'vue-router';
import conversationRoutes from 'dashboard/routes/dashboard/conversation/conversation.routes';
import CommentAccounts from '../comments/CommentAccounts.vue';
// The router loads the page when it is opened, which may take a while.
import '../comments/CommentsWorkspace.vue';
import { canConnectTiktok, commentsOffered, isCommentConversation, loadComments } from '../comments/state';
import { platformName } from '../comments/words';
import { stubs } from './helpers';
import en from '../locale/en.json';
import uk from '../locale/uk.json';

// The TikTok accounts of the Comments section: connecting one on TikTok's own
// page, what is said on the way back, and disconnecting it.
vi.mock('dashboard/routes/dashboard/conversation/conversation.routes.chatwoot', () => ({ default: { routes: [{ name: 'home', path: '/' }] } }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ subscribeAction: () => () => {} }) }));
vi.mock('dashboard/composables/useAdmin', async () => {
  const { ref } = await import('vue');
  return { useAdmin: () => ({ isAdmin: ref(true) }) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ accountId: ref(1), accountScopedRoute: name => ({ name, params: { accountId: 1 } }) }) };
});
vi.mock('../comments/PageSignIn', () => ({ default: { template: '<i />' } }));

const SECTION = '/app/accounts/1/comments';
const ON = { platforms: ['tiktok'], permissions: [], connectable: ['tiktok'], accounts: [] };
const account = (overrides = {}) => ({
  id: 7,
  platform: 'tiktok',
  name: 'example.store',
  inbox_id: 31,
  inbox_name: 'Comments · example.store',
  direct_inbox_id: null,
  enabled: true,
  receiving: true,
  stopped_reason: null,
  subscription: 'subscribed',
  subscription_error: null,
  unread_since: null,
  read_error: null,
  ...overrides,
});
const stopped = (reason, overrides = {}) => account({ receiving: false, stopped_reason: reason, unread_since: '2026-12-20T10:00:00Z', ...overrides });

describe('the TikTok accounts of the Comments section', () => {
  const calls = { get: vi.fn(), post: vi.fn(), patch: vi.fn(), delete: vi.fn() };
  let answer = ON;
  const at = (wrapper, id) => wrapper.find(`[data-testid="${id}"]`);

  const openAt = async address => {
    const router = createRouter({ history: createMemoryHistory(), routes: conversationRoutes.routes });
    router.push(address);
    await router.isReady();
    const { RouterLink, ...rest } = stubs;
    const wrapper = mount({ template: '<router-view />' }, { global: { plugins: [router], stubs: rest } });
    await flushPromises();
    return { router, wrapper };
  };
  const list = async (...accounts) => {
    answer = { ...ON, accounts };
    await loadComments(1);
    const wrapper = mount(CommentAccounts, { global: { stubs } });
    // Accounts that work may be a click away.
    const toggle = at(wrapper, 'inclamo-comment-accounts-toggle');
    if (toggle.exists()) await toggle.trigger('click');
    return wrapper;
  };

  beforeEach(async () => {
    window.globalConfig = { INCLAMO_COMMENTS: true };
    vi.stubGlobal('axios', calls);
    vi.spyOn(window, 'open').mockImplementation(() => {});
    Object.values(calls).forEach(call => call.mockReset().mockResolvedValue({ data: {} }));
    answer = ON;
    calls.get.mockImplementation(url => Promise.resolve({ data: url.endsWith('/accounts') ? answer : { posts: [], page: {} } }));
    await loadComments(1);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    delete window.globalConfig;
  });

  it('give an administrator the section before any account is connected, and nobody else', async () => {
    expect([commentsOffered.value, canConnectTiktok.value]).toEqual([true, true]);

    answer = { ...ON, connectable: [] };
    await loadComments(1);
    expect([commentsOffered.value, canConnectTiktok.value]).toEqual([false, false]);
    expect(at((await openAt(SECTION)).wrapper, 'inclamo-comments-tiktok').exists()).toBe(false);
  });

  it("are connected on TikTok's own page, in this tab", async () => {
    calls.post.mockResolvedValue({ data: { authorize_url: 'https://www.tiktok.com/v2/auth/authorize?state=1' } });
    const { wrapper } = await openAt(SECTION);

    await at(wrapper, 'inclamo-comments-tiktok-connect').trigger('click');
    await flushPromises();

    expect(calls.post).toHaveBeenCalledWith(expect.stringMatching(/\/inclamo\/comments\/tiktok\/connect$/));
    expect(window.open).toHaveBeenCalledWith('https://www.tiktok.com/v2/auth/authorize?state=1', '_self');
  });

  it('say why the sign-in cannot start', async () => {
    calls.post.mockRejectedValue({ response: { data: { message: 'Its encryption keys are not set.' } } });
    const { wrapper } = await openAt(SECTION);

    await at(wrapper, 'inclamo-comments-tiktok-connect').trigger('click');
    await flushPromises();

    expect(at(wrapper, 'inclamo-comments-tiktok-problem').text()).toBe('Its encryption keys are not set.');
    expect(at(wrapper, 'inclamo-comments-tiktok-connect').attributes('disabled')).toBeUndefined();
    expect(window.open).not.toHaveBeenCalled();
  });

  it('say once how the way through TikTok ended, and clear the address', async () => {
    const { router, wrapper } = await openAt(`${SECTION}?tiktok=connected_elsewhere`);

    expect(at(wrapper, 'inclamo-comments-tiktok-result').text()).toContain('already connected to another account of this helpdesk');
    expect(at(wrapper, 'inclamo-comments-tiktok-result').attributes('role')).toBe('alert');
    expect(router.currentRoute.value.fullPath).toBe(SECTION);

    // Somebody who may not connect one is told so too; an outcome nobody knows is not repeated.
    answer = { ...ON, connectable: [] };
    expect(at((await openAt(`${SECTION}?tiktok=forbidden`)).wrapper, 'inclamo-comments-tiktok-result').text()).toContain('Only an administrator');
    expect(at((await openAt(`${SECTION}?tiktok=<b>`)).wrapper, 'inclamo-comments-tiktok-result').exists()).toBe(false);
  });

  it('are listed with their inbox, and disconnected after a second question', async () => {
    const wrapper = await list(account());
    expect(at(wrapper, 'inclamo-comment-account').text()).toContain('TikTok account');
    expect(at(wrapper, 'inclamo-comment-account-check').exists()).toBe(true);

    await at(wrapper, 'inclamo-comment-account-disconnect').trigger('click');
    expect(calls.delete).not.toHaveBeenCalled();
    expect(at(wrapper, 'inclamo-comment-account-disconnect-confirm').text()).toContain('Disconnect example.store?');

    answer = { ...ON, accounts: [stopped('disconnected')] };
    await at(wrapper, 'inclamo-comment-account-disconnect-yes').trigger('click');
    await flushPromises();

    expect(calls.delete).toHaveBeenCalledWith(expect.stringMatching(/\/inclamo\/comments\/tiktok\/accounts\/7$/));
    expect(at(wrapper, 'inclamo-comment-account-trouble').text()).toMatch(/was disconnected here.+Since Dec 20, 2026/);
    ['disconnect', 'switch', 'check'].forEach(id => expect(at(wrapper, `inclamo-comment-account-${id}`).exists(), id).toBe(false));
  });

  it.each([
    [stopped('authorization_revoked'), "TikTok no longer accepts this account's sign-in.", false],
    [stopped('authorization_expired'), 'ran out', false],
    [account({ subscription: 'refused', subscription_error: 'webhook_elsewhere', unread_since: '2026-12-20T10:00:00Z' }), 'read every ten minutes', true],
    [account({ read_error: 'tiktok_permission_missing', unread_since: '2026-12-20T10:00:00Z' }), 'allow everything TikTok asks about', true],
  ])('say why comments do not come, since when and what helps', async (one, words, disconnect) => {
    const wrapper = await list(one);

    expect(at(wrapper, 'inclamo-comment-account-trouble').text()).toContain(words);
    expect(at(wrapper, 'inclamo-comment-account-trouble').text()).toContain('Since Dec 20, 2026');
    expect(at(wrapper, 'inclamo-comment-account-disconnect').exists()).toBe(disconnect);
  });

  it('have a name, their conversations, and every text in both languages', () => {
    expect(platformName('tiktok')).toBe('TikTok');
    expect(isCommentConversation({ custom_attributes: { inclamo_channel: 'tiktok_comment' } })).toBe(true);

    const keys = node => (typeof node === 'string' ? [''] : Object.entries(node).flatMap(([key, value]) => keys(value).map(rest => `${key}.${rest}`)));
    expect(keys(uk.SOCIAL_COMMENTS.ACCOUNTS)).toEqual(keys(en.SOCIAL_COMMENTS.ACCOUNTS));
  });
});
