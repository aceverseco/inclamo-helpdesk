// An administrator connects a refused Page again from the gallery. Meta's SDK
// is a stub that records what FB.login is asked for; no request leaves the test.
import { mount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import { setupFacebookSdk } from 'dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils';
import PublicationsPage from '../publications/PublicationsPage.vue';
import { flush, RouterLinkStub } from './helpers';
import { allById, answer, byId, dialogStubs, FACEBOOK, INSTAGRAM, later, publication, sources, startHelpdesk } from './publicationHelpers';

const { getters, account, dispatch } = vi.hoisted(() => ({ getters: {}, account: {}, dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({ dispatch }) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils', () => ({ setupFacebookSdk: vi.fn() }));

const PERMISSIONS = 'pages_manage_metadata,business_management,pages_messaging,pages_show_list,pages_read_engagement,instagram_basic,instagram_manage_messages';
const connected = { status: 'connected', authResponse: { accessToken: 'user-token' } };

let helpdesk;
let wrapper;
let toasts;

const show = async () => {
  wrapper = mount(PublicationsPage, { global: { stubs: { ...dialogStubs, RouterLink: RouterLinkStub } }, attachTo: document.body });
  await flush();
};
const buttons = () => allById(wrapper, 'publications-reconnect');
const press = async (button = buttons()[0]) => {
  button.element.focus();
  await button.trigger('click');
  await flush();
};
// Each reading of the list: whether it asked Meta itself.
const readings = () => helpdesk.publications.mock.calls.map(([params]) => Boolean(params.fresh));

beforeEach(async () => {
  const { ref } = await import('vue');
  Object.assign(getters, { getCurrentRole: ref('administrator'), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  window.chatwootConfig = { fbAppId: 'fb-app', fbApiVersion: 'v22.0' };
  window.FB = { login: vi.fn(callback => callback(connected)) };
  setupFacebookSdk.mockResolvedValue();
  dispatch.mockResolvedValue();
  helpdesk = startHelpdesk();
  // One refused token: the Page and its Instagram account share it.
  helpdesk.publications.mockResolvedValueOnce(answer([], { sources: sources({ facebook: { status: 'reconnect' }, instagram: { status: 'reconnect' } }) }));
  helpdesk.publications.mockResolvedValue(answer([publication('1')]));
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  vi.unstubAllGlobals();
  delete window.chatwootConfig;
  delete window.FB;
});

describe('connecting a refused Page again', () => {
  it('takes one login, with the permissions of a new connection, for the Page and its Instagram account', async () => {
    await show();
    expect(buttons().map(button => button.text())).toEqual(['Connect again', 'Connect again']);
    expect(document.getElementById(buttons()[0].attributes('aria-describedby')).textContent).toContain('Example Lamps');
    await press();

    expect(window.FB.login).toHaveBeenCalledTimes(1);
    expect(window.FB.login).toHaveBeenCalledWith(expect.any(Function), { scope: PERMISSIONS, auth_type: 'reauthorize' });
    expect(dispatch.mock.calls).toEqual([['inboxes/reauthorizeFacebookPage', { omniauthToken: 'user-token', inboxId: 3 }]]);
    expect(toasts).toEqual(['The Page is connected again.']);
    expect(readings()).toEqual([false, true]);
    expect(byId(wrapper, 'publications-source-problem').exists()).toBe(false);
    expect(allById(wrapper, 'publication-card')).toHaveLength(1);
    // The button is gone with its notice: the keyboard goes on from the heading.
    expect(document.activeElement).toBe(wrapper.find('h1').element);
  });

  it('asks again for a permission that was declined', async () => {
    helpdesk.publications.mockReset();
    helpdesk.publications.mockResolvedValue(answer([], { sources: sources({ instagram: { status: 'permission' } }) }));
    await show();
    await press();

    expect(window.FB.login).toHaveBeenCalledWith(expect.any(Function), { scope: PERMISSIONS, auth_type: 'rerequest' });
    // Declined once more: the notice stays, and so does the keyboard.
    expect(toasts).toEqual(['Facebook still does not give access to the posts. Connect again and accept every permission it asks for.']);
    expect(buttons()).toHaveLength(1);
    expect(document.activeElement).toBe(buttons()[0].element);
  });

  it('is one at a time, and says that it is under way', async () => {
    const answered = later();
    dispatch.mockReturnValue(answered.promise);
    await show();
    await press();
    expect(buttons().map(button => [button.text(), button.attributes('aria-disabled')])).toEqual([['Connecting…', 'true'], ['Connecting…', 'true']]);
    await press(buttons()[0]);
    await press(buttons()[1]);
    expect(window.FB.login).toHaveBeenCalledTimes(1);
    expect(readings()).toEqual([false]);

    answered.resolve();
    await flush();
    expect(readings()).toEqual([false, true]);
  });

  it('loads Facebook\'s login with the notice, not on the click, or the browser would stop its window', async () => {
    await show();
    expect(setupFacebookSdk).toHaveBeenCalledTimes(1);
    expect(setupFacebookSdk).toHaveBeenCalledWith('fb-app', 'v22.0');
    buttons()[0].element.click();
    // In the click itself, with nothing awaited before it.
    expect(window.FB.login).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['the window was closed', () => window.FB.login.mockImplementation(callback => callback({ status: 'unknown', authResponse: null })), 'The Facebook login was not finished. Nothing has changed.'],
    ['the person does not manage the Page', () => dispatch.mockRejectedValue(new Error('422')), 'The Page was not connected. Log in to Facebook as someone who manages it, and allow access to it.'],
    ['the login could not be loaded', () => setupFacebookSdk.mockRejectedValue(new Error('blocked')), 'Facebook’s login has not loaded yet. Try again in a moment. If that does not help, turn off ad blockers for this site and reload the page.'],
  ])('says so when %s, and can be tried again', async (_, arrange, words) => {
    arrange();
    await show();
    await press();

    expect(toasts).toEqual([words]);
    expect(readings()).toEqual([false]);
    expect(buttons().map(button => [button.text(), button.attributes('aria-disabled')])).toEqual([['Connect again', 'false'], ['Connect again', 'false']]);
  });

  describe('when Facebook does not answer', () => {
    let answerLate;
    const focused = value => vi.spyOn(document, 'hasFocus').mockReturnValue(value);
    beforeEach(async () => {
      window.FB.login.mockImplementation(callback => {
        answerLate = callback;
      });
      await show();
      vi.useFakeTimers();
    });
    afterEach(() => vi.useRealTimers());
    const wait = seconds => vi.advanceTimersByTimeAsync(seconds * 1000);
    const begin = async () => {
      buttons()[0].element.click();
      await wait(0);
    };

    it('says that the browser may have stopped its window, and can be tried again', async () => {
      focused(true);
      await begin();
      await wait(3);
      expect(toasts).toEqual([]);
      await wait(1);
      expect(toasts).toEqual(['Facebook’s window did not open. Allow pop-ups for this site and try again.']);
      expect(buttons()[0].attributes('aria-disabled')).toBe('false');
      await wait(10);
      expect(toasts).toHaveLength(1);

      const first = answerLate;
      await begin();
      expect(window.FB.login).toHaveBeenCalledTimes(2);
      // Only the login begun last counts.
      first(connected);
      await wait(0);
      expect(dispatch).not.toHaveBeenCalled();
      answerLate(connected);
      await wait(0);
      expect(dispatch).toHaveBeenCalledTimes(1);
    });

    it('waits while its window is open, and takes an answer that comes after the page got the focus back', async () => {
      const page = focused(false);
      await begin();
      await wait(120);
      expect(toasts).toEqual([]);
      expect(buttons()[0].text()).toBe('Connecting…');
      page.mockReturnValue(true);
      await wait(1);
      expect(buttons()[0].text()).toBe('Connect again');
      answerLate(connected);
      await wait(0);
      expect(dispatch).toHaveBeenCalledTimes(1);
      expect(toasts.at(-1)).toBe('The Page is connected again.');
    });
  });

  it('is finished, without a list nobody sees, when the person has left the page meanwhile', async () => {
    const answered = later();
    window.FB.login.mockImplementation(callback => answered.promise.then(callback));
    await show();
    await press();
    wrapper.unmount();
    answered.resolve(connected);
    await flush();

    expect(dispatch).toHaveBeenCalledTimes(1);
    expect(toasts).toEqual(['The Page is connected again.']);
    expect(readings()).toEqual([false]);
  });
});

describe('a refused Page that cannot be connected here', () => {
  const problem = id => wrapper.find(`[data-testid="publications-source-problem"][data-source="${id}"]`);

  it('is left by an agent to an administrator, and Facebook is not asked for anything', async () => {
    getters.getCurrentRole.value = 'agent';
    await show();

    expect(problem(FACEBOOK).text()).toContain('Ask an administrator');
    expect(buttons()).toHaveLength(0);
    expect(setupFacebookSdk).not.toHaveBeenCalled();
  });

  it('is said to need a Facebook app where the installation has none', async () => {
    window.chatwootConfig.fbAppId = '';
    await show();

    expect(problem(INSTAGRAM).text()).toContain('This installation has no Facebook app set up');
    expect(buttons()).toHaveLength(0);
    expect(setupFacebookSdk).not.toHaveBeenCalled();
  });

  it('is not offered a login for what passes by itself', async () => {
    helpdesk.publications.mockReset();
    helpdesk.publications.mockResolvedValue(answer([], { sources: sources({ facebook: { status: 'rate_limited' }, instagram: { status: 'unavailable' } }) }));
    await show();

    expect(problem(FACEBOOK).exists()).toBe(true);
    expect(buttons()).toHaveLength(0);
    expect(setupFacebookSdk).not.toHaveBeenCalled();
  });
});
