<script setup>
// Above Chatwoot's health of a WhatsApp number: whether it can send, why not,
// and what to do next, in Meta's own sentences. Empty when Meta did not say.
import { computed } from 'vue';
import { managerUrl } from './numbers';
import { has, t } from '../i18n';

const props = defineProps({
  // The health of the number as the helpdesk read it from Meta.
  health: { type: Object, default: null },
});

const LOOKS = {
  AVAILABLE: { icon: 'i-lucide-circle-check text-n-teal-11', frame: 'border-n-teal-6 bg-n-teal-3' },
  LIMITED: { icon: 'i-lucide-triangle-alert text-n-amber-11', frame: 'border-n-amber-6 bg-n-amber-3' },
  BLOCKED: { icon: 'i-lucide-circle-x text-n-ruby-11', frame: 'border-n-ruby-6 bg-n-ruby-3' },
};

const coexists = computed(() => props.health?.is_on_biz_app === true);
const sending = computed(() => {
  const said = props.health?.health_status?.can_send_message;
  return LOOKS[said] ? said : null;
});
const look = computed(() => LOOKS[coexists.value && sending.value !== 'BLOCKED' ? 'LIMITED' : sending.value]);

const nameOf = type => (has(`WHATSAPP.HEALTH.ENTITIES.${type}`) ? t(`WHATSAPP.HEALTH.ENTITIES.${type}`) : type);
// One line for each thing Meta said, with what it is about.
const reasons = computed(() =>
  (props.health?.health_status?.entities || []).flatMap(({ entity_type: type, errors = [], additional_info: notes = [] }) => [
    ...errors.map(error => ({ about: nameOf(type), text: error.error_description, code: error.error_code, solution: error.possible_solution })),
    ...notes.map(text => ({ about: nameOf(type), text })),
  ])
);
</script>

<template>
  <section v-if="look" role="status" :aria-label="t('WHATSAPP.HEALTH.LABEL')" class="flex items-start gap-3 rounded-xl border p-4 text-sm leading-5 text-n-slate-12" :class="look.frame" data-testid="whatsapp-health" :data-sending="sending">
    <span class="mt-0.5 size-4 shrink-0" :class="look.icon" aria-hidden="true" />
    <div class="flex min-w-0 flex-1 flex-col gap-2">
      <p v-if="sending" class="mb-0 font-medium">{{ t(`WHATSAPP.HEALTH.SENDING.${sending}`) }}</p>
      <p v-if="coexists" class="mb-0" data-testid="whatsapp-coexistence">{{ t('WHATSAPP.HEALTH.COEXISTENCE') }}</p>
      <ul v-if="reasons.length" class="reset-base m-0 flex list-none flex-col gap-2 p-0">
        <li v-for="(reason, index) in reasons" :key="index" class="min-w-0 break-words" data-testid="whatsapp-health-reason">
          <span class="font-medium">{{ reason.about }}:</span> {{ reason.text }}
          <span v-if="reason.code" class="text-n-slate-11">{{ t('WHATSAPP.HEALTH.CODE', { code: reason.code }) }}</span>
          <span v-if="reason.solution" class="mt-0.5 block"><span class="font-medium">{{ t('WHATSAPP.HEALTH.WHAT_TO_DO') }}</span> {{ reason.solution }}</span>
        </li>
      </ul>
      <p v-else-if="sending === 'BLOCKED' || sending === 'LIMITED'" class="mb-0">{{ t('WHATSAPP.HEALTH.NO_REASON') }}</p>
      <a v-if="sending !== 'AVAILABLE'" :href="managerUrl(health)" target="_blank" rel="noopener noreferrer" class="inline-flex items-center gap-1.5 self-start font-medium text-n-blue-11 underline">
        {{ t('WHATSAPP.OPEN_MANAGER') }}
        <span class="i-lucide-external-link size-3.5" aria-hidden="true" />
      </a>
    </div>
  </section>
</template>
