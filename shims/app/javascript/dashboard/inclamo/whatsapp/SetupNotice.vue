<script setup>
// What a shop has to know before it connects a WhatsApp number, whatever step
// of the setup it is in.
import { t } from '../i18n';
import { WHATSAPP_MANAGER_URL } from './numbers';

const TITLE_ID = 'inclamo-whatsapp-notice';
</script>

<template>
  <section :aria-labelledby="TITLE_ID" class="flex items-start gap-3 rounded-xl border border-n-weak bg-n-slate-3 px-4 py-3 text-sm leading-5 text-n-slate-12" data-testid="whatsapp-setup-notice">
    <span class="i-lucide-info mt-0.5 size-4 shrink-0 text-n-slate-11" aria-hidden="true" />
    <div class="flex min-w-0 flex-col gap-1">
      <h2 :id="TITLE_ID" class="m-0 text-sm font-medium">{{ t('WHATSAPP.SETUP.TITLE') }}</h2>
      <p class="mb-0">
        {{ t('WHATSAPP.SETUP.BILLING') }}
        <a :href="WHATSAPP_MANAGER_URL" target="_blank" rel="noopener noreferrer" class="font-medium text-n-blue-11 underline">{{ t('WHATSAPP.OPEN_MANAGER') }}</a>
      </p>
      <p class="mb-0">{{ t('WHATSAPP.SETUP.NUMBER') }}</p>
    </div>
  </section>
</template>
