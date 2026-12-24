// An administrator gives the helpdesk access to comments through Facebook's
// login. Meta's SDK is a stub that records what FB.login is asked for.
import { emitter } from 'shared/helpers/mitt';
import { buildFacebookLoginScopes } from 'dashboard/helper/facebookScopes';
import { setupFacebookSdk } from 'dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils';
import en from '../locale/en.json';
import { flush } from './helpers';
import { byId, FACEBOOK, INSTAGRAM, later, refusal, teachDialog } from './publicationHelpers';
import { comments, DEAD, facebook, instagram, RECEIVES_ONLY, REFUSED, row, setup, showPage, startHelpdesk, unread } from './commentHelpers';

const { dispatch } = vi.hoisted(() => ({ dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  return { useMapGetter: () => ref(false), useStore: () => ({ dispatch }) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ accountId: ref(1) }) };
});
vi.mock('dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils', () => ({ setupFacebookSdk: vi.fn() }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));

const ORDINARY = 'pages_manage_metadata,business_management,pages_messaging,pages_show_list,pages_read_engagement,instagram_basic,instagram_manage_messages';
const WITH_COMMENTS = `${ORDINARY},pages_read_user_content,pages_manage_engagement,instagram_manage_comments`;
const connected = { status: 'connected', authResponse: { accessToken: 'user-token' } };

let helpdesk;
let wrapper;
let toasts;

const show = async (sources, overrides) => {
  helpdesk.axios.get.mockResolvedValue(comments(sources, overrides));
  wrapper = await showPage();
};
const login = (id = FACEBOOK) => row(wrapper, id).find('[data-testid="comments-login"]');
const press = async id => {
  login(id).element.focus();
  login(id).element.click();
  await flush();
};
const notice = () => byId(wrapper, 'comments-notice');
const gives = (...sources) => helpdesk.axios.post.mockResolvedValue({ data: { sources } });

beforeEach(() => {
  teachDialog();
  window.chatwootConfig = { fbAppId: 'fb-app', fbApiVersion: 'v22.0' };
  window.FB = { login: vi.fn(callback => callback(connected)) };
  setupFacebookSdk.mockReset().mockResolvedValue();
  helpdesk = startHelpdesk();
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper?.unmount();
  wrapper = null;
  vi.unstubAllGlobals();
  delete window.chatwootConfig;
  delete window.FB;
});

describe('what Facebook is asked for', () => {
  it('stays as it was wherever comments are not named', () => {
    expect(buildFacebookLoginScopes()).toBe(ORDINARY);
    expect(buildFacebookLoginScopes({ includeInstagramScopes: false })).toBe(ORDINARY);
    expect(buildFacebookLoginScopes({ includeCommentScopes: true })).toBe(WITH_COMMENTS);
  });

  it.each([
    ['a right that was not given', facebook({ access: REFUSED }), 'Give access', 'rerequest'],
    ['the right to answer alone', facebook({ access: RECEIVES_ONLY }), 'Give access', 'rerequest'],
    ['a right that a source in use has lost', facebook({ setup: setup(), access: REFUSED }), 'Give access', 'rerequest'],
    ['access that Facebook ended', facebook({ access: DEAD }), 'Connect again', 'reauthorize'],
    ['access that Facebook ended for a source in use', facebook({ setup: setup(), access: DEAD }), 'Connect again', 'reauthorize'],
  ])('names comments too, for %s', async (_, source, words, authType) => {
    gives(facebook({ setup: source.setup }));
    await show([source]);
    expect(login().text()).toBe(words);
    // Loaded before the press, or the browser would stop its window.
    expect(setupFacebookSdk).toHaveBeenCalledTimes(1);
    login().element.click();
    expect(window.FB.login).toHaveBeenCalledTimes(1);
    expect(window.FB.login).toHaveBeenCalledWith(expect.any(Function), { scope: WITH_COMMENTS, auth_type: authType });
    await flush();
  });

  it('is nothing where no login would help', async () => {
    await show([facebook(), instagram({ access: unread('unavailable') })]);

    expect(byId(wrapper, 'comments-login').exists()).toBe(false);
    expect(setupFacebookSdk).not.toHaveBeenCalled();
  });

  it('is nothing on an installation without a Facebook app', async () => {
    window.chatwootConfig.fbAppId = '';
    await show([facebook({ access: REFUSED })], { app: false });

    expect(byId(wrapper, 'comments-login').exists()).toBe(false);
    expect(setupFacebookSdk).not.toHaveBeenCalled();
  });
});

describe('giving access to comments', () => {
  it('hands the login to the helpdesk, and shows what it brought to both sources of the Page', async () => {
    gives(facebook(), instagram());
    await show([facebook({ access: REFUSED }), instagram({ access: REFUSED }), facebook({ id: 'facebook:11', inbox_id: 4 })]);
    await press();

    expect(helpdesk.writes()).toEqual([['comments/access', { source: FACEBOOK, user_token: 'user-token' }]]);
    // Chatwoot's own renewal, which writes over whatever access there was, has no part in it.
    expect(dispatch).not.toHaveBeenCalled();
    expect([FACEBOOK, INSTAGRAM, 'facebook:11'].map(id => row(wrapper, id).attributes('data-state'))).toEqual(['off', 'off', 'off']);
    expect(toasts).toEqual([en.COMMENTS.GIVEN]);
    expect(notice().exists()).toBe(false);
    // The button is gone: the keyboard goes on from the card.
    expect(document.activeElement).toBe(row(wrapper, FACEBOOK).element);
    expect(wrapper.html()).not.toContain('user-token');
  });

  it('keeps the setup of a source in use', async () => {
    gives(facebook({ setup: setup() }));
    await show([facebook({ setup: setup(), access: DEAD })]);
    await press();

    expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('on');
    expect(helpdesk.writes()).toHaveLength(1);
  });

  it('shows the Instagram account that is linked now', async () => {
    gives(facebook(), instagram({ id: 'instagram:21' }));
    await show([facebook({ access: DEAD }), instagram({ access: DEAD })]);
    await press();

    expect(wrapper.findAll('[data-source]').map(one => one.attributes('data-source'))).toEqual([FACEBOOK, 'instagram:21']);
  });

  it.each([
    ['the person declined a part', facebook({ access: RECEIVES_ONLY }), en.COMMENTS.STILL_REFUSED],
    ['Meta does not say what it allows', facebook({ access: unread('unavailable') }), en.COMMENTS.NOT_SAID],
  ])('says so when %s', async (_, source, words) => {
    gives(source);
    await show([facebook({ access: REFUSED })]);
    await press();

    expect(notice().attributes('role')).toBe('alert');
    expect(notice().text()).toBe(words);
    expect(toasts).toEqual([]);
  });

  it('says that the earlier access was kept, and what the new login did not allow', async () => {
    helpdesk.axios.post.mockRejectedValue(refusal(422, { error: 'fewer_permissions', lost: ['pages_messaging', 'instagram_manage_comments'] }));
    await show([facebook({ access: RECEIVES_ONLY })]);
    await press();

    expect(notice().text()).toBe(
      'The earlier access was kept, because the new login allows less. The new login did not allow the helpdesk to: write in Messenger; read comments on Instagram, reply to them and moderate them.'
    );
    expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('off');
  });

  it('has words for every permission that may be lost, and never the permission itself', () => {
    expect(Object.keys(en.COMMENTS.ABILITIES).sort()).toEqual(WITH_COMMENTS.split(',').sort());
  });

  it.each([
    ['the window was closed', () => window.FB.login.mockImplementation(callback => callback({ status: 'unknown', authResponse: null })), en.PUBLICATIONS.RECONNECT.NOT_FINISHED, 0],
    ['the login could not be loaded', () => setupFacebookSdk.mockRejectedValue(new Error('blocked')), en.PUBLICATIONS.RECONNECT.NOT_LOADED, 0],
    ['the login does not include the Page', () => helpdesk.axios.post.mockRejectedValue(refusal(422, { error: 'page_not_offered' })), en.COMMENTS.ERRORS.page_not_offered, 1],
    ['Facebook does not accept the login', () => helpdesk.axios.post.mockRejectedValue(refusal(422, { error: 'login_refused' })), en.COMMENTS.ERRORS.login_refused, 1],
    ['Meta does not answer', () => helpdesk.axios.post.mockRejectedValue(refusal(502, { error: 'meta_unavailable' })), en.COMMENTS.ERRORS.meta_unavailable, 1],
    ['the helpdesk does not answer', () => helpdesk.axios.post.mockRejectedValue(new Error('offline')), en.COMMENTS.ERRORS.no_answer, 1],
  ])('says so beside the source when %s, and can be tried again', async (_, arrange, words, requests) => {
    arrange();
    await show([facebook({ access: REFUSED }), instagram({ access: REFUSED })]);
    await press(INSTAGRAM);

    expect(row(wrapper, INSTAGRAM).find('[data-testid="comments-notice"]').text()).toBe(words);
    expect(row(wrapper, FACEBOOK).find('[data-testid="comments-notice"]').exists()).toBe(false);
    expect(helpdesk.writes()).toHaveLength(requests);
    expect(login(INSTAGRAM).text()).toBe('Give access');
    expect(login(INSTAGRAM).attributes('aria-disabled')).toBe('false');
    expect(document.activeElement).toBe(login(INSTAGRAM).element);
  });

  it.each([
    ['was refused', () => Promise.reject(refusal(422, { error: 'page_not_offered' })), en.COMMENTS.ERRORS.page_not_offered],
    ['did not bring everything', () => Promise.resolve({ data: { sources: [facebook({ access: RECEIVES_ONLY })] } }), en.COMMENTS.STILL_REFUSED],
    ['was taken', () => Promise.resolve({ data: { sources: [facebook()] } }), en.COMMENTS.GIVEN],
  ])('tells whoever has left the page, once, that the login %s', async (_, answer, words) => {
    const answered = later();
    helpdesk.axios.post.mockReturnValue(answered.promise);
    await show([facebook({ access: REFUSED })]);
    await press();
    wrapper.unmount();
    answered.resolve(answer());
    await flush();

    expect(toasts).toEqual([words]);
  });

  it('is one at a time, and stops every other press meanwhile', async () => {
    const answered = later();
    helpdesk.axios.post.mockReturnValue(answered.promise);
    await show([facebook({ access: REFUSED }), instagram({ access: RECEIVES_ONLY })]);
    await press();
    await press();
    await press(INSTAGRAM);
    byId(wrapper, 'comments-setup').element.click();
    await flush();

    expect(window.FB.login).toHaveBeenCalledTimes(1);
    expect(login().text()).toBe('Connecting…');
    expect(byId(wrapper, 'comments-setup').attributes('aria-disabled')).toBe('true');
    expect(byId(wrapper, 'comments-wizard').exists()).toBe(false);
    answered.resolve({ data: { sources: [facebook(), instagram()] } });
    await flush();
    expect(byId(wrapper, 'comments-login').exists()).toBe(false);
  });

  it('says that the browser stopped the window, and takes an answer that comes after all', async () => {
    let answerLate;
    window.FB.login.mockImplementation(callback => {
      answerLate = callback;
    });
    gives(facebook());
    await show([facebook({ access: REFUSED })]);
    vi.spyOn(document, 'hasFocus').mockReturnValue(true);
    vi.useFakeTimers();
    login().element.click();
    await vi.advanceTimersByTimeAsync(4_000);
    vi.useRealTimers();

    expect(notice().text()).toBe(en.PUBLICATIONS.RECONNECT.BLOCKED);
    expect(login().attributes('aria-disabled')).toBe('false');
    answerLate(connected);
    await flush();
    expect(notice().exists()).toBe(false);
    expect(toasts).toEqual([en.COMMENTS.GIVEN]);
  });
});
