// The questions and reviews on screen: the list for the chosen filters, page by
// page, and the one that is open. Both follow the helpdesk while the page is
// visible, without disturbing what the person is doing, as the comments do
// (comments/threads/useThreads.js).
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue';
import { publicTextsApi } from './publicTexts';
import { t } from '../i18n';

const FOLLOW_MS = 15_000;
// What waits is shown first, the longest waiting at the top.
const AT_FIRST = { waiting: true, kind: '', shop: '' };
const EVERYTHING = { waiting: false, kind: '', shop: '' };

export function usePublicTexts(accountId) {
  const filters = reactive({ ...AT_FIRST });
  const entries = ref([]);
  // How many wait of those the other filters let through.
  const waiting = ref(0);
  // Null until the helpdesk has said which shops there are.
  const shops = ref(null);
  const next = ref(null);
  // 'list' or 'more': what is being read for the person.
  const loading = ref('');
  // { at: 'list' | 'more', text }
  const failed = ref(null);
  const openId = ref(null);
  const entry = ref(null);
  // Why the open entry is not on screen ('failed'), or no longer true ('gone').
  const entryFailed = ref('');
  const filtered = computed(() => Boolean(filters.waiting || filters.kind || filters.shop));

  let asked = 0;
  let read = 0;
  let following = null;

  // `more`: the next page. `quiet`: the person did not ask, so nothing says that
  // it is being read, and the list stays as long as it is.
  const load = async ({ more = false, quiet = false } = {}) => {
    asked += 1;
    const mine = asked;
    if (!quiet) {
      loading.value = more ? 'more' : 'list';
      failed.value = null;
    }
    try {
      const wanted = quiet ? entries.value.length : 0;
      const found = [];
      let data = { next: more ? next.value : undefined };
      do {
        // Each page begins where the one before it ends.
        // eslint-disable-next-line no-await-in-loop
        ({ data } = await publicTextsApi.list({ ...filters, cursor: data.next }));
        // An answer to an earlier question is dropped.
        if (mine !== asked) return;
        found.push(...data.entries);
      } while (data.next && found.length < wanted);
      const listed = new Set(found.map(({ id }) => id));
      entries.value = more ? [...entries.value.filter(({ id }) => !listed.has(id)), ...found] : found;
      next.value = data.next;
      waiting.value = data.waiting;
      shops.value = data.shops;
      failed.value = null;
    } catch (error) {
      if (mine !== asked || quiet) return;
      if (!more) {
        entries.value = [];
        next.value = null;
      }
      failed.value = { at: more ? 'more' : 'list', text: t(`PUBLIC_TEXTS.${more ? 'MORE_FAILED' : 'FAILED'}`) };
    } finally {
      if (mine === asked) loading.value = '';
    }
  };
  // The list as it is now, unless the person waits for one already.
  const follow = () => {
    if (!loading.value) load({ quiet: true });
  };

  const readEntry = async () => {
    const id = openId.value;
    if (!id) return;
    read += 1;
    const mine = read;
    try {
      const { data } = await publicTextsApi.entry(id);
      if (mine !== read) return;
      entryFailed.value = '';
      entry.value = data;
    } catch (error) {
      if (mine !== read) return;
      if (error.response?.status === 404) entryFailed.value = 'gone';
      else if (!entry.value) entryFailed.value = 'failed';
    }
  };
  const open = id => {
    openId.value = id;
    if (entry.value?.id !== id) entry.value = null;
    entryFailed.value = '';
    return readEntry();
  };
  // The entry as an answer has left it. What was asked before that is older.
  const took = fresh => {
    if (fresh.id === openId.value) {
      read += 1;
      entryFailed.value = '';
      entry.value = fresh;
    }
    follow();
  };

  const showAll = () => Object.assign(filters, EVERYTHING);

  watch(accountId, () => {
    Object.assign(filters, AT_FIRST);
    openId.value = null;
    entry.value = null;
    entries.value = [];
    shops.value = null;
  });
  watch([accountId, () => ({ ...filters })], () => load(), { immediate: true });

  const followAll = () => {
    if (document.hidden) return;
    follow();
    if (entryFailed.value !== 'gone') readEntry();
  };
  onMounted(() => {
    following = setInterval(followAll, FOLLOW_MS);
    document.addEventListener('visibilitychange', followAll);
  });
  onBeforeUnmount(() => {
    clearInterval(following);
    document.removeEventListener('visibilitychange', followAll);
    asked += 1;
    read += 1;
  });

  return { filters, filtered, entries, waiting, shops, next, loading, failed, openId, entry, entryFailed, load, open, readEntry, took, showAll };
}
