<script setup>
import { computed } from 'vue';
import { useMapGetter } from 'dashboard/composables/store';
import PublicReplyNotice from '../comments/PublicReplyNotice.vue';
import { isCommentConversation } from '../comments/state';
import { t } from '../i18n';
const chat = useMapGetter('getSelectedChat');
const recipient = computed(
  () => chat.value?.meta?.sender?.email || chat.value?.meta?.sender?.name
);
</script>

<template>
  <PublicReplyNotice v-if="isCommentConversation(chat)" :chat="chat" />
  <span v-else-if="recipient" class="reference-composer-recipient">
    {{ t('WORKSPACE.TO', { recipient }) }}
  </span>
</template>
