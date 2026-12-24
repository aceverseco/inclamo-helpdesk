<script setup>
// Stands in for Chatwoot's ConfigurationPage.vue (kept beside this file as
// ConfigurationPage.chatwoot.vue) and renders it as it is, except for a
// WhatsApp number that works with the shop's own Meta app: Chatwoot's page
// prints that number's access token.
import { computed } from 'vue';
import NumberConfiguration from 'dashboard/inclamo/whatsapp/NumberConfiguration.vue';
import { takesOwnAccess } from 'dashboard/inclamo/whatsapp/numbers';
import ChatwootConfigurationPage from './ConfigurationPage.chatwoot.vue';

const props = defineProps({
  inbox: { type: Object, default: () => ({}) },
});

const ownAccess = computed(() => takesOwnAccess(props.inbox));
</script>

<template>
  <NumberConfiguration v-if="ownAccess" :key="inbox.id" :inbox="inbox" />
  <ChatwootConfigurationPage v-else :inbox="inbox" />
</template>
