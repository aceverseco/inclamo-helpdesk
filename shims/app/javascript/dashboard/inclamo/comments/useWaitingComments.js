// How many conversations of comments wait for a person, for the menu entry:
// null until it is known.
import { ref, watch } from 'vue';
import { commentsApi } from './api';
import { useCommentNews } from './news';
import { commentsOffered } from './state';

export function useWaitingComments(accountId) {
  const waiting = ref(null);
  let asked = 0;

  const read = async () => {
    asked += 1;
    const ticket = asked;
    if (!commentsOffered.value) {
      waiting.value = null;
      return;
    }
    try {
      const { data } = await commentsApi.waiting();
      if (ticket === asked) waiting.value = Number.isInteger(data.waiting) ? data.waiting : null;
    } catch {
      // The last number stays: unknown is not zero.
    }
  };

  watch([accountId, commentsOffered], read, { immediate: true });
  useCommentNews(read);

  return waiting;
}
