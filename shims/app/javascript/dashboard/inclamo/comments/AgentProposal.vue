<script setup>
// One proposal of the AI agent for a comment. A draft shows what will happen and
// the words everybody or the person will read, and is sent, changed and sent, or
// rejected; anything else says what became of it (AgentRecord). Emits `decided`
// with the proposal as it is after the decision, and `stale` when the helpdesk
// did not take it: somebody else may have decided, or the comment is gone.
import { computed, nextTick, ref } from 'vue';
import { Bot, EyeOff, Globe, Heart, Lock } from 'lucide-vue-next';
import Button from 'dashboard/components-next/button/Button.vue';
import AgentRecord from './AgentRecord.vue';
import { commentsApi } from './api';
import { decisionError, reasonText, refusalText } from './agentWords';
import { lengthIn, platformName } from './words';
import { t } from '../i18n';

const props = defineProps({
  proposal: { type: Object, required: true },
});
const emit = defineEmits(['decided', 'stale']);

const ICONS = { reply: Globe, private_message: Lock, send_product: Lock, hide: EyeOff, like: Heart };

const editing = ref(false);
const text = ref('');
const box = ref(null);
const busy = ref('');
const problem = ref('');

const isDraft = computed(() => props.proposal.state === 'draft');
const isReply = computed(() => props.proposal.action === 'reply');
const hasText = computed(() => ['reply', 'private_message', 'send_product'].includes(props.proposal.action));
const proposed = computed(() => (props.proposal.text || '').trim());
const words = computed(() => (editing.value ? text.value.trim() : proposed.value));
const blocked = computed(() => refusalText(props.proposal.refusal));
// What is left beside the words the helpdesk adds; null where the platform's limit is not known.
const room = computed(() => {
  const { text_limit: limit, text_unit: unit } = props.proposal;
  return typeof limit === 'number' ? limit - lengthIn(unit, words.value) : null;
});
// A product may go without a word of the agent's; any other text may not be empty.
const ready = computed(() => !blocked.value && (room.value === null || room.value >= 0) && (!hasText.value || Boolean(words.value) || !proposed.value));

const edit = async () => {
  text.value = props.proposal.text || '';
  editing.value = true;
  problem.value = '';
  await nextTick();
  box.value?.focus();
};
const leaveAsItWas = () => {
  editing.value = false;
  problem.value = '';
};

const decide = async (kind, call) => {
  if (busy.value) return;
  busy.value = kind;
  problem.value = '';
  try {
    const { data } = await call();
    editing.value = false;
    emit('decided', data);
  } catch (error) {
    // The words being edited stay in the box.
    problem.value = decisionError(error, props.proposal.platform);
    emit('stale');
  } finally {
    busy.value = '';
  }
};
const send = () => {
  if (!ready.value) return;
  const changed = hasText.value && words.value !== proposed.value;
  decide('send', () => commentsApi.sendDraft(props.proposal.id, changed ? words.value : undefined));
};
const reject = () => decide('reject', () => commentsApi.rejectDraft(props.proposal.id));
</script>

<template>
  <div class="flex flex-col gap-2 text-sm text-n-slate-12" data-testid="inclamo-ai-proposal" :data-proposal-id="proposal.id" :data-state="proposal.state" :data-action="proposal.action">
    <div v-if="isDraft" class="flex flex-col gap-2 rounded-md border border-solid border-n-brand p-3">
      <span class="flex items-center gap-1.5 text-xs text-n-slate-11">
        <Bot class="size-3.5 shrink-0" aria-hidden="true" />
        {{ t('SOCIAL_COMMENTS.AI.DRAFT.TITLE') }}
      </span>
      <span class="flex items-start gap-1.5 text-xs font-medium" :class="isReply ? 'text-n-amber-11' : 'text-n-slate-12'" data-testid="inclamo-ai-draft-effect">
        <component :is="ICONS[proposal.action]" class="size-3.5 shrink-0" aria-hidden="true" />
        {{ t(`SOCIAL_COMMENTS.AI.DRAFT.EFFECTS.${proposal.action}`) }}
      </span>

      <p v-if="proposal.introduction" class="mb-0 whitespace-pre-line break-words text-xs text-n-slate-11" data-testid="inclamo-ai-draft-opening">
        {{ t('SOCIAL_COMMENTS.AI.DRAFT.OPENING', { text: proposal.introduction }) }}
      </p>
      <template v-if="hasText">
        <label v-if="editing" class="flex flex-col gap-1">
          <span class="sr-only">{{ t('SOCIAL_COMMENTS.AI.DRAFT.TEXT') }}</span>
          <textarea ref="box" v-model="text" :disabled="Boolean(busy)" class="mb-0 h-28" data-testid="inclamo-ai-draft-text" />
        </label>
        <p v-else-if="proposed" class="mb-0 whitespace-pre-line break-words" data-testid="inclamo-ai-draft-words">{{ proposed }}</p>
      </template>
      <p v-if="proposal.marker" class="mb-0 break-words text-xs text-n-slate-11" data-testid="inclamo-ai-draft-ending">{{ t('SOCIAL_COMMENTS.AI.DRAFT.ENDING', { text: proposal.marker }) }}</p>
      <p v-if="proposal.product" class="mb-0 break-words text-xs text-n-slate-11" data-testid="inclamo-ai-draft-product">
        {{ t('SOCIAL_COMMENTS.AI.DRAFT.PRODUCT', { title: proposal.product.title || t('SOCIAL_COMMENTS.AI.DRAFT.PRODUCT_UNNAMED') }) }}
      </p>
      <p v-if="room !== null && (editing || room < 0)" class="mb-0 text-xs" :class="room < 0 ? 'text-n-ruby-11' : 'text-n-slate-11'" data-testid="inclamo-ai-draft-room">
        {{ room < 0 ? t('SOCIAL_COMMENTS.AI.DRAFT.TOO_LONG', { platform: platformName(proposal.platform), count: -room }) : t('SOCIAL_COMMENTS.AI.DRAFT.ROOM', { count: room }) }}
      </p>

      <p v-if="blocked" class="mb-0 text-xs text-n-amber-11" data-testid="inclamo-ai-draft-blocked">{{ blocked }}</p>
      <p v-else-if="proposal.reason && !problem" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-ai-draft-last-try">{{ t('SOCIAL_COMMENTS.AI.DRAFT.LAST_TRY', { reason: reasonText(proposal.reason) }) }}</p>

      <div class="flex flex-wrap gap-2">
        <Button
          sm
          :label="t(`SOCIAL_COMMENTS.AI.DRAFT.SEND.${proposal.action}`)"
          :is-loading="busy === 'send'"
          :disabled="Boolean(busy) || !ready"
          data-testid="inclamo-ai-draft-send"
          @click="send"
        />
        <Button v-if="editing" sm faded slate :label="t('SOCIAL_COMMENTS.AI.DRAFT.BACK')" :disabled="Boolean(busy)" data-testid="inclamo-ai-draft-back" @click="leaveAsItWas" />
        <template v-else>
          <Button v-if="hasText" sm faded slate :label="t('SOCIAL_COMMENTS.AI.DRAFT.EDIT')" :disabled="Boolean(busy) || Boolean(blocked)" data-testid="inclamo-ai-draft-edit" @click="edit" />
          <Button
            sm
            faded
            ruby
            :label="t('SOCIAL_COMMENTS.AI.DRAFT.REJECT')"
            :title="t('SOCIAL_COMMENTS.AI.DRAFT.REJECT_HINT')"
            :is-loading="busy === 'reject'"
            :disabled="Boolean(busy)"
            data-testid="inclamo-ai-draft-reject"
            @click="reject"
          />
        </template>
      </div>
    </div>
    <AgentRecord v-else :proposal="proposal" />
    <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-ai-draft-problem">{{ problem }}</p>
  </div>
</template>
