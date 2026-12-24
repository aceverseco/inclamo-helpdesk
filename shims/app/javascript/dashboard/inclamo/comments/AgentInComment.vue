<script setup>
// What the AI agent made of the comment chosen on the card: its drafts first, to
// decide about, then what it did by itself and why it left the rest to the team.
import { computed } from 'vue';
import AgentProposal from './AgentProposal.vue';
import { reasonOfPass, shownProposals } from './proposals';
import { t } from '../i18n';

const props = defineProps({
  comment: { type: Object, required: true },
  // { turn, proposals }, of the whole conversation.
  agent: { type: Object, required: true },
  platform: { type: String, required: true },
  // Whether the conversation is with the agent now.
  pending: { type: Boolean, default: false },
});
defineEmits(['decided', 'stale']);

const shown = computed(() => shownProposals(props.agent.proposals, props.comment.id));
const drafts = computed(() => shown.value.filter(one => one.state === 'draft'));
const records = computed(() => shown.value.filter(one => one.state !== 'draft'));
const turn = computed(() => (props.agent.turn?.comment_id === props.comment.id ? props.agent.turn : null));
const working = computed(() => props.pending && turn.value?.state === 'open');
const passed = computed(() => (turn.value?.state === 'passed' ? reasonOfPass(turn.value.result, props.platform) : ''));
// Left to the team without a proposal: the agent's note says why, when it wrote one.
const left = computed(() => {
  if (shown.value.length || props.pending || !turn.value || turn.value.state === 'passed') return '';
  if (turn.value.noted) return t('SOCIAL_COMMENTS.AI.RECORD.NOTED');
  return turn.value.state === 'finished' && turn.value.result === 'open' ? t('SOCIAL_COMMENTS.AI.RECORD.NOTHING') : '';
});
</script>

<template>
  <section v-if="shown.length || working || passed || left" class="flex flex-col gap-2" data-testid="inclamo-ai-comment">
    <h5 v-if="!drafts.length" class="mb-0 text-xs font-medium text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.RECORD.TITLE') }}</h5>
    <!-- In one list, so that a decided one stays the same element and keeps what it said. -->
    <AgentProposal v-for="one in [...drafts, ...records]" :key="one.id" :proposal="one" @decided="$emit('decided', $event)" @stale="$emit('stale')" />
    <p v-if="working" role="status" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-ai-working">{{ t('SOCIAL_COMMENTS.AI.RECORD.WORKING') }}</p>
    <p v-if="passed" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-ai-passed">{{ t('SOCIAL_COMMENTS.AI.RECORD.PASSED', { reason: passed }) }}</p>
    <p v-if="left" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-ai-left">{{ left }}</p>
  </section>
</template>
