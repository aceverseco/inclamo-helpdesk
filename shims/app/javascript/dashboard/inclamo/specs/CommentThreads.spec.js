// Comments: the list, what it is asked for, and how it follows the helpdesk.
import { ref } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { setLanguage } from '../i18n';
import { flush } from './helpers';
import { allById, byId, FACEBOOK, INSTAGRAM, later, refusal, teachDialog } from './publicationHelpers';
import { comment, counts, detail, instagramSource, page, press, refused, showPage, source, startHelpdesk, summary } from './threadHelpers';

const { getters, account } = vi.hoisted(() => ({ getters: {}, account: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));
vi.mock('vue-router', () => ({ onBeforeRouteLeave: () => {} }));

let helpdesk;
let wrapper;
let toasts;
let hiddenPage;

const show = async () => {
  wrapper = await showPage();
};
const cards = () => allById(wrapper, 'comment-thread');
const ids = () => cards().map(card => Number(card.attributes('data-thread')));
const card = id => wrapper.find(`[data-thread="${id}"][data-testid="comment-thread"]`);
const lastQuestion = () => helpdesk.list.mock.calls.at(-1)[0];
// Lets the clock run without waiting for it. The page has to begin under it
// when the intervals it sets are to run.
const pass = async ms => {
  await vi.advanceTimersByTimeAsync(ms);
};

beforeEach(() => {
  Object.assign(getters, { getCurrentRole: ref('agent'), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  hiddenPage = false;
  vi.spyOn(document, 'hidden', 'get').mockImplementation(() => hiddenPage);
  teachDialog();
  helpdesk = startHelpdesk();
  helpdesk.list.mockResolvedValue(page([summary(2), summary(1)]));
  helpdesk.thread.mockImplementation(async id => ({ data: detail(id, [comment(id)]) }));
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  vi.useRealTimers();
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  setLanguage('en');
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the list of comments', () => {
  it('shows a card for each shopper under a post, with what was said last and how it stands', async () => {
    helpdesk.list.mockResolvedValue(
      page([
        summary(4),
        summary(3, { author: { name: null }, network: 'instagram', status: 'answered', last_comment: { text: 'It is 40 cm high', attachment_type: null, own: true, state: 'visible' } }),
        summary(2, { status: 'hidden', last_comment: { text: null, attachment_type: 'photo', own: false, state: 'hidden' } }),
        summary(1, { status: 'none', last_comment: { text: null, attachment_type: null, own: false, state: 'deleted' } }),
      ])
    );
    await show();

    expect(ids()).toEqual([4, 3, 2, 1]);
    expect(card(4).text()).toMatch(/Maya Example.*Question 4.*Facebook.*Example Lamps.*Needs reply/s);
    expect(card(3).text()).toMatch(/Name not shown.*Store: It is 40 cm high.*Instagram.*Answered/s);
    expect(card(2).text()).toMatch(/Photo.*Hidden/s);
    expect(card(1).text()).toMatch(/Comment deleted/);
    expect(card(1).text()).not.toMatch(/Answered|Hidden|Needs reply/);
  });

  it('opens the latest thread at first, and another one when it is pressed', async () => {
    await show();
    expect(card(2).attributes('aria-current')).toBe('true');
    expect(byId(wrapper, 'comment-detail').attributes('data-thread')).toBe('2');

    await press(card(1));
    expect(card(2).attributes('aria-current')).toBeUndefined();
    expect(card(1).attributes('aria-current')).toBe('true');
    expect(byId(wrapper, 'comment-detail').attributes('data-thread')).toBe('1');
  });

  it('counts what each filter holds, and asks for the one that is pressed', async () => {
    helpdesk.list.mockResolvedValue(page([summary(2)], { counts: counts({ all: 9, needs_reply: 4, answered: 3, hidden: 2 }) }));
    await show();

    const filters = ['all', 'needs_reply', 'answered', 'hidden'].map(name => byId(wrapper, `comment-filter-${name}`));
    expect(filters.map(one => one.text())).toEqual(['All 9', 'Needs reply 4', 'Answered 3', 'Hidden 2']);
    expect(lastQuestion()).toEqual({ filter: 'all' });
    expect(byId(wrapper, 'comment-count').text()).toBe('9');

    await press(filters[1]);
    expect(lastQuestion()).toEqual({ filter: 'needs_reply' });
    expect(filters.map(one => one.attributes('aria-pressed'))).toEqual(['false', 'true', 'false', 'false']);
    expect(byId(wrapper, 'comment-count').text()).toBe('4');
  });

  it('offers a choice of accounts only where there are several', async () => {
    await show();
    expect(byId(wrapper, 'comment-source').exists()).toBe(false);
    wrapper.unmount();

    helpdesk.list.mockResolvedValue(page([summary(1)], { sources: [source(), instagramSource()] }));
    await show();
    const select = byId(wrapper, 'comment-source');
    expect(select.findAll('option').map(option => option.text())).toEqual(['All accounts', 'Example Lamps · Facebook', 'Example Lamps · Instagram']);
    await select.setValue(INSTAGRAM);
    await flush();
    expect(lastQuestion()).toEqual({ filter: 'all', source: INSTAGRAM });
  });

  it('goes back to all accounts when the chosen one is no longer the member’s', async () => {
    helpdesk.list.mockResolvedValue(page([summary(1)], { sources: [source(), instagramSource()] }));
    await show();
    helpdesk.list.mockRejectedValueOnce(refused(404, 'not_found'));
    await byId(wrapper, 'comment-source').setValue(INSTAGRAM);
    await flush();

    expect(toasts).toEqual(['This account is no longer available to you. All your accounts are shown.']);
    expect(lastQuestion()).toEqual({ filter: 'all' });
    expect(ids()).toEqual([1]);
  });

  it('searches once the person stops typing, and at once on Enter', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    const showing = show();
    await pass(1);
    await showing;
    const before = helpdesk.list.mock.calls.length;
    const search = byId(wrapper, 'comment-search');
    await search.setValue('la');
    await pass(299);
    await search.setValue(' lamp ');
    await pass(299);
    expect(helpdesk.list).toHaveBeenCalledTimes(before);
    await pass(1);
    expect(lastQuestion()).toEqual({ filter: 'all', query: 'lamp' });

    await search.setValue('mug');
    await search.trigger('keydown', { key: 'Enter' });
    await pass(300);
    expect(helpdesk.list).toHaveBeenCalledTimes(before + 2);
    expect(lastQuestion()).toEqual({ filter: 'all', query: 'mug' });
  });

  it.each([
    ['is answered', () => helpdesk.list.mockResolvedValueOnce(page([summary(9)], { next: 'c9' })), () => {
      expect(ids()).toEqual([9]);
      expect(byId(wrapper, 'comment-more').exists()).toBe(true);
    }],
    ['fails', () => helpdesk.list.mockRejectedValueOnce(refusal(500)), () => {
      expect(ids()).toEqual([]);
      expect(byId(wrapper, 'comment-list-failed').text()).toContain('The comments could not be loaded.');
    }],
  ])('searches also when the helpdesk is asked for the list in the pause before it, and the search %s', async (_, arrange, expectIt) => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    helpdesk.list.mockResolvedValue(page([summary(2), summary(1)], { next: 'c1' }));
    const showing = show();
    await pass(1);
    await showing;
    await byId(wrapper, 'comment-search').setValue('maya');
    helpdesk.list.mockClear();
    document.dispatchEvent(new Event('visibilitychange'));
    await pass(100);
    // Until the search the list on screen is the one that is followed.
    expect(helpdesk.list.mock.calls).toEqual([[{ filter: 'all' }]]);
    arrange();
    await pass(300);

    expect(lastQuestion()).toEqual({ filter: 'all', query: 'maya' });
    expectIt();
  });

  it('gives the next page of the list on screen while a search waits, and then searches', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    helpdesk.list.mockResolvedValue(page([summary(2)], { next: 'c1' }));
    const showing = show();
    await pass(1);
    await showing;
    await byId(wrapper, 'comment-search').setValue('maya');
    byId(wrapper, 'comment-more').element.click();
    await pass(1);
    expect(lastQuestion()).toEqual({ filter: 'all', cursor: 'c1' });
    await pass(300);

    expect(lastQuestion()).toEqual({ filter: 'all', query: 'maya' });
  });

  it('drops an answer to an earlier question', async () => {
    await show();
    const slow = later();
    helpdesk.list.mockReturnValueOnce(slow.promise);
    await press(byId(wrapper, 'comment-filter-answered'));
    helpdesk.list.mockResolvedValue(page([summary(7)]));
    await press(byId(wrapper, 'comment-filter-hidden'));
    slow.resolve(page([summary(5)]));
    await flush();

    expect(ids()).toEqual([7]);
  });

  it('adds the next page, each thread once', async () => {
    helpdesk.list.mockResolvedValue(page([summary(4), summary(3)], { next: 'c1' }));
    await show();
    helpdesk.list.mockResolvedValueOnce(page([summary(3), summary(2)]));
    await press(byId(wrapper, 'comment-more'));

    expect(lastQuestion()).toEqual({ filter: 'all', cursor: 'c1' });
    expect(ids()).toEqual([4, 3, 2]);
    expect(byId(wrapper, 'comment-more').exists()).toBe(false);
  });

  it('leads the keyboard to the first card that came with the last page, and leaves it at the button before', async () => {
    helpdesk.list.mockResolvedValue(page([summary(6)], { next: 'c1' }));
    await show();
    helpdesk.list.mockResolvedValueOnce(page([summary(5)], { next: 'c2' }));
    await press(byId(wrapper, 'comment-more'));
    expect(document.activeElement).toBe(byId(wrapper, 'comment-more').element);

    helpdesk.list.mockResolvedValueOnce(page([summary(4), summary(3)]));
    await press(byId(wrapper, 'comment-more'));
    expect(document.activeElement).toBe(card(4).element);
  });

  it('leads the keyboard to the last card when the last page brings none', async () => {
    helpdesk.list.mockResolvedValue(page([summary(6)], { next: 'c1' }));
    await show();
    helpdesk.list.mockResolvedValueOnce(page([]));
    await press(byId(wrapper, 'comment-more'));

    expect(document.activeElement).toBe(card(6).element);
  });

  it('keeps the cards when the next page cannot be read, and lets it be asked for again', async () => {
    helpdesk.list.mockResolvedValue(page([summary(4)], { next: 'c1' }));
    await show();
    helpdesk.list.mockRejectedValueOnce(refusal(500));
    await press(byId(wrapper, 'comment-more'));
    expect(ids()).toEqual([4]);
    expect(wrapper.text()).toContain('More comments could not be loaded');

    helpdesk.list.mockResolvedValueOnce(page([summary(2)]));
    await press(byId(wrapper, 'comment-more'));
    expect(ids()).toEqual([4, 2]);
    expect(wrapper.text()).not.toContain('More comments could not be loaded');
  });

  it('says that it could not be read, and reads it again', async () => {
    helpdesk.list.mockRejectedValueOnce(refusal(500));
    await show();
    const alert = byId(wrapper, 'comment-list-failed');
    expect(alert.text()).toContain('The comments could not be loaded.');
    expect(byId(wrapper, 'comment-threads-empty').exists()).toBe(false);
    expect(helpdesk.refresh).not.toHaveBeenCalled();

    await press(alert.find('button'));
    expect(ids()).toEqual([2, 1]);
    expect(byId(wrapper, 'comment-list-failed').exists()).toBe(false);
  });

  it('says that comments are not offered to the account, opened by its address', async () => {
    helpdesk.list.mockRejectedValue(refused(404, 'not_offered'));
    await show();

    expect(byId(wrapper, 'comment-list-failed').text()).toContain('Comments are not available in this account yet.');
  });

  it('says why it is empty: nothing yet, or nothing under these filters', async () => {
    helpdesk.list.mockResolvedValue(page([]));
    await show();
    expect(byId(wrapper, 'comment-threads-empty').text()).toBe('No comments yet. New comments under your posts and Reels will appear here.');
    expect(byId(wrapper, 'comment-no-thread').text()).toBe('Choose a shopper to see the comments.');

    await press(byId(wrapper, 'comment-filter-hidden'));
    const empty = byId(wrapper, 'comment-threads-empty');
    expect(empty.text()).toContain('No comments match these filters.');
    await press(empty.find('button'));
    expect(lastQuestion()).toEqual({ filter: 'all' });
  });

  it.each([
    ['administrator', 'Comments are not set up for any Facebook Page or Instagram account yet.', ['inclamo_meta_comments']],
    ['agent', 'Comments are not set up for any account you work with. Ask an administrator to set them up.', []],
  ])('tells an %s what to do where nothing is set up, and asks Meta nothing', async (role, words, links) => {
    getters.getCurrentRole.value = role;
    helpdesk.list.mockResolvedValue(page([], { sources: [] }));
    await show();

    const empty = byId(wrapper, 'comments-not-set-up');
    expect(empty.text()).toContain(words);
    expect(empty.findAll('[data-route]').map(link => link.attributes('data-route'))).toEqual(links);
    expect(helpdesk.refresh).not.toHaveBeenCalled();
  });

  it.each([
    ['administrator', 'Renew the access', ['inclamo_meta_comments']],
    ['agent', 'Ask an administrator to do it.', []],
  ])('tells an %s which account gives no comments, and who can help', async (role, words, links) => {
    getters.getCurrentRole.value = role;
    helpdesk.list.mockResolvedValue(page([summary(1)], { sources: [source({ problem: 'permission' }), instagramSource({ problem: 'rate_limited' }), source({ id: 'facebook:11', name: 'Outlet' })] }));
    await show();

    const problems = allById(wrapper, 'comment-source-problem');
    expect(problems.map(one => [one.attributes('data-source'), one.attributes('data-problem')])).toEqual([[FACEBOOK, 'permission'], [INSTAGRAM, 'rate_limited']]);
    expect(problems[0].text()).toContain('Facebook does not let the helpdesk read the comments of “Example Lamps”');
    expect(problems[0].text()).toContain(words);
    expect(problems[0].findAll('[data-route]').map(link => link.attributes('data-route'))).toEqual(links);
    // It passes by itself: nobody is sent anywhere.
    expect(problems[1].text()).not.toMatch(/administrator|Renew/);
    expect(ids()).toEqual([1]);
  });

  it('gives the way back to the card on a narrow screen', async () => {
    await show();
    await press(card(1));
    const back = byId(wrapper, 'comment-back');
    expect(back.attributes('aria-label')).toBe('Back to the list');
    await press(back);

    expect(document.activeElement).toBe(card(1).element);
    expect(byId(wrapper, 'comment-detail').attributes('data-thread')).toBe('1');
  });

  it('is said in Ukrainian too', async () => {
    setLanguage('uk');
    helpdesk.list.mockResolvedValue(page([summary(1, { author: { name: null } })], { sources: [source({ problem: 'reconnect' })] }));
    await show();

    expect(wrapper.find('h1').text()).toBe('Коментарі');
    expect(card(1).text()).toMatch(/Ім’я не показано.*Потрібна відповідь/s);
    expect(byId(wrapper, 'comment-source-problem').text()).toContain('Попросіть адміністратора зробити це.');
    expect(wrapper.html()).not.toContain('COMMENT_THREADS.');
  });
});

describe('new comments', () => {
  it('are asked of Meta once on opening, and shown when they have come', async () => {
    const answered = later();
    helpdesk.refresh.mockReturnValue(answered.promise);
    await show();
    expect(helpdesk.refresh.mock.calls).toEqual([[undefined]]);
    expect(ids()).toEqual([2, 1]);
    expect(byId(wrapper, 'comment-refresh').attributes('aria-busy')).toBe('true');

    helpdesk.list.mockResolvedValue(page([summary(3), summary(2), summary(1)]));
    answered.resolve({ data: { sources: [] } });
    await flush();
    expect(ids()).toEqual([3, 2, 1]);
    expect(byId(wrapper, 'comment-refresh').attributes('aria-busy')).toBe('false');
    // What the person reads stays open.
    expect(byId(wrapper, 'comment-detail').attributes('data-thread')).toBe('2');
  });

  it('are asked for by the button, of the chosen account, once however often it is pressed', async () => {
    helpdesk.list.mockResolvedValue(page([summary(1)], { sources: [source(), instagramSource()] }));
    await show();
    await byId(wrapper, 'comment-source').setValue(INSTAGRAM);
    await flush();
    helpdesk.refresh.mockClear();
    const answered = later();
    helpdesk.refresh.mockReturnValue(answered.promise);
    await press(byId(wrapper, 'comment-refresh'));
    await press(byId(wrapper, 'comment-refresh'));

    expect(helpdesk.refresh.mock.calls).toEqual([[INSTAGRAM]]);
    answered.resolve({ data: { sources: [] } });
    await flush();
  });

  it('are not said to have come when Meta could not be asked', async () => {
    helpdesk.refresh.mockRejectedValueOnce(refusal(502));
    await show();
    expect(byId(wrapper, 'comment-list-failed').text()).toBe('Meta could not be asked for new comments. Try again a little later.');
    expect(ids()).toEqual([2, 1]);

    await press(byId(wrapper, 'comment-refresh'));
    expect(byId(wrapper, 'comment-list-failed').exists()).toBe(false);
  });
});

describe('the page while it is open', () => {
  const start = async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await show();
    helpdesk.list.mockClear();
    helpdesk.thread.mockClear();
    helpdesk.refresh.mockClear();
  };

  it('asks the helpdesk again every 15 seconds, for the list and the open thread, and Meta never', async () => {
    await start();
    helpdesk.list.mockResolvedValue(page([summary(3), summary(2)]));
    helpdesk.thread.mockResolvedValue({ data: detail(2, [comment(2), comment(8, { text: 'And the price?' })]) });
    await pass(14_999);
    expect(helpdesk.list).not.toHaveBeenCalled();
    await pass(1);
    await flush();

    expect(helpdesk.list.mock.calls).toEqual([[{ filter: 'all' }]]);
    expect(helpdesk.thread.mock.calls).toEqual([[2]]);
    expect(ids()).toEqual([3, 2]);
    expect(byId(wrapper, 'comment-detail').text()).toContain('And the price?');
    expect(helpdesk.refresh).not.toHaveBeenCalled();
    // Nobody waits for it, so nothing blinks.
    expect(wrapper.find('[aria-busy="true"]').exists()).toBe(false);
  });

  it('asks nothing while it is out of sight, and at once when it is back', async () => {
    await start();
    hiddenPage = true;
    await pass(60_000);
    expect(helpdesk.list).not.toHaveBeenCalled();

    hiddenPage = false;
    document.dispatchEvent(new Event('visibilitychange'));
    await flush();
    expect(helpdesk.list).toHaveBeenCalledTimes(1);
  });

  it('asks nothing after it was left', async () => {
    await start();
    wrapper.unmount();
    await pass(30_000);

    expect(helpdesk.list).not.toHaveBeenCalled();
    expect(helpdesk.thread).not.toHaveBeenCalled();
  });

  it('keeps everything on screen when the helpdesk does not answer', async () => {
    await start();
    helpdesk.list.mockRejectedValue(refusal(500));
    helpdesk.thread.mockRejectedValue(refusal(500));
    await pass(15_000);
    await flush();

    expect(ids()).toEqual([2, 1]);
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    expect(byId(wrapper, 'comment-detail').exists()).toBe(true);
  });

  // The list as the helpdesk has it now, two threads to a page.
  const holds = (threads, overrides = {}) =>
    helpdesk.list.mockImplementation(async ({ cursor }) => {
      const from = cursor ? threads.findIndex(one => `after ${one.id}` === cursor) + 1 : 0;
      const shown = threads.slice(from, from + 2);
      return page(shown, { next: from + 2 < threads.length ? `after ${shown.at(-1).id}` : null, ...overrides });
    });

  it('reads the further pages again too, and goes on from their end', async () => {
    holds([summary(6), summary(5), summary(4), summary(3), summary(2)]);
    await start();
    await press(byId(wrapper, 'comment-more'));
    expect(ids()).toEqual([6, 5, 4, 3]);

    // 5 was answered and left; 7 is new.
    holds([summary(7), summary(6), summary(4), summary(3), summary(2)]);
    await pass(15_000);
    await flush();
    expect(ids()).toEqual([7, 6, 4, 3]);

    await press(byId(wrapper, 'comment-more'));
    expect(lastQuestion().cursor).toBe('after 3');
    expect(ids()).toEqual([7, 6, 4, 3, 2]);
    expect(byId(wrapper, 'comment-more').exists()).toBe(false);
  });

  it('reads one page while one is shown, however many there are', async () => {
    holds([summary(6), summary(5), summary(4), summary(3)]);
    await start();
    await pass(15_000);
    await flush();

    expect(helpdesk.list).toHaveBeenCalledTimes(1);
    expect(ids()).toEqual([6, 5]);
  });

  it('lets a card of a further page go once its thread no longer belongs there, and shows what the others hold now', async () => {
    const waiting = [summary(6), summary(5), summary(4), summary(3)];
    holds(waiting);
    helpdesk.thread.mockImplementation(async id => ({ data: detail(id, [comment(id)]) }));
    await start();
    await press(byId(wrapper, 'comment-filter-needs_reply'));
    await press(byId(wrapper, 'comment-more'));
    await press(card(4));
    // The answer to 4 takes it out of the filter; 3 was deleted by its author meanwhile.
    holds([waiting[0], waiting[1], summary(3, { status: 'none', last_comment: { text: null, attachment_type: null, own: false, state: 'deleted' } })]);
    helpdesk.act.mockResolvedValueOnce({ data: { thread: detail(4, [comment(4, { answered_at: '2026-12-23T10:00:00Z' })], { status: 'answered' }) } });
    await byId(wrapper, 'comment-text').setValue('It is 40 cm high');
    await press(byId(wrapper, 'comment-send'));

    expect(ids()).toEqual([6, 5, 3]);
    expect(card(3).text()).toContain('Comment deleted');
    expect(card(3).text()).not.toContain('Question 3');
  });

  it('keeps no card of an account the member has lost', async () => {
    const theirs = overrides => ({ source: INSTAGRAM, network: 'instagram', ...overrides });
    holds([summary(6), summary(5), summary(4, theirs()), summary(3)], { sources: [source(), instagramSource()] });
    await start();
    await press(byId(wrapper, 'comment-more'));
    expect(ids()).toEqual([6, 5, 4, 3]);
    holds([summary(6), summary(5), summary(3)]);
    await pass(15_000);
    await flush();

    expect(ids()).toEqual([6, 5, 3]);
  });

  it('says that the open thread is no longer the member’s, and leaves it to be read', async () => {
    await start();
    helpdesk.thread.mockRejectedValue(refused(404, 'not_found'));
    await pass(15_000);
    await flush();
    expect(byId(wrapper, 'comment-gone').text()).toBe('These comments are no longer available to you.');
    expect(byId(wrapper, 'comment-detail').text()).toContain('Question 2');

    helpdesk.thread.mockClear();
    await pass(15_000);
    await flush();
    expect(helpdesk.thread).not.toHaveBeenCalled();
  });
});

describe('a member who was taken out of the only inbox', () => {
  const start = async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await show();
  };
  const loseEverything = async () => {
    helpdesk.list.mockResolvedValue(page([], { sources: [] }));
    helpdesk.thread.mockRejectedValue(refused(404, 'not_found'));
    await pass(15_000);
    await flush();
  };

  it('keeps the open thread to be read, and the words being written, until they are discarded', async () => {
    await start();
    await byId(wrapper, 'comment-text').setValue('It is 40 cm high');
    await loseEverything();

    expect(byId(wrapper, 'comment-gone').text()).toBe('These comments are no longer available to you.');
    expect(byId(wrapper, 'comment-detail').text()).toContain('Question 2');
    expect(byId(wrapper, 'comment-text').element.value).toBe('It is 40 cm high');
    expect(ids()).toEqual([]);
    expect(byId(wrapper, 'comment-threads-empty').text()).toBe('The comments you worked with are no longer available to you. If you still need them, ask an administrator.');

    // The inbox is theirs again: the same card opens the same thread, and the words are still there.
    helpdesk.list.mockResolvedValue(page([summary(2), summary(1)]));
    helpdesk.thread.mockImplementation(async id => ({ data: detail(id, [comment(id)]) }));
    await pass(15_000);
    await flush();
    await press(card(2));
    expect(byId(wrapper, 'comment-confirm').exists()).toBe(false);
    expect(byId(wrapper, 'comment-gone').exists()).toBe(false);
    expect(byId(wrapper, 'comment-text').element.value).toBe('It is 40 cm high');
  });

  it('is not told that comments are not set up when no thread was open', async () => {
    helpdesk.list.mockResolvedValue(page([]));
    await start();
    await loseEverything();

    expect(byId(wrapper, 'comments-not-set-up').text()).toContain('The comments you worked with are no longer available to you.');
    expect(byId(wrapper, 'comments-not-set-up').text()).not.toContain('not set up');
  });
});

describe('a thread that cannot be opened', () => {
  it('is tried again after a passing failure', async () => {
    helpdesk.thread.mockRejectedValueOnce(refusal(500)).mockRejectedValueOnce(refusal(500));
    await show();
    const pane = byId(wrapper, 'comment-no-thread');
    expect(pane.text()).toContain('These comments could not be loaded.');

    await press(pane.find('button'));
    expect(byId(wrapper, 'comment-detail').exists()).toBe(true);
  });

  it('is said to be gone when it is', async () => {
    await show();
    helpdesk.thread.mockRejectedValueOnce(refused(404, 'not_found'));
    await press(card(1));

    expect(byId(wrapper, 'comment-no-thread').text()).toContain('These comments are no longer available to you.');
  });
});
