<script setup>
// The link that opens a website inbox's chat with no site around it, for an
// account without a store.
import { computed } from 'vue';
import { t } from '../i18n';
import { chatLink } from './chatCode';

const props = defineProps({ websiteToken: { type: String, required: true } });
const link = computed(() => chatLink(props.websiteToken));
</script>

<template>
  <p>
    {{ t('WEBSITE_WIDGET.CHAT_LINK') }}
    <a :href="link" target="_blank" rel="noopener" class="block break-all text-n-blue-text" data-testid="chat-link">{{ link }}</a>
  </p>
</template>
