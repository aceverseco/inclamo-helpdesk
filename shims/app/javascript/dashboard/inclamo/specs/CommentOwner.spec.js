// Who answers the comments: the line in the header, taking them over and
// giving them back, and the list by what waits for the team. The clock is the
// test's: a button counts only once it has been in view long enough to be read.
import { ref } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { CHOSEN, FIXED } from '../comments/source';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { byId, choice, product, publication, teachDialog } from './publicationHelpers';
import { aiDraft, comment, counts, detail, heldBy, MARKER, page, refused, showPage as openPage, source, startHelpdesk, storeReply, summary, withAi } from './threadHelpers';

const { getters, account } = vi.hoisted(() => ({ getters: {}, account: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('vue-router', () => ({ onBeforeRouteLeave: () => {} }));

const VIEWER = 5;
const READ = 1_000;
const TEAM = { owner: { kind: 'team', id: null, name: null } };
const REASONS = ['ai_handoff', 'no_reply', 'unsafe_text', 'no_product_facts', 'not_supported', 'ai_disconnected', 'ai_refused', 'not_answered', 'outcome_unknown'];
// What overtook the AI's work on a question it could not be asked about again.
const OVERTAKEN = ['not_asked', 'new_question', 'questions_changed', 'binding_changed', 'product_changed', 'thread_merged', 'comment_deleted', 'comment_hidden', 'comments_off'];
const BOUND = { post: { ref: 'ref-p1', publication: publication('p1', { binding: choice({ revision: 1, product: product() }) }) } };

let helpdesk;
let wrapper;

const wait = (ms = 0) => vi.advanceTimersByTimeAsync(ms);
const thread = (overrides = {}) => detail(1, [comment(1)], withAi({ ...BOUND, ...overrides }));
const show = async (one, { read = true, list = page([one]) } = {}) => {
  helpdesk.list.mockResolvedValue(list);
  helpdesk.thread.mockResolvedValue({ data: one });
  const shown = openPage();
  await wait();
  wrapper = await shown;
  if (read) await wait(READ);
};
const find = id => byId(wrapper, id);
const owner = () => find('comment-owner');
const press = async id => {
  find(id).element.focus();
  find(id).element.click();
  await wait();
};
const answer = one => helpdesk.act.mockResolvedValueOnce({ data: { thread: one } });
// What the helpdesk has now, as the next reading of the thread finds it.
const becomes = async one => {
  helpdesk.thread.mockResolvedValue({ data: one });
  document.dispatchEvent(new Event('visibilitychange'));
  await wait();
};
const asked = () => helpdesk.act.mock.calls.map(([what, id]) => [what, id]);

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
  Object.assign(getters, { getCurrentRole: ref('agent'), getCurrentUserID: ref(VIEWER), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  teachDialog();
  helpdesk = startHelpdesk();
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  setLanguage('en');
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('the header', () => {
  it.each([
    ['the AI', {}, 'Handled by the AI agent', ['Take over']],
    ['the team', { ...TEAM, handoff_reason: 'complaint' }, 'Handled by your team', ['Take over', 'Return to the AI']],
    ['the person who looks', heldBy(VIEWER, 'Olena Example'), 'Handled by you', ['Return to the AI']],
    ['a colleague of the same name', heldBy(6, 'Olena Example'), 'Handled by Olena Example', ['Take over']],
  ])('says that %s has the comments, and what can be done about it', async (_, overrides, words, buttons) => {
    await show(thread(overrides));

    expect(owner().text()).toContain(words);
    expect(owner().findAll('button').map(button => button.text())).toEqual(buttons);
    expect(find('comment-urgent').exists()).toBe(false);
  });

  it('offers no return to an AI service that does not take comments now', async () => {
    await show(thread({ ...heldBy(VIEWER, 'Olena Example'), ai: { available: false, problem: 'not_supported' } }));

    expect(owner().text()).toBe('Handled by you');
    expect(owner().findAll('button')).toEqual([]);
  });

  it('says why the team has them, and that it is urgent', async () => {
    await show(thread({ ...TEAM, urgent: true, handoff_reason: 'complaint' }));

    expect(find('comment-urgent').text()).toBe('Urgent');
    expect(find('comment-handed-why').text()).toContain('complaint');
  });

  // What the AI took the comments for is a reason too.
  it.each([...CHOSEN, ...Object.keys(FIXED), ...REASONS, ...OVERTAKEN])('has words of its own for a reason of the helpdesk: %s', async reason => {
    expect(uk.COMMENT_THREADS.HANDED[reason]).toBeTruthy();
    await show(thread({ ...TEAM, handoff_reason: reason }));

    expect(find('comment-handed-why').text()).toBe(en.COMMENT_THREADS.HANDED[reason]);
  });

  it('has words for a reason it does not know', async () => {
    await show(thread({ ...TEAM, handoff_reason: 'of_a_newer_helpdesk' }));

    expect(find('comment-handed-why').text()).toBe('The AI agent has handed these comments over.');
  });

  it.each([
    [{ reason: 'skipped', category: 'spam' }, 'The AI took this for spam and left it without a reply.'],
    [{ reason: 'skipped', category: 'product_question' }, 'The AI took this for a question about a product and left it without a reply.'],
    [{ reason: 'skipped', category: 'link_request' }, 'The AI took this for a request for a link and left it without a reply.'],
    [{ reason: 'skipped', category: null }, 'The AI left this without a reply.'],
    [{ reason: 'no_answer', category: 'product_question' }, 'The AI has no answer to this. Your settings leave such comments without a reply.'],
    [{ reason: 'not_asked', category: null }, 'The AI was not asked about this, so it will not reply by itself.'],
  ])('says so when the AI has a question that it will not reply to: %o', async (left, words) => {
    await show(thread({ ai_left: left }));

    expect(owner().text()).toContain('Handled by the AI agent');
    expect(find('comment-left-why').text()).toBe(words);
  });

  it.each([
    ['nobody waits for an answer', { comments: [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(2)] }],
    ['somebody has the comments', heldBy(VIEWER, 'Olena Example')],
    ['there is a draft', { draft: aiDraft(1) }],
  ])('says nothing of the kind when %s', async (_, overrides) => {
    await show(thread({ ai_left: { reason: 'skipped', category: 'spam' }, ...overrides }));

    expect(find('comment-left-why').exists()).toBe(false);
  });

  it('says it no longer once a draft was asked for', async () => {
    await show(thread({ ai_left: { reason: 'skipped', category: 'spam' } }));
    answer(thread());
    await press('comment-prepare-draft');

    expect(find('comment-prepare').text()).toContain('It will appear here.');
    expect(find('comment-left-why').exists()).toBe(false);
  });

  it('says it in Ukrainian too', async () => {
    setLanguage('uk');
    await show(thread({ ...TEAM, urgent: true, handoff_reason: 'complaint' }));

    expect(owner().text()).toMatch(/Відповідає ваша команда.*Терміново.*Взяти на себе.*Повернути ШІ-агенту/s);
    expect(wrapper.html()).not.toContain('COMMENT_THREADS.');
    await becomes(thread({ ai_left: { reason: 'no_answer', category: 'link_request' } }));
    expect(find('comment-left-why').text()).toBe(uk.COMMENT_THREADS.LEFT.no_answer);
  });
});

describe('taking the comments over', () => {
  it('asks nothing when nothing is lost, and keeps the keyboard where it was', async () => {
    await show(thread());
    answer(thread(heldBy(VIEWER, 'Olena Example')));
    await press('comment-take');

    expect(asked()).toEqual([['take', 1]]);
    expect(owner().text()).toContain('Handled by you');
    expect(document.activeElement).toBe(find('comment-return').element);
  });

  it('is not undone by the second press of a double click', async () => {
    await show(thread());
    answer(thread(heldBy(VIEWER, 'Olena Example')));
    await press('comment-take');
    await press('comment-return');
    expect(asked()).toEqual([['take', 1]]);

    await wait(READ);
    answer(thread());
    await press('comment-return');
    expect(asked()).toEqual([['take', 1], ['return', 1]]);
    expect(owner().text()).toContain('Handled by the AI agent');
  });

  it.each([
    ['the draft', { state: 'draft' }, null, 'The AI’s draft will be discarded, and'],
    ['the draft with the person’s changes', { state: 'draft' }, 'It is 45 cm high.', 'The AI’s draft will be discarded together with your changes'],
    ['a reply that waits', { state: 'waiting', problem: 'limits_not_set' }, null, 'The AI’s reply will not be published'],
  ])('says before it that %s is lost', async (_, draft, changed, words) => {
    const one = thread({ draft: aiDraft(1, draft) });
    await show(one);
    if (changed) await find('comment-draft-text').setValue(changed);
    await press('comment-take');
    expect(find('comment-confirm').text()).toContain('Take over these comments?');
    expect(find('comment-confirm').text()).toContain(changed || 'It is 40 cm high.');
    expect(find('comment-confirm').text()).toContain(words);
    await press('comment-confirm-no');
    expect(asked()).toEqual([]);
    expect(find('comment-draft').exists()).toBe(true);

    answer(thread(heldBy(VIEWER, 'Olena Example')));
    await press('comment-take');
    await press('comment-confirm-yes');
    expect(asked()).toEqual([['take', 1]]);
    expect(find('comment-draft').exists()).toBe(false);
  });

  it('leaves a reply of the person’s own as it is', async () => {
    await show(thread());
    await find('comment-text').setValue('It is 40');
    answer(thread(heldBy(VIEWER, 'Olena Example')));
    await press('comment-take');

    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-text').element.value).toBe('It is 40');
  });

  it('says why when it did not happen', async () => {
    await show(thread());
    helpdesk.act.mockRejectedValueOnce(refused(404, 'not_found', 'This is not available to you.'));
    await press('comment-take');

    expect(find('comment-owner-problem').text()).toBe('This is not available to you.');
    expect(owner().text()).toContain('Handled by the AI agent');
  });

  it('by a colleague is seen by the next reading, and keeps what was changed in the draft', async () => {
    await show(thread({ draft: aiDraft(1) }));
    await find('comment-draft-text').setValue('It is 45 cm high.');
    helpdesk.thread.mockResolvedValue({ data: thread(heldBy(6, 'Ira Example')) });
    document.dispatchEvent(new Event('visibilitychange'));
    await wait();

    expect(owner().text()).toContain('Handled by Ira Example');
    expect(find('comment-draft-text').element.value).toBe('It is 45 cm high.');
    // Those words are no part of what taking the comments over would end.
    await wait(READ);
    answer(thread(heldBy(VIEWER, 'Olena Example')));
    await press('comment-take');
    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-draft-text').element.value).toBe('It is 45 cm high.');
  });
});

describe('returning the comments to the AI', () => {
  it('asks nothing, also from the team, and leaves the person’s words', async () => {
    await show(thread({ ...TEAM, handoff_reason: 'complaint' }));
    await find('comment-text').setValue('It is 40');
    answer(thread());
    await press('comment-return');

    expect(asked()).toEqual([['return', 1]]);
    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-text').element.value).toBe('It is 40');
  });
});

describe('a take-over that nobody has answered', () => {
  const NO_ANSWER = /it is not known whether this was done/;

  it('is no longer in doubt once the thread shows it', async () => {
    await show(thread());
    helpdesk.act.mockRejectedValueOnce(new Error('Network Error'));
    await press('comment-take');
    expect(find('comment-owner-problem').text()).toMatch(NO_ANSWER);

    await becomes(thread(heldBy(VIEWER, 'Olena Example')));
    expect(owner().text()).toContain('Handled by you');
    expect(find('comment-owner-problem').exists()).toBe(false);
  });

  it('is in doubt for as long as the owner is the same', async () => {
    await show(thread());
    helpdesk.act.mockRejectedValueOnce(new Error('Network Error'));
    await press('comment-take');
    await becomes(thread({ comments: [comment(1), comment(2)] }));

    expect(find('comment-owner-problem').text()).toMatch(NO_ANSWER);
  });
});

describe('a draft that has only just appeared', () => {
  it('is not published or rejected by a press that was meant for what stood there before', async () => {
    await show(thread({ draft: aiDraft(1) }), { read: false });
    await press('comment-draft-publish');
    await press('comment-draft-reject');
    expect(asked()).toEqual([]);

    await wait(READ);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
    answer(thread());
    await press('comment-draft-reject');
    // The offer of a new one now stands where the button was.
    expect(find('comment-prepare-draft').attributes('aria-disabled')).toBe('true');
    await press('comment-prepare-draft');
    expect(asked()).toEqual([['reject', 71]]);

    await wait(READ);
    expect(find('comment-prepare-draft').attributes('aria-disabled')).toBe('false');
  });

  it('counts anew when another one takes its place', async () => {
    await show(thread({ draft: aiDraft(1) }));
    helpdesk.thread.mockResolvedValue({ data: thread({ draft: aiDraft(1, { turn_id: 80, text: 'It is 42 cm high.' }) }) });
    document.dispatchEvent(new Event('visibilitychange'));
    await wait();
    await press('comment-draft-publish');

    expect(asked()).toEqual([]);
  });
});

// Each of these is a press that was on its way when the thread changed by itself.
describe('a button that has taken the place of Publish', () => {
  const ENDED = { comments: [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(2)] };

  it('does not discard the changed words, and asks before it does', async () => {
    await show(thread({ draft: aiDraft(1) }));
    await find('comment-draft-text').setValue('It is 45 cm high.');
    await becomes(thread(ENDED));
    await press('comment-draft-drop');
    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-draft-text').element.value).toBe('It is 45 cm high.');

    await wait(READ);
    await press('comment-draft-drop');
    expect(find('comment-confirm').text()).toMatch(/Discard your text\?.*It is 45 cm high\..*it will be lost/s);
    await press('comment-confirm-no');
    expect(find('comment-draft-text').element.value).toBe('It is 45 cm high.');
    await press('comment-draft-drop');
    await press('comment-confirm-yes');
    expect(find('comment-draft').exists()).toBe(false);
  });

  it('is no answer to the second press of a double click on Publish', async () => {
    await show(thread({ draft: aiDraft(1) }));
    await find('comment-draft-text').setValue('It is 45 cm high.');
    helpdesk.act.mockRejectedValueOnce(refused(409, 'binding_changed', 'The product was changed.'));
    helpdesk.thread.mockResolvedValue({ data: thread() });
    await press('comment-draft-publish');
    await wait(250);
    await press('comment-draft-drop');

    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-draft-text').element.value).toBe('It is 45 cm high.');
  });

  it('does not send a reply of the person’s own that is only half written', async () => {
    await show(thread({ draft: aiDraft(1) }));
    await press('comment-draft-write');
    await find('comment-text').setValue('I think it is mayb');
    await press('comment-draft-see');
    await wait(READ);
    await becomes(thread());
    await press('comment-send');
    expect(asked()).toEqual([]);
    expect(find('comment-send').attributes('aria-disabled')).toBe('true');

    await wait(READ);
    answer(thread(ENDED));
    await press('comment-send');
    expect(asked()).toEqual([['replies', 1]]);
  });

  it('sends what is typed into an empty field at once', async () => {
    await show(thread(), { read: false });
    await find('comment-text').setValue('It is 40 cm high.');
    answer(thread(ENDED));
    await press('comment-send');

    expect(asked()).toEqual([['replies', 1]]);
  });
});

describe('words of a draft that change by themselves', () => {
  it('are read before they are published, and said to be other ones', async () => {
    await show(thread({ draft: aiDraft(1) }));
    expect(find('comment-draft-notice').exists()).toBe(false);
    await becomes(thread({ draft: aiDraft(1, { text: 'A colleague wrote this instead.', problem: 'meta_refused' }) }));
    expect(find('comment-draft-text').element.value).toBe('A colleague wrote this instead.');
    expect(find('comment-draft-notice').text()).toMatch(/The words of this draft have changed.*Facebook did not accept it/s);
    await press('comment-draft-publish');
    expect(asked()).toEqual([]);

    await wait(READ);
    answer(thread({ comments: [comment(1), storeReply(2, { text: `A colleague wrote this instead. ${MARKER}`, by_ai: true })] }));
    await press('comment-draft-publish');
    expect(asked()).toEqual([['approve', 71]]);
  });

  it('are the person’s own once they write', async () => {
    await show(thread({ draft: aiDraft(1) }));
    await becomes(thread({ draft: aiDraft(1, { text: 'A colleague wrote this instead.' }) }));
    await find('comment-draft-text').setValue('It is 45 cm high.');

    expect(find('comment-draft-notice').exists()).toBe(false);
  });
});

describe('looking for a draft that was asked for', () => {
  // The helpdesk takes `ms` to show the thread.
  const slowly = (one, ms) =>
    helpdesk.thread.mockImplementation(async () => {
      await new Promise(resolve => {
        setTimeout(resolve, ms);
      });
      return { data: one };
    });
  const askForDraft = async () => {
    await show(thread());
    answer(thread());
    await press('comment-prepare-draft');
    helpdesk.thread.mockClear();
  };
  const asHidden = yes => vi.spyOn(document, 'hidden', 'get').mockReturnValue(yes);
  afterEach(() => vi.restoreAllMocks());

  it('waits for an answer that takes longer than the time between two looks', async () => {
    await askForDraft();
    slowly(thread({ draft: aiDraft(1) }), 3_500);
    await wait(6_600);

    expect(find('comment-draft-text').element.value).toBe('It is 40 cm high.');
    expect(helpdesk.thread).toHaveBeenCalledTimes(1);
  });

  it('asks nothing while nobody sees the page', async () => {
    await askForDraft();
    asHidden(true);
    await wait(30_000);
    expect(helpdesk.thread).not.toHaveBeenCalled();

    asHidden(false);
    await wait(3_000);
    expect(helpdesk.thread).toHaveBeenCalledTimes(1);
  });

  it('ends with the thread', async () => {
    await askForDraft();
    helpdesk.thread.mockRejectedValue(refused(404, 'not_found'));
    await wait(3_000);
    expect(find('comment-gone').exists()).toBe(true);
    helpdesk.thread.mockClear();
    await wait(30_000);

    expect(helpdesk.thread).not.toHaveBeenCalled();
    expect(find('comment-prepare').exists()).toBe(false);
  });
});

describe('the list', () => {
  const ofAi = overrides => summary(1, withAi(overrides));
  const listed = (threads, numbers = {}) => page(threads, { counts: counts({ all: threads.length, ...numbers }) });

  it('has filters for drafts and for what the team was handed, with their numbers', async () => {
    const one = ofAi();
    await show(thread(), { list: listed([one], { drafts: 3, handed: 2 }) });
    expect(find('comment-filter-drafts').text()).toBe('Drafts 3');
    expect(find('comment-filter-handed').text()).toBe('Handed to team 2');
    await press('comment-filter-drafts');

    expect(helpdesk.list.mock.calls.at(-1)).toEqual([{ filter: 'drafts' }]);
    expect(find('comment-count').text()).toBe('3');
    expect(find('comment-filter-drafts').attributes('aria-pressed')).toBe('true');
  });

  it('keeps them when one of them is empty', async () => {
    await show(thread(), { list: listed([ofAi()], {}) });
    helpdesk.list.mockResolvedValue(listed([]));
    await press('comment-filter-handed');

    expect(find('comment-filter-handed').attributes('aria-pressed')).toBe('true');
    expect(find('comment-threads-empty').text()).toContain('No comments match these filters.');
  });

  it('shows all again when the AI service is disconnected under one of them', async () => {
    await show(thread(), { list: listed([ofAi()]) });
    await press('comment-filter-handed');
    helpdesk.list.mockResolvedValue(listed([ofAi({ ai: { available: false, problem: 'not_connected' } })]));
    document.dispatchEvent(new Event('visibilitychange'));
    await wait();

    expect(find('comment-filter-handed').exists()).toBe(false);
    expect(find('comment-filter-all').attributes('aria-pressed')).toBe('true');
    expect(helpdesk.list.mock.calls.at(-1)).toEqual([{ filter: 'all' }]);
  });

  it.each([
    ['a draft', { draft: aiDraft(1) }, 'AI draft'],
    ['a reply that waits', { draft: aiDraft(1, { state: 'waiting' }) }, 'Reply waits'],
    ['comments handed to the team', TEAM, 'With your team'],
    ['urgent ones', { ...TEAM, urgent: true }, 'Urgent'],
    ['a question the AI is at', {}, 'Needs reply'],
    ['what is answered, whatever it was before', { ...TEAM, status: 'answered' }, 'Answered'],
  ])('names what is most to be known of %s', async (_, overrides, words) => {
    await show(thread(), { list: listed([ofAi(overrides)]) });

    expect(find('comment-status').text()).toBe(words);
  });

  it('does not take what another account has for its own', async () => {
    await show(thread(), { list: listed([ofAi()]) });
    expect(find('comment-filter-drafts').exists()).toBe(true);
    helpdesk.list.mockResolvedValue(page([], { sources: [source()] }));
    account.id.value = 2;
    await wait();

    expect(find('comment-filter-drafts').exists()).toBe(false);
  });
});

describe('a reply of the store', () => {
  it.each([
    ['the AI by itself', { by_ai: true, sent_by: null }, 'Public · AI agent'],
    ['a person with the AI’s draft', { by_ai: true }, 'Public · Olena Example, AI draft'],
    ['a person', { by_ai: false }, 'Public · Olena Example'],
  ])('says that it was written by %s', async (_, by, words) => {
    await show(detail(1, [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(2, by)], withAi()));

    expect(wrapper.find('[data-comment="2"]').text()).toContain(words);
    expect(wrapper.find('[data-comment="2"]').text().includes('AI')).toBe(by.by_ai);
  });
});
