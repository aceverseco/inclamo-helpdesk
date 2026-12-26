// An administrator sets up the comments of one source, from the page's button
// to its card. The helpdesk is asked for nothing before the last press.
import { h, KeepAlive, nextTick, ref } from 'vue';
import { mount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import CommentsPage from '../comments/CommentsPage.vue';
import en from '../locale/en.json';
import { flush, RouterLinkStub, SettingsHeaderStub } from './helpers';
import { allById, byId, dialogStubs, FACEBOOK, INSTAGRAM, later, refusal, teachDialog } from './publicationHelpers';
import { buttonsOf, comments, facebook, instagram, OF_THE_AI, REFUSED, row, setup, showPage, startHelpdesk, textOf } from './commentHelpers';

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

const DRAFTS = { product_question: 'draft', link_request: 'draft' };

let helpdesk;
let wrapper;
let toasts;

const find = id => byId(wrapper, id);
const press = async (id, times = 1) => {
  const { element } = find(id);
  element.focus();
  for (let time = 0; time < times; time += 1) element.click();
  await flush();
};
const isOpen = () => wrapper.find('dialog').element.open;
const checked = id => find(id).element.checked;
const choose = async id => {
  await find(id).setValue(true);
  await flush();
};
// The review is in view long enough to be read.
const review = async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  find('comments-next').element.click();
  await vi.advanceTimersByTimeAsync(1_000);
  vi.useRealTimers();
  await flush();
};
const openFor = async (id = INSTAGRAM) => {
  const button = row(wrapper, id).find('[data-testid="comments-setup"]').element;
  button.focus();
  button.click();
  await flush();
  return button;
};
// Of the last step: what happens when the AI has no answer.
const noAnswer = () => find('comments-wizard').find('[data-no-answer]');
const modes = () => Object.fromEntries(find('comments-wizard').findAll('[data-category]').map(one => [one.attributes('data-category'), one.attributes('data-mode')]));

beforeEach(async () => {
  teachDialog();
  window.chatwootConfig = { fbAppId: 'fb-app', fbApiVersion: 'v22.0' };
  helpdesk = startHelpdesk();
  helpdesk.axios.get.mockResolvedValue(comments([facebook(), instagram()]));
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
  wrapper = await showPage();
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  vi.unstubAllGlobals();
  delete window.chatwootConfig;
});

describe('the comments wizard', () => {
  it('begins with a person checking every reply', async () => {
    await openFor();

    expect([checked('comments-mode-draft'), checked('comments-mode-automatic')]).toEqual([true, false]);
    expect(find('comments-category-product_question').exists()).toBe(false);
    await review();
    expect(modes()).toEqual({ ...DRAFTS, complaint: 'staff', criticism: 'staff', insult: 'staff', team_request: 'staff', spam: 'skip' });
    expect(textOf(find('comments-wizard'))).toContain('The settings of private messages stay as they are.');
    expect(helpdesk.writes()).toEqual([]);
  });

  it('begins so each time, also after an automatic choice that was cancelled', async () => {
    await openFor();
    await choose('comments-mode-automatic');
    await choose('comments-category-product_question');
    await review();
    expect(modes().product_question).toBe('automatic');
    await press('comments-cancel');

    // For another source and for the same one.
    await openFor(FACEBOOK);
    expect([checked('comments-mode-draft'), checked('comments-mode-automatic')]).toEqual([true, false]);
    await press('comments-cancel');
    await openFor();
    expect([checked('comments-mode-draft'), checked('comments-mode-automatic')]).toEqual([true, false]);
    await choose('comments-mode-automatic');
    expect([checked('comments-category-product_question'), checked('comments-category-link_request')]).toEqual([false, false]);
    expect(helpdesk.writes()).toEqual([]);
  });

  it('sends without a check only what was ticked for it, and forgets the ticks with that choice', async () => {
    await openFor();
    await choose('comments-mode-automatic');
    expect([checked('comments-category-product_question'), checked('comments-category-link_request')]).toEqual([false, false]);
    await press('comments-next');

    // Nothing ticked: it does not go on, and says why where it can be mended.
    expect(find('comments-wizard-error').attributes('role')).toBe('alert');
    expect(find('comments-wizard-error').text()).toBe(en.COMMENTS.WIZARD.CHOOSE);
    expect(find('comments-confirm').exists()).toBe(false);
    expect(document.activeElement).toBe(find('comments-category-product_question').element);

    await choose('comments-category-link_request');
    expect(find('comments-wizard-error').exists()).toBe(false);
    await choose('comments-mode-draft');
    await choose('comments-mode-automatic');
    expect(checked('comments-category-link_request')).toBe(false);
    await choose('comments-category-link_request');
    await review();
    expect(modes()).toMatchObject({ product_question: 'draft', link_request: 'automatic' });
  });

  it('begins each time with the team getting what the AI has no answer to', async () => {
    await openFor();
    expect(find('comments-wizard').findAll('input[name="comments-no-answer"]').map(one => [one.element.value, one.element.checked])).toEqual([['staff', true], ['skip', false]]);
    await review();
    expect(noAnswer().attributes('data-no-answer')).toBe('staff');
    expect(textOf(noAnswer())).toBe('When the AI has no answer Give it to the team');
    await press('comments-back');
    await choose('comments-no-answer-skip');
    await press('comments-cancel');

    await openFor(FACEBOOK);
    expect([checked('comments-no-answer-staff'), checked('comments-no-answer-skip')]).toEqual([true, false]);
    await press('comments-cancel');
    await openFor();
    expect([checked('comments-no-answer-staff'), checked('comments-no-answer-skip')]).toEqual([true, false]);
    expect(helpdesk.writes()).toEqual([]);
  });

  it('takes what happens then beside who sends the replies, whichever way they go, and shows it with the rest', async () => {
    helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup({ no_answer: 'skip' }) }) } });
    await openFor();
    await choose('comments-no-answer-skip');
    // It does not depend on the choice above it.
    await choose('comments-mode-automatic');
    await choose('comments-mode-draft');
    expect([checked('comments-mode-draft'), checked('comments-no-answer-skip')]).toEqual([true, true]);
    await review();
    expect(textOf(noAnswer())).toBe('When the AI has no answer Leave it without a reply');
    // What goes to the team in any case is still said.
    expect(modes()).toMatchObject({ complaint: 'staff', team_request: 'staff' });
    await press('comments-back');
    expect(checked('comments-no-answer-skip')).toBe(true);
    await review();
    await press('comments-confirm');

    expect(helpdesk.writes()).toEqual([['comments', { source: INSTAGRAM, modes: DRAFTS, no_answer: 'skip' }]]);
    expect(row(wrapper, INSTAGRAM).find('[data-testid="comments-no-answer"]').element.value).toBe('skip');
  });

  it('says that both ways need an AI agent, and before the start what holds automatic replies back', async () => {
    await openFor();
    expect(find('comments-wizard').text()).toContain(en.COMMENTS.WIZARD.NO_AI);
    await review();
    expect(find('comments-limited').exists()).toBe(false);
    await press('comments-back');
    await choose('comments-mode-automatic');
    await choose('comments-category-link_request');
    await review();
    expect(find('comments-limited').text()).toBe(en.COMMENTS.LIMITED);
  });

  it('goes back to the choice as it was made', async () => {
    await openFor();
    await choose('comments-mode-automatic');
    await choose('comments-category-link_request');
    await review();
    await press('comments-back');

    expect([checked('comments-mode-automatic'), checked('comments-category-product_question'), checked('comments-category-link_request')]).toEqual([true, false, true]);
  });

  it.each([
    ['at the first step', async () => {}, 'comments-cancel'],
    ['at the review', review, 'comments-cancel'],
    ['at the first step, with Escape', async () => {}, 'escape'],
    ['at the review, with Escape', review, 'escape'],
  ])('sends nothing when it is closed %s, and gives the keyboard back', async (_, reach, way) => {
    const button = await openFor();
    await reach();
    if (way === 'escape') {
      // The browser closes the dialog itself.
      wrapper.find('dialog').element.close();
      await flush();
    } else await press(way);

    expect(isOpen()).toBe(false);
    expect(find('comments-wizard').exists()).toBe(false);
    expect(helpdesk.writes()).toEqual([]);
    expect(helpdesk.readings()).toEqual([false]);
    expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('off');
    expect(document.activeElement).toBe(button);
  });

  it('sends the source and the choices, says that comments come in, and puts the keyboard on the card', async () => {
    helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup({ modes: { product_question: 'automatic' } }) }) } });
    await openFor();
    await choose('comments-mode-automatic');
    await choose('comments-category-product_question');
    await review();
    await press('comments-confirm');

    expect(helpdesk.writes()).toEqual([['comments', { source: INSTAGRAM, modes: { product_question: 'automatic', link_request: 'draft' }, no_answer: 'staff' }]]);
    expect(isOpen()).toBe(false);
    expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('on');
    expect(row(wrapper, INSTAGRAM).find('[data-category="product_question"]').attributes('data-mode')).toBe('automatic');
    expect(row(wrapper, FACEBOOK).attributes('data-state')).toBe('off');
    expect(toasts).toEqual([en.COMMENTS.STARTED]);
    expect(document.activeElement).toBe(row(wrapper, INSTAGRAM).element);
  });

  it('does not say that comments come in when Meta did not start sending them', async () => {
    helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup({ subscription: { status: 'failed', problem: 'permission' } }) }) } });
    await openFor();
    await review();
    await press('comments-confirm');

    expect(toasts).toEqual([]);
    expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('failed');
    expect(document.activeElement).toBe(row(wrapper, INSTAGRAM).element);
  });

  it('sends one request for a double press, and shows that it is under way', async () => {
    const answered = later();
    helpdesk.axios.post.mockReturnValue(answered.promise);
    await openFor();
    await review();
    await press('comments-confirm', 2);
    await press('comments-back');

    expect(helpdesk.writes()).toEqual([['comments', { source: INSTAGRAM, modes: DRAFTS, no_answer: 'staff' }]]);
    expect(find('comments-confirm').text()).toBe('Starting…');
    expect(find('comments-confirm').attributes('aria-disabled')).toBe('true');
    answered.resolve({ data: { source: instagram({ setup: setup() }) } });
    await flush();
    expect(isOpen()).toBe(false);
  });

  it('does not take the second press of a double click on Continue for a confirmation', async () => {
    await openFor();
    await press('comments-next');
    expect(find('comments-confirm').attributes('aria-disabled')).toBe('true');
    await press('comments-confirm', 2);

    expect(helpdesk.writes()).toEqual([]);
    expect(isOpen()).toBe(true);
  });

  it.each([
    ['someone else has set the source up', 409, { error: 'already_set_up', source: instagram({ setup: setup({ modes: { product_question: 'automatic' } }) }) }, 'on', en.COMMENTS.ERRORS.already_set_up],
    ['the right to receive comments was lost', 422, { error: 'permission_missing', source: instagram({ access: REFUSED }) }, 'permission', en.COMMENTS.ERRORS.permission_missing],
  ])('shows how it stands when %s', async (_, status, data, state, words) => {
    helpdesk.axios.post.mockRejectedValue(refusal(status, data));
    await openFor();
    await review();
    await press('comments-confirm');

    expect(isOpen()).toBe(false);
    const card = row(wrapper, INSTAGRAM);
    expect(card.attributes('data-state')).toBe(state);
    expect(card.find('[role="alert"]').text()).toBe(words);
    expect(toasts).toEqual([]);
    expect(document.activeElement).toBe(card.element);
  });

  it.each([
    ['the helpdesk takes no comments in', () => refusal(422, { error: 'receiver_not_ready' }), en.COMMENTS.ERRORS.receiver_not_ready],
    ['Meta does not answer', () => refusal(502, { error: 'meta_unavailable' }), en.COMMENTS.ERRORS.meta_unavailable],
    ['the helpdesk does not answer', () => new Error('offline'), en.COMMENTS.ERRORS.no_answer],
    ['something unforeseen happens', () => refusal(500, {}), en.COMMENTS.ERRORS.other],
  ])('stays open and says so when %s, and can be pressed again', async (_, failure, words) => {
    helpdesk.axios.post.mockRejectedValueOnce(failure());
    helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup() }) } });
    await openFor();
    await review();
    await press('comments-confirm');

    expect(find('comments-wizard-error').attributes('role')).toBe('alert');
    expect(find('comments-wizard-error').text()).toBe(words);
    expect(document.activeElement).toBe(find('comments-confirm').element);
    // The request may have come through all the same: the page is read again.
    expect(helpdesk.readings()).toEqual([false, false]);
    await press('comments-confirm');
    expect(helpdesk.writes()).toHaveLength(2);
    expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('on');
  });

  it.each([
    ['that comments come in', () => Promise.resolve({ data: { source: instagram({ setup: setup() }) } }), en.COMMENTS.STARTED],
    ['that Meta did not start', () => Promise.resolve({ data: { source: instagram({ setup: setup({ subscription: { status: 'failed', problem: 'permission' } }) }) } }), en.COMMENTS.TEXT.failed],
    ['that someone else was first', () => Promise.reject(refusal(409, { error: 'already_set_up', source: instagram({ setup: setup() }) })), en.COMMENTS.ERRORS.already_set_up],
    ['that Meta did not answer', () => Promise.reject(refusal(502, { error: 'meta_unavailable' })), en.COMMENTS.ERRORS.meta_unavailable],
  ])('tells whoever has left the page, once, %s', async (_, answer, words) => {
    const answered = later();
    helpdesk.axios.post.mockReturnValue(answered.promise);
    await openFor();
    await review();
    await press('comments-confirm');
    wrapper.unmount();
    answered.resolve(answer());
    await flush();

    expect(toasts).toEqual([words]);
  });

  it('tells whoever closed it too early how it ended', async () => {
    const answered = later();
    helpdesk.axios.post.mockReturnValue(answered.promise);
    await openFor();
    await review();
    await press('comments-confirm');
    await press('comments-cancel');
    answered.reject(new Error('offline'));
    await flush();

    expect(toasts).toEqual([en.COMMENTS.ERRORS.no_answer]);
    expect(helpdesk.readings()).toEqual([false, false]);
  });

  it('has names and an order that a keyboard and a screen reader can follow', async () => {
    await openFor();
    const dialog = wrapper.find('dialog');
    const heading = () => document.activeElement;

    expect(document.getElementById(dialog.attributes('aria-labelledby')).textContent.replace(/\s+/g, ' ')).toContain('Set up comments');
    expect(heading().textContent.trim()).toBe('Who sends the replies?');
    expect(document.getElementById(heading().getAttribute('aria-describedby')).textContent).toBe('Step 1 of 2');
    expect(document.getElementById(find('comments-wizard').find('fieldset').attributes('aria-labelledby'))).toBe(heading());
    expect(textOf({ element: find('comments-mode-draft').element.closest('label') })).toContain('A person checks first');
    const second = find('comments-no-answer-staff').element.closest('fieldset');
    expect(second.querySelector('legend').textContent).toBe(en.COMMENTS.NO_ANSWER.TITLE);
    expect(document.getElementById(second.getAttribute('aria-describedby')).textContent).toBe(en.COMMENTS.NO_ANSWER.ALWAYS);
    await choose('comments-mode-automatic');
    expect(find('comments-wizard').find('legend').text()).toBe(en.COMMENTS.WIZARD.WHICH);

    // Enter in the form goes on from the first step; the review is read from its heading.
    await choose('comments-category-product_question');
    await wrapper.find('dialog form').trigger('submit');
    await flush();
    expect(heading().textContent.trim()).toBe('Check your choice');
    expect(document.getElementById(heading().getAttribute('aria-describedby')).textContent).toBe('Step 2 of 2');
    expect(find('comments-confirm').attributes('type')).toBe('submit');
    expect(helpdesk.writes()).toEqual([]);
  });

  describe('where the AI is off for comments', () => {
    // The one step is in view long enough to be read.
    const openAndRead = async (id = INSTAGRAM) => {
      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
      row(wrapper, id).find('[data-testid="comments-setup"]').element.click();
      await vi.advanceTimersByTimeAsync(1_000);
      vi.useRealTimers();
      await flush();
    };
    const without = () => helpdesk.axios.get.mockResolvedValue(comments([facebook(), instagram({ name: 'example.lamps' })], { ai: false }));

    it('is one plain confirmation without a word about an AI', async () => {
      wrapper.unmount();
      without();
      wrapper = await showPage();
      await openFor();

      const words = textOf(find('comments-wizard'));
      [en.COMMENTS.TEAM.ANSWERS, en.COMMENTS.TEAM.BEGINS, en.COMMENTS.WIZARD.PRIVATE, 'example.lamps'].forEach(one => expect(words).toContain(one));
      expect(words).not.toMatch(OF_THE_AI);
      expect(words).not.toContain('Step');
      expect(find('comments-wizard').findAll('input, fieldset, [data-mode], [data-no-answer]')).toEqual([]);
      expect(buttonsOf(find('comments-wizard')).filter(Boolean)).toEqual(['Cancel', 'Start receiving comments']);
      expect(document.activeElement.textContent.trim()).toBe(en.COMMENTS.TEAM.ANSWERS);
      expect(document.activeElement.hasAttribute('aria-describedby')).toBe(false);
      // Not the second press of the double click that opened it.
      await press('comments-confirm', 2);
      expect(helpdesk.writes()).toEqual([]);
    });

    it('sends the careful choice, for the day the AI is switched on', async () => {
      wrapper.unmount();
      without();
      wrapper = await showPage();
      helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup() }) } });
      await openAndRead();
      await wrapper.find('dialog form').trigger('submit');
      await flush();

      expect(helpdesk.writes()).toEqual([['comments', { source: INSTAGRAM, modes: DRAFTS, no_answer: 'staff' }]]);
      expect(isOpen()).toBe(false);
      expect(row(wrapper, INSTAGRAM).attributes('data-state')).toBe('on');
      expect(textOf(row(wrapper, INSTAGRAM))).not.toMatch(OF_THE_AI);
      expect(toasts).toEqual([en.COMMENTS.STARTED]);
    });

    it('becomes that confirmation when the AI is switched off before the last press, and forgets what was chosen', async () => {
      await openFor();
      await choose('comments-mode-automatic');
      await choose('comments-category-product_question');
      await choose('comments-no-answer-skip');
      await review();
      helpdesk.axios.post.mockRejectedValueOnce(refusal(422, { error: 'ai_not_offered' }));
      helpdesk.axios.post.mockResolvedValue({ data: { source: instagram({ setup: setup() }) } });
      without();
      await press('comments-confirm');

      expect(find('comments-wizard-error').text()).toBe(en.COMMENTS.ERRORS.ai_not_offered);
      expect(find('comments-team').text()).toBe(en.COMMENTS.TEAM.BEGINS);
      expect(find('comments-back').exists()).toBe(false);
      await press('comments-confirm');
      expect(helpdesk.writes().at(-1)).toEqual(['comments', { source: INSTAGRAM, modes: DRAFTS, no_answer: 'staff' }]);
    });
  });

  it('is closed with the page that the settings frame keeps', async () => {
    wrapper.unmount();
    const open = ref(true);
    wrapper = mount({ render: () => h(KeepAlive, null, { default: () => (open.value ? h(CommentsPage) : h('p')) }) }, { global: { stubs: { ...dialogStubs, BaseSettingsHeader: SettingsHeaderStub, RouterLink: RouterLinkStub, WootLoadingState: true } }, attachTo: document.body });
    await flush();
    await openFor();
    const dialog = wrapper.find('dialog').element;
    expect(dialog.open).toBe(true);
    open.value = false;
    await nextTick();

    expect(dialog.open).toBe(false);
    expect(allById(wrapper, 'comments-wizard')).toHaveLength(0);
    expect(helpdesk.writes()).toEqual([]);
  });
});
