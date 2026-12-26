// Settings → Comments: what the page says of each source, and offers.
import { h, KeepAlive, nextTick, ref } from 'vue';
import { mount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import { validateLoggedInRoutes } from 'dashboard/helper/routeHelpers';
import settingsRoutes from 'dashboard/routes/dashboard/settings/settings.routes';
import CommentsPage from '../comments/CommentsPage.vue';
import settingsPages from '../settingsPages';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { flush, RouterLinkStub, SettingsHeaderStub } from './helpers';
import { allById, byId, dialogStubs, FACEBOOK, INSTAGRAM, later, refusal, teachDialog } from './publicationHelpers';
import { buttonsOf, comments, DEAD, facebook, instagram, nameOf, OF_THE_AI, RECEIVES_ONLY, REFUSED, row, setup, showPage, startHelpdesk, textOf, unread } from './commentHelpers';

vi.mock('dashboard/composables/store', async () => {
  const { ref: made } = await import('vue');
  return { useMapGetter: () => made(false), useStore: () => ({ dispatch: vi.fn() }) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref: made } = await import('vue');
  return { useAccount: () => ({ accountId: made(1) }) };
});
vi.mock('dashboard/routes/dashboard/settings/inbox/channels/whatsapp/utils', () => ({ setupFacebookSdk: vi.fn(async () => {}) }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('dashboard/routes/dashboard/settings/SettingsWrapper.vue', () => ({ default: { name: 'SettingsWrapper' } }));

let helpdesk;
let wrapper;
let toasts;

const show = async (sources, overrides) => {
  helpdesk.axios.get.mockResolvedValue(comments(sources, overrides));
  wrapper = await showPage();
};
const press = async (id, { twice = false } = {}) => {
  const button = byId(wrapper, id);
  button.element.focus();
  button.element.click();
  if (twice) button.element.click();
  await flush();
};

beforeEach(() => {
  teachDialog();
  window.chatwootConfig = { fbAppId: 'fb-app', fbApiVersion: 'v22.0' };
  helpdesk = startHelpdesk();
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper?.unmount();
  wrapper = null;
  setLanguage('en');
  vi.unstubAllGlobals();
  delete window.chatwootConfig;
});

describe('a source on the comments page', () => {
  const on = 'On since Dec 1, 2026';
  const drafts = 'Questions about a product A draft, a person sends it';

  it.each([
    ['is off and may be set up', facebook(), 'off', ['Set up'], ['Off'], ['allowed']],
    ['is off without any right', facebook({ access: REFUSED }), 'permission', ['Give access'], ['No access', 'not allowed to receive comments, reply to them or moderate them'], ['Private messages']],
    ['is off without the right to receive', facebook({ access: { ...REFUSED, answer: true } }), 'permission', ['Give access'], ['No access', 'not allowed to receive comments.'], ['reply']],
    ['is off, and Facebook ended the access', facebook({ access: DEAD }), 'reconnect', ['Connect again'], ['No access', 'Facebook no longer accepts the access'], ['do not come in']],
    ['is off, and may only receive', facebook({ access: RECEIVES_ONLY }), 'off', ['Set up', 'Give access'], ['Off', 'not allowed to reply to comments or moderate them yet, only to receive them'], ['Private messages']],
    ['is on', facebook({ setup: setup() }), 'on', [], [on, drafts, 'Requests for a link A draft, a person sends it'], ['allowed', 'Complaints', 'by itself']],
    ['is on, with the choices made for it', facebook({ setup: setup({ modes: { link_request: 'automatic' } }) }), 'on', [], [on, drafts, 'Requests for a link The AI sends the reply by itself', 'Until it is set, and whenever that many have gone out, the replies wait on the Comments page.'], []],
    ['is on, and may only receive', facebook({ setup: setup(), access: RECEIVES_ONLY }), 'on', ['Give access'], [on, 'not allowed to reply to comments', 'Private messages are not affected.', drafts], ['do not come in']],
    ['was on, and may receive no more', facebook({ setup: setup(), access: REFUSED }), 'permission', ['Give access'], ['Stopped', 'New comments do not come in.', 'Private messages are not affected.', drafts], ['On since']],
    ['was on, and lost what private messages need too', facebook({ setup: setup(), access: { ...REFUSED, private_messages: false } }), 'permission', ['Give access'], ['Stopped', 'New comments do not come in.'], ['Private messages']],
    ['is on, may only receive, and lost what private messages need', facebook({ setup: setup(), access: { ...RECEIVES_ONLY, private_messages: false } }), 'on', ['Give access'], [on], ['Private messages']],
    ['was on, and Facebook ended the access', facebook({ setup: setup(), access: DEAD }), 'reconnect', ['Connect again'], ['Stopped', 'New comments do not come in', 'keeps the choices below', drafts], ['Private messages', 'On since']],
    ['is set up, and Meta did not start', facebook({ setup: setup({ subscription: { status: 'failed', problem: 'unavailable' } }) }), 'failed', ['Try again'], ['Did not start', 'Meta did not start sending comments', drafts], ['On since']],
    ['is set up, and Meta did not start, nor lets it reply', facebook({ access: RECEIVES_ONLY, setup: setup({ subscription: { status: 'failed', problem: 'permission' } }) }), 'failed', ['Try again', 'Give access'], ['Meta did not start sending comments', 'not allowed to reply'], []],
    ['is set up, and Meta has not confirmed', facebook({ setup: setup({ subscription: { status: 'pending', checked_at: null } }) }), 'on', ['Check again'], ['Not started yet', 'Meta has not confirmed yet', drafts], ['On since']],
    ['was asked about too often', facebook({ access: unread('rate_limited') }), 'unread', ['Check again'], ['Not checked', 'Meta did not say'], ['not allowed']],
    ['could not be asked about', facebook({ setup: setup(), access: unread('unavailable') }), 'unread', ['Check again'], ['Not checked', 'Meta did not say', drafts], ['do not come in', 'On since']],
  ])('%s', async (_, source, state, buttons, said, unsaid) => {
    await show([source]);

    const one = row(wrapper, FACEBOOK);
    expect(one.attributes('data-state')).toBe(state);
    expect(buttonsOf(one)).toEqual(buttons);
    said.forEach(words => expect(textOf(one)).toContain(words));
    unsaid.forEach(words => expect(textOf(one)).not.toContain(words));
    // Neither a permission by Meta's name nor a text that is missing.
    expect(one.html()).not.toMatch(/pages_|instagram_|COMMENTS\./);
    expect(helpdesk.writes()).toEqual([]);
  });

  it.each([
    ['is on', {}, 'on', ['On since Dec 1, 2026']],
    ['is on, whatever was chosen while the AI was on', { setup: setup({ modes: { link_request: 'automatic' }, no_answer: 'skip' }) }, 'on', ['On since Dec 1, 2026']],
    ['may receive no more', { access: REFUSED }, 'permission', ['Stopped', 'New comments do not come in.', 'not allowed to receive comments']],
    ['was cut off by Facebook', { access: DEAD }, 'reconnect', ['Stopped', 'New comments do not come in. Facebook no longer accepts the access']],
  ])('says where the AI is off for comments that the team answers them, and nothing of an AI, when it %s', async (_, facts, state, said) => {
    await show([facebook({ setup: setup(), ...facts }), instagram()], { ai: false });

    const one = row(wrapper, FACEBOOK);
    expect(one.attributes('data-state')).toBe(state);
    [...said, en.COMMENTS.TEAM.ANSWERS].forEach(words => expect(textOf(one)).toContain(words));
    expect(textOf(one)).not.toContain('choices below');
    expect(one.find('[data-mode], [data-no-answer], select').exists()).toBe(false);
    // One that is not set up has nobody to name yet.
    expect(byId(row(wrapper, INSTAGRAM), 'comments-team').exists()).toBe(false);
    expect(textOf(byId(wrapper, 'comments-page'))).not.toMatch(OF_THE_AI);
    expect(one.html()).not.toContain('COMMENTS.');
  });

  it('stands under its Page, beside the other one, each with its own state', async () => {
    await show([facebook({ setup: setup() }), instagram({ access: { ...REFUSED, missing: ['instagram_manage_comments'] } }), facebook({ id: 'facebook:11', inbox_id: 4, name: 'Outlet' })]);

    const pages = byId(wrapper, 'comments-page').findAll('section');
    expect(pages.map(nameOf)).toEqual(['Example Lamps', 'Outlet']);
    expect(pages.map(one => allById(one, 'comments-source').map(source => [source.attributes('data-source'), source.attributes('data-state')]))).toEqual([
      [[FACEBOOK, 'on'], [INSTAGRAM, 'permission']],
      [['facebook:11', 'off']],
    ]);
    expect(nameOf(row(wrapper, INSTAGRAM))).toBe('Instagram Example Lamps No access');
  });

  it('has buttons that say for which source they are, and why', async () => {
    await show([facebook(), instagram({ access: REFUSED })]);

    expect(nameOf(byId(wrapper, 'comments-setup'))).toBe('Set up Facebook Example Lamps');
    const login = byId(wrapper, 'comments-login');
    expect(nameOf(login)).toBe('Give access Instagram Example Lamps');
    expect(document.getElementById(login.attributes('aria-describedby')).textContent).toContain('not allowed to receive comments');
  });

  it('is said in Ukrainian too', async () => {
    setLanguage('uk');
    await show([facebook({ setup: setup() }), instagram({ access: REFUSED })]);

    expect(row(wrapper, FACEBOOK).text()).toContain('Увімкнено з');
    expect(buttonsOf(row(wrapper, INSTAGRAM))).toEqual(['Надати доступ']);
    expect(row(wrapper, INSTAGRAM).text()).toContain('Хелпдеск не має дозволу отримувати коментарі');
  });
});

describe('the comments page', () => {
  // Without the app or its secret nobody can ask Meta what an access allows.
  it('says that the Facebook app or its secret is missing, once, and offers nothing that needs them', async () => {
    await show([facebook({ access: unread('unavailable') }), instagram({ access: unread('unavailable'), setup: setup() })], { app: false, receiver: false });

    const notes = allById(wrapper, 'comments-note').map(note => note.text());
    expect(notes).toEqual([en.COMMENTS.NOTES.NO_RECEIVER]);
    expect(notes[0]).toMatch(/no Facebook app, or the app’s secret is missing.*do not come in and cannot be set up/s);
    expect(wrapper.findAll('[data-testid="comments-source"] button')).toHaveLength(0);
  });

  it('offers no setup while the helpdesk takes no comments in', async () => {
    await show([facebook(), instagram({ access: REFUSED })], { receiver: false });

    expect(byId(wrapper, 'comments-setup').exists()).toBe(false);
  });

  it('does not say that comments come in while the helpdesk takes none in', async () => {
    await show([facebook({ setup: setup() })], { receiver: false });

    expect(row(wrapper, FACEBOOK).text()).toContain('Not started yet');
    expect(row(wrapper, FACEBOOK).text()).not.toContain('On since');
  });

  it('says that the installation has no Facebook app, and offers no login nor another look', async () => {
    await show([facebook({ access: unread('unavailable') }), instagram({ access: unread('unavailable') })], { app: false });

    expect(allById(wrapper, 'comments-note').map(note => note.text())).toEqual([en.COMMENTS.NOTES.NO_APP]);
    expect(wrapper.findAll('[data-testid="comments-source"] button')).toHaveLength(0);
  });

  it('leads to connecting a Page when there is none', async () => {
    await show([]);

    expect(byId(wrapper, 'comments-empty').text()).toContain('No Facebook Page is connected');
    expect(byId(wrapper, 'comments-empty').find('a').attributes('data-route')).toBe('settings_inbox_new');
  });

  it.each([
    ['cannot be reached', () => new Error('offline'), en.COMMENTS.FAILED],
    ['does not offer comments to the account', () => refusal(404, { error: 'not_offered', message: 'x' }), en.COMMENTS.ERRORS.not_offered],
  ])('says so when the helpdesk %s, and can be loaded again', async (_, failure, words) => {
    helpdesk.axios.get.mockRejectedValueOnce(failure());
    helpdesk.axios.get.mockResolvedValue(comments([facebook()]));
    wrapper = await showPage();

    expect(byId(wrapper, 'comments-failed').attributes('role')).toBe('alert');
    expect(byId(wrapper, 'comments-failed').text()).toContain(words);
    await byId(wrapper, 'comments-failed').find('button').trigger('click');
    await flush();
    expect(byId(wrapper, 'comments-failed').exists()).toBe(false);
    expect(row(wrapper, FACEBOOK).exists()).toBe(true);
  });

  it('keeps the keyboard in place while it is loaded again, and after', async () => {
    const answered = later();
    helpdesk.axios.get.mockRejectedValueOnce(new Error('offline'));
    helpdesk.axios.get.mockReturnValueOnce(answered.promise);
    helpdesk.axios.get.mockResolvedValue(comments([facebook()]));
    wrapper = await showPage();
    const { element } = byId(wrapper, 'comments-failed').find('button');
    element.focus();
    element.click();
    element.click();
    await flush();

    expect(helpdesk.readings()).toEqual([false, false]);
    expect(document.activeElement).toBe(element);
    answered.reject(new Error('offline'));
    await flush();
    expect(document.activeElement).toBe(element);
    element.click();
    await flush();
    expect(byId(wrapper, 'comments-failed').exists()).toBe(false);
    expect(document.activeElement).toBe(byId(wrapper, 'comments-page').element);
  });

  it('asks Meta again on request, once, and gives the keyboard a place to go on from', async () => {
    await show([facebook({ access: unread('unavailable') })]);
    const answered = later();
    helpdesk.axios.get.mockReturnValue(answered.promise);
    await press('comments-check', { twice: true });

    expect(helpdesk.readings()).toEqual([false, true]);
    expect(byId(wrapper, 'comments-check').text()).toBe('Checking…');
    expect(byId(wrapper, 'comments-check').attributes('aria-disabled')).toBe('true');
    answered.resolve(comments([facebook()]));
    await flush();
    expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('off');
    expect(document.activeElement).toBe(row(wrapper, FACEBOOK).element);
  });

  it('says so when Meta still does not answer', async () => {
    await show([facebook({ access: unread('unavailable') })]);
    await press('comments-check');

    expect(byId(wrapper, 'comments-notice').attributes('role')).toBe('alert');
    expect(byId(wrapper, 'comments-notice').text()).toBe(en.COMMENTS.STILL_UNREAD);
    expect(document.activeElement).toBe(byId(wrapper, 'comments-check').element);
  });

  it('does not blame Meta when the helpdesk itself did not answer', async () => {
    await show([facebook({ access: unread('unavailable') })]);
    helpdesk.axios.get.mockRejectedValue(new Error('offline'));
    await press('comments-check');

    expect(byId(wrapper, 'comments-failed').text()).toContain(en.COMMENTS.FAILED);
    expect(byId(wrapper, 'comments-notice').exists()).toBe(false);
  });

  describe('when Meta did not start sending comments', () => {
    const failing = facebook({ setup: setup({ subscription: { status: 'failed', problem: 'unavailable' } }) });

    it('tries again, once', async () => {
      await show([failing, instagram()]);
      const answered = later();
      helpdesk.axios.post.mockReturnValue(answered.promise);
      await press('comments-retry', { twice: true });

      expect(helpdesk.writes()).toEqual([['comments/subscription', { source: FACEBOOK }]]);
      expect(byId(wrapper, 'comments-retry').text()).toBe('Trying…');
      answered.resolve({ data: { source: facebook({ setup: setup() }) } });
      await flush();
      expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('on');
      expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('off');
      expect(document.activeElement).toBe(row(wrapper, FACEBOOK).element);
    });

    it.each([
      ['Meta still does not', () => Promise.resolve({ data: { source: failing } }), en.COMMENTS.STILL_FAILED],
      ['the setup is gone', () => Promise.reject(refusal(422, { error: 'not_set_up' })), en.COMMENTS.ERRORS.not_set_up],
      ['the helpdesk cannot be reached', () => Promise.reject(new Error('offline')), en.COMMENTS.ERRORS.no_answer],
    ])('says so when %s', async (_, answered, words) => {
      await show([failing]);
      helpdesk.axios.post.mockImplementation(answered);
      await press('comments-retry');

      expect(byId(wrapper, 'comments-notice').text()).toBe(words);
      expect(byId(wrapper, 'comments-retry').attributes('aria-disabled')).toBe('false');
    });

    it('leaves the keyboard on the source when the setup, and the button with it, is gone', async () => {
      await show([failing]);
      helpdesk.axios.post.mockRejectedValue(refusal(422, { error: 'not_set_up' }));
      helpdesk.axios.get.mockResolvedValue(comments([facebook()]));
      await press('comments-retry');

      expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('off');
      expect(document.activeElement).toBe(row(wrapper, FACEBOOK).element);
    });

    it('tells whoever has left the page how it ended', async () => {
      const answered = later();
      await show([failing]);
      helpdesk.axios.post.mockReturnValue(answered.promise);
      await press('comments-retry');
      wrapper.unmount();
      answered.resolve({ data: { source: failing } });
      await flush();

      expect(toasts).toEqual([en.COMMENTS.STILL_FAILED]);
    });
  });

  describe('what happens when the AI has no answer', () => {
    const field = (id = FACEBOOK) => row(wrapper, id).find('[data-testid="comments-no-answer"]');
    const on = no_answer => facebook({ setup: setup({ no_answer }) });
    // As a person does it: the list changes, then says so.
    const pick = async value => {
      field().element.focus();
      field().element.value = value;
      field().element.dispatchEvent(new Event('change', { bubbles: true }));
      await flush();
    };

    it('is shown on each card that is set up, and on no other', async () => {
      await show([on('skip'), instagram(), facebook({ id: 'facebook:11', inbox_id: 4, name: 'Outlet', access: REFUSED, setup: setup() })]);

      expect(field().element.value).toBe('skip');
      expect(field().findAll('option').map(option => [option.element.value, option.text()])).toEqual([['staff', 'Give it to the team'], ['skip', 'Leave it without a reply']]);
      expect(nameOf(field())).toBe('When the AI has no answer Facebook Example Lamps');
      expect(field(INSTAGRAM).exists()).toBe(false);
      // Also while no comments come in: the setup is kept.
      expect(field('facebook:11').element.value).toBe('staff');
    });

    it.each([
      ['skip', 'staff', 'From now on, comments the AI has no answer to stay without a reply.'],
      ['staff', 'skip', 'From now on, your team gets the comments the AI has no answer to.'],
    ])('is changed to %s there, and nothing else is', async (to, from, words) => {
      const answered = later();
      await show([on(from), instagram({ setup: setup({ no_answer: from }) })]);
      helpdesk.axios.patch.mockReturnValue(answered.promise);
      await pick(to);

      expect(helpdesk.writes()).toEqual([['comments', { source: FACEBOOK, no_answer: to }]]);
      expect(field().element.value).toBe(to);
      expect(row(wrapper, FACEBOOK).find('[role="status"]').text()).toBe('Saving…');
      expect(toasts).toEqual([]);
      answered.resolve({ data: { source: on(to) } });
      await flush();
      expect(field().element.value).toBe(to);
      expect(field(INSTAGRAM).element.value).toBe(from);
      expect(row(wrapper, FACEBOOK).find('[role="status"]').text()).toBe('');
      expect(toasts).toEqual([words]);
      expect(helpdesk.readings()).toEqual([false]);
      // The keyboard never left it.
      expect(document.activeElement).toBe(field().element);
      expect(field().attributes('disabled')).toBeUndefined();
    });

    it('takes no second choice while the first is being saved', async () => {
      const answered = later();
      await show([on('staff')]);
      helpdesk.axios.patch.mockReturnValue(answered.promise);
      await pick('skip');
      expect(field().attributes('aria-disabled')).toBe('true');
      await pick('staff');

      expect(helpdesk.writes()).toHaveLength(1);
      expect(field().element.value).toBe('skip');
      answered.resolve({ data: { source: on('skip') } });
      await flush();
      expect(field().element.value).toBe('skip');
      expect(field().attributes('aria-disabled')).toBe('false');
    });

    it('stays as it was while something else is under way on the page', async () => {
      await show([on('staff'), instagram({ access: unread('unavailable') })]);
      helpdesk.axios.get.mockReturnValue(later().promise);
      await press('comments-check');
      await pick('skip');

      expect(helpdesk.writes()).toEqual([]);
      expect(field().element.value).toBe('staff');
    });

    it.each([
      ['the helpdesk cannot be reached', () => new Error('offline'), en.COMMENTS.ERRORS.no_answer],
      ['the person is no administrator any more', () => refusal(403, { error: 'forbidden' }), en.COMMENTS.ERRORS.forbidden],
      ['something unforeseen happens', () => refusal(500, {}), en.COMMENTS.ERRORS.other],
    ])('shows what holds and says why when %s', async (_, failure, words) => {
      await show([on('staff')]);
      helpdesk.axios.patch.mockRejectedValue(failure());
      await pick('skip');

      expect(byId(wrapper, 'comments-notice').text()).toBe(words);
      expect(toasts).toEqual([]);
      // The request may have come through all the same: the page is read again.
      expect(helpdesk.readings()).toEqual([false, false]);
      expect(field().element.value).toBe('staff');
      expect(document.activeElement).toBe(field().element);
    });

    it('shows the new choice when it was saved and only the answer was lost', async () => {
      await show([on('staff')]);
      helpdesk.axios.patch.mockRejectedValue(new Error('offline'));
      helpdesk.axios.get.mockResolvedValue(comments([on('skip')]));
      await pick('skip');

      expect(field().element.value).toBe('skip');
    });

    it('leaves the keyboard on the source when the setup is gone', async () => {
      await show([on('staff')]);
      helpdesk.axios.patch.mockRejectedValue(refusal(422, { error: 'not_set_up' }));
      helpdesk.axios.get.mockResolvedValue(comments([facebook()]));
      await pick('skip');

      expect(field().exists()).toBe(false);
      expect(byId(wrapper, 'comments-notice').text()).toBe(en.COMMENTS.ERRORS.not_set_up);
      expect(document.activeElement).toBe(row(wrapper, FACEBOOK).element);
    });

    it('is said in Ukrainian too', async () => {
      setLanguage('uk');
      await show([on('staff')]);
      helpdesk.axios.patch.mockResolvedValue({ data: { source: on('skip') } });

      expect(field().findAll('option').map(option => option.text())).toEqual(['Передати команді', 'Залишити без відповіді']);
      await pick('skip');
      expect(toasts).toEqual([uk.COMMENTS.NO_ANSWER.SAVED.skip]);
      expect(row(wrapper, FACEBOOK).html()).not.toContain('COMMENTS.');
    });
  });

  it('drops a list that was asked for before a change and arrives after it', async () => {
    const failing = facebook({ setup: setup({ subscription: { status: 'failed', problem: 'unavailable' } }) });
    const slow = later();
    const open = ref(true);
    helpdesk.axios.get.mockResolvedValueOnce(comments([failing]));
    helpdesk.axios.get.mockReturnValue(slow.promise);
    helpdesk.axios.post.mockResolvedValue({ data: { source: facebook({ setup: setup() }) } });
    // As Chatwoot's settings frame keeps the page while another one is open.
    wrapper = mount({ render: () => h(KeepAlive, null, { default: () => (open.value ? h(CommentsPage) : h('p')) }) }, { global: { stubs: { ...dialogStubs, BaseSettingsHeader: SettingsHeaderStub, RouterLink: RouterLinkStub, WootLoadingState: true } }, attachTo: document.body });
    await flush();
    open.value = false;
    await nextTick();
    open.value = true;
    await flush();
    // Back on the page, it is read again.
    expect(helpdesk.readings()).toEqual([false, false]);
    await press('comments-retry');
    slow.resolve(comments([failing]));
    await flush();

    expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('on');
  });

  it('is for administrators: its line and its address', () => {
    const entry = settingsPages.find(({ path }) => path === 'comments');
    const route = settingsRoutes.routes.find(({ path }) => path.endsWith('/settings/comments'));

    expect(entry.name).toBe('inclamo_meta_comments');
    expect(entry.label()).toBe('Comments');
    expect(route.children[0].name).toBe('inclamo_meta_comments');
    // Chatwoot's own guard sends everybody else back to their conversations.
    const opens = role => validateLoggedInRoutes({ ...route.children[0], params: { accountId: 1 } }, { accounts: [{ id: 1, role, status: 'active', permissions: [role] }] });
    expect(opens('administrator')).toBeNull();
    expect(opens('agent')).toBe('accounts/1/dashboard');
  });
});
