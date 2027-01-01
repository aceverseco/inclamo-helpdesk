<script setup>
// Stands in for Chatwoot's AddAgent.vue (kept beside this file as
// AddAgent.chatwoot.vue) and renders it as it is. Chatwoot's dialog stays open
// when nobody was added; a person who was sent an invitation is no mistake to
// correct, so it closes once it has said so (store/modules/agents.js).
import { onBeforeUnmount } from 'vue';
import { useStore } from 'dashboard/composables/store';
import ChatwootAddAgent from './AddAgent.chatwoot.vue';

const emit = defineEmits(['close']);

const stopListening = useStore().subscribeAction({
  error: ({ type }, _state, error) => {
    if (type === 'agents/create' && error.invited) emit('close');
  },
});
onBeforeUnmount(stopListening);
</script>

<template>
  <ChatwootAddAgent @close="emit('close')" />
</template>
