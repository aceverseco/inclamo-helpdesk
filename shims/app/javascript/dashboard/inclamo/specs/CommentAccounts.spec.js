import { mount } from '@vue/test-utils';
import { reactive } from 'vue';
import CommentAccounts from '../comments/CommentAccounts.vue';
import { useOnboardingComments } from '../comments/useOnboardingComments';
import { commentPermissions, loadComments } from '../comments/state';
import { stubs, flush } from './helpers';

const { role, route } = vi.hoisted(() => ({ role: { value: 'administrator' }, route: { current: null } }));
vi.mock('vue-router', () => ({ useRoute: () => route.current }));
vi.mock('dashboard/composables/useAdmin', async () => {
  const { computed } = await import('vue');
  return { useAdmin: () => ({ isAdmin: computed(() => role.value === 'administrator') }) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ accountId: ref(1), accountScopedRoute: name => ({ name, params: { accountId: 1 } }) }) };
});
vi.mock('dashboard/helper/DOMHelpers', () => ({ loadScript: async () => {} }));
vi.mock('dashboard/composables', () => ({ useAlert: () => {} }));
vi.mock('@sentry/vue', () => ({ captureException: () => {} }));

const page = (overrides = {}) => ({
  id: 3,
  platform: 'facebook',
  name: 'Example Store',
  inbox_id: 21,
  inbox_name: 'Comments · Example Store',
  direct_inbox_id: 20,
  enabled: true,
  receiving: true,
  stopped_reason: null,
  subscription: 'subscribed',
  subscription_error: null,
  unread_since: null,
  read_error: null,
  ...overrides,
});
const stopped = (reason, overrides = {}) => page({ receiving: false, stopped_reason: reason, unread_since: '2026-12-20T10:00:00Z', ...overrides });
const find = (wrapper, id) => wrapper.find(`[data-testid="inclamo-comment-account-${id}"]`);

describe('the Pages and Instagram accounts of the Comments section', () => {
  const calls = { get: vi.fn(), post: vi.fn(), patch: vi.fn() };
  const dispatch = vi.fn();
  const answer = (...accounts) => calls.get.mockResolvedValue({ data: { platforms: ['facebook'], permissions: ['pages_read_user_content'], accounts } });
  const show = async (...accounts) => {
    answer(...accounts);
    await loadComments(1);
    return mount(CommentAccounts, { global: { stubs, mocks: { $t: key => key, $store: { dispatch } } } });
  };
  const showAll = async (...accounts) => {
    const wrapper = await show(...accounts);
    await wrapper.find('[data-testid="inclamo-comment-accounts-toggle"]').trigger('click');
    return wrapper;
  };

  beforeEach(async () => {
    role.value = 'administrator';
    window.globalConfig = { INCLAMO_COMMENTS: true };
    window.chatwootConfig = { fbAppId: 'fb-app', fbApiVersion: 'v22.0' };
    vi.stubGlobal('axios', calls);
    [...Object.values(calls), dispatch].forEach(call => call.mockReset().mockResolvedValue({ data: {} }));
    await loadComments(999);
    calls.get.mockClear();
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    delete window.globalConfig;
    delete window.FB;
  });

  it('say which are received, and in which inbox', async () => {
    const wrapper = await showAll(page(), page({ id: 4, platform: 'instagram', name: 'example.store', inbox_name: 'Comments · example.store', subscription: null }));

    const [facebook, instagram] = wrapper.findAll('[data-testid="inclamo-comment-account"]').map(one => one.text());
    expect(facebook).toContain('Example Store');
    expect(facebook).toContain('Facebook Page');
    expect(facebook).toContain('Comments are received');
    expect(facebook).toContain('Inbox: Comments · Example Store');
    expect(instagram).toContain('Instagram account');
    expect(find(wrapper, 'trouble').exists()).toBe(false);
    expect(find(wrapper, 'sign-in').exists()).toBe(false);
  });

  it('keep one that needs attention on screen, and the others a click away', async () => {
    const names = wrapper => wrapper.findAll('[data-testid="inclamo-comment-account-name"]').map(name => name.text());
    const silent = page({ id: 5, name: 'Silent Store', receiving: false });
    const wrapper = await show(page(), page({ id: 4, name: 'Quiet Store', enabled: false, receiving: false }), silent);

    expect(names(wrapper)).toEqual(['Quiet Store', 'Silent Store']);
    const toggle = wrapper.find('[data-testid="inclamo-comment-accounts-toggle"]');
    expect(toggle.attributes('aria-expanded')).toBe('false');
    await toggle.trigger('click');
    expect(names(wrapper)).toEqual(['Example Store', 'Quiet Store', 'Silent Store']);

    expect((await show(silent)).find('[data-testid="inclamo-comment-accounts-toggle"]').exists()).toBe(false);
  });

  it.each([
    ['inbox_deleted', { direct_inbox_id: null }, "The Page's inbox was deleted.", { connect: true, 'sign-in': false, check: false, switch: true }],
    ['page_sign_in', {}, 'Facebook no longer accepts', { connect: false, 'sign-in': true, check: true, switch: true }],
    ['instagram_unlinked', { platform: 'instagram' }, 'no longer linked', { connect: false, 'sign-in': false, check: true, switch: true }],
    ['instagram_sign_in', { platform: 'instagram', inbox_id: null, inbox_name: null }, 'Connect the Facebook Page it is linked to', { connect: true, 'sign-in': false, check: false, switch: false }],
    ['held_elsewhere', { inbox_id: null, inbox_name: null }, 'Another account of this helpdesk', { connect: false, 'sign-in': false, check: false, switch: false }],
    ['not_confirmed', { inbox_id: null, inbox_name: null }, 'has not confirmed the connected Page yet', { connect: false, 'sign-in': false, check: true, switch: true }],
    ['not_offered', {}, 'turned off for this platform', { connect: false, 'sign-in': false, check: false, switch: false }],
  ])('say why one stopped, since when and what helps: %s', async (reason, overrides, words, offered) => {
    const wrapper = await show(stopped(reason, overrides));

    expect(find(wrapper, 'state').text()).toBe('Comments are not received');
    expect(find(wrapper, 'trouble').text()).toContain(words);
    expect(find(wrapper, 'trouble').text()).toMatch(/Since Dec 20, 2026/);
    expect(Object.fromEntries(Object.keys(offered).map(id => [id, find(wrapper, id).exists()]))).toEqual(offered);
  });

  it('show a refused subscription and a failed reading apart, with the reason', async () => {
    const refused = await show(page({ subscription: 'refused', subscription_error: 'permission_missing', unread_since: '2026-12-20T10:00:00Z' }));
    expect(find(refused, 'state').text()).toBe('New comments do not arrive at once');
    expect(find(refused, 'trouble').text()).toContain('does not include the permission for comments');
    expect(find(refused, 'sign-in').exists()).toBe(true);

    const unread = await show(page({ read_error: '1234', unread_since: '2026-12-20T10:00:00Z' }));
    expect(find(unread, 'state').text()).toBe('Comments cannot be read');
    expect(find(unread, 'trouble').text()).toContain('The platform refused (1234).');
    expect(find(unread, 'sign-in').exists()).toBe(false);

    // One failed reading is not shown yet: the helpdesk tries again by itself.
    const once = await showAll(page({ read_error: '1234' }));
    expect(find(once, 'state').text()).toBe('Comments are received');
  });

  it('are turned off and on by an administrator, and read again after it', async () => {
    const wrapper = await showAll(page());
    expect(find(wrapper, 'switch').text()).toBe('Turn comments off');

    answer(page({ enabled: false, receiving: false }));
    await find(wrapper, 'switch').trigger('click');
    await flush();

    expect(calls.patch).toHaveBeenCalledWith(expect.stringMatching(/\/inclamo\/comments\/accounts\/3$/), { enabled: false });
    expect(find(wrapper, 'state').text()).toBe('Comments are turned off');
    expect(find(wrapper, 'check').exists()).toBe(false);
    await find(wrapper, 'switch').trigger('click');
    expect(calls.patch).toHaveBeenLastCalledWith(expect.any(String), { enabled: true });
  });

  it('are checked again on request, and a refusal is said in its own words', async () => {
    const wrapper = await show(stopped('page_sign_in'));

    calls.post.mockRejectedValue({ response: { data: { message: 'Only an administrator can change how comments are received.' } } });
    await find(wrapper, 'check').trigger('click');
    await flush();
    expect(find(wrapper, 'problem').text()).toContain('Only an administrator');

    calls.post.mockResolvedValue({ data: {} });
    answer(page());
    await find(wrapper, 'check').trigger('click');
    await flush();
    expect(calls.post).toHaveBeenLastCalledWith(expect.stringMatching(/\/accounts\/3\/recheck$/));
    expect(find(wrapper, 'problem').exists()).toBe(false);
    expect(find(wrapper, 'state').text()).toBe('Comments are received');
  });

  it("sign the Page in again through Chatwoot's own window, with the permissions of comments, and check it", async () => {
    const wrapper = await show(stopped('page_sign_in'));
    window.FB = { init: vi.fn(), AppEvents: { logPageView: vi.fn() }, login: vi.fn(callback => callback({ status: 'connected', authResponse: { accessToken: 'user-token' } })) };

    await find(wrapper, 'sign-in').trigger('click');
    await flush();

    expect(window.FB.login.mock.calls[0][1].scope).toMatch(/,pages_read_user_content$/);
    expect(dispatch).toHaveBeenCalledWith('inboxes/reauthorizeFacebookPage', { omniauthToken: 'user-token', inboxId: 20 });
    expect(calls.post).toHaveBeenCalledWith(expect.stringMatching(/\/accounts\/3\/recheck$/));
  });

  it('are shown to an agent without anything to change', async () => {
    role.value = 'agent';
    const wrapper = await show(stopped('page_sign_in'));

    expect(find(wrapper, 'trouble').exists()).toBe(true);
    expect(wrapper.findAll('button')).toEqual([]);
  });

  it('are asked for in the first steps of a new account too, where a Page can be connected', async () => {
    route.current = reactive({ name: 'home', params: { accountId: '5' } });
    answer();
    mount({ template: '<i />', setup: useOnboardingComments });
    await flush();
    expect(calls.get).not.toHaveBeenCalled();

    route.current.name = 'onboarding_inbox_setup';
    await flush();
    expect(calls.get).toHaveBeenCalledTimes(1);
    expect(commentPermissions()).toEqual(['pages_read_user_content']);
  });
});
