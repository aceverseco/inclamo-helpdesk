<script setup>
// Beside the reply box of a conversation of comments, in place of the
// recipient: what is sent from there is published under the post, and under
// which comment. That is the one chosen with "Reply to", else the last one,
// as the server takes it (Inclamo::Comments::Mapping.answered_comment).
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { Globe } from 'lucide-vue-next';
import { LOCAL_STORAGE_KEYS } from 'dashboard/constants/localStorage';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { LocalStorage } from 'shared/helpers/localStorage';
import { emitter } from 'shared/helpers/mitt';
import { t } from '../i18n';

const props = defineProps({ chat: { type: Object, required: true } });

const INCOMING = 0;
const chosenId = ref(null);
const readChosen = () => {
  chosenId.value = LocalStorage.getFromJsonStore(LOCAL_STORAGE_KEYS.MESSAGE_REPLY_TO, props.chat.id);
};
watch(() => props.chat.id, readChosen, { immediate: true });
emitter.on(BUS_EVENTS.TOGGLE_REPLY_TO_MESSAGE, readChosen);
onBeforeUnmount(() => emitter.off(BUS_EVENTS.TOGGLE_REPLY_TO_MESSAGE, readChosen));

const messages = computed(() => props.chat.messages || []);
const messageOf = id => messages.value.find(message => message.id === id);
const isPublic = ({ content_attributes: marks }) => !marks?.deleted && !marks?.inclamo_comment_deleted;
const target = computed(() => {
  const chosen = messageOf(chosenId.value);
  // A chosen reply of the store stands for the comment it answers.
  if (chosen) return chosen.message_type === INCOMING ? chosen : messageOf(chosen.content_attributes?.in_reply_to);
  return messages.value.filter(message => message.message_type === INCOMING && isPublic(message)).pop();
});
</script>

<template>
  <span class="inclamo-ref mx-2 inline-flex min-w-0 items-center gap-1 text-xs font-medium text-n-amber-11">
    <Globe class="size-3.5 shrink-0" aria-hidden="true" />
    <span class="shrink-0" data-testid="inclamo-public-reply">{{ t('SOCIAL_COMMENTS.CARD.PUBLIC_REPLY') }}</span>
    <span v-if="target?.content" class="max-w-60 truncate font-normal text-n-slate-11" :title="target.content" data-testid="inclamo-reply-target">
      {{ t('SOCIAL_COMMENTS.CARD.REPLY_TARGET', { text: target.content }) }}
    </span>
  </span>
</template>
