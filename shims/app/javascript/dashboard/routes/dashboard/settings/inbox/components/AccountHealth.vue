<script setup>
// Stands in for Chatwoot's AccountHealth.vue (kept beside this file as
// AccountHealth.chatwoot.vue) and renders it as it is, below our notice of
// whether the number can send. A number that is also used in the WhatsApp
// Business app is a problem here, so Chatwoot's row that calls it active is
// left out.
import { computed } from 'vue';
import HealthNotice from 'dashboard/inclamo/whatsapp/HealthNotice.vue';
import ChatwootAccountHealth from './AccountHealth.chatwoot.vue';

const props = defineProps({
  healthData: { type: Object, default: null },
  healthError: { type: Object, default: null },
});
defineOptions({ inheritAttrs: false });

const shown = computed(() => (props.healthData?.is_on_biz_app ? { ...props.healthData, is_on_biz_app: undefined } : props.healthData));
</script>

<template>
  <div class="flex flex-col gap-4">
    <HealthNotice v-if="!healthError" :health="healthData" class="mx-6" />
    <ChatwootAccountHealth v-bind="$attrs" :health-data="shown" :health-error="healthError" />
  </div>
</template>
