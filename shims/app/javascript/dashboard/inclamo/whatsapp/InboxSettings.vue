<script setup>
// The settings of one inbox: Chatwoot's page as it is, below what a WhatsApp
// number lacks to work. That is said whichever tab is open, except on the one
// where the notice stands beside the fields.
import { computed, provide, ref } from 'vue';
import ChatwootSettings from 'dashboard/routes/dashboard/settings/inbox/Settings.vue';
import { Button } from '../ui/button';
import NumberNotice from './NumberNotice.vue';
import { missingAccess, offersEmbeddedSignup, READ_HEALTH } from './numbers';
import { t } from '../i18n';

// Chatwoot leads a number of Embedded Signup back through Meta's window, or
// through a form that does not ask for the App secret. Where that window is not
// offered neither works, and the Configuration tab takes the access instead.
const Page = offersEmbeddedSignup()
  ? ChatwootSettings
  : { ...ChatwootSettings, computed: { ...ChatwootSettings.computed, whatsappUnauthorized: () => false, showWhatsAppManualMigration: () => false } };

const page = ref(null);
provide(READ_HEALTH, () => page.value?.fetchHealthData());

const missing = computed(() => (page.value && page.value.selectedTabKey !== 'configuration' ? missingAccess(page.value.inbox) : ''));
</script>

<template>
  <div class="flex h-full w-full min-w-0 flex-col">
    <div v-if="missing" class="mx-auto w-full max-w-7xl shrink-0 px-6 pt-4">
      <NumberNotice role="status" data-testid="whatsapp-access-notice">
        {{ t(missing) }}
        <template #action>
          <Button type="button" variant="outline" size="sm" @click="page.goToWhatsAppConfiguration()">{{ t('WHATSAPP.OPEN_CONFIGURATION') }}</Button>
        </template>
      </NumberNotice>
    </div>
    <component :is="Page" ref="page" class="min-h-0 flex-1" />
  </div>
</template>
