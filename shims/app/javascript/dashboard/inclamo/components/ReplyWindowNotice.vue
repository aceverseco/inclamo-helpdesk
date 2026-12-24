<script setup>
// The line over the composer once a shopper of Messenger, or of Instagram
// through a Page, last wrote more than 24 hours ago: until when a person may
// still answer, or why nobody may. The server decides. It is asked when the
// conversation opens, when the shopper writes, when a message was not sent,
// when the time it named runs out and, while the line is shown, every minute:
// the shopper may have written in another conversation.
import { ref, computed, watch, onBeforeUnmount } from 'vue';
import { useStore } from 'vuex';
import { useMapGetter } from 'dashboard/composables/store';
import types from 'dashboard/store/mutation-types';
import { MESSAGE_TYPE } from 'shared/constants/messages';
import InclamoAPI from '../api';
import { t } from '../i18n';
import { dateTime } from '../format';

// Emitted while a public reply can still be written, so that the composer
// keeps what was typed as the draft of a reply. Without it the text would be
// sent as a note.
const emit = defineEmits(['closed']);

const RETRY_MS = 30_000;
const AGAIN_MS = 60_000;

const store = useStore();
const chat = useMapGetter('getSelectedChat');
const inboxOf = useMapGetter('inboxes/getInbox');
const shown = ref(null);
let askAt = Infinity;

const asked = computed(() => (inboxOf.value(chat.value?.inbox_id)?.channel_type === 'Channel::FacebookPage' ? chat.value.id : null));
const news = computed(() => {
  const messages = chat.value?.messages || [];
  const written = messages.filter(message => message.message_type === MESSAGE_TYPE.INCOMING).at(-1);
  return `${written?.id} ${messages.filter(message => message.status === 'failed').length}`;
});

const text = computed(() => {
  if (shown.value?.state === 'late') return t('REPLY_WINDOW.late', { time: dateTime(shown.value.until) });
  return shown.value?.state === 'closed' ? t(`REPLY_WINDOW.${shown.value.reason}`) : '';
});

// Chatwoot turns to the note when the data of a closed conversation changes,
// but not when it opens the first one. A note typed there would become a
// message to the shopper as soon as they write.
const startWithNote = () => {
  if (asked.value && !chat.value.can_reply) store.commit(types.SET_ALL_CONVERSATION, [{ ...chat.value }]);
};

const load = async () => {
  const id = asked.value;
  askAt = Infinity;
  if (!id) return;
  try {
    const { data } = await InclamoAPI.getReplyWindow(id);
    if (asked.value !== id) return;
    const canReply = data.state !== 'closed';
    if (!canReply && chat.value.can_reply) emit('closed');
    if (canReply !== chat.value.can_reply) store.commit(types.SET_CONVERSATION_CAN_REPLY, { conversationId: id, canReply });
    shown.value = data;
    const left = (data.seconds_left ?? Infinity) * 1000 + 1000;
    askAt = Date.now() + (data.state === 'open' ? left : Math.min(left, AGAIN_MS));
  } catch (error) {
    if (asked.value === id) askAt = Date.now() + RETRY_MS;
  }
};

// The clock is looked at: a timer set for days would run late by the time the
// computer slept.
const ticker = setInterval(() => {
  if (Date.now() >= askAt) load();
}, 1000);
onBeforeUnmount(() => clearInterval(ticker));

watch(
  [asked, news],
  ([id], [before]) => {
    if (id !== before) {
      shown.value = null;
      startWithNote();
    }
    load();
  },
  { immediate: true }
);
</script>

<template>
  <p
    v-if="text"
    role="status"
    class="m-0 px-3 pt-2 text-xs leading-5"
    :class="shown.state === 'late' ? 'text-n-amber-11' : 'text-n-slate-11'"
    data-testid="inclamo-reply-window"
    :data-state="shown.state"
  >
    {{ text }}
  </p>
</template>
