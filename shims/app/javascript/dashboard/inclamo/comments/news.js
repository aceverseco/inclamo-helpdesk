// Tells a screen of comments that something changed: a conversation came, was
// resolved or assigned, the connection is back or the member looks at the page
// again. With the store of the dashboard also a message in an inbox of
// comments, or one that `concerns` names. Several changes in a row are told
// once.
import { onMounted, onUnmounted } from 'vue';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import { commentAccounts } from './state';

const EVENTS = ['fetch_conversation_stats', BUS_EVENTS.WEBSOCKET_RECONNECT];
const MESSAGES = ['addMessage', 'updateMessage'];
const DELAY = 2000;

const ofComments = message => commentAccounts.value.some(account => account.inbox_id === message?.inbox_id);

export function useCommentNews(refresh, store, concerns = ofComments) {
  let timer;
  let unsubscribe;
  const tell = () => {
    if (timer) return;
    timer = setTimeout(() => {
      timer = undefined;
      refresh();
    }, DELAY);
  };

  onMounted(() => {
    EVENTS.forEach(name => emitter.on(name, tell));
    window.addEventListener('focus', tell);
    unsubscribe = store?.subscribeAction(({ type, payload }) => {
      if (MESSAGES.includes(type) && concerns(payload)) tell();
    });
  });
  onUnmounted(() => {
    clearTimeout(timer);
    EVENTS.forEach(name => emitter.off(name, tell));
    window.removeEventListener('focus', tell);
    unsubscribe?.();
  });
}
