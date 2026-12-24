<script setup>
// Beside a connected TikTok account: Disconnect, asked twice, since only its
// owner can connect it again. It gives the authorization back to TikTok; the
// conversations and the inbox stay. The call itself is the list's (`@confirmed`).
import { ref } from 'vue';
import { t } from '../i18n';

defineProps({
  name: { type: String, required: true },
  disabled: { type: Boolean, default: false },
});
const emit = defineEmits(['confirmed']);

const asked = ref(false);
const confirm = () => {
  asked.value = false;
  emit('confirmed');
};
</script>

<template>
  <button v-if="!asked" type="button" class="text-n-ruby-11 disabled:opacity-50" :disabled="disabled" data-testid="inclamo-comment-account-disconnect" @click="asked = true">
    {{ t('SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.DISCONNECT') }}
  </button>
  <span v-else class="flex w-full flex-wrap items-center gap-3" data-testid="inclamo-comment-account-disconnect-confirm">
    <span>{{ t('SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.DISCONNECT_CONFIRM', { name }) }}</span>
    <button type="button" class="text-n-ruby-11 disabled:opacity-50" :disabled="disabled" data-testid="inclamo-comment-account-disconnect-yes" @click="confirm">
      {{ t('SOCIAL_COMMENTS.ACCOUNTS.TIKTOK.DISCONNECT') }}
    </button>
    <button type="button" class="text-n-slate-11" @click="asked = false">{{ t('DIALOG.BACK') }}</button>
  </span>
</template>
