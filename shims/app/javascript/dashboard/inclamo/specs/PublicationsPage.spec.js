import { mount } from '@vue/test-utils';
import { nextTick } from 'vue';
import { emitter } from 'shared/helpers/mitt';
import { setLanguage } from '../i18n';
import PublicationsPage from '../publications/PublicationsPage.vue';
import { noteWithoutStore } from '../withoutStore';
import { flush, RouterLinkStub } from './helpers';
import { allById, answer, byId, CHECKED_AT, choice, dialogStubs, FACEBOOK, INSTAGRAM, later, product, publication, refusal, sources, startHelpdesk, teachDialog } from './publicationHelpers';

const { getters, account } = vi.hoisted(() => ({ getters: {}, account: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));

let helpdesk;
let wrapper;
let toasts;

const show = async () => {
  wrapper = mount(PublicationsPage, { global: { stubs: { ...dialogStubs, RouterLink: RouterLinkStub } }, attachTo: document.body });
  await flush();
  return wrapper;
};
const keys = () => allById(wrapper, 'publication-card').map(card => card.attributes('data-publication'));
const card = id => wrapper.find(`[data-publication="${FACEBOOK}/${id}"]`);
const picture = id => card(id).find('[data-testid="publication-open"]').element;
const lastQuestion = () => JSON.parse(JSON.stringify(helpdesk.publications.mock.calls.at(-1)[0]));
const click = async id => {
  await byId(wrapper, id).trigger('click');
  await flush();
};
// Lets the clock run without waiting for it.
const pass = async (ms, act = () => {}) => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  await act();
  await vi.advanceTimersByTimeAsync(ms);
  vi.useRealTimers();
  await flush();
};
const more = (cursor, searchedTo = null) => ({ page: { has_more: true, cursor, searched_to: searchedTo } });
const bindings = (list, overrides = {}) => ({ data: { bindings: list, has_more: false, checked_at: '2026-12-23T09:00:20.000000Z', ...overrides } });
const changedTo = (id, binding) => ({ source: FACEBOOK, publication_id: id, binding });

beforeEach(async () => {
  const { ref } = await import('vue');
  Object.assign(getters, { getCurrentRole: ref('administrator'), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  teachDialog();
  helpdesk = startHelpdesk();
  helpdesk.publications.mockResolvedValue(answer([publication('1'), publication('2')]));
  helpdesk.bindings.mockResolvedValue(bindings([]));
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper.unmount();
  setLanguage('en');
  vi.unstubAllGlobals();
});

describe('the gallery of publications', () => {
  it('lists what the helpdesk found, newest first as it gave them, with one request', async () => {
    await show();

    expect(keys()).toEqual(['facebook:10/1', 'facebook:10/2']);
    expect(helpdesk.publications).toHaveBeenCalledTimes(1);
    expect(lastQuestion()).toEqual({ binding: 'all' });
    expect(wrapper.find('h1').text()).toBe('Posts & Reels');
  });

  it('keeps two publications with the same words apart', async () => {
    helpdesk.publications.mockResolvedValue(
      answer([publication('1', { caption: 'Same', binding: choice({ revision: 1, url: 'https://shop.example.com/a' }) }), publication('2', { caption: 'Same' })])
    );
    await show();

    expect(card('1').attributes('data-binding')).toBe('link');
    expect(card('2').attributes('data-binding')).toBe('unbound');
  });

  it('asks anew for each filter, and shows which one is on', async () => {
    await show();
    helpdesk.publications.mockResolvedValue(answer([publication('7', { binding: choice({ revision: 1, product: product() }) })]));
    await click('publications-filter-product');

    expect(lastQuestion()).toEqual({ binding: 'product' });
    expect(keys()).toEqual(['facebook:10/7']);
    expect(['all', 'unbound', 'product', 'link'].map(one => byId(wrapper, `publications-filter-${one}`).attributes('aria-pressed'))).toEqual(['false', 'false', 'true', 'false']);
  });

  it('narrows the list to one account, named with its network', async () => {
    await show();
    const select = byId(wrapper, 'publications-source');
    expect(select.findAll('option').map(option => option.text())).toEqual(['All accounts', 'Example Lamps · Facebook', 'Example Lamps · Instagram']);

    await select.setValue(INSTAGRAM);
    await flush();
    expect(lastQuestion()).toEqual({ source: INSTAGRAM, binding: 'all' });
  });

  it('searches once the person stops typing, and at once on Enter', async () => {
    await show();
    await pass(299, async () => {
      await byId(wrapper, 'publications-search').setValue('la');
      await vi.advanceTimersByTimeAsync(299);
      await byId(wrapper, 'publications-search').setValue(' lamp ');
    });
    expect(helpdesk.publications).toHaveBeenCalledTimes(1);

    await pass(300, () => byId(wrapper, 'publications-search').setValue(' lamps '));
    expect(helpdesk.publications).toHaveBeenCalledTimes(2);
    expect(lastQuestion()).toEqual({ binding: 'all', query: 'lamps' });

    await pass(300, async () => {
      await byId(wrapper, 'publications-search').setValue('mug');
      await byId(wrapper, 'publications-search').trigger('keydown', { key: 'Enter' });
    });
    expect(helpdesk.publications).toHaveBeenCalledTimes(3);
    expect(lastQuestion()).toEqual({ binding: 'all', query: 'mug' });
  });

  it('adds the next page, each publication once, and leads the keyboard to the first new card', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1'), publication('2', { type: 'reel' })], more('c1')));
    await show();
    // Listed again among the posts, where Meta does not say it is a Reel.
    helpdesk.publications.mockResolvedValueOnce(answer([publication('2'), publication('3')]));
    await click('publications-more');

    expect(lastQuestion()).toEqual({ binding: 'all', cursor: 'c1' });
    expect(keys()).toEqual(['facebook:10/1', 'facebook:10/2', 'facebook:10/3']);
    expect(card('2').text()).toContain('Reel');
    expect(byId(wrapper, 'publications-more').exists()).toBe(false);
    expect(document.activeElement).toBe(picture('3'));
  });

  it('leaves the keyboard where the person has gone while the last page was on its way', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1')], more('c1')));
    await show();
    const last = later();
    helpdesk.publications.mockReturnValueOnce(last.promise);
    await click('publications-more');
    byId(wrapper, 'publications-search').element.focus();
    last.resolve(answer([publication('2')]));
    await flush();

    expect(keys()).toEqual(['facebook:10/1', 'facebook:10/2']);
    expect(document.activeElement).toBe(byId(wrapper, 'publications-search').element);
  });

  it('leads the keyboard to the last card when the last page brings nothing new', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1'), publication('2')], more('c1')));
    await show();
    helpdesk.publications.mockResolvedValueOnce(answer([publication('2')]));
    byId(wrapper, 'publications-more').element.focus();
    await click('publications-more');

    expect(document.activeElement).toBe(picture('2'));
  });

  it('does not move the list for the keyboard: the person may have scrolled away meanwhile', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1')], more('c1')));
    await show();
    helpdesk.publications.mockResolvedValueOnce(answer([publication('2')]));
    byId(wrapper, 'publications-more').element.focus();
    const focus = vi.spyOn(HTMLElement.prototype, 'focus');
    await click('publications-more');

    expect(focus.mock.calls).toEqual([[{ preventScroll: true }]]);
    expect(document.activeElement).toBe(picture('2'));
    focus.mockRestore();
  });

  // Until Meta gives a Reel its post id, its own record has the id of the video.
  it.each([
    ['its own record first', ['video', 'post']],
    ['its post first', ['post', 'video']],
  ])('shows a Reel that two answers list by two ids once, by the one a choice can be made for (%s)', async (_, order) => {
    const permalink = 'https://www.facebook.com/reel/9100/';
    const records = {
      video: publication('9100', { type: 'reel', ref: null, bindable: false, permalink }),
      post: publication('10_900', { type: 'reel', permalink }),
    };
    const other = publication('9200', { type: 'reel', ref: null, bindable: false, permalink: 'https://www.facebook.com/reel/9200/' });
    helpdesk.publications.mockResolvedValueOnce(answer([records[order[0]]], more('c1')));
    await show();
    helpdesk.publications.mockResolvedValueOnce(answer([records[order[1]], other]));
    await click('publications-more');

    expect(keys()).toEqual(['facebook:10/10_900', 'facebook:10/9200']);
    expect(card('10_900').find('[data-testid="publication-bind"]').exists()).toBe(true);
  });

  it('says how far a search has looked and goes on from there, not that nothing was found', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([], more('c1', '2026-10-01T12:00:00Z')));
    await show();
    expect(byId(wrapper, 'publications-empty').exists()).toBe(false);
    expect(wrapper.text()).toContain('Posts published since Oct 1, 2026 have been searched so far.');
    expect(byId(wrapper, 'publications-more').text()).toBe('Search older posts');

    helpdesk.publications.mockResolvedValueOnce(answer([]));
    await click('publications-more');
    expect(lastQuestion().cursor).toBe('c1');
    expect(byId(wrapper, 'publications-empty').exists()).toBe(true);
    expect(wrapper.text()).not.toContain('searched so far');
  });

  it('says so in Ukrainian with one full stop: a date there ends with one of its own', async () => {
    setLanguage('uk');
    helpdesk.publications.mockResolvedValue(answer([], more('c1', '2026-10-01T12:00:00Z')));
    await show();

    expect(wrapper.text()).toContain('Дописи від 1 жовт. 2026 р. і новіші вже переглянуто.');
    expect(wrapper.text()).not.toContain('..');
  });

  it('keeps the cards when the next page cannot be read, and lets it be asked for again', async () => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1')], more('c1')));
    await show();
    helpdesk.publications.mockRejectedValueOnce(refusal(500));
    await click('publications-more');

    expect(keys()).toEqual(['facebook:10/1']);
    expect(wrapper.find('[role="alert"]').text()).toContain('More posts could not be loaded');
    await click('publications-more');
    expect(lastQuestion().cursor).toBe('c1');
    expect(wrapper.find('[role="alert"]').exists()).toBe(false);
  });

  it('asks Meta again on Refresh, once however often it is pressed', async () => {
    await show();
    const answered = later();
    helpdesk.publications.mockReturnValue(answered.promise);
    await click('publications-refresh');
    await click('publications-refresh');

    expect(helpdesk.publications).toHaveBeenCalledTimes(2);
    expect(lastQuestion()).toEqual({ binding: 'all', fresh: 1 });
    // The cards stay to look at, marked as being read.
    expect(keys()).toHaveLength(2);
    expect(wrapper.find('[aria-busy="true"]').exists()).toBe(true);
    answered.resolve(answer([publication('9')]));
    await flush();
    expect(keys()).toEqual(['facebook:10/9']);
    expect(wrapper.find('[aria-busy="true"]').exists()).toBe(false);
  });

  it('drops an answer to an earlier question', async () => {
    const slow = later();
    helpdesk.publications.mockReturnValueOnce(slow.promise);
    await show();
    helpdesk.publications.mockResolvedValueOnce(answer([publication('7', { binding: choice({ revision: 1, url: 'https://shop.example.com' }) })]));
    await click('publications-filter-link');
    slow.resolve(answer([publication('1')]));
    await flush();

    expect(keys()).toEqual(['facebook:10/7']);
  });

  it('never shows cards of another question when the list cannot be read', async () => {
    await show();
    helpdesk.publications.mockRejectedValueOnce(refusal(500));
    await click('publications-refresh');
    expect(keys()).toHaveLength(2);
    expect(wrapper.find('[role="alert"]').text()).toContain('The posts could not be loaded.');

    helpdesk.publications.mockRejectedValueOnce(refusal(500));
    await click('publications-filter-link');
    expect(keys()).toEqual([]);
    expect(byId(wrapper, 'publications-empty').exists()).toBe(false);
    helpdesk.publications.mockResolvedValueOnce(answer([publication('7', { binding: choice({ revision: 1, url: 'https://shop.example.com' }) })]));
    await wrapper.find('[role="alert"] button').trigger('click');
    await flush();
    expect(lastQuestion()).toEqual({ binding: 'link' });
    expect(keys()).toEqual(['facebook:10/7']);
  });
});

describe('accounts that cannot be read', () => {
  const problem = id => wrapper.find(`[data-testid="publications-source-problem"][data-source="${id}"]`);

  it.each([
    ['reconnect', 'has to be connected again'],
    ['permission', 'every permission'],
  ])('say what has to be done about "%s" and by whom, beside the working accounts', async (status, words) => {
    helpdesk.publications.mockResolvedValue(answer([publication('5', { source: INSTAGRAM, network: 'instagram' })], { sources: sources({ facebook: { status } }) }));
    await show();

    expect(problem(FACEBOOK).attributes('data-status')).toBe(status);
    expect(problem(FACEBOOK).text()).toContain('Example Lamps');
    expect(problem(FACEBOOK).text()).toContain(words);
    // Nobody can log in with Facebook where it has no app (PublicationsReconnect.spec.js: where it has).
    expect(problem(FACEBOOK).text()).toContain('no Facebook app set up');
    expect(problem(FACEBOOK).find('a, button').exists()).toBe(false);
    expect(problem(INSTAGRAM).exists()).toBe(false);
    expect(byId(wrapper, 'publication-bind').exists()).toBe(true);

    getters.getCurrentRole.value = 'agent';
    await nextTick();
    expect(problem(FACEBOOK).text()).toContain('Ask an administrator');
    expect(problem(FACEBOOK).text()).not.toContain('Facebook app');
  });

  it.each(['rate_limited', 'unavailable'])('ask only for patience on "%s"', async status => {
    helpdesk.publications.mockResolvedValue(answer([], { sources: sources({ instagram: { status } }) }));
    await show();

    expect(problem(INSTAGRAM).text()).toContain('Refresh a little later');
    expect(problem(INSTAGRAM).find('a, button').exists()).toBe(false);
    expect(byId(wrapper, 'publications-empty').text()).toContain('Not every account could be read.');
  });

  it('are told from a Page whose posts were read and whose Reels were not', async () => {
    helpdesk.publications.mockResolvedValue(answer([publication('1')], { sources: sources({ facebook: { missing: ['reels'] } }) }));
    await show();

    expect(problem(FACEBOOK).text()).toBe('The Reels of “Example Lamps” could not be read. Its posts are shown.');
  });

  // What an answer says of a source: null for the lists it did not read.
  const then = async (first, second) => {
    helpdesk.publications.mockResolvedValueOnce(answer([publication('1')], { ...more('c1'), sources: sources(first) }));
    await show();
    helpdesk.publications.mockResolvedValueOnce(answer([publication('2')], { sources: sources(second) }));
    await click('publications-more');
  };

  it('stay named on the next page, which does not read them', async () => {
    await then({ instagram: { status: 'reconnect' } }, { instagram: { status: null, missing: null } });

    expect(problem(INSTAGRAM).attributes('data-status')).toBe('reconnect');
  });

  it('stay named when the next page reads only the Reels of a Page whose posts are refused', async () => {
    await then({ facebook: { status: 'permission' } }, { facebook: { status: null, missing: [] } });

    expect(problem(FACEBOOK).attributes('data-status')).toBe('permission');
  });

  it('are still said to miss their Reels when the next page reads only the posts', async () => {
    await then({ facebook: { missing: ['reels'] } }, { facebook: { missing: null } });

    expect(problem(FACEBOOK).text()).toContain('The Reels of “Example Lamps” could not be read.');
  });

  it('are no longer named once the next page has read what was missing', async () => {
    await then({ facebook: { missing: ['reels'] }, instagram: { status: 'rate_limited' } }, { facebook: { status: null, missing: [] }, instagram: { status: 'ok', missing: null } });

    expect(byId(wrapper, 'publications-source-problem').exists()).toBe(false);
  });

  it('are not named for what the first answer did not read', async () => {
    helpdesk.publications.mockResolvedValue(answer([publication('1')], { sources: sources({ facebook: { status: null, missing: null }, instagram: { missing: null } }) }));
    await show();

    expect(keys()).toEqual(['facebook:10/1']);
    expect(byId(wrapper, 'publications-source-problem').exists()).toBe(false);
  });
});

describe('an empty gallery', () => {
  const empty = () => byId(wrapper, 'publications-empty');

  it('shows an administrator how to connect a Page, and an agent whom to ask', async () => {
    helpdesk.publications.mockResolvedValue(answer([], { sources: [] }));
    await show();
    expect(empty().findComponent(RouterLinkStub).props('to')).toEqual({ name: 'settings_inbox_new', params: { accountId: 1 } });

    getters.getCurrentRole.value = 'agent';
    await nextTick();
    expect(empty().findComponent(RouterLinkStub).exists()).toBe(false);
    expect(empty().text()).toContain('Ask an administrator');
  });

  it('tells nothing published from nothing found, and takes the filters off', async () => {
    helpdesk.publications.mockResolvedValue(answer([]));
    await show();
    expect(empty().text()).toBe('Nothing has been published yet.');

    await click('publications-filter-link');
    expect(empty().text()).toContain('No posts match these filters.');
    await empty().find('button').trigger('click');
    await flush();
    expect(lastQuestion()).toEqual({ binding: 'all' });
  });

  it('does not come before the first answer', async () => {
    helpdesk.publications.mockReturnValue(later().promise);
    await show();

    expect(empty().exists()).toBe(false);
    expect(wrapper.text()).toContain('Loading posts…');
  });
});

describe('what a member may see', () => {
  it('goes back to all accounts, with a word, when the chosen one is no longer theirs', async () => {
    await show();
    helpdesk.publications.mockRejectedValueOnce(refusal(404, { error: 'source_not_found' }));
    await byId(wrapper, 'publications-source').setValue(FACEBOOK);
    await flush();

    expect(toasts).toEqual(['This account is no longer available to you. All your accounts are shown.']);
    expect(lastQuestion()).toEqual({ binding: 'all' });
    expect(byId(wrapper, 'publications-source').element.value).toBe('');
    expect(keys()).toHaveLength(2);
  });

  it('is asked anew, without what was shown, in another account', async () => {
    await show();
    await click('publications-filter-unbound');
    expect(keys()).toHaveLength(2);
    const answered = later();
    helpdesk.publications.mockReturnValue(answered.promise);
    account.id.value = 2;
    await flush();

    expect(keys()).toEqual([]);
    expect(lastQuestion()).toEqual({ binding: 'all' });
    answered.resolve(answer([publication('1')]));
    await flush();
    expect(keys()).toEqual(['facebook:10/1']);
  });
});

describe('a choice made here', () => {
  const link = 'https://shop.example.com/sale';
  const edit = async id => {
    helpdesk.binding.mockResolvedValue({ data: { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) } });
    card(id).find('[data-testid="publication-bind"]').element.focus();
    await card(id).find('[data-testid="publication-bind"]').trigger('click');
    await flush();
  };

  it('is one write, sends nothing, reaches its card and gives the keyboard back to it', async () => {
    await show();
    await edit('2');
    expect(byId(wrapper, 'publication-editor').text()).toContain('Caption of 2');
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 2, url: link }) } });
    await byId(wrapper, 'publication-url').setValue(link);
    await click('publication-save');

    expect(helpdesk.writes()).toEqual([['put', 'meta/binding', { publication: 'ref-2', revision: 1, url: link }]]);
    expect(card('2').attributes('data-binding')).toBe('link');
    expect(card('2').text()).toContain('shop.example.com/sale');
    expect(card('1').attributes('data-binding')).toBe('unbound');
    expect(helpdesk.publications).toHaveBeenCalledTimes(1);
    expect(byId(wrapper, 'publication-editor').exists()).toBe(false);
    expect(document.activeElement).toBe(card('2').find('[data-testid="publication-bind"]').element);
  });

  it('gives the keyboard back when it was given up', async () => {
    await show();
    await edit('1');
    await click('publication-cancel');

    expect(helpdesk.writes()).toEqual([]);
    expect(document.activeElement).toBe(card('1').find('[data-testid="publication-bind"]').element);
  });

  it('takes its card off a list it no longer fits, and the keyboard goes on from the card in its place, without a jump of the list', async () => {
    helpdesk.publications.mockResolvedValue(answer(['1', '2', '3'].map(id => publication(id, { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) }))));
    helpdesk.axios.delete.mockResolvedValue({ data: { binding: choice({ revision: 2 }) } });
    await show();
    await click('publications-filter-link');
    const focus = vi.spyOn(HTMLElement.prototype, 'focus');
    // The one after it, then the last one left, then none.
    for (const [removed, next] of [['2', () => picture('3')], ['3', () => picture('1')], ['1', () => wrapper.find('h1').element]]) {
      await edit(removed);
      await click('publication-remove');
      expect(card(removed).exists()).toBe(false);
      expect(document.activeElement).toBe(next());
      expect(focus).toHaveBeenLastCalledWith({ preventScroll: true });
    }
    focus.mockRestore();
  });

  it('is not undone by a list that was asked for before it', async () => {
    await show();
    await edit('1');
    const slow = later();
    helpdesk.publications.mockReturnValueOnce(slow.promise);
    await click('publications-refresh');
    helpdesk.axios.put.mockResolvedValue({ data: { binding: choice({ revision: 2, url: link }) } });
    await byId(wrapper, 'publication-url').setValue(link);
    await click('publication-save');
    slow.resolve(answer([publication('1', { binding: choice({ revision: 1, url: 'https://shop.example.com/old' }) })]));
    await flush();

    expect(card('1').text()).toContain('shop.example.com/sale');
  });
});

describe('choices others make', () => {
  const lamp = choice({ revision: 3, product: product() });
  // The page's own clock starts with the page.
  const showAt = async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await show();
  };
  const wait = async ms => {
    await vi.advanceTimersByTimeAsync(ms);
    await flush();
  };
  const hidden = value => vi.spyOn(document, 'hidden', 'get').mockReturnValue(value);
  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  it('reach the cards every 20 seconds, asked from the last answer, without a write or a new list', async () => {
    await showAt();
    await wait(19_000);
    expect(helpdesk.bindings).not.toHaveBeenCalled();
    helpdesk.bindings.mockResolvedValueOnce(bindings([changedTo('2', lamp), changedTo('404', lamp)]));
    await wait(1_000);

    expect(helpdesk.bindings).toHaveBeenLastCalledWith({ since: CHECKED_AT });
    expect(card('2').attributes('data-binding')).toBe('product');
    expect(card('2').text()).toContain('Brass lamp');
    expect(keys()).toEqual(['facebook:10/1', 'facebook:10/2']);
    await wait(20_000);
    expect(helpdesk.bindings).toHaveBeenLastCalledWith({ since: '2026-12-23T09:00:20.000000Z' });
    expect(helpdesk.publications).toHaveBeenCalledTimes(1);
    expect(helpdesk.writes()).toEqual([]);
  });

  it('are read to the end when there are more of them than one answer holds', async () => {
    await showAt();
    helpdesk.bindings
      .mockResolvedValueOnce(bindings([changedTo('1', lamp)], { has_more: true, checked_at: '2026-12-23T09:00:05.000000Z' }))
      .mockResolvedValueOnce(bindings([changedTo('2', lamp)]));
    await wait(20_000);

    expect(helpdesk.bindings.mock.calls.map(([params]) => params.since)).toEqual([CHECKED_AT, '2026-12-23T09:00:05.000000Z']);
    expect(card('2').attributes('data-binding')).toBe('product');
  });

  it('never put an older choice over a newer one', async () => {
    helpdesk.publications.mockResolvedValue(answer([publication('1', { binding: lamp })]));
    await showAt();
    helpdesk.bindings.mockResolvedValueOnce(bindings([changedTo('1', choice({ revision: 2, url: 'https://shop.example.com/old' }))]));
    await wait(20_000);

    expect(card('1').attributes('data-binding')).toBe('product');
  });

  it('take a card off a list it no longer fits, and an older one does not bring it back', async () => {
    await showAt();
    await click('publications-filter-unbound');
    helpdesk.bindings.mockResolvedValueOnce(bindings([changedTo('1', lamp)]));
    await wait(20_000);
    expect(keys()).toEqual(['facebook:10/2']);

    helpdesk.bindings.mockResolvedValueOnce(bindings([changedTo('1', choice({ revision: 2 }))]));
    await wait(20_000);
    await click('publications-refresh');
    expect(keys()).toEqual(['facebook:10/2']);
  });

  it('are not asked for while nobody looks, and at once when someone does again', async () => {
    await showAt();
    hidden(true);
    await wait(60_000);
    expect(helpdesk.bindings).not.toHaveBeenCalled();

    hidden(false);
    document.dispatchEvent(new Event('visibilitychange'));
    await flush();
    expect(helpdesk.bindings).toHaveBeenCalledTimes(1);
    // Back from another window beside the browser: the page was visible all along.
    window.dispatchEvent(new Event('focus'));
    await flush();
    expect(helpdesk.bindings).toHaveBeenCalledTimes(2);
  });

  it('are asked for again after a failure, from the same moment, and no more once the page is left', async () => {
    await showAt();
    helpdesk.bindings.mockRejectedValueOnce(refusal(500));
    await wait(20_000);
    await wait(20_000);
    expect(helpdesk.bindings.mock.calls.map(([params]) => params.since)).toEqual([CHECKED_AT, CHECKED_AT]);
    expect(keys()).toHaveLength(2);

    wrapper.unmount();
    expect(vi.getTimerCount()).toBe(0);
    window.dispatchEvent(new Event('focus'));
    expect(helpdesk.bindings).toHaveBeenCalledTimes(2);
  });
});

describe('the gallery of an account without a store', () => {
  const NO_CATALOGUE = { catalogue: { available: false, error: 'not_connected', missing_scopes: [] } };
  beforeEach(() => {
    account.id.value = 2;
    helpdesk.publications.mockResolvedValue(answer([publication('1')], NO_CATALOGUE));
    helpdesk.binding.mockResolvedValue({ data: { binding: choice() } });
  });

  it('offers a link for a post, and nobody is sent to connect a store', async () => {
    noteWithoutStore(2, true);
    await show();
    expect(byId(wrapper, 'publication-bind').text()).toContain('Link');

    await click('publication-bind');
    expect(byId(wrapper, 'publication-url').exists()).toBe(true);
    expect(byId(wrapper, 'publication-editor').text()).not.toMatch(/shopify|administrator/i);
  });

  it('is as every other once it has one', async () => {
    noteWithoutStore(2, false);
    await show();
    expect(byId(wrapper, 'publication-bind').text()).toContain('Product or link');

    await click('publication-bind');
    expect(byId(wrapper, 'publication-kind-product').exists()).toBe(true);
    expect(byId(wrapper, 'publication-catalogue-problem').text()).toContain('No Shopify store is connected');
  });
});
