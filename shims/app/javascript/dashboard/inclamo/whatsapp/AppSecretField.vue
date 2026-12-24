<script setup>
// The secret of the Meta app that issued the access token. Meta signs every
// incoming message with it, so without it none can be accepted.
import { ref } from 'vue';
import SecretField from './SecretField.vue';
import { t } from '../i18n';

defineProps({ error: { type: String, default: '' } });
const value = defineModel({ type: String, default: '' });

const field = ref(null);
defineExpose({ focus: () => field.value?.focus() });
</script>

<template>
  <SecretField ref="field" v-model="value" :label="t('WHATSAPP.APP_SECRET')" :hint="t('WHATSAPP.APP_SECRET_HINT')" :error="error" data-testid="whatsapp-app-secret">
    <template #state><slot name="state" /></template>
  </SecretField>
</template>
