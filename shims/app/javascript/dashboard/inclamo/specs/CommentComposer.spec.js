// The public reply: to whom it goes, what keeps its words, and what makes sure
// that it is published once.
import { ref } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { flush } from './helpers';
import { byId, later, refusal, teachDialog } from './publicationHelpers';
import { comment, detail, item, onNetwork, page, press, pressIn, refreshed, refused, showPage, source, startHelpdesk, storeReply, write, written } from './threadHelpers';

const { getters, account, route } = vi.hoisted(() => ({ getters: {}, account: {}, route: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('vue-router', () => ({
  onBeforeRouteLeave: guard => {
    route.leave = guard;
  },
}));

let helpdesk;
let wrapper;

const show = async (thread, others = []) => {
  helpdesk.list.mockResolvedValue(page([thread, ...others]));
  helpdesk.thread.mockImplementation(async id => ({ data: [thread, ...others].find(one => one.id === id) }));
  wrapper = await showPage();
};
const composer = () => byId(wrapper, 'comment-composer');
const target = () => Number(composer().attributes('data-target'));
const sendButton = () => byId(wrapper, 'comment-send');
const send = () => press(sendButton());
const sent = () => helpdesk.act.mock.calls.filter(([what]) => what === 'replies').map(([, id, body]) => ({ id, ...body }));
const question = () => byId(wrapper, 'comment-confirm');
const threadCard = id => wrapper.find(`[data-testid="comment-thread"][data-thread="${id}"]`);
// What the helpdesk has now, as the next reading of the thread finds it.
const becomes = async thread => {
  helpdesk.thread.mockResolvedValue({ data: thread });
  document.dispatchEvent(new Event('visibilitychange'));
  await flush();
};
const unknownReply = (id, text) => comment(id, { pending: { action_id: 9, kind: 'reply', state: 'unknown', text } });

beforeEach(() => {
  Object.assign(getters, { getCurrentRole: ref('agent'), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  teachDialog();
  helpdesk = startHelpdesk();
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  vi.unstubAllGlobals();
});

describe('whom a public reply is for', () => {
  it.each([
    ['the latest that waits', [comment(1), comment(2), comment(3, { answered_at: '2026-12-23T10:00:00Z' }), comment(4, { kind: 'aside' })], 2],
    ['the latest there is, when none waits', [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), comment(2, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(3)], 2],
    ['one that is neither hidden nor deleted', [comment(1), comment(2, { state: 'hidden' }), comment(3, { state: 'deleted', text: null })], 1],
  ])('is %s', async (_, comments, id) => {
    await show(detail(1, comments));

    expect(target()).toBe(id);
    expect(byId(item(wrapper, id), 'comment-reply').attributes('aria-pressed')).toBe('true');
  });

  it('is said before a word is written: from whom, who sees it and under what', async () => {
    await show(detail(1, [comment(1, { text: 'How much is it?' })]));

    expect(byId(wrapper, 'comment-audience').text()).toBe('Public · from Example Lamps · everyone will see this under the comment “How much is it?”');
    expect(byId(wrapper, 'comment-place').exists()).toBe(false);
  });

  it('says where the reply really lands when the network puts it elsewhere', async () => {
    const answer = storeReply(2, { parent_id: 1 });
    const nested = comment(3, { parent_id: 1, reply_place: { under_id: 1, prefix: '@maya ' } });
    await show(detail(1, [comment(1, { text: 'How much is it?' }), answer, nested], onNetwork('instagram', 'p1')));

    expect(target()).toBe(3);
    expect(byId(wrapper, 'comment-place').text()).toBe('Instagram will place it under “How much is it?”. It will begin with @maya.');
  });

  it.each([
    ['is not on screen', { under_id: 77, prefix: '@maya ' }, 'Instagram will place it under the first comment of that discussion. It will begin with @maya.'],
    ['is not in the helpdesk', { under_id: null, prefix: '@maya ' }, 'Instagram will place it under the first comment of that discussion. It will begin with @maya.'],
    ['is not in the helpdesk, and Meta gave no name', { under_id: null, prefix: null }, 'Instagram will place it under the first comment of that discussion.'],
  ])('says so also when that place %s', async (_, place, words) => {
    await show(detail(1, [comment(3, { reply_place: place })], onNetwork('instagram', 'p1')));

    expect(byId(wrapper, 'comment-place').text()).toBe(words);
  });

  it('changes with Reply, and leads the keyboard to the text', async () => {
    await show(detail(1, [comment(1), comment(2)]));
    await pressIn(wrapper, 1, 'comment-reply');

    expect(target()).toBe(1);
    expect(document.activeElement).toBe(byId(wrapper, 'comment-text').element);
    expect(question().exists()).toBe(false);
  });

  it('stays the same under words already written when a new comment comes, and moves to it otherwise', async () => {
    await show(detail(1, [comment(1)]));
    await write(wrapper, 'It is 40 cm high');
    await becomes(detail(1, [comment(1), comment(2)]));
    expect(target()).toBe(1);

    await write(wrapper, '');
    await write(wrapper, 'One more thing');
    expect(target()).toBe(1);
    wrapper.unmount();

    await show(detail(1, [comment(1)]));
    await becomes(detail(1, [comment(1), comment(2)]));
    expect(target()).toBe(2);
  });
});

describe('a public reply', () => {
  it('is sent as it was written, shown among the comments, and leaves the composer empty', async () => {
    await show(detail(1, [comment(1)]));
    const answered = later();
    helpdesk.act.mockReturnValueOnce(answered.promise);
    await write(wrapper, ' It is 40 cm high ');
    await send();
    expect(sendButton().text()).toBe('Sending…');
    expect(byId(wrapper, 'comment-text').attributes('readonly')).toBeDefined();
    await send();
    expect(sent()).toEqual([{ id: 1, operation_id: expect.any(String), text: 'It is 40 cm high', seen: 0 }]);

    answered.resolve({ data: { thread: detail(1, [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(2, { text: 'It is 40 cm high', parent_id: 1 })], { status: 'answered' }) } });
    await flush();
    expect(item(wrapper, 2).text()).toContain('It is 40 cm high');
    expect(written(wrapper)).toBe('');
    expect(target()).toBe(1);
  });

  it('is not sent without a word', async () => {
    await show(detail(1, [comment(1)]));
    expect(sendButton().attributes('aria-disabled')).toBe('true');
    await write(wrapper, '   ');
    await send();

    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it.each([
    ['text_contact_details', 422],
    ['permission_missing', 422],
    ['rate_limited', 502],
    ['meta_unavailable', 502],
    ['already_sending', 409],
  ])('keeps its words after the refusal %s, says why, and is the same reply when it is sent again', async (code, status) => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(status, code, `Why: ${code}`));
    await write(wrapper, 'Call +380 44 123 45 67');
    await send();
    expect(byId(wrapper, 'comment-problem').text()).toBe(`Why: ${code}`);
    expect(written(wrapper)).toBe('Call +380 44 123 45 67');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1)]) } });
    await send();
    const [first, second] = sent();
    expect(second).toEqual(first);
    expect(written(wrapper)).toBe('');
  });

  it('is another reply when its words or its comment have changed', async () => {
    await show(detail(1, [comment(1), comment(2)]));
    helpdesk.act.mockRejectedValue(refused(422, 'text_order', 'It names an order.'));
    await write(wrapper, 'Order 1234');
    await send();
    await write(wrapper, 'It is on its way');
    expect(byId(wrapper, 'comment-problem').exists()).toBe(false);
    await send();
    await pressIn(wrapper, 1, 'comment-reply');
    await press(byId(wrapper, 'comment-confirm-yes'));
    await write(wrapper, 'It is on its way');
    await send();

    expect(sent().map(({ id, text }) => [id, text])).toEqual([[2, 'Order 1234'], [2, 'It is on its way'], [1, 'It is on its way']]);
    expect(new Set(sent().map(one => one.operation_id)).size).toBe(3);
  });

  it('is another reply when the same words are written once more after they were published', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockResolvedValue({ data: { thread: detail(1, [comment(1)]) } });
    await write(wrapper, 'Thank you!');
    await send();
    await write(wrapper, 'Thank you!');
    await send();

    const [first, second] = sent().map(one => one.operation_id);
    expect(second).not.toBe(first);
  });

  it('says which of the store’s comments were on screen, so that it is not sent over a colleague’s', async () => {
    await show(detail(1, [comment(1), storeReply(2), comment(4)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'answered_meanwhile', 'The store has written meanwhile.'));
    helpdesk.thread.mockResolvedValue({ data: detail(1, [comment(1), storeReply(2), comment(4), storeReply(7, { text: 'It is 90 euros' })]) });
    await write(wrapper, 'Yes, in stock');
    await send();
    expect(byId(wrapper, 'comment-problem').text()).toBe('The store has written meanwhile.');
    expect(item(wrapper, 7).text()).toContain('It is 90 euros');
    expect(written(wrapper)).toBe('Yes, in stock');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1)]) } });
    await send();
    expect(sent().map(({ seen }) => seen)).toEqual([2, 7]);
  });

  it('waits while the comment it would stand under is hidden, and says so', async () => {
    const under = hidden => detail(1, [comment(3, { reply_place: { under_id: 77, prefix: '@maya ', hidden } })], onNetwork('instagram', 'p1'));
    await show(under(false));
    // It was hidden a moment ago: the refusal tells, and is not said twice.
    helpdesk.act.mockRejectedValueOnce(refused(409, 'under_hidden'));
    helpdesk.thread.mockResolvedValue({ data: under(true) });
    await write(wrapper, 'In stock');
    await send();
    expect(byId(wrapper, 'comment-under-hidden').text()).toContain('Instagram takes no reply under a hidden comment');
    expect(byId(wrapper, 'comment-problem').exists()).toBe(false);
    await send();
    expect(sent()).toHaveLength(1);

    await becomes(under(false));
    expect(byId(wrapper, 'comment-under-hidden').exists()).toBe(false);
    expect(written(wrapper)).toBe('In stock');
    expect(sendButton().attributes('aria-disabled')).toBe('false');
  });

  it('keeps its words when the comment was deleted meanwhile, and cannot be sent to nobody', async () => {
    await show(detail(1, [comment(1), comment(2)]));
    await write(wrapper, 'It is 40 cm high');
    await becomes(detail(1, [comment(1), comment(2, { state: 'deleted', text: null })]));

    expect(target()).toBe(2);
    expect(written(wrapper)).toBe('It is 40 cm high');
    expect(byId(wrapper, 'comment-target-lost').text()).toContain('Your text is kept');
    await send();
    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it('keeps its words when the thread is no longer the member’s', async () => {
    await show(detail(1, [comment(1)]));
    await write(wrapper, 'It is 40 cm high');
    helpdesk.act.mockRejectedValueOnce(refused(404, 'not_found', 'Not available to you.'));
    helpdesk.thread.mockRejectedValue(refused(404, 'not_found'));
    await send();

    expect(byId(wrapper, 'comment-gone').exists()).toBe(true);
    expect(byId(wrapper, 'comment-problem').text()).toBe('Not available to you.');
    expect(written(wrapper)).toBe('It is 40 cm high');
  });
});

describe('a reply Meta did not confirm', () => {
  const unconfirmed = async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been published.'));
    helpdesk.thread.mockResolvedValue({ data: detail(1, [unknownReply(1, 'In stock')]) });
    await write(wrapper, 'In stock');
    await send();
    helpdesk.refresh.mockClear();
  };

  it('says that it may have been published, and is not sent again before a look', async () => {
    await unconfirmed();
    expect(byId(wrapper, 'comment-doubt').text()).toContain('It may have been published.');
    expect(written(wrapper)).toBe('In stock');
    await send();

    expect(sent()).toHaveLength(1);
    expect(helpdesk.refresh).not.toHaveBeenCalled();
  });

  it('is found by a refresh, and its words are not left to be sent twice', async () => {
    await unconfirmed();
    helpdesk.thread.mockResolvedValue({ data: detail(1, [comment(1, { answered_at: '2026-12-23T10:00:00Z' }), storeReply(2, { text: 'In stock', parent_id: 1 })]) });
    await press(byId(wrapper, 'comment-doubt-refresh'));

    expect(helpdesk.refresh.mock.calls).toEqual([['facebook:10']]);
    expect(written(wrapper)).toBe('');
    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);
    expect(item(wrapper, 2).text()).toContain('In stock');
  });

  it('is sent once more only by a person who has looked, as a new reply', async () => {
    await unconfirmed();
    await press(byId(wrapper, 'comment-doubt-refresh'));
    expect(byId(wrapper, 'comment-doubt').text()).toContain('It is still not known');
    expect(sendButton().text()).toBe('Send once more');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1), storeReply(2, { text: 'In stock' })]) } });
    await send();
    const [first, second] = sent();
    expect(second).toEqual({ id: 1, operation_id: expect.any(String), text: 'In stock', again: true, seen: 0 });
    expect(second.operation_id).not.toBe(first.operation_id);
    expect(written(wrapper)).toBe('');
  });

  it.each([
    ['the helpdesk did not answer', () => helpdesk.refresh.mockRejectedValueOnce(refusal(502))],
    ['Meta gave no answer', () => helpdesk.refresh.mockResolvedValueOnce(refreshed('2026-12-23T10:05:00Z', { problem: 'unavailable' }))],
    ['the helpdesk was reading them already and did not wait', () => helpdesk.refresh.mockResolvedValueOnce(refreshed(source().refreshed_at))],
    ['what was read could not be shown', () => helpdesk.thread.mockRejectedValueOnce(refusal(500))],
  ])('is not sent once more after a look that saw nothing: %s', async (_, arrange) => {
    await unconfirmed();
    helpdesk.list.mockResolvedValue(page([detail(1, [comment(1)])]));
    await becomes(detail(1, [unknownReply(1, 'In stock')]));
    arrange();
    await press(byId(wrapper, 'comment-doubt-refresh'));
    expect(byId(wrapper, 'comment-doubt').text()).toContain('The comments could not be read now');
    expect(sendButton().text()).toBe('Send');
    await send();
    expect(sent()).toHaveLength(1);

    helpdesk.refresh.mockResolvedValueOnce(refreshed('2026-12-23T10:10:00Z'));
    await press(byId(wrapper, 'comment-doubt-refresh'));
    expect(sendButton().text()).toBe('Send once more');
    expect(sendButton().attributes('aria-disabled')).toBe('false');
  });

  it('leads the keyboard back to the text when the notice goes', async () => {
    await unconfirmed();
    helpdesk.thread.mockResolvedValue({ data: detail(1, [comment(1), storeReply(2, { text: 'In stock', parent_id: 1 })]) });
    await press(byId(wrapper, 'comment-doubt-refresh'));

    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);
    expect(document.activeElement).toBe(byId(wrapper, 'comment-text').element);
  });

  it('is left with words that say so, and not with those for a reply that was not sent', async () => {
    await show(detail(1, [comment(1)]), [detail(3, [comment(3)])]);
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been published.'));
    helpdesk.thread.mockResolvedValue({ data: detail(1, [unknownReply(1, 'In stock')]) });
    await write(wrapper, 'In stock');
    await send();
    await press(threadCard(3));
    expect(question().text()).toContain('This reply may already be published. If you leave, only the text here is lost.');
    expect(question().text()).not.toContain('has not been sent');
    await press(byId(wrapper, 'comment-confirm-no'));

    // Other words were not sent, whatever became of the earlier ones.
    await write(wrapper, 'We have it');
    await press(threadCard(3));
    expect(question().text()).toContain('This reply has not been sent.');
  });

  it('asks for a look also when the helpdesk could not be read after it', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(409, 'outcome_unknown', 'It may have been published.'));
    helpdesk.thread.mockRejectedValue(new Error('Network Error'));
    await write(wrapper, 'In stock');
    await send();

    expect(byId(wrapper, 'comment-doubt').text()).toContain('It may have been published.');
    expect(sendButton().attributes('aria-disabled')).toBe('true');
  });

  it('holds back whoever comes next to the same comment', async () => {
    await show(detail(1, [unknownReply(1, 'In stock')]));
    await write(wrapper, 'We have it');
    expect(byId(wrapper, 'comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    await send();

    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it('needs a look of its own: an earlier one was for an earlier reply', async () => {
    await unconfirmed();
    await press(byId(wrapper, 'comment-doubt-refresh'));
    expect(sendButton().attributes('aria-disabled')).toBe('false');
    await becomes(detail(1, [comment(1), storeReply(2, { text: 'In stock', parent_id: 1 })]));
    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);

    await write(wrapper, 'We have it');
    await becomes(detail(1, [unknownReply(1, 'It is 40 cm high'), storeReply(2, { text: 'In stock', parent_id: 1 })]));
    expect(byId(wrapper, 'comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    expect(sendButton().attributes('aria-disabled')).toBe('true');
  });

  it('that went out unnoticed takes only its own words with it', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(new Error('Network Error'));
    await write(wrapper, 'In stock');
    await send();
    await write(wrapper, 'In stock. Shall we keep one for you?');
    await becomes(detail(1, [comment(1), storeReply(2, { text: 'In stock' })]));

    expect(written(wrapper)).toBe('In stock. Shall we keep one for you?');
  });
});

// The connection broke, something before the helpdesk answered instead of it, or
// it failed on the way: the reply may be out all the same.
describe.each([
  ['nothing at all', () => new Error('Network Error')],
  ['the page of a server before it', () => refusal(504, '<html>Gateway Time-out</html>')],
  ['a failure of its own', () => refusal(500, { status: 500, error: 'Internal Server Error' })],
])('a reply to which the helpdesk answered %s', (_, failure) => {
  const unanswered = async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(failure());
    await write(wrapper, 'In stock');
    await send();
    helpdesk.refresh.mockClear();
  };

  it('is the same reply when it is sent again as it is', async () => {
    await unanswered();
    expect(byId(wrapper, 'comment-doubt').text()).toContain('it will not be done twice');
    expect(byId(wrapper, 'comment-doubt').text()).not.toContain('That did not work');
    expect(sendButton().text()).toBe('Send');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1)]) } });
    await send();
    expect(sent()[1]).toEqual(sent()[0]);
    expect(written(wrapper)).toBe('');
    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);
  });

  it('holds other words back until the comments have been read, and then sends them as another reply', async () => {
    await unanswered();
    await write(wrapper, 'In stock!');
    // The promise was for the words that were sent.
    expect(byId(wrapper, 'comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    expect(byId(wrapper, 'comment-doubt').text()).not.toContain('twice');
    await send();
    expect(sent()).toHaveLength(1);

    await press(byId(wrapper, 'comment-doubt-refresh'));
    expect(helpdesk.refresh.mock.calls).toEqual([['facebook:10']]);
    expect(byId(wrapper, 'comment-doubt').text()).toContain('It is still not known');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1)]) } });
    await send();
    const [first, second] = sent();
    expect(second).toEqual({ id: 1, operation_id: expect.any(String), text: 'In stock!', again: true, seen: 0 });
    expect(second.operation_id).not.toBe(first.operation_id);
  });

  it.each([
    ['is still at it', () => refused(409, 'already_sending'), 'true'],
    ['turned the second one away before it looked', () => refusal(429, 'Retry later'), 'true'],
    ['says that nothing was sent', () => refused(502, 'meta_unavailable'), 'false'],
  ])('and which, sent again, %s, holds other words back only while it may be out', async (__, second, held) => {
    await unanswered();
    helpdesk.act.mockRejectedValueOnce(second());
    await send();
    await write(wrapper, 'In stock!');

    expect(sendButton().attributes('aria-disabled')).toBe(held);
  });

  it('is left as it is by whoever goes back to its words', async () => {
    await unanswered();
    await write(wrapper, 'In stock!');
    await write(wrapper, 'In stock');
    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1)]) } });
    await send();

    expect(sent()[1]).toEqual(sent()[0]);
  });

  it('is found by itself when it went out, and other words are free again', async () => {
    await unanswered();
    await write(wrapper, 'In stock!');
    await becomes(detail(1, [comment(1), storeReply(2, { text: 'In stock' })]));

    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);
    expect(sendButton().attributes('aria-disabled')).toBe('false');
    expect(written(wrapper)).toBe('In stock!');
  });

  it('holds other words back while the helpdesk is still at it, and lets them go when it has refused it', async () => {
    await unanswered();
    await write(wrapper, 'In stock!');
    await becomes(detail(1, [comment(1, { pending: { action_id: 9, kind: 'reply', state: 'sending', text: 'In stock' } })]));
    expect(sendButton().attributes('aria-disabled')).toBe('true');
    await becomes(detail(1, [comment(1)]));

    expect(byId(wrapper, 'comment-doubt').exists()).toBe(false);
    expect(sendButton().attributes('aria-disabled')).toBe('false');
  });

  it('holds back what is written after its words were discarded', async () => {
    await show(detail(1, [comment(1), comment(2)]));
    helpdesk.act.mockRejectedValueOnce(failure());
    await write(wrapper, 'In stock');
    await send();
    await pressIn(wrapper, 1, 'comment-reply');
    await press(byId(wrapper, 'comment-confirm-yes'));
    await write(wrapper, 'It is 40 cm high');
    expect(sendButton().attributes('aria-disabled')).toBe('false');
    await write(wrapper, '');
    await pressIn(wrapper, 2, 'comment-reply');
    await write(wrapper, 'We have it');

    expect(byId(wrapper, 'comment-doubt').text()).toContain('An earlier reply to this comment may have been published.');
    expect(sendButton().attributes('aria-disabled')).toBe('true');
  });
});

describe('words that were not sent', () => {
  const threads = () => [detail(1, [comment(1), comment(2)]), [detail(3, [comment(3)])]];

  it.each([
    ['another comment is chosen', () => pressIn(wrapper, 1, 'comment-reply'), () => target() === 1],
    ['another thread is opened', () => press(threadCard(3)), () => target() === 3],
  ])('are asked about when %s: kept on Cancel, dropped on Discard', async (_, move, moved) => {
    await show(...threads());
    await write(wrapper, 'It is 40 cm high');
    await move();
    expect(question().text()).toContain('Leave without sending?');
    expect(question().text()).toContain('It is 40 cm high');
    await press(byId(wrapper, 'comment-confirm-no'));
    expect(moved()).toBe(false);
    expect(target()).toBe(2);
    expect(written(wrapper)).toBe('It is 40 cm high');

    await move();
    await press(byId(wrapper, 'comment-confirm-yes'));
    expect(moved()).toBe(true);
    expect(written(wrapper)).toBe('');
    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it.each([
    ['another shopper is chosen', () => press(threadCard(3))],
    ['the page is left', async () => {
      route.leave();
      await flush();
    }],
  ])('are in view again on a narrow screen when %s from the list and the answer is no', async (_, leave) => {
    await show(...threads());
    await press(threadCard(1));
    await write(wrapper, 'It is 40 cm high');
    await press(byId(wrapper, 'comment-back'));
    const pane = byId(wrapper, 'comment-detail').element.parentElement;
    expect([...pane.classList]).toContain('max-lg:hidden');
    await leave();
    await press(byId(wrapper, 'comment-confirm-no'));

    expect([...pane.classList]).not.toContain('max-lg:hidden');
    expect(document.activeElement).toBe(byId(wrapper, 'comment-text').element);
    expect(written(wrapper)).toBe('It is 40 cm high');
  });

  it('are asked about when the page is left', async () => {
    await show(...threads());
    expect(await route.leave()).toBe(true);
    await write(wrapper, 'It is 40 cm high');

    const stayed = route.leave();
    await flush();
    await press(byId(wrapper, 'comment-confirm-no'));
    expect(await stayed).toBe(false);
    expect(written(wrapper)).toBe('It is 40 cm high');

    const left = route.leave();
    await flush();
    await press(byId(wrapper, 'comment-confirm-yes'));
    expect(await left).toBe(true);
  });

  it('hold back the browser that is about to close the page', async () => {
    await show(...threads());
    const closing = () => {
      const event = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(event);
      return event.defaultPrevented;
    };
    expect(closing()).toBe(false);
    await write(wrapper, 'It is 40 cm high');
    expect(closing()).toBe(true);
  });

  it('are not asked about on the way back to the list or under another filter: they stay', async () => {
    await show(...threads());
    await write(wrapper, 'It is 40 cm high');
    await press(byId(wrapper, 'comment-back'));
    helpdesk.list.mockResolvedValue(page([]));
    await press(byId(wrapper, 'comment-filter-hidden'));

    expect(question().exists()).toBe(false);
    expect(written(wrapper)).toBe('It is 40 cm high');
  });

  it('are waited for while they are on their way, and asked about only if they were refused', async () => {
    await show(...threads());
    const answered = later();
    helpdesk.act.mockReturnValueOnce(answered.promise);
    await write(wrapper, 'It is 40 cm high');
    await send();
    await press(threadCard(3));
    expect(question().exists()).toBe(false);
    expect(target()).toBe(2);
    answered.resolve({ data: { thread: threads()[0] } });
    await flush();
    expect(target()).toBe(3);

    const refusedLater = later();
    helpdesk.act.mockReturnValueOnce(refusedLater.promise);
    await write(wrapper, 'In stock');
    await send();
    await press(threadCard(1));
    refusedLater.reject(refused(422, 'meta_refused', 'Meta did not accept this.'));
    await flush();
    await flush();
    expect(question().text()).toContain('In stock');
    await press(byId(wrapper, 'comment-confirm-no'));
    expect(target()).toBe(3);
    expect(written(wrapper)).toBe('In stock');
  });
});
