// Choices other members make reach the cards already on screen: while the page
// is visible, the helpdesk is asked what has changed since the list was read.
import { onBeforeUnmount, onMounted } from 'vue';
import { publicationsApi } from './publications';

const REFRESH_MS = 20_000;

// since: a ref with the helpdesk's time of the last reading, null before the
// first; apply takes one { source, publication_id, binding }.
export function useBindingUpdates({ since, apply }) {
  let timer = null;
  let reading = false;

  const read = async () => {
    if (reading || !since.value || document.hidden) return;
    reading = true;
    const from = since.value;
    let more = false;
    try {
      const { data } = await publicationsApi.changes(from);
      // The list was read anew meanwhile, or for another account: it is newer than this answer.
      if (since.value !== from) return;
      data.bindings.forEach(apply);
      since.value = data.checked_at;
      more = data.has_more && data.checked_at !== from;
    } catch (error) {
      // The cards stay as they are; the next reading asks from the same moment.
    } finally {
      reading = false;
    }
    if (more) read();
  };

  onMounted(() => {
    timer = setInterval(read, REFRESH_MS);
    window.addEventListener('focus', read);
    document.addEventListener('visibilitychange', read);
  });
  onBeforeUnmount(() => {
    clearInterval(timer);
    // An answer still on its way finds nobody to give it to.
    since.value = null;
    window.removeEventListener('focus', read);
    document.removeEventListener('visibilitychange', read);
  });
}
