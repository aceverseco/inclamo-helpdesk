// A list that is read page by page: from the start again when something
// changed, and the next page when it is asked for. Only the latest answer is
// shown.
import { ref } from 'vue';

// read(after): a promise of { items, page: { has_more, cursor } }.
export function usePages(read) {
  const items = ref([]);
  const cursor = ref(null);
  // loading, ready, failed or gone (the list is not there, or not for the member).
  const state = ref('loading');
  const adding = ref(false);
  const addingFailed = ref(false);
  let asked = 0;
  let extended = false;

  const readFirst = async () => {
    asked += 1;
    const ticket = asked;
    try {
      const { items: first, page } = await read();
      if (ticket !== asked) return;
      // The pages read after the first stay on screen below it.
      const known = new Set(first.map(item => item.id));
      items.value = extended ? [...first, ...items.value.filter(item => !known.has(item.id))] : first;
      if (!extended) cursor.value = page?.has_more ? page.cursor : null;
      state.value = 'ready';
    } catch (error) {
      // A failed refresh keeps what is on screen.
      if (ticket === asked && state.value !== 'ready') state.value = error?.response?.status === 404 ? 'gone' : 'failed';
    }
  };

  const load = () => {
    items.value = [];
    cursor.value = null;
    state.value = 'loading';
    adding.value = false;
    addingFailed.value = false;
    extended = false;
    return readFirst();
  };

  const refresh = () => (adding.value || state.value === 'loading' ? undefined : readFirst());

  const more = async () => {
    if (adding.value || !cursor.value) return;
    asked += 1;
    const ticket = asked;
    adding.value = true;
    addingFailed.value = false;
    try {
      const { items: next, page } = await read(cursor.value);
      if (ticket !== asked) return;
      const known = new Set(items.value.map(item => item.id));
      items.value = [...items.value, ...next.filter(item => !known.has(item.id))];
      cursor.value = page?.has_more ? page.cursor : null;
      extended = true;
    } catch {
      if (ticket === asked) addingFailed.value = true;
    } finally {
      if (ticket === asked) adding.value = false;
    }
  };

  // Puts a changed item in the place of the one on screen.
  const replace = changed => {
    items.value = items.value.map(item => (item.id === changed.id ? { ...item, ...changed } : item));
  };

  return { items, cursor, state, adding, addingFailed, load, refresh, more, replace };
}
