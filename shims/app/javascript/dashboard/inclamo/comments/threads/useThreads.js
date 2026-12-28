// The threads on screen: the list for the chosen filter, account and text,
// page by page, and the one that is open. Both follow the helpdesk while the
// page is visible, without disturbing what the person is doing.
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue';
import { useAlert } from 'dashboard/composables';
import { publicationKey } from '../../publications/publication';
import { codeOf, hasAi as isWithAi, threadsApi } from './threads';
import { t } from '../../i18n';

const FOLLOW_MS = 15_000;
const SEARCH_DELAY = 300;
const EVERYTHING = { filter: 'all', source: '', query: '' };
const NOBODY = { all: 0, needs_reply: 0, drafts: 0, handed: 0, answered: 0, hidden: 0 };
// What only an account with an AI service has.
const OF_THE_AI = ['drafts', 'handed'];

export function useThreads(accountId) {
  const filters = reactive({ ...EVERYTHING });
  const threads = ref([]);
  const counts = ref(NOBODY);
  // Null until the helpdesk has said which accounts are set up.
  const sources = ref(null);
  // Whether the member had some here and has none any more.
  const lost = ref(false);
  // Whether the account has an AI service for comments. Each thread says
  // so; an empty list says nothing, and what was known goes on.
  const hasAi = ref(false);
  const next = ref(null);
  // 'list' or 'more': what is being read for the person.
  const loading = ref('');
  // { at: 'list' | 'more' | 'refresh', text }
  const failed = ref(null);
  const refreshing = ref(false);
  const openId = ref(null);
  const thread = ref(null);
  // Why the open thread is not on screen, or no longer true.
  const threadFailed = ref('');
  const filtered = computed(() => filters.filter !== 'all' || Boolean(filters.source || filters.query.trim()));

  // What the list on screen, or the one on its way there, was asked for. A text
  // still being typed is not in it yet.
  let question = { ...EVERYTHING };
  let asked = 0;
  let owed = false;
  let read = 0;
  // { since, done }: the reading of the open thread that is under way.
  let reading = null;
  let searching = null;
  let following = null;
  let running = null;
  let left = false;

  // `more`: the next page. `quiet`: the person did not ask, so nothing says that
  // it is being read; the question stays the same, and so does the length of the
  // list, whose further pages may hold something else by now too.
  const load = async ({ more = false, quiet = false } = {}) => {
    asked += 1;
    const mine = asked;
    if (!quiet && !more) {
      clearTimeout(searching);
      question = { filter: filters.filter, source: filters.source, query: filters.query.trim() };
    }
    const asking = question;
    if (!quiet) {
      loading.value = more ? 'more' : 'list';
      failed.value = null;
    }
    try {
      const wanted = quiet ? threads.value.length : 0;
      const found = [];
      let data = { next: more ? next.value : undefined };
      do {
        // Each page begins where the one before it ends.
        // eslint-disable-next-line no-await-in-loop
        ({ data } = await threadsApi.list({ ...asking, cursor: data.next }));
        // An answer to an earlier question is dropped.
        if (mine !== asked) return;
        found.push(...data.threads);
      } while (data.next && found.length < wanted);
      const listed = new Set(found.map(({ id }) => id));
      threads.value = more ? [...threads.value.filter(({ id }) => !listed.has(id)), ...found] : found;
      next.value = data.next;
      counts.value = data.counts;
      if (found.length) hasAi.value = found.some(isWithAi);
      if (!hasAi.value && OF_THE_AI.includes(filters.filter)) filters.filter = 'all';
      lost.value = !data.sources.length && (lost.value || Boolean(sources.value?.length));
      sources.value = data.sources;
      if (failed.value?.at !== 'refresh') failed.value = null;
    } catch (error) {
      if (mine !== asked) return;
      if (codeOf(error) === 'not_found' && asking.source) {
        // The member lost this account meanwhile; the rest is still theirs.
        useAlert(t('PUBLICATIONS.SOURCE_LOST'));
        filters.source = '';
        return;
      }
      if (quiet) return;
      if (!more) {
        threads.value = [];
        next.value = null;
      }
      const words = codeOf(error) === 'not_offered' ? 'COMMENTS.ERRORS.not_offered' : `COMMENT_THREADS.${more ? 'MORE_FAILED' : 'FAILED'}`;
      failed.value = { at: more ? 'more' : 'list', text: t(words) };
    } finally {
      if (mine === asked) loading.value = '';
      if (mine === asked && owed) {
        owed = false;
        load({ quiet: true });
      }
    }
  };
  // The list as it is now. What the person has asked for is read first.
  const follow = () => {
    if (loading.value) owed = true;
    else load({ quiet: true });
  };

  // A reading that brings nothing new changes nothing on screen.
  const put = fresh => {
    threadFailed.value = '';
    if (JSON.stringify(fresh) !== JSON.stringify(thread.value)) thread.value = fresh;
  };
  const askForThread = async id => {
    read += 1;
    const mine = read;
    try {
      const { data } = await threadsApi.thread(id);
      if (mine === read) put(data);
      return mine === read;
    } catch (error) {
      if (mine !== read) return false;
      if (error.response?.status === 404) threadFailed.value = 'gone';
      else if (!thread.value) threadFailed.value = 'failed';
      return false;
    }
  };
  // Resolves with whether the thread is on screen as the helpdesk has it now.
  // `join`: one that is being read already will do, for whoever only looks
  // whether anything is new. Asked anew each time, a helpdesk slower than that
  // would never be heard. One that has been under way for long may be lost.
  const readThread = ({ join = false } = {}) => {
    if (!openId.value) return Promise.resolve(false);
    if (!join || !reading || Date.now() - reading.since > FOLLOW_MS) {
      const mine = { since: Date.now(), done: askForThread(openId.value) };
      reading = mine;
      mine.done.then(() => {
        if (reading === mine) reading = null;
      });
    }
    return reading.done;
  };
  const open = id => {
    openId.value = id;
    if (thread.value?.id !== id) thread.value = null;
    threadFailed.value = '';
    return readThread();
  };
  // The thread as an action has left it. What was asked before that is older.
  const took = fresh => {
    if (fresh.id === openId.value) {
      read += 1;
      put(fresh);
    }
    follow();
  };
  // The choice for the publication of the open thread, as its editor tells it.
  const chose = (publication, binding) => {
    const { post } = thread.value || {};
    if (!post || publicationKey(post.publication) !== publicationKey(publication)) return;
    read += 1;
    thread.value = { ...thread.value, post: { ...post, publication: { ...post.publication, binding } } };
  };

  const askMeta = async source => {
    refreshing.value = true;
    if (failed.value?.at === 'refresh') failed.value = null;
    const before = Object.fromEntries((sources.value || []).map(one => [one.id, one.refreshed_at]));
    let answered = [];
    try {
      answered = (await threadsApi.refresh(source)).data.sources;
    } catch (error) {
      failed.value = { at: 'refresh', text: t('COMMENT_THREADS.REFRESH_FAILED') };
    }
    let shown = false;
    if (!left) {
      follow();
      shown = await readThread();
    }
    refreshing.value = false;
    running = null;
    // While somebody else has the comments of a source read, the helpdesk waits
    // for a moment and otherwise answers that they could not be read.
    return shown ? answered.filter(one => !one.problem && one.refreshed_at > (before[one.id] || '')).map(({ id }) => id) : [];
  };
  // Asks Meta for new comments, once at a time, then shows what has come.
  // Resolves with the sources whose comments were read for it, and are shown.
  const refresh = (source = filters.source) => {
    running = running || askMeta(source);
    return running;
  };

  const clearFilters = () => Object.assign(filters, EVERYTHING);

  watch(
    [accountId, () => filters.filter, () => filters.source],
    async ([account], [previous]) => {
      const entered = account !== previous;
      if (entered) {
        clearFilters();
        openId.value = null;
        thread.value = null;
        threads.value = [];
        sources.value = null;
        lost.value = false;
        hasAi.value = false;
      }
      await load();
      // Only on entering: later on the helpdesk asks Meta by itself.
      if (entered && sources.value?.length) refresh();
    },
    { immediate: true }
  );
  watch(
    () => filters.query,
    () => {
      clearTimeout(searching);
      searching = setTimeout(() => filters.query.trim() !== question.query && load(), SEARCH_DELAY);
    }
  );

  const followAll = () => {
    // A refresh ends with the same.
    if (document.hidden || refreshing.value) return;
    follow();
    if (threadFailed.value !== 'gone') readThread({ join: true });
  };
  onMounted(() => {
    following = setInterval(followAll, FOLLOW_MS);
    document.addEventListener('visibilitychange', followAll);
  });
  onBeforeUnmount(() => {
    left = true;
    clearTimeout(searching);
    clearInterval(following);
    document.removeEventListener('visibilitychange', followAll);
    asked += 1;
    read += 1;
  });

  return { filters, filtered, threads, counts, sources, lost, hasAi, next, loading, failed, refreshing, openId, thread, threadFailed, load, open, readThread, took, chose, refresh, clearFilters };
}
