// How long something stands on screen before a press on it counts. A thread
// changes by itself, and what a person is about to press may be another button
// a moment later; the second press of a double click comes sooner than anyone
// can read, too.
import { onBeforeUnmount, ref, watch } from 'vue';

const READING_MS = 800;

// `shown`: what is on screen, as something that changes with it.
export function useReadingTime(shown) {
  const unread = ref(false);
  let timer = null;

  watch(
    shown,
    () => {
      unread.value = true;
      clearTimeout(timer);
      timer = setTimeout(() => {
        unread.value = false;
      }, READING_MS);
    },
    { immediate: true }
  );
  onBeforeUnmount(() => clearTimeout(timer));

  return unread;
}
