// The AI's draft of a public reply: what its card says, how it is published,
// changed or rejected, and that neither it nor a reply of the person's own is
// ever lost to the other.
import { ref } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { setLanguage } from '../i18n';
import uk from '../locale/uk.json';
import { noteWithoutStore } from '../withoutStore';
import { flush } from './helpers';
import { byId, choice, later, product, publication, refusal, teachDialog } from './publicationHelpers';
import {
  aiDraft,
  becomes as readAgain,
  comment,
  detail,
  heldBy,
  item,
  MARKER,
  onNetwork,
  page,
  press,
  pressIn,
  refreshed,
  refused,
  showPage,
  source,
  startHelpdesk,
  storeReply,
  withAi,
  write,
  written,
} from './threadHelpers';

const { getters, account, route } = vi.hoisted(() => ({ getters: {}, account: {}, route: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('vue-router', () => ({
  onBeforeRouteLeave: guard => {
    route.leave = guard;
  },
}));
// How long a button is in view before it counts is looked at in CommentOwner.spec.js.
vi.mock('../comments/threads/useReadingTime', async () => {
  const { ref: made } = await import('vue');
  return { useReadingTime: () => made(false) };
});

const BOUND = { post: { ref: 'ref-p1', publication: publication('p1', { binding: choice({ revision: 1, product: product() }) }) } };
const ANSWERED = '2026-12-23T10:00:00Z';
const drafted = (comments, draft = {}, overrides = {}) => detail(1, comments, withAi({ ...BOUND, draft: aiDraft(comments.at(-1).id, draft), ...overrides }));
const undrafted = (comments, overrides = {}) => detail(1, comments, withAi({ ...BOUND, ...overrides }));
const published = (text, id = 9) => undrafted([comment(1, { answered_at: ANSWERED }), storeReply(id, { text: `${text} ${MARKER}`, parent_id: 1, by_ai: true })], { status: 'answered' });

let helpdesk;
let wrapper;
let toasts;

const show = async (thread, others = []) => {
  helpdesk.list.mockResolvedValue(page([thread, ...others]));
  helpdesk.thread.mockImplementation(async id => ({ data: [thread, ...others].find(one => one.id === id) }));
  wrapper = await showPage();
};
const becomes = thread => readAgain(helpdesk, thread);
const find = id => byId(wrapper, id);
const card = () => find('comment-draft');
const words = () => find('comment-draft-text').element.value;
const change = text => find('comment-draft-text').setValue(text);
const pressOn = id => press(find(id));
const threadCard = id => wrapper.find(`[data-testid="comment-thread"][data-thread="${id}"]`);
const acts = what => helpdesk.act.mock.calls.filter(([one]) => one === what).map(([, id, body]) => ({ id, ...body }));

beforeEach(() => {
  Object.assign(getters, { getCurrentRole: ref('agent'), getCurrentUserID: ref(5), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  teachDialog();
  helpdesk = startHelpdesk();
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  setLanguage('en');
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('the card of a draft', () => {
  it('says whom it answers, from which account, that everyone sees it, and what is always added', async () => {
    await show(drafted([comment(1, { text: 'How high is it?' })]));

    expect(card().attributes()).toMatchObject({ 'data-state': 'draft', 'data-target': '1' });
    expect(card().find('h3').text()).toBe('AI draft for Maya Example');
    expect(byId(card(), 'comment-audience').text()).toBe('Public · from Example Lamps · everyone will see this under the comment “How high is it?”');
    expect(words()).toBe('It is 40 cm high.');
    expect(find('comment-draft-marker').text()).toBe(MARKER);
    expect(words()).not.toContain(MARKER);
    expect(card().findAll('button').map(button => button.text())).toEqual(['Write my own', 'Reject', 'Publish']);
    // One field at a time.
    expect(find('comment-composer').exists()).toBe(false);
  });

  it('names what it is and what belongs to its field for a screen reader', async () => {
    await show(drafted([comment(1)]));
    const field = find('comment-draft-text');
    const said = id => document.getElementById(id).textContent;

    expect(said(card().attributes('aria-labelledby'))).toContain('AI draft for Maya Example');
    expect(field.attributes('aria-label')).toBe('Draft of the public reply');
    expect(field.attributes('aria-describedby').split(' ').map(said).join(' ')).toMatch(/everyone will see this.*Always added at the end: \(AI assistant\)/s);
  });

  it('says where the network puts it, and marks the comment it is for', async () => {
    const nested = comment(3, { parent_id: 1, reply_place: { under_id: 1, prefix: '@maya ', hidden: false } });
    await show(drafted([comment(1, { text: 'How much is it?' }), nested], {}, onNetwork('instagram', 'p1')));

    expect(find('comment-place').text()).toBe('Instagram will place it under “How much is it?”. It will begin with @maya.');
    expect(item(wrapper, 3).html()).toContain('border-n-blue-8');
    expect(byId(item(wrapper, 3), 'comment-reply').attributes('aria-pressed')).toBe('false');
  });

  it('has no name where Meta gave none', async () => {
    await show(drafted([comment(1)], {}, { author: { name: null } }));

    expect(card().find('h3').text()).toBe('AI draft');
  });

  it('is there in Ukrainian too', async () => {
    setLanguage('uk');
    await show(drafted([comment(1)], { marker: '(ШІ-асистент)' }));

    expect(card().text()).toContain('Чернетка ШІ-агента · Maya Example');
    expect(card().findAll('button').map(button => button.text())).toEqual(['Написати свою відповідь', 'Відхилити', 'Опублікувати']);
    expect(wrapper.html()).not.toContain('COMMENT_THREADS.');
  });

  it.each([
    ['rate_limited', 'This draft was not published: Facebook was limiting the helpdesk. Try again in a few minutes.'],
    ['answered_meanwhile', 'This draft was not published: the store had written to this person meanwhile. Read that before you publish it.'],
    ['something_new', 'The last attempt to publish this draft did not work.'],
  ])('says why it is not published yet although it was to be: %s', async (problem, said) => {
    await show(drafted([comment(1)], { problem }));

    expect(find('comment-draft-notice').text()).toBe(said);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
  });
});

describe('publishing a draft', () => {
  it('sends the words as the person left them, once however often the button is pressed', async () => {
    await show(drafted([comment(1)]));
    const answer = later();
    helpdesk.act.mockReturnValueOnce(answer.promise);
    await change(' It is 45 cm high. ');
    find('comment-draft-publish').element.click();
    find('comment-draft-publish').element.click();
    await flush();
    expect(acts('approve')).toEqual([{ id: 71, operation_id: expect.any(String), text: 'It is 45 cm high.' }]);
    expect(find('comment-draft-publish').text()).toBe('Publishing…');
    expect(find('comment-draft-text').attributes('readonly')).toBeDefined();

    answer.resolve({ data: { thread: published('It is 45 cm high.') } });
    await flush();
    expect(card().exists()).toBe(false);
    expect(item(wrapper, 9).text()).toContain('It is 45 cm high. (AI assistant)');
    expect(item(wrapper, 9).text()).toContain('Public · Olena Example, AI draft');
    expect(written(wrapper)).toBe('');
  });

  it('leads the keyboard to the reply that has come out', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('It is 40 cm high.') } });
    await pressOn('comment-draft-publish');

    expect(document.activeElement).toBe(item(wrapper, 9).element);
  });

  it('is not possible without a word', async () => {
    await show(drafted([comment(1)]));
    await change('   ');
    await pressOn('comment-draft-publish');

    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('true');
    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it.each([
    ['refused by the helpdesk', () => refused(422, 'text_contact_details', 'It holds a phone number.'), 'It holds a phone number.'],
    ['without an answer', () => new Error('Network Error'), 'it will not be done twice'],
  ])('keeps the words when it was %s, says why, and is the same attempt afterwards', async (_, failure, said) => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(failure());
    await change('Call us: +380 44 123 45 67');
    await pressOn('comment-draft-publish');
    expect(find('comment-draft-problem').text()).toContain(said);
    expect(words()).toBe('Call us: +380 44 123 45 67');

    helpdesk.act.mockRejectedValueOnce(failure());
    await pressOn('comment-draft-publish');
    const [first, second] = acts('approve');
    expect(second).toEqual(first);
    await change('Write to us');
    expect(find('comment-draft-problem').exists()).toBe(false);
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('Write to us') } });
    await pressOn('comment-draft-publish');
    expect(acts('approve')[2].operation_id).not.toBe(first.operation_id);
  });

  it('that a colleague was first to do shows what they published, and says nothing of it when nothing is lost', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('It is 50 cm high.') } });
    await pressOn('comment-draft-publish');

    expect(item(wrapper, 9).text()).toContain('It is 50 cm high.');
    expect(card().exists()).toBe(false);
  });

  it('that a colleague was first to do with other words keeps those the person had changed', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('It is 50 cm high.') } });
    await change('It is 45 cm high.');
    await pressOn('comment-draft-publish');

    expect(item(wrapper, 9).text()).toContain('It is 50 cm high.');
    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-notice').text()).toContain('This draft can no longer be published');
    expect(find('comment-draft-publish').exists()).toBe(false);
  });

  it('whose end nobody knows leaves the draft, says so once, and holds a second reply back', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been done already.'));
    const unknown = comment(1, { pending: { action_id: 9, kind: 'reply', state: 'unknown', text: `It is 40 cm high. ${MARKER}` } });
    helpdesk.thread.mockResolvedValue({ data: undrafted([unknown]) });
    await pressOn('comment-draft-publish');

    expect(card().exists()).toBe(false);
    expect(find('comment-doubt').text()).toContain('It may have been done already.');
    expect(wrapper.findAll('[role="alert"]')).toHaveLength(1);
    await write(wrapper, 'It is 40 cm high.');
    expect(find('comment-send').attributes('aria-disabled')).toBe('true');
    expect(document.activeElement).toBe(item(wrapper, 1).element);
  });

  it('is waited for before the thread is left, and asked about only if it was refused', async () => {
    const others = [undrafted([comment(3)])].map(one => ({ ...one, id: 3 }));
    await show(drafted([comment(1)]), others);
    const answer = later();
    helpdesk.act.mockReturnValueOnce(answer.promise);
    await change('It is 45 cm high.');
    await pressOn('comment-draft-publish');
    await press(threadCard(3));
    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-detail').attributes('data-thread')).toBe('1');

    answer.reject(refused(422, 'meta_refused', 'Meta did not accept this.'));
    await flush();
    await flush();
    expect(find('comment-confirm').text()).toContain('Your changes to the AI’s draft have not been published.');
    await pressOn('comment-confirm-no');
    expect(words()).toBe('It is 45 cm high.');
    expect(document.activeElement).toBe(find('comment-draft-text').element);
  });

  it.each([
    ['its comment was hidden', { state: 'hidden' }, 'This comment can no longer be answered.'],
    ['the comment it would stand under is hidden', { reply_place: { under_id: 77, prefix: null, hidden: true } }, 'Instagram takes no reply under a hidden comment'],
  ])('is not possible while %s', async (_, state, said) => {
    await show(drafted([comment(1, state)], {}, onNetwork('instagram', 'p1')));

    expect(find('comment-draft-notice').text()).toContain(said);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('true');
  });
});

describe('a published draft whose end nobody has told', () => {
  const NO_ANSWER = () => new Error('Network Error');
  const UNKNOWN = () => refused(409, 'outcome_unknown', 'It may have been done already.');
  const others = () => [{ ...undrafted([comment(3)]), id: 3 }];
  const atMeta = (text, state = 'unknown') => comment(1, { pending: { action_id: 9, kind: 'reply', state, text } });
  const refresh = async (at = '2026-12-23T11:00:00Z') => {
    helpdesk.refresh.mockResolvedValue(refreshed(at));
    await pressOn('comment-doubt-refresh');
    await flush();
  };
  // Presses Publish in vain; afterwards the thread is `then`.
  const lose = async (failure, then, text) => {
    await show(drafted([comment(1)]), others());
    if (text) await change(text);
    helpdesk.act.mockRejectedValueOnce(failure());
    helpdesk.thread.mockResolvedValue({ data: then });
    await pressOn('comment-draft-publish');
  };

  it.each([
    ['no answer', NO_ANSWER, 'sending'],
    ['an unknown outcome', UNKNOWN, 'unknown'],
  ])('is not called unpublished after %s, neither on the card nor on leaving', async (_, failure, state) => {
    await lose(failure, undrafted([atMeta(`It is 45 cm high. ${MARKER}`, state)]), 'It is 45 cm high.');

    expect(words()).toBe('It is 45 cm high.');
    expect(card().text()).toContain('It is not known yet whether this reply was published.');
    expect(card().text()).not.toContain('can no longer be published');
    expect(wrapper.findAll('[role="alert"]')).toHaveLength(1);
    await press(threadCard(3));
    expect(find('comment-confirm').text()).toMatch(/Discard this text\?.*This reply may already be published\./s);
    await pressOn('comment-confirm-no');
    await pressOn('comment-draft-drop');
    expect(find('comment-confirm').text()).toContain('This reply may already be published.');
  });

  it.each([
    ['no answer', NO_ANSWER, 'It is 45 cm high.'],
    ['no answer, as the AI wrote it', NO_ANSWER, ''],
    ['an unknown outcome', UNKNOWN, 'It is 45 cm high.'],
    ['an unknown outcome, as the AI wrote it', UNKNOWN, ''],
  ])('goes, with everything said about it, once it is seen under the post after %s', async (_, failure, text) => {
    await lose(failure, undrafted([atMeta('…')]), text);
    await becomes(published(text || 'It is 40 cm high.'));

    expect(card().exists()).toBe(false);
    expect(wrapper.findAll('[role="alert"]')).toHaveLength(0);
    expect(find('comment-ai-said').text()).toBe('The reply is published.');
    // Nothing is left that leaving would lose.
    await press(threadCard(3));
    expect(find('comment-confirm').exists()).toBe(false);
    expect(helpdesk.thread).toHaveBeenLastCalledWith(3);
  });

  it('is known by the words alone while the helpdesk has not yet put it down to anybody', async () => {
    await lose(NO_ANSWER, undrafted([comment(1)]), 'It is 45 cm high.');
    await becomes(undrafted([comment(1, { answered_at: ANSWERED }), storeReply(9, { text: `It is 45 cm high. ${MARKER}`, by_ai: false, sent_by: null })]));

    expect(card().exists()).toBe(false);
  });

  it('is known by who sent it when the network shows it in other words', async () => {
    await lose(UNKNOWN, undrafted([atMeta(`It is 45 cm high :) ${MARKER}`)]), 'It is 45 cm high :)');
    await becomes(published('It is 45 cm high 🙂'));

    expect(card().exists()).toBe(false);
  });

  it('is in doubt, not gone, when the helpdesk begins with it only after the answer was lost', async () => {
    await lose(NO_ANSWER, drafted([comment(1)]));
    expect(find('comment-draft-problem').text()).toContain('it will not be done twice');
    await becomes(undrafted([atMeta(`It is 40 cm high. ${MARKER}`, 'sending')]));

    expect(find('comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    expect(find('comment-ai-said').text()).toBe('');
  });

  it('is looked for on a press of Refresh, and the keyboard goes on from the reply', async () => {
    await lose(UNKNOWN, undrafted([atMeta(`It is 45 cm high. ${MARKER}`)]), 'It is 45 cm high.');
    helpdesk.thread.mockResolvedValue({ data: published('It is 45 cm high.') });
    await refresh();

    expect(helpdesk.refresh).toHaveBeenLastCalledWith(source().id);
    expect(card().exists()).toBe(false);
    expect(document.activeElement).toBe(item(wrapper, 9).element);
  });

  it('is still not known when the refresh does not show it', async () => {
    await lose(UNKNOWN, undrafted([atMeta(`It is 45 cm high. ${MARKER}`)]), 'It is 45 cm high.');
    await refresh();
    expect(card().text()).toContain('It is still not known whether this reply was published. Look at the post itself');

    helpdesk.refresh.mockRejectedValueOnce(NO_ANSWER());
    await pressOn('comment-doubt-refresh');
    expect(card().text()).toContain('The comments could not be read now');
    expect(words()).toBe('It is 45 cm high.');
  });

  it('holds a reply of the person’s own back when the draft has gone without an answer', async () => {
    await lose(NO_ANSWER, undrafted([comment(1)]));

    expect(card().exists()).toBe(false);
    expect(find('comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    expect(find('comment-doubt').text()).not.toContain('try again');
    await write(wrapper, 'Forty.');
    expect(find('comment-send').attributes('aria-disabled')).toBe('true');
  });

  it('is a draft again, with nothing in doubt, when it did not go out', async () => {
    await lose(NO_ANSWER, undrafted([atMeta(`It is 45 cm high. ${MARKER}`, 'sending')]), 'It is 45 cm high.');
    await becomes(drafted([comment(1)], { text: 'It is 45 cm high.', problem: 'meta_refused' }));

    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-doubt').exists()).toBe(false);
    expect(find('comment-draft-problem').exists()).toBe(false);
    expect(find('comment-draft-notice').text()).toContain('Facebook did not accept it');
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
  });

  it('is out of doubt when the AI has been let write another one', async () => {
    await lose(NO_ANSWER, undrafted([comment(1)]), 'It is 45 cm high.');
    expect(card().text()).toContain('It is not known yet');
    await becomes(drafted([comment(1), comment(2)], { text: 'Both are in stock.' }));

    expect(find('comment-doubt').exists()).toBe(false);
    expect(find('comment-draft-notice').text()).toContain('The AI has written another draft since');
  });

  it('is in nobody’s way once the person has answered in their own words', async () => {
    await lose(NO_ANSWER, undrafted([comment(1)]));
    await refresh();
    await write(wrapper, 'Forty.');
    expect(find('comment-send').text()).toBe('Send once more');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1), storeReply(2, { text: 'Forty.' })]) } });
    await pressOn('comment-send');
    await write(wrapper, 'And 20 wide.');

    expect(acts('replies')).toEqual([expect.objectContaining({ text: 'Forty.', again: true })]);
    expect(find('comment-doubt').exists()).toBe(false);
    expect(find('comment-send').attributes('aria-disabled')).toBe('false');
  });

  it('keeps the words as unpublished when a colleague’s went out instead', async () => {
    await lose(NO_ANSWER, undrafted([atMeta('…', 'sending')]), 'It is 45 cm high.');
    await becomes(undrafted([comment(1, { answered_at: ANSWERED }), storeReply(9, { text: `It is 50 cm high. ${MARKER}`, by_ai: true, sent_by: { id: 6, name: 'Ira Example' } })]));

    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-doubt').exists()).toBe(false);
    expect(find('comment-draft-notice').text()).toContain('This draft can no longer be published');
  });

  // The helpdesk takes a mark away that was typed there, whatever its language.
  it.each([` ${MARKER}`, ' (ШІ-асистент)', ` (ШІ-асистент) ${MARKER}`])('is known although “%s” was typed at its end', async typed => {
    await show(drafted([comment(1)]));
    await change(`It is 45 cm high.${typed}`);
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('It is 45 cm high.') } });
    await pressOn('comment-draft-publish');

    expect(card().exists()).toBe(false);
  });

  it('is known behind the name the network puts before it', async () => {
    const nested = comment(1, { parent_id: null, reply_place: { under_id: 77, prefix: '@maya ', hidden: false } });
    await show(drafted([nested], {}, onNetwork('instagram', 'p1')));
    await change('It is 45 cm high.');
    const out = storeReply(9, { text: `@maya It is 45 cm high. ${MARKER}`, by_ai: true });
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([{ ...nested, answered_at: ANSWERED }, out], onNetwork('instagram', 'p1')) } });
    await pressOn('comment-draft-publish');

    expect(card().exists()).toBe(false);
  });

  it('is not taken for a colleague’s longer one that holds the same words', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45');
    const theirs = storeReply(9, { text: `It is 45 inches high. ${MARKER}`, by_ai: true, sent_by: { id: 6, name: 'Ira Example' } });
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1, { answered_at: ANSWERED }), theirs]) } });
    await pressOn('comment-draft-publish');

    expect(words()).toBe('It is 45');
  });

  it('is not taken for the person’s own shorter one from another window', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high and 20 cm wide.');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: published('It is 45 cm high') } });
    await pressOn('comment-draft-publish');

    expect(words()).toBe('It is 45 cm high and 20 cm wide.');
  });
});

describe('a draft while it is not known whether an earlier reply is out', () => {
  const doubtful = comment(1, { pending: { action_id: 4, kind: 'reply', state: 'unknown', text: 'Forty.' } });

  it('says so, is held back, and can be published once that is known', async () => {
    await show(drafted([doubtful], { problem: 'outcome_unknown' }));
    expect(find('comment-doubt').text()).toContain('An earlier reply to this shopper may have been published.');
    expect(find('comment-draft-notice').exists()).toBe(false);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('true');
    await pressOn('comment-draft-publish');
    expect(helpdesk.act).not.toHaveBeenCalled();

    helpdesk.refresh.mockResolvedValue(refreshed('2026-12-23T11:00:00Z'));
    await pressOn('comment-doubt-refresh');
    await flush();
    expect(find('comment-doubt').text()).toMatch(/this draft cannot be published.*write your own/s);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('true');

    helpdesk.thread.mockResolvedValue({ data: drafted([comment(1)], { problem: 'outcome_unknown' }) });
    await pressOn('comment-doubt-refresh');
    await flush();
    expect(find('comment-doubt').exists()).toBe(false);
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
    // The button that had the focus is gone.
    expect(document.activeElement).toBe(card().find('h3').element);
  });

  it('is held back over a reply to another comment once the helpdesk has said so, and says it once', async () => {
    await show(drafted([doubtful, comment(2)]));
    expect(find('comment-doubt').exists()).toBe(false);
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been done already.'));
    helpdesk.thread.mockResolvedValue({ data: drafted([doubtful, comment(2)], { problem: 'outcome_unknown' }) });
    await pressOn('comment-draft-publish');
    expect(find('comment-doubt').text()).toContain('An earlier reply to this shopper may have been published.');
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('true');
    expect(wrapper.findAll('[role="alert"]')).toHaveLength(1);

    await becomes(drafted([comment(1), comment(2)], { problem: 'outcome_unknown' }));
    expect(card().text()).not.toContain('It may have been done already.');
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
  });

  it.each([
    ['outcome_unknown', /it was not known whether an earlier reply/],
    ['under_hidden', /Facebook takes no reply under a hidden comment/],
  ])('has words for having been held back: %s', async (problem, said) => {
    await show(drafted([comment(1)], { problem }));

    expect(find('comment-draft-notice').text()).toMatch(said);
    expect(uk.COMMENT_THREADS.DRAFT.NOT_PUBLISHED[problem]).toBeTruthy();
  });
});

describe('rejecting a draft', () => {
  it('asks nothing when it is as the AI wrote it, and goes on from the comment', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    await pressOn('comment-draft-reject');

    expect(acts('reject')).toEqual([{ id: 71 }]);
    expect(card().exists()).toBe(false);
    expect(find('comment-composer').exists()).toBe(true);
    expect(document.activeElement).toBe(item(wrapper, 1).element);
  });

  it('asks before the person’s changes go with it', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-reject');
    expect(find('comment-confirm').text()).toMatch(/Reject this draft\?.*It is 45 cm high\..*Your changes to it will be lost too\./s);
    await pressOn('comment-confirm-no');
    expect(helpdesk.act).not.toHaveBeenCalled();
    expect(words()).toBe('It is 45 cm high.');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    await pressOn('comment-draft-reject');
    await pressOn('comment-confirm-yes');
    expect(acts('reject')).toHaveLength(1);
    expect(card().exists()).toBe(false);
  });

  it('says why when it did not happen', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'turn_not_open', 'This draft is not open any more.'));
    helpdesk.thread.mockResolvedValue({ data: undrafted([comment(1)]) });
    await pressOn('comment-draft-reject');

    expect(card().exists()).toBe(false);
    expect(find('comment-problem').text()).toBe('This draft is not open any more.');
  });
});

describe('a draft and a reply of the person’s own', () => {
  it('stand one at a time, and each keeps its words when the other is looked at', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');
    expect(card().exists()).toBe(false);
    expect(document.activeElement).toBe(find('comment-text').element);
    expect(find('comment-draft-aside').text()).toContain('It goes away when you send your own reply.');

    await write(wrapper, 'Forty-five!');
    await pressOn('comment-draft-see');
    expect(words()).toBe('It is 45 cm high.');
    expect(document.activeElement).toBe(card().find('h3').element);
    await pressOn('comment-draft-write');
    expect(written(wrapper)).toBe('Forty-five!');
  });

  it('is never replaced by a draft that comes while it is written: the person is told, and looks when they like', async () => {
    await show(undrafted([comment(1)]));
    await write(wrapper, 'It is about');
    const field = find('comment-text').element;
    field.focus();
    await becomes(drafted([comment(1)]));

    expect(find('comment-text').element).toBe(field);
    expect(document.activeElement).toBe(field);
    expect(written(wrapper)).toBe('It is about');
    expect(card().exists()).toBe(false);
    expect(find('comment-draft-aside').text()).toContain('The AI has prepared a draft.');
    expect(find('comment-ai-said').text()).toBe('The AI has prepared a draft.');
    expect(find('comment-ai-said').attributes('role')).toBe('status');

    await pressOn('comment-draft-see');
    expect(words()).toBe('It is 40 cm high.');
    await pressOn('comment-draft-write');
    expect(written(wrapper)).toBe('It is about');
  });

  it('is not replaced under the hands of a person who has only gone to the empty field', async () => {
    await show(undrafted([comment(1)]));
    find('comment-text').element.focus();
    await becomes(drafted([comment(1)]));

    expect(document.activeElement).toBe(find('comment-text').element);
    expect(card().exists()).toBe(false);
  });

  it('gives way to the draft while nobody is writing', async () => {
    await show(undrafted([comment(1)]));
    await becomes(drafted([comment(1)]));

    expect(words()).toBe('It is 40 cm high.');
    expect(find('comment-ai-said').text()).toBe('The AI has prepared a draft.');
  });

  it('is begun with Reply under any comment, and only words of its own are asked about', async () => {
    await show(drafted([comment(1), comment(2)]));
    await change('It is 45 cm high.');
    await pressIn(wrapper, 1, 'comment-reply');
    expect(find('comment-confirm').exists()).toBe(false);
    expect(find('comment-composer').attributes('data-target')).toBe('1');

    await write(wrapper, 'Hello');
    await pressIn(wrapper, 2, 'comment-reply');
    expect(find('comment-confirm').text()).toContain('Leave without sending?');
    await pressOn('comment-confirm-yes');
    expect(find('comment-composer').attributes('data-target')).toBe('2');
    await pressOn('comment-draft-see');
    expect(words()).toBe('It is 45 cm high.');
  });

  it('ends the draft when it is sent, as was said beside it', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');
    await write(wrapper, 'Forty-five!');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1, { answered_at: ANSWERED }), storeReply(2, { text: 'Forty-five!' })]) } });
    await pressOn('comment-send');

    expect(card().exists()).toBe(false);
    expect(find('comment-draft-aside').exists()).toBe(false);
    expect(written(wrapper)).toBe('');
    expect(item(wrapper, 2).text()).toContain('Public · Olena Example');
    expect(item(wrapper, 2).text()).not.toContain('AI draft');
  });
});

describe('a draft that ends or changes while it is on screen', () => {
  it('goes when nobody has changed it', async () => {
    await show(drafted([comment(1)]));
    await becomes(undrafted([comment(1, { answered_at: ANSWERED }), storeReply(2)]));

    expect(card().exists()).toBe(false);
    expect(find('comment-composer').exists()).toBe(true);
  });

  it('is replaced by the next one when nobody has changed it', async () => {
    await show(drafted([comment(1)]));
    await becomes(drafted([comment(1), comment(2)], { text: 'Both are in stock.' }));

    expect(words()).toBe('Both are in stock.');
    expect(card().attributes('data-target')).toBe('2');
  });

  it('keeps the words a person has changed, under their cursor, to be copied but not published', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    const field = find('comment-draft-text').element;
    field.focus();
    await becomes(undrafted([comment(1)], { post: { ref: 'ref-p1', publication: publication('p1', { binding: choice({ revision: 2, url: 'https://shop.example.com/lamps' }) }) } }));

    expect(find('comment-draft-text').element).toBe(field);
    expect(document.activeElement).toBe(field);
    expect(field.readOnly).toBe(true);
    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-notice').text()).toContain('Your text is kept here');
    expect(card().findAll('button').map(button => button.text())).toEqual(['Write my own', 'Discard my text']);

    await pressOn('comment-draft-drop');
    await pressOn('comment-confirm-yes');
    expect(card().exists()).toBe(false);
    expect(document.activeElement).toBe(item(wrapper, 1).element);
  });

  it('offers the new draft beside the kept words, and shows it when the person lets them go', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await becomes(drafted([comment(1), comment(2)], { text: 'Both are in stock.' }));
    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-notice').text()).toContain('The AI has written another draft since');

    await pressOn('comment-draft-drop');
    await pressOn('comment-confirm-yes');
    expect(words()).toBe('Both are in stock.');
    expect(find('comment-draft-publish').exists()).toBe(true);
    expect(document.activeElement).toBe(card().find('h3').element);
  });

  it('is itself again when a colleague’s attempt to publish it has failed', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    const sending = comment(1, { pending: { action_id: 9, kind: 'reply', state: 'sending', text: 'It is 40 cm high.' } });
    await becomes(undrafted([sending]));
    expect(find('comment-draft-publish').exists()).toBe(false);
    await becomes(drafted([comment(1)], { problem: 'rate_limited' }));

    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-publish').attributes('aria-disabled')).toBe('false');
  });

  it('no longer says what stood in its way when it is itself again', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    helpdesk.act.mockRejectedValueOnce(refused(409, 'already_sending', 'Something is being done with this comment right now.'));
    helpdesk.thread.mockResolvedValue({ data: undrafted([comment(1)]) });
    await pressOn('comment-draft-publish');
    expect(find('comment-draft-problem').text()).toContain('right now');
    await becomes(drafted([comment(1)], { problem: 'rate_limited' }));

    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-problem').exists()).toBe(false);
    expect(find('comment-draft-notice').text()).toContain('Facebook was limiting the helpdesk');
  });

  it('takes the words of a colleague who has changed it, unless the person has too', async () => {
    await show(drafted([comment(1)]));
    await becomes(drafted([comment(1)], { text: 'It is 50 cm high.' }));
    expect(words()).toBe('It is 50 cm high.');
    await change('It is 45 cm high.');
    await becomes(drafted([comment(1)], { text: 'It is 55 cm high.' }));

    expect(words()).toBe('It is 45 cm high.');
  });
});

describe('the refusal of one draft', () => {
  const next = () => drafted([comment(1)], { turn_id: 80, text: 'It is 42 cm high.', problem: 'rate_limited' });
  const REFUSED = 'The product was changed after this was drafted. Ask for a new draft.';

  it('is not said of the next one, which says what is true of itself', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'binding_changed', REFUSED));
    helpdesk.thread.mockResolvedValue({ data: undrafted([comment(1)]) });
    await pressOn('comment-draft-publish');
    expect(find('comment-problem').text()).toBe(REFUSED);

    await becomes(next());
    expect(words()).toBe('It is 42 cm high.');
    expect(find('comment-draft-problem').exists()).toBe(false);
    expect(find('comment-draft-notice').text()).toContain('Facebook was limiting the helpdesk');
  });

  it('stays with the kept words it is about, and goes with them', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    helpdesk.act.mockRejectedValueOnce(refused(409, 'binding_changed', REFUSED));
    helpdesk.thread.mockResolvedValue({ data: next() });
    await pressOn('comment-draft-publish');
    expect(words()).toBe('It is 45 cm high.');
    expect(find('comment-draft-problem').text()).toBe(REFUSED);

    await pressOn('comment-draft-drop');
    await pressOn('comment-confirm-yes');
    expect(words()).toBe('It is 42 cm high.');
    expect(find('comment-draft-problem').exists()).toBe(false);
  });

  it('stays with the draft while the person writes a reply of their own', async () => {
    await show(drafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(422, 'meta_refused', 'Facebook did not accept this.'));
    await pressOn('comment-draft-publish');
    await pressOn('comment-draft-write');
    expect(find('comment-problem').exists()).toBe(false);
    await write(wrapper, 'Forty');
    await pressOn('comment-draft-see');

    expect(find('comment-draft-problem').text()).toBe('Facebook did not accept this.');
  });

  it('to prepare one is no word about the one that has come all the same', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'ai_unavailable', 'The AI agent does not answer comments here right now.'));
    await pressOn('comment-prepare-draft');
    await becomes(drafted([comment(1)]));

    expect(card().text()).not.toContain('does not answer comments');
  });

  it('leaves alone what is said of a reply of the person’s own', async () => {
    await show(undrafted([comment(1)]));
    await write(wrapper, 'Call us');
    helpdesk.act.mockRejectedValueOnce(refused(422, 'text_contact_details', 'It holds a phone number.'));
    await pressOn('comment-send');
    await becomes(drafted([comment(1)]));
    expect(find('comment-problem').text()).toBe('It holds a phone number.');
    await pressOn('comment-draft-see');

    expect(find('comment-draft-problem').exists()).toBe(false);
  });
});

describe('the keyboard and what is said when a draft ends by itself', () => {
  it.each(['comment-draft-text', 'comment-draft-publish', 'comment-draft-reject'])('goes on from the comment when the card is gone from under %s', async held => {
    await show(drafted([comment(1)]));
    find(held).element.focus();
    await becomes(undrafted([comment(1)]));

    expect(document.activeElement).toBe(item(wrapper, 1).element);
    expect(find('comment-ai-said').text()).toBe('The AI’s draft is gone: something has changed since it was written.');
  });

  it('goes on from the head of the card when only the button is gone', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    find('comment-draft-publish').element.focus();
    await becomes(undrafted([comment(1)]));

    expect(document.activeElement).toBe(card().find('h3').element);
    expect(find('comment-ai-said').text()).toBe('The AI’s draft can no longer be published. Your text is kept.');
  });

  it('is said of a reply that waited, too', async () => {
    await show(drafted([comment(1)], { state: 'waiting' }));
    find('comment-draft-reject').element.focus();
    await becomes(published('It is 40 cm high.'));

    expect(document.activeElement).toBe(item(wrapper, 1).element);
    expect(find('comment-ai-said').text()).toBe('The AI’s reply is no longer waiting.');
  });

  it('is not moved for whoever is somewhere else, nor told what they did themselves', async () => {
    await show(drafted([comment(1)]));
    byId(item(wrapper, 1), 'comment-hide').element.focus();
    await becomes(undrafted([comment(1)]));
    expect(document.activeElement).toBe(byId(item(wrapper, 1), 'comment-hide').element);

    await becomes(drafted([comment(1)], { turn_id: 80 }));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    await pressOn('comment-draft-reject');
    expect(find('comment-ai-said').text()).not.toContain('gone');
  });

  it('is told of a new draft beside the kept words once', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await becomes(undrafted([comment(1)]));
    await becomes(drafted([comment(1)], { turn_id: 80 }));
    const status = find('comment-ai-said').element;
    expect(status.textContent).toBe('The AI has prepared a draft.');
    const spoken = vi.fn();
    const observer = new MutationObserver(spoken);
    observer.observe(status, { childList: true, characterData: true, subtree: true });
    await becomes(drafted([comment(1), storeReply(4, { own: true })], { turn_id: 80, target_id: 1 }));
    await flush();
    observer.disconnect();

    expect(spoken).not.toHaveBeenCalled();
  });
});

describe('the line about the draft beside a reply of the person’s own', () => {
  const aside = () => find('comment-draft-aside').text();

  it('says that the person’s changes go with the draft', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');

    expect(aside()).toContain('It goes away when you send your own reply. Your changes to it go too.');
  });

  it('does not call a draft prepared that has ended, and its words outlive the person’s own reply', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');
    await becomes(undrafted([comment(1)]));
    expect(aside()).toContain('The draft you changed can no longer be published. Your text of it is kept here.');
    expect(aside()).not.toContain('has prepared');

    await write(wrapper, 'Forty-five!');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1, { answered_at: ANSWERED }), storeReply(2, { text: 'Forty-five!' })]) } });
    await pressOn('comment-send');
    expect(written(wrapper)).toBe('');
    expect(aside()).toContain('Your text of it is kept here.');
    await pressOn('comment-draft-see');
    expect(words()).toBe('It is 45 cm high.');
  });

  it('says so when another draft has come, and when nobody knows whether the first is out', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');
    await becomes(drafted([comment(1), comment(2)]));
    expect(aside()).toMatch(/has prepared another draft.*Your text of the earlier one is kept here\./s);

    await pressOn('comment-draft-see');
    await pressOn('comment-draft-drop');
    await pressOn('comment-confirm-yes');
    await change('Both are 45 cm high.');
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been done already.'));
    const unknown = comment(2, { pending: { action_id: 9, kind: 'reply', state: 'unknown', text: 'Both are 45 cm high.' } });
    helpdesk.thread.mockResolvedValue({ data: undrafted([comment(1), unknown]) });
    await pressOn('comment-draft-publish');
    await pressOn('comment-draft-write');
    expect(aside()).toContain('It is not known yet whether the draft you changed was published.');
  });
});

describe('words that leaving would lose', () => {
  const others = () => [{ ...undrafted([comment(3)]), id: 3 }];

  it.each([
    ['of the draft', false, 'Your changes to the AI’s draft have not been published. If you leave, they will be lost.'],
    ['of both', true, 'If you leave, both will be lost.'],
  ])('%s are asked about', async (_, both, said) => {
    await show(drafted([comment(1)]), others());
    await change('It is 45 cm high.');
    if (both) {
      await pressOn('comment-draft-write');
      await write(wrapper, 'Forty-five!');
    }
    await press(threadCard(3));
    expect(find('comment-confirm').text()).toContain(said);
    await pressOn('comment-confirm-no');
    expect(find('comment-detail').attributes('data-thread')).toBe('1');
    expect(both ? written(wrapper) : words()).toBe(both ? 'Forty-five!' : 'It is 45 cm high.');

    await press(threadCard(3));
    await pressOn('comment-confirm-yes');
    expect(find('comment-detail').attributes('data-thread')).toBe('3');
    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it('are in view when the answer is no, also when the other field was', async () => {
    await show(drafted([comment(1)]), others());
    await change('It is 45 cm high.');
    await pressOn('comment-draft-write');
    await press(threadCard(3));
    await pressOn('comment-confirm-no');

    expect(words()).toBe('It is 45 cm high.');
    expect(document.activeElement).toBe(find('comment-draft-text').element);
  });

  it('are none when the draft is as the AI wrote it', async () => {
    await show(drafted([comment(1)]), others());
    await press(threadCard(3));

    expect(find('comment-detail').attributes('data-thread')).toBe('3');
  });

  it('hold back the browser that is about to close the page', async () => {
    await show(drafted([comment(1)]));
    const closing = () => {
      const event = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(event);
      return event.defaultPrevented;
    };
    expect(closing()).toBe(false);
    await change('It is 45 cm high.');
    expect(closing()).toBe(true);
  });
});

describe('a reply of the AI that waits', () => {
  it.each([
    ['limits_not_set', null, /has not set how many replies/],
    ['limit_reached', '2026-12-24T18:30:00Z', /as many replies .* It will be published by itself after Dec 24, 2026/],
    ['rate_limited', '2026-12-24T18:30:00Z', /^Meta takes no more replies .* by itself after Dec 24, 2026/],
    // Nothing stands in its way: its time is that of its place in the row.
    [null, '2026-12-24T18:30:00Z', /^It is about to be published\.$/],
    ['something_new', null, /cannot be published right now/],
  ])('says why and, when that is known, until when: %s', async (problem, due, said) => {
    await show(drafted([comment(1)], { state: 'waiting', problem, due_at: due }));

    expect(card().attributes('data-state')).toBe('waiting');
    expect(card().find('h3').text()).toBe('The AI’s reply is waiting');
    expect(find('comment-draft-why').text()).toMatch(said);
    expect(find('comment-draft-waiting-text').text()).toBe(`It is 40 cm high. ${MARKER}`);
    // It goes out as it is, or not at all.
    expect(find('comment-draft-text').exists()).toBe(false);
    expect(card().findAll('button').map(button => button.text())).toEqual(['Write my own', 'Reject']);
  });

  it('may be rejected, and gives way to a reply of the person’s own', async () => {
    await show(drafted([comment(1)], { state: 'waiting', problem: 'limits_not_set' }));
    await pressOn('comment-draft-write');
    expect(find('comment-draft-aside').text()).toContain('If you send your own first, it will not be.');
    await pressOn('comment-draft-see');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    await pressOn('comment-draft-reject');

    expect(acts('reject')).toEqual([{ id: 71 }]);
    expect(card().exists()).toBe(false);
  });
});

describe('asking for a draft', () => {
  it('is offered for a question that waits, and says that the draft is on its way', async () => {
    await show(undrafted([comment(1)]));
    expect(find('comment-prepare').text()).toContain('The AI can prepare a draft for you to check.');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    await pressOn('comment-prepare-draft');

    expect(acts('draft')).toEqual([{ id: 1 }]);
    expect(find('comment-prepare').text()).toBe('The AI is preparing a draft. It will appear here.');
    expect(find('comment-prepare-draft').exists()).toBe(false);
    expect(find('comment-prepare').element.contains(document.activeElement)).toBe(true);

    await becomes(drafted([comment(1)]));
    expect(words()).toBe('It is 40 cm high.');
    expect(document.activeElement).toBe(card().find('h3').element);
  });

  it('looks for the draft more often than the page follows the helpdesk, until it is there', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'Date'] });
    await pressOn('comment-prepare-draft');
    helpdesk.thread.mockClear();
    await vi.advanceTimersByTimeAsync(3_000);
    expect(helpdesk.thread).toHaveBeenCalledTimes(1);
    helpdesk.thread.mockResolvedValue({ data: drafted([comment(1)]) });
    await vi.advanceTimersByTimeAsync(3_000);
    await flush();
    expect(card().exists()).toBe(true);

    await vi.advanceTimersByTimeAsync(30_000);
    expect(helpdesk.thread).toHaveBeenCalledTimes(2);
  });

  it('is offered again when none has come for as long as the AI service is waited for', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: undrafted([comment(1)]) } });
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'Date'] });
    await pressOn('comment-prepare-draft');
    await vi.advanceTimersByTimeAsync(606_000);
    await flush();

    expect(find('comment-prepare-draft').exists()).toBe(true);
    expect(find('comment-prepare').text()).toContain('The AI has not prepared a draft.');
  });

  it('begins with the product or link where the post has none, and does not insist', async () => {
    await show(undrafted([comment(1)], { post: { ref: 'ref-p1', publication: publication('p1') } }));
    expect(find('comment-prepare').text()).toContain('Until this post has a product or link, the AI cannot name a price or give the link.');
    expect(find('comment-prepare').findAll('button').map(button => button.text())).toEqual(['Add product or link', 'Prepare without it']);
    helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
    await pressOn('comment-prepare-bind');
    expect(helpdesk.binding.mock.calls).toEqual([[{ publication: 'ref-p1' }]]);
  });

  it('begins with the link in an account without a store', async () => {
    account.id.value = 2;
    noteWithoutStore(2, true);
    await show(undrafted([comment(1)], { post: { ref: 'ref-p1', publication: publication('p1') } }));

    expect(find('comment-prepare').text()).toContain('Until this post has a link, the AI cannot give it.');
    expect(find('comment-prepare').findAll('button').map(button => button.text())).toEqual(['Add link', 'Prepare without it']);
  });

  it('offers no product where the post cannot have one', async () => {
    await show(undrafted([comment(1)], { post: { ref: 'ref-p1', publication: publication('p1', { bindable: false }) } }));

    expect(find('comment-prepare').findAll('button').map(button => button.text())).toEqual(['Prepare a draft']);
  });

  // What the AI is at may end as a reply sent by itself, or as none.
  it('promises no draft when the AI is at work on something else, and says so until that has ended', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'turn_open', 'The AI agent is already at work on a reply.'));
    await pressOn('comment-prepare-draft');
    expect(find('comment-problem').text()).toBe('The AI agent is already at work on a reply.');
    expect(wrapper.text()).not.toContain('It will appear here.');

    await becomes(published('It is 40 cm high.'));
    expect(find('comment-problem').exists()).toBe(false);
  });

  it('says that nobody waits for an answer any more', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'no_question', 'Nobody is waiting for an answer here.'));
    helpdesk.thread.mockResolvedValue({ data: undrafted([comment(1, { answered_at: ANSWERED }), storeReply(2)]) });
    await pressOn('comment-prepare-draft');

    expect(find('comment-problem').text()).toBe('Nobody is waiting for an answer here.');
    expect(document.activeElement).toBe(item(wrapper, 1).element);
  });

  it('shows the draft of a colleague that was there already', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'turn_open', 'The AI agent is already at work on a reply.'));
    helpdesk.thread.mockResolvedValue({ data: drafted([comment(1)]) });
    await pressOn('comment-prepare-draft');

    expect(words()).toBe('It is 40 cm high.');
    expect(card().text()).not.toContain('already at work');
  });

  it.each(['sending', 'unknown'])('is not offered while a reply to the shopper is %s', async state => {
    await show(undrafted([comment(1), comment(2, { pending: { action_id: 9, kind: 'reply', state, text: 'Forty.' } })]));

    expect(find('comment-prepare').exists()).toBe(false);
  });

  it('says why when there will be none', async () => {
    await show(undrafted([comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'ai_unavailable', 'The AI agent does not answer comments here right now.'));
    await pressOn('comment-prepare-draft');

    expect(find('comment-problem').text()).toBe('The AI agent does not answer comments here right now.');
    expect(find('comment-prepare-draft').exists()).toBe(true);
  });

  it.each([
    ['there is no question', [comment(1, { answered_at: ANSWERED }), storeReply(2)], {}],
    ['the team has the thread', [comment(1)], { owner: { kind: 'team', id: null, name: null } }],
    ['a person has it', [comment(1)], heldBy(5, 'Olena Example')],
  ])('is not offered when %s', async (_, comments, overrides) => {
    await show(undrafted(comments, overrides));

    expect(find('comment-prepare').exists()).toBe(false);
    expect(find('comment-composer').exists()).toBe(true);
  });

  it('makes room for the words of the person’s own', async () => {
    await show(undrafted([comment(1)]));
    await write(wrapper, 'It is 40');

    expect(find('comment-prepare').exists()).toBe(false);
  });
});

describe('an account without an AI service', () => {
  it('sees nothing of all this, whatever is left of an earlier one', async () => {
    await show(drafted([comment(1)], {}, { ai: { available: false, problem: 'not_connected' }, urgent: true, owner: { kind: 'team', id: null, name: null } }));

    expect(['comment-draft', 'comment-draft-aside', 'comment-prepare', 'comment-owner', 'comment-filter-drafts', 'comment-filter-handed'].filter(id => find(id).exists())).toEqual([]);
    expect(wrapper.text()).not.toContain('AI');
    expect(find('comment-composer').exists()).toBe(true);
  });

  it('works as before with a helpdesk that says nothing of an AI', async () => {
    await show(detail(1, [comment(1)]));

    expect(find('comment-owner').exists()).toBe(false);
    expect(find('comment-composer').exists()).toBe(true);
  });
});

describe('an AI service that does not know comments', () => {
  const UNSUPPORTED = { ai: { available: false, problem: 'not_supported' } };

  it('is asked for nothing', async () => {
    await show(undrafted([comment(1)], UNSUPPORTED));

    expect(find('comment-prepare').exists()).toBe(false);
    expect(find('comment-composer').exists()).toBe(true);
  });

  it('hides nothing of what it did before: its reply may still go out', async () => {
    await show(drafted([comment(1)], { state: 'waiting' }, UNSUPPORTED));

    expect(card().attributes('data-state')).toBe('waiting');
    expect(find('comment-draft-reject').exists()).toBe(true);
  });

  it('is given nothing back, and the team sees why it has the comments', async () => {
    const team = { ...UNSUPPORTED, owner: { kind: 'team', id: null, name: null }, handoff_reason: 'not_supported' };
    await show(undrafted([comment(1)], team));

    expect(find('comment-handed-why').text()).toBe('The connected AI agent cannot answer comments.');
    expect([find('comment-take').exists(), find('comment-return').exists()]).toEqual([true, false]);
  });
});

describe('a thread the member has lost while a draft is changed', () => {
  it('keeps the words, says so, and is not published', async () => {
    await show(drafted([comment(1)]));
    await change('It is 45 cm high.');
    helpdesk.act.mockRejectedValueOnce(refused(404, 'not_found', 'Not available to you.'));
    helpdesk.thread.mockRejectedValue(refusal(404, { error: 'not_found', message: 'Not available to you.' }));
    await pressOn('comment-draft-publish');

    expect(find('comment-gone').exists()).toBe(true);
    expect(find('comment-draft-problem').text()).toBe('Not available to you.');
    expect(words()).toBe('It is 45 cm high.');
    expect(toasts).toEqual([]);
  });
});
