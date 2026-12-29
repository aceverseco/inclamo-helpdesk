// The open thread: the post with its product or link, the comments, and what a
// person does with one of them.
import { ref } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { setLanguage } from '../i18n';
import { noteWithoutStore } from '../withoutStore';
import { flush } from './helpers';
import { allById, byId, choice, later, product, publication, refusal, teachDialog } from './publicationHelpers';
import { comment, detail, item, onNetwork, page, press, pressIn, refused, showPage, startHelpdesk, storeReply, summary } from './threadHelpers';

const { getters, account } = vi.hoisted(() => ({ getters: {}, account: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('vue-router', () => ({ onBeforeRouteLeave: () => {} }));

let helpdesk;
let wrapper;
let toasts;

// Opens the page on one thread; a second one stands below it.
const show = async (thread, others = []) => {
  helpdesk.list.mockResolvedValue(page([thread, ...others]));
  helpdesk.thread.mockImplementation(async id => ({ data: [thread, ...others].find(one => one.id === id) }));
  wrapper = await showPage();
};
const post = binding => ({ post: { ref: 'ref-p1', publication: publication('p1', { binding }) } });
const actionsOf = id => item(wrapper, id).findAll('button').map(button => button.text());

beforeEach(() => {
  Object.assign(getters, { getCurrentRole: ref('agent'), 'accounts/isRTL': ref(false) });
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
  vi.unstubAllGlobals();
});

describe('the comments of a thread', () => {
  it('stand in order of time, each with its text, its place at the network and what may be done', async () => {
    await show(detail(1, [comment(1), storeReply(2, { parent_id: 1 }), comment(3, { text: 'And the price?' })]));

    const items = allById(wrapper, 'comment-item');
    expect(items.map(one => Number(one.attributes('data-comment')))).toEqual([1, 2, 3]);
    expect(item(wrapper, 3).text()).toContain('And the price?');
    expect(byId(item(wrapper, 3), 'comment-original').attributes()).toMatchObject({ href: 'https://www.facebook.com/comment/3', target: '_blank', 'aria-label': 'Open on Facebook' });
    expect(actionsOf(1)).toEqual(['Reply', 'Hide', 'Delete']);
  });

  it('name who answered for the store, and which comment', async () => {
    await show(detail(1, [comment(1), storeReply(2, { parent_id: 1 }), storeReply(3, { sent_by: null, text: 'Written on Facebook' })]));

    expect(item(wrapper, 2).text()).toMatch(/Public · Olena Example.*Question 1.*Answer 2/s);
    expect(item(wrapper, 3).text()).toMatch(/Public · Example Lamps.*Written on Facebook/s);
    // Only a shopper's comment is acted on here.
    expect(actionsOf(2)).toEqual([]);
  });

  it('quote what a shopper’s comment stands under, also under words of their own', async () => {
    await show(detail(1, [comment(1, { text: 'Can it go in the dishwasher?' }), storeReply(2, { parent_id: 1 }), comment(3, { parent_id: 1, text: 'And in the oven?' })]));

    expect(item(wrapper, 3).text()).toMatch(/Can it go in the dishwasher\?.*And in the oven\?/s);
    expect(item(wrapper, 1).text()).not.toContain('not in this list');
    expect(byId(item(wrapper, 3), 'comment-elsewhere').exists()).toBe(false);
  });

  it.each([
    ['of another shopper’s discussion on Facebook', 'facebook', { parent_id: 77 }, 'https://www.facebook.com/comment/3'],
    ['of another shopper’s discussion on Instagram', 'instagram', { parent_id: 77, permalink: null, reply_place: { under_id: 77, prefix: '@taras ' } }, undefined],
    ['the helpdesk does not have', 'instagram', { permalink: null, reply_place: { under_id: null, prefix: '@taras ' } }, undefined],
  ])('say that they answer a comment %s, and lead to it where the network gives a link', async (_, network, place, link) => {
    await show(detail(1, [comment(3, { kind: 'aside', text: 'Mine lost its colour', ...place }), comment(4)], onNetwork(network, 'p1')));

    const elsewhere = byId(item(wrapper, 3), 'comment-elsewhere');
    expect(elsewhere.text()).toContain('Answers a comment that is not among these.');
    expect(elsewhere.find('a').exists() ? elsewhere.find('a').attributes('href') : undefined).toBe(link);
    expect(byId(item(wrapper, 4), 'comment-elsewhere').exists()).toBe(false);
  });

  it('say which are between shoppers, hidden or deleted, and keep no deleted words', async () => {
    await show(
      detail(1, [
        comment(1, { kind: 'aside', text: 'Look at this, Ira' }),
        comment(2, { state: 'hidden' }),
        comment(3, { state: 'deleted', text: null, permalink: null }),
        comment(4, { text: null, attachment_type: 'video_inline' }),
      ])
    );

    expect(item(wrapper, 1).text()).toContain('Between shoppers');
    expect(actionsOf(1)).toEqual(['Reply', 'Hide', 'Delete']);
    expect(item(wrapper, 2).text()).toContain('Hidden');
    expect(actionsOf(2)).toEqual(['Show', 'Delete']);
    expect(item(wrapper, 3).text()).toContain('Comment deleted');
    expect(actionsOf(3)).toEqual([]);
    expect(byId(item(wrapper, 3), 'comment-original').exists()).toBe(false);
    expect(item(wrapper, 4).text()).toContain('Video');
  });

  it.each([
    ['sending', 'reply', 'A reply is being published: “In stock”'],
    ['unknown', 'reply', 'Meta did not say whether it published the reply “In stock”.'],
    ['sending', 'hide', 'The comment is being hidden.'],
    ['unknown', 'delete', 'Meta did not say whether it deleted the comment.'],
  ])('say what is still open: %s %s', async (state, kind, words) => {
    await show(detail(1, [comment(1, { pending: { action_id: 9, kind, state, text: kind === 'reply' ? 'In stock' : null } })]));

    expect(byId(item(wrapper, 1), 'comment-pending').text()).toContain(words);
  });

  it('ask Meta for the account of the thread when it did not say what became of one', async () => {
    await show(detail(1, [comment(1, { pending: { action_id: 9, kind: 'hide', state: 'unknown', text: null } })]));
    helpdesk.refresh.mockClear();
    helpdesk.thread.mockResolvedValue({ data: detail(1, [comment(1, { state: 'hidden' })]) });
    await press(byId(item(wrapper, 1), 'comment-pending').find('button'));

    expect(helpdesk.refresh.mock.calls).toEqual([['facebook:10']]);
    expect(byId(item(wrapper, 1), 'comment-pending').exists()).toBe(false);
    expect(item(wrapper, 1).attributes('data-state')).toBe('hidden');
  });

  it('are said in Ukrainian too', async () => {
    setLanguage('uk');
    await show(detail(1, [comment(1), storeReply(2, { parent_id: 1 }), comment(3, { state: 'deleted', text: null })]));

    expect(actionsOf(1)).toEqual(['Відповідаєте', 'Приховати', 'Видалити']);
    expect(item(wrapper, 2).text()).toContain('Публічно · Olena Example');
    expect(item(wrapper, 3).text()).toContain('Коментар видалено');
    expect(wrapper.html()).not.toContain('COMMENT_THREADS.');
  });
});

describe('hiding, showing and deleting', () => {
  it('hides one comment and shows it again, and leaves the one beside it alone', async () => {
    const [first, second] = [comment(1), comment(2)];
    await show(detail(1, [first, second]));
    const answered = later();
    helpdesk.act.mockReturnValueOnce(answered.promise);
    await pressIn(wrapper, 1, 'comment-hide');
    expect(byId(item(wrapper, 1), 'comment-hide').text()).toBe('Hiding…');
    // One thing at a time.
    await pressIn(wrapper, 2, 'comment-hide');
    expect(helpdesk.act.mock.calls).toEqual([['hide', 1, undefined]]);

    answered.resolve({ data: { thread: detail(1, [{ ...first, state: 'hidden' }, second]) } });
    await flush();
    expect(item(wrapper, 1).attributes('data-state')).toBe('hidden');
    expect(item(wrapper, 2).attributes('data-state')).toBe('visible');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [first, second]) } });
    await pressIn(wrapper, 1, 'comment-show');
    expect(helpdesk.act).toHaveBeenLastCalledWith('show', 1, undefined);
    expect(item(wrapper, 1).attributes('data-state')).toBe('visible');
    expect(byId(item(wrapper, 1), 'comment-hide').element).toBe(document.activeElement);
  });

  it('brings the list up to date', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.list.mockResolvedValue(page([summary(1, { status: 'hidden' })]));
    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1, { state: 'hidden' })]) } });
    await pressIn(wrapper, 1, 'comment-hide');

    expect(wrapper.find('[data-thread="1"]').attributes('data-status')).toBe('hidden');
  });

  it.each([
    ['facebook', 'Deletes it on Facebook for everyone. This cannot be undone.'],
    ['instagram', 'Deletes it on Instagram for everyone. This cannot be undone.'],
  ])('deletes a comment on %s only after the person has agreed', async (network, words) => {
    await show(detail(1, [comment(1), comment(2)], onNetwork(network, 'p1')));
    await pressIn(wrapper, 1, 'comment-delete');
    const question = byId(wrapper, 'comment-confirm');
    expect(question.text()).toContain('Delete this comment?');
    expect(question.text()).toContain('Question 1');
    expect(question.text()).toContain(words);
    expect(helpdesk.act).not.toHaveBeenCalled();

    await press(byId(wrapper, 'comment-confirm-no'));
    expect(helpdesk.act).not.toHaveBeenCalled();
    expect(byId(wrapper, 'comment-confirm').exists()).toBe(false);

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1, { state: 'deleted', text: null }), comment(2)]) } });
    await pressIn(wrapper, 1, 'comment-delete');
    await press(byId(wrapper, 'comment-confirm-yes'));
    expect(helpdesk.act.mock.calls).toEqual([['delete', 1]]);
    expect(item(wrapper, 1).text()).toContain('Comment deleted');
    expect(item(wrapper, 2).text()).toContain('Question 2');
    // Its buttons are gone: the keyboard goes on from the comment.
    expect(document.activeElement).toBe(item(wrapper, 1).element);
  });

  it.each([
    ['a first comment on Instagram', 'instagram', comment(1), true],
    ['a reply on Instagram', 'instagram', comment(1, { reply_place: { under_id: null, prefix: '@maya ' } }), false],
    ['a comment on Facebook', 'facebook', comment(1), false],
  ])('says before the deletion of %s whether the replies under it go too', async (_, network, one, said) => {
    await show(detail(1, [one], onNetwork(network, 'p1')));
    await pressIn(wrapper, 1, 'comment-delete');

    expect(byId(wrapper, 'comment-confirm').text().includes('All replies under it are deleted with it, other people’s too.')).toBe(said);
  });

  it('takes the dialog closed with Escape for a no', async () => {
    await show(detail(1, [comment(1)]));
    await pressIn(wrapper, 1, 'comment-delete');
    document.querySelector('dialog[open]').close();
    await flush();

    expect(helpdesk.act).not.toHaveBeenCalled();
    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1, { state: 'deleted', text: null })]) } });
    await pressIn(wrapper, 1, 'comment-delete');
    await press(byId(wrapper, 'comment-confirm-yes'));
    expect(helpdesk.act).toHaveBeenCalledTimes(1);
  });

  it('leaves the comment as it is when Meta refuses, and says so in the helpdesk’s words', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(refused(422, 'meta_refused', 'Meta did not accept this.'));
    await pressIn(wrapper, 1, 'comment-delete');
    await press(byId(wrapper, 'comment-confirm-yes'));

    expect(byId(item(wrapper, 1), 'comment-refusal').text()).toBe('Meta did not accept this.');
    expect(item(wrapper, 1).attributes('data-state')).toBe('visible');
    expect(item(wrapper, 1).text()).not.toContain('Comment deleted');

    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(1, [comment(1, { state: 'hidden' })]) } });
    await pressIn(wrapper, 1, 'comment-hide');
    expect(byId(wrapper, 'comment-refusal').exists()).toBe(false);
  });

  it('tells whoever has opened another thread meanwhile', async () => {
    await show(detail(1, [comment(1)]), [detail(2, [comment(2)])]);
    const answered = later();
    helpdesk.act.mockReturnValueOnce(answered.promise);
    await pressIn(wrapper, 1, 'comment-hide');
    await press(wrapper.find('[data-testid="comment-thread"][data-thread="2"]'));
    answered.reject(refused(422, 'meta_refused', 'Meta did not accept this.'));
    await flush();

    expect(toasts).toEqual(['Meta did not accept this.']);
    expect(byId(wrapper, 'comment-detail').attributes('data-thread')).toBe('2');
  });
});

describe('the post above the comments', () => {
  it('is shown with a way to the original, and asks for a product or link while it has none', async () => {
    await show(detail(1, [comment(1)]));

    const about = byId(wrapper, 'comment-post');
    expect(about.text()).toContain('Caption of p1');
    expect(byId(about, 'comment-post-original').attributes('href')).toBe('https://www.facebook.com/p1');
    expect(byId(about, 'comment-bind').text()).toBe('Add product or link');
  });

  it.each([
    ['product', { product: product() }, 'Brass lamp'],
    ['link', { url: 'https://shop.example.com/lamps/' }, 'shop.example.com/lamps'],
  ])('names the %s chosen for it', async (kind, binding, words) => {
    await show(detail(1, [comment(1)], post(choice({ revision: 1, ...binding }))));

    expect(byId(wrapper, 'comment-bind').attributes('data-binding')).toBe(kind);
    expect(byId(wrapper, 'comment-bind').text()).toContain(words);
  });

  it('asks for a link only in an account without a store, and its editor offers nothing else', async () => {
    account.id.value = 2;
    noteWithoutStore(2, true);
    helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
    await show(detail(1, [comment(1)]));
    expect(byId(wrapper, 'comment-bind').text()).toBe('Add link');

    await press(byId(wrapper, 'comment-bind'));
    expect(byId(wrapper, 'publication-url').exists()).toBe(true);
    expect(byId(wrapper, 'publication-kind-product').exists()).toBe(false);
    wrapper.unmount();

    await show(detail(1, [comment(1)], post(choice({ revision: 1, url: 'https://shop.example.com/lamps' }))));
    expect(byId(wrapper, 'comment-bind').text()).toMatch(/shop\.example\.com\/lamps\s*change the link/);
  });

  it('says when the chosen product is no longer on sale', async () => {
    await show(detail(1, [comment(1)], post(choice({ revision: 1, product: product({ state: 'inactive' }) }))));

    expect(byId(wrapper, 'comment-post').text()).toContain('Not on sale in the store');
  });

  it('opens the editor of the gallery; a saved choice is in view at once, for every thread of the post, and sends nothing', async () => {
    const threads = [detail(1, [comment(1)]), detail(2, [comment(2)])];
    await show(threads[0], [threads[1]]);
    helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
    await press(byId(wrapper, 'comment-bind'));
    expect(helpdesk.binding.mock.calls).toEqual([[{ publication: 'ref-p1' }]]);

    const chosen = choice({ revision: 1, url: 'https://shop.example.com/lamps' });
    helpdesk.axios.put.mockResolvedValue({ data: { binding: chosen } });
    // The tabs react to the button of the mouse going down, not to a click.
    await byId(wrapper, 'publication-kind-link').trigger('mousedown', { button: 0 });
    await byId(wrapper, 'publication-url').setValue(chosen.url);
    helpdesk.thread.mockImplementation(async id => ({ data: { ...threads[id - 1], ...post(chosen) } }));
    await press(byId(wrapper, 'publication-save'));

    expect(byId(wrapper, 'comment-bind').text()).toContain('shop.example.com/lamps');
    await press(wrapper.find('[data-testid="comment-thread"][data-thread="2"]'));
    expect(byId(wrapper, 'comment-bind').text()).toContain('shop.example.com/lamps');
    expect(helpdesk.act).not.toHaveBeenCalled();
  });

  it('keeps a saved choice when an older reading of the thread arrives after it', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
    await press(byId(wrapper, 'comment-bind'));
    const older = later();
    helpdesk.thread.mockReturnValueOnce(older.promise);
    document.dispatchEvent(new Event('visibilitychange'));
    await flush();
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/lamps' }) } });
    await byId(wrapper, 'publication-kind-link').trigger('mousedown', { button: 0 });
    await byId(wrapper, 'publication-url').setValue('https://shop.example.com/lamps');
    await press(byId(wrapper, 'publication-save'));
    older.resolve({ data: detail(1, [comment(1)]) });
    await flush();

    expect(byId(wrapper, 'comment-bind').attributes('data-binding')).toBe('link');
  });
});

describe('a thread that may not be answered', () => {
  it.each([
    ['administrator', 'permission', 'The helpdesk is not allowed to reply to these comments or moderate them.', ['inclamo_meta_comments']],
    ['agent', 'reconnect', 'Facebook no longer accepts the access', []],
  ])('tells an %s why, and who can help', async (role, problem, words, links) => {
    getters.getCurrentRole.value = role;
    await show(detail(1, [comment(1)], { answer: { allowed: false, problem } }));

    const notice = byId(wrapper, 'comment-not-allowed');
    expect(notice.text()).toContain(words);
    expect(notice.text()).toContain(role === 'agent' ? 'Ask an administrator to do it.' : 'Renew the access');
    expect(notice.findAll('[data-route]').map(link => link.attributes('data-route'))).toEqual(links);
  });

  it('says nothing while Meta has not said it', async () => {
    await show(detail(1, [comment(1)], { answer: { allowed: null, problem: 'unavailable' } }));

    expect(byId(wrapper, 'comment-not-allowed').exists()).toBe(false);
  });

  it('has no composer when nothing in it can be answered', async () => {
    await show(detail(1, [comment(1, { state: 'hidden' }), comment(2, { state: 'deleted', text: null })]));

    expect(byId(wrapper, 'comment-composer').exists()).toBe(false);
    expect(byId(wrapper, 'comment-no-target').text()).toBe('There is no comment to reply to.');
  });
});

describe('a comment without an answer from the helpdesk', () => {
  it('says that it is not known what became of the press', async () => {
    await show(detail(1, [comment(1)]));
    helpdesk.act.mockRejectedValueOnce(new Error('Network Error'));
    helpdesk.thread.mockRejectedValue(refusal(500));
    await pressIn(wrapper, 1, 'comment-hide');

    expect(byId(item(wrapper, 1), 'comment-refusal').text()).toContain('The helpdesk did not answer, so it is not known whether this was done.');
  });
});
