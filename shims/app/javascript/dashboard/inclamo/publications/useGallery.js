// The gallery's list: the publications the helpdesk has found for the chosen
// source, choice and text, page by page, kept true to the choices made since.
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { useAlert } from 'dashboard/composables';
import { publicationsApi } from './publications';
import { choiceOf, publicationKey } from './publication';
import { useBindingUpdates } from './useBindingUpdates';
import { t } from '../i18n';

const SEARCH_DELAY = 300;
const EVERYTHING = { source: '', binding: 'all', query: '' };
const LAST_PAGE = { has_more: false, cursor: null, searched_to: null };

// The key a Reel has while Meta gives only the id of its video: the address of
// its post names that video.
const videoKey = ({ source, permalink }) => {
  const [, id] = permalink?.match(/\/reel\/([^/?#]+)/) || [];
  return id && publicationKey({ source, id });
};

// A page may repeat what an earlier one has shown: one card each. A Reel is
// listed among the posts too, and its own record says more, unless it does not
// know its post yet: then the post, for which something can be chosen, stands
// for both.
const merged = (shown, listed) => {
  const cards = new Map(shown.map(publication => [publicationKey(publication), publication]));
  listed.forEach(publication => {
    const key = publicationKey(publication);
    if (cards.get(key)?.type !== 'reel') cards.set(key, publication);
  });
  const all = [...cards.values()];
  const known = new Set(all.filter(({ bindable }) => bindable).map(videoKey));
  return all.filter(publication => publication.bindable || !known.has(publicationKey(publication)));
};

// A further page reads only the lists that have more, and null stands for what
// it did not read: that keeps what an earlier page has said of it.
const withEarlierState = (sources, earlier) =>
  sources.map(source => {
    const before = earlier.find(one => one.id === source.id);
    return { ...source, status: source.status ?? before?.status ?? null, missing: source.missing ?? before?.missing ?? [] };
  });

export function useGallery(accountId) {
  const filters = reactive({ ...EVERYTHING });
  const publications = ref([]);
  const sources = ref([]);
  const catalogue = ref(null);
  const page = ref(LAST_PAGE);
  // 'list' or 'more': what is being read, and what could not be.
  const loading = ref('');
  const failed = ref('');
  const checkedAt = ref(null);
  const filtered = computed(() => filters.binding !== 'all' || Boolean(filters.source || filters.query.trim()));

  // The newest choice seen of each publication: a list asked for before a
  // change may arrive after it.
  const newest = new Map();
  let shownFor = '';
  let askedText = '';
  let asked = 0;
  let timer = null;

  const fits = publication => filters.binding === 'all' || choiceOf(publication.binding) === filters.binding;
  const withNewest = publication => {
    const binding = newest.get(publicationKey(publication));
    return binding && binding.revision > publication.binding.revision ? { ...publication, binding } : publication;
  };

  const load = async ({ more = false, fresh = false } = {}) => {
    clearTimeout(timer);
    asked += 1;
    const mine = asked;
    const question = { source: filters.source, binding: filters.binding, query: filters.query.trim() };
    askedText = question.query;
    loading.value = more ? 'more' : 'list';
    failed.value = '';
    try {
      const { data } = await publicationsApi.list({ ...question, cursor: more ? page.value.cursor : undefined, fresh });
      // An answer to an earlier question is dropped.
      if (mine !== asked) return;
      publications.value = merged(more ? publications.value : [], data.publications.map(withNewest)).filter(fits);
      sources.value = withEarlierState(data.sources, more ? sources.value : []);
      page.value = data.page;
      catalogue.value = data.catalogue;
      shownFor = JSON.stringify(question);
      // Cards of the earlier pages were read earlier: changes are asked from there.
      if (!more) checkedAt.value = data.checked_at;
    } catch (error) {
      if (mine !== asked) return;
      if (error.response?.status === 404 && question.source) {
        // The member lost this source meanwhile; the rest is still theirs.
        useAlert(t('PUBLICATIONS.SOURCE_LOST'));
        publications.value = [];
        filters.source = '';
        return;
      }
      failed.value = more ? 'more' : 'list';
      // What is on screen may stay only while it answers the same question.
      if (shownFor !== JSON.stringify(question)) {
        publications.value = [];
        page.value = LAST_PAGE;
      }
    } finally {
      if (mine === asked) loading.value = '';
    }
  };

  // Puts a choice on its card; a card the filter no longer asks for leaves the list.
  const apply = (key, binding) => {
    if (newest.get(key)?.revision > binding.revision) return;
    newest.set(key, binding);
    publications.value = publications.value
      .map(publication => (publicationKey(publication) === key && publication.binding.revision <= binding.revision ? { ...publication, binding } : publication))
      .filter(fits);
  };

  const clearFilters = () => Object.assign(filters, EVERYTHING);

  watch(
    [accountId, () => filters.source, () => filters.binding],
    ([account], [previous]) => {
      if (previous !== undefined && account !== previous) {
        newest.clear();
        clearFilters();
        publications.value = [];
        sources.value = [];
        page.value = LAST_PAGE;
        checkedAt.value = null;
      }
      load();
    },
    { immediate: true }
  );
  watch(
    () => filters.query,
    () => {
      clearTimeout(timer);
      timer = setTimeout(() => filters.query.trim() !== askedText && load(), SEARCH_DELAY);
    }
  );
  onBeforeUnmount(() => {
    clearTimeout(timer);
    asked += 1;
  });

  useBindingUpdates({ since: checkedAt, apply: ({ source, publication_id: id, binding }) => apply(publicationKey({ source, id }), binding) });

  return { filters, filtered, publications, sources, catalogue, page, loading, failed, load, apply, clearFilters };
}
