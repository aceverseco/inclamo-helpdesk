// The drafts of the AI agent that wait for a person, page by page and the oldest
// first. One that was decided about stays in its place and says what became of
// it, also when somebody else did it: a draft must not vanish from under a
// person who reads or changes it.
import { ref } from 'vue';
import { commentsApi } from './api';

// So many decided ones stay on screen, the last ones.
const KEPT = 20;

export function useDrafts() {
  const drafts = ref([]);
  const cursor = ref(null);
  // loading, ready or failed.
  const state = ref('loading');
  const adding = ref(false);
  const addingFailed = ref(false);
  // Decided since the page was opened, by id, in the order that was seen.
  const settled = new Map();
  let asked = 0;

  const keep = proposal => {
    settled.delete(proposal.id);
    if (proposal.state !== 'draft') settled.set(proposal.id, proposal);
    while (settled.size > KEPT) settled.delete(settled.keys().next().value);
    drafts.value = drafts.value.map(one => (one.id === proposal.id ? proposal : one));
  };

  // A decision made here. A list that was asked for before it is out of date.
  const settle = proposal => {
    asked += 1;
    keep(proposal);
  };

  // What became of drafts that are not listed any more, and of those decided here
  // that were still on their way. One whose conversation is gone is not found.
  const learn = async proposals => {
    const conversations = [...new Set(proposals.map(one => one.conversation_id).filter(Boolean))];
    const answers = await Promise.allSettled(conversations.map(id => commentsApi.proposals(id)));
    const known = answers.flatMap(answer => answer.value?.data.proposals || []);
    return proposals.map(one => known.find(({ id }) => id === one.id)).filter(one => one && one.state !== 'draft');
  };

  // As many pages as are on screen.
  const readAgain = async () => {
    asked += 1;
    const ticket = asked;
    const shown = drafts.value.filter(one => !settled.has(one.id));
    try {
      const waiting = [];
      let after;
      do {
        // One page says where the next one starts.
        // eslint-disable-next-line no-await-in-loop
        const { data } = await commentsApi.drafts(after);
        if (ticket !== asked) return;
        waiting.push(...data.drafts);
        after = data.page?.has_more ? data.page.cursor : null;
      } while (after && waiting.length < shown.length);

      const ids = new Set(waiting.map(one => one.id));
      // Those after the last one that was read may wait still.
      const last = after ? Number(after) : Infinity;
      const gone = shown.filter(one => !ids.has(one.id) && one.id <= last);
      const onTheirWay = [...settled.values()].filter(one => one.state === 'taken');
      const learned = await learn([...gone, ...onTheirWay]);
      if (ticket !== asked) return;
      learned.forEach(keep);
      // One decided about here may be a draft again: the platform did not take it.
      ids.forEach(id => settled.delete(id));
      drafts.value = [...waiting, ...settled.values()].sort((one, other) => one.id - other.id);
      cursor.value = after;
      state.value = 'ready';
    } catch {
      // A failed refresh keeps what is on screen.
      if (ticket === asked && state.value !== 'ready') state.value = 'failed';
    }
  };

  const load = () => {
    drafts.value = [];
    settled.clear();
    cursor.value = null;
    state.value = 'loading';
    addingFailed.value = false;
    return readAgain();
  };

  const more = async () => {
    if (adding.value || !cursor.value) return;
    asked += 1;
    const ticket = asked;
    adding.value = true;
    addingFailed.value = false;
    try {
      const { data } = await commentsApi.drafts(cursor.value);
      if (ticket !== asked) return;
      const known = new Set(drafts.value.map(one => one.id));
      drafts.value = [...drafts.value, ...data.drafts.filter(one => !known.has(one.id))];
      cursor.value = data.page?.has_more ? data.page.cursor : null;
    } catch {
      if (ticket === asked) addingFailed.value = true;
    } finally {
      adding.value = false;
    }
  };

  const refresh = () => (adding.value || state.value === 'loading' ? undefined : readAgain());

  return { drafts, cursor, state, adding, addingFailed, load, refresh, more, settle };
}
