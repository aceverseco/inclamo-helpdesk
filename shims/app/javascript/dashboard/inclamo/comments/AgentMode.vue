<script setup>
// One kind of comment on the page of the AI agent's settings: what the agent
// does with it, whether it asks the team first, how near its public replies are
// to going out by themselves, and who changed this last. Emits `change` with
// what to save; without `isAdmin` it only tells.
import { computed } from 'vue';
import Button from 'dashboard/components-next/button/Button.vue';
import { changedBy } from './agentWords';
import { t } from '../i18n';

const props = defineProps({
  // { category, mode, automatic_replies, drafts, automatic_replies_offered, changed_by, changed_at }
  mode: { type: Object, required: true },
  isAdmin: { type: Boolean, default: false },
  saving: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  problem: { type: String, default: '' },
});
const emit = defineEmits(['change']);

const MODES = ['auto', 'draft', 'team_only'];
// Kinds that never get a public reply of the agent, whatever the mode.
const NO_PUBLIC_REPLY = ['spam', 'scam', 'abuse', 'threat', 'personal_data', 'order_question'];

const name = computed(() => t(`SOCIAL_COMMENTS.AI.CATEGORIES.${props.mode.category}`));
const does = computed(() => (props.mode.mode === 'team_only' ? t('SOCIAL_COMMENTS.AI.SETTINGS.TEAM_ONLY') : t(`SOCIAL_COMMENTS.AI.SETTINGS.DOES.${props.mode.category}`)));
const replies = computed(() => !NO_PUBLIC_REPLY.includes(props.mode.category) && props.mode.mode !== 'team_only');
const counted = computed(() => replies.value && !props.mode.automatic_replies);
const share = computed(() => Math.min(100, (props.mode.drafts.decided / props.mode.drafts.needed) * 100));

// The list shows what the helpdesk has until that answers.
const choose = event => {
  const chosen = event.target.value;
  event.target.value = props.mode.mode;
  if (chosen !== props.mode.mode) emit('change', { mode: chosen });
};
</script>

<template>
  <li
    class="flex flex-col gap-2 border-b border-n-weak py-3"
    data-testid="inclamo-ai-mode"
    :data-category="mode.category"
    :data-mode="mode.mode"
    :data-automatic="String(mode.automatic_replies)"
  >
    <div class="flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
      <span class="flex min-w-0 flex-1 basis-60 flex-col gap-0.5">
        <span class="font-medium">{{ name }}</span>
        <span class="text-xs text-n-slate-11" data-testid="inclamo-ai-mode-does">{{ does }}</span>
        <span v-if="counted && mode.mode === 'auto'" class="text-xs text-n-slate-11" data-testid="inclamo-ai-mode-wait">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.REPLIES_WAIT') }}</span>
      </span>
      <select
        v-if="isAdmin"
        :value="mode.mode"
        :aria-label="t('SOCIAL_COMMENTS.AI.SETTINGS.MODE_OF', { name })"
        :disabled="disabled"
        class="mb-0 w-full shrink-0 sm:w-56"
        data-testid="inclamo-ai-mode-choice"
        @change="choose"
      >
        <option v-for="one in MODES" :key="one" :value="one">{{ t(`SOCIAL_COMMENTS.AI.SETTINGS.MODES.${one}`) }}</option>
      </select>
      <span v-else class="shrink-0" data-testid="inclamo-ai-mode-name">{{ t(`SOCIAL_COMMENTS.AI.SETTINGS.MODES.${mode.mode}`) }}</span>
    </div>

    <div
      v-if="counted && mode.automatic_replies_offered"
      class="flex flex-col items-start gap-1 rounded-md bg-n-teal-3 px-3 py-2 text-xs text-n-teal-11"
      data-testid="inclamo-ai-mode-offer"
    >
      <span>{{ t('SOCIAL_COMMENTS.AI.SETTINGS.OFFER', { unedited: mode.drafts.unedited, decided: mode.drafts.decided }) }}</span>
      <Button v-if="isAdmin" sm :label="t('SOCIAL_COMMENTS.AI.SETTINGS.ACCEPT')" :disabled="disabled" data-testid="inclamo-ai-mode-accept" @click="emit('change', { automatic_replies: true })" />
      <span v-else>{{ t('SOCIAL_COMMENTS.AI.SETTINGS.OFFER_BY_ADMIN') }}</span>
    </div>
    <div v-else-if="counted" class="flex flex-col gap-1" data-testid="inclamo-ai-mode-progress">
      <span class="h-1 w-full max-w-60 overflow-hidden rounded-full bg-n-alpha-2" aria-hidden="true">
        <span class="block h-full rounded-full bg-n-brand" :style="{ width: `${share}%` }" />
      </span>
      <span class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.PROGRESS', { ...mode.drafts }) }}</span>
    </div>
    <div v-else-if="replies" class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs" data-testid="inclamo-ai-mode-automatic">
      <span class="text-n-teal-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.AUTOMATIC') }}</span>
      <Button
        v-if="isAdmin"
        sm
        faded
        slate
        :label="t('SOCIAL_COMMENTS.AI.SETTINGS.STOP_AUTOMATIC')"
        :disabled="disabled"
        data-testid="inclamo-ai-mode-stop-automatic"
        @click="emit('change', { automatic_replies: false })"
      />
    </div>

    <span v-if="saving" role="status" class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.SAVING') }}</span>
    <span v-else-if="changedBy(mode)" class="text-xs text-n-slate-11" data-testid="inclamo-ai-mode-changed">{{ changedBy(mode) }}</span>
    <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-ai-mode-problem">{{ problem }}</p>
  </li>
</template>
