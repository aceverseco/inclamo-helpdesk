<script setup>
// For a TikTok account: where the AI agent's public replies send a buyer, as no
// private message and no link can be sent there. Emits `change` with the choice.
import { t } from '../i18n';

const props = defineProps({
  // 'basket', 'shop' or null.
  value: { type: String, default: null },
  disabled: { type: Boolean, default: false },
});
const emit = defineEmits(['change']);

const PLACES = ['', 'basket', 'shop'];
const choose = event => {
  const chosen = event.target.value;
  // The list shows what the helpdesk has until that answers.
  event.target.value = props.value || '';
  emit('change', chosen || null);
};
</script>

<template>
  <label class="mb-0 flex flex-col gap-1 text-xs">
    <span class="font-normal text-n-slate-11">{{ t('SOCIAL_COMMENTS.ACCOUNTS.WHERE_TO_BUY.TITLE') }}</span>
    <select :value="value || ''" :disabled="disabled" class="mb-0" data-testid="inclamo-where-to-buy" @change="choose">
      <option v-for="place in PLACES" :key="place" :value="place">{{ t(`SOCIAL_COMMENTS.ACCOUNTS.WHERE_TO_BUY.${place || 'none'}`) }}</option>
    </select>
    <span v-if="!value" class="font-normal text-n-slate-11" data-testid="inclamo-where-to-buy-note">{{ t('SOCIAL_COMMENTS.ACCOUNTS.WHERE_TO_BUY.NOTE') }}</span>
  </label>
</template>
