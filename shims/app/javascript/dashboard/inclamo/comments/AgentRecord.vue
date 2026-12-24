<script setup>
// What became of something the AI agent proposed: done by itself or after a
// person agreed, on its way, not taken by the platform, rejected, taken back, or
// left to the team; with the words that were published or sent, and who decided.
import { computed } from 'vue';
import { Bot } from 'lucide-vue-next';
import { reasonText } from './agentWords';
import { platformName } from './words';
import { dateTime } from '../format';
import { t } from '../i18n';

const props = defineProps({
  proposal: { type: Object, required: true },
});

const kind = computed(() => (props.proposal.action === 'reply' ? 'reply' : 'other'));
const decided = computed(() => Boolean(props.proposal.decided_at));
const said = computed(() => {
  const { state, action, platform } = props.proposal;
  const reason = props.proposal.reason ? reasonText(props.proposal.reason) : '';
  switch (state) {
    case 'done':
      return t(decided.value ? `SOCIAL_COMMENTS.AI.RECORD.BY_TEAM.${action}` : `SOCIAL_COMMENTS.AI.RECORD.BY_AGENT.${action}`);
    case 'taken':
      return kind.value === 'reply' && !decided.value ? t('SOCIAL_COMMENTS.AI.RECORD.AGENT_SOON') : t(`SOCIAL_COMMENTS.AI.RECORD.ON_ITS_WAY.${kind.value}`);
    case 'failed':
      return t('SOCIAL_COMMENTS.AI.RECORD.FAILED', { reason });
    case 'unknown':
      return t(`SOCIAL_COMMENTS.AI.RECORD.UNKNOWN.${kind.value}`, { platform: platformName(platform) });
    case 'rejected':
      return t(props.proposal.reason === 'answered' ? 'SOCIAL_COMMENTS.AI.RECORD.REPLACED' : 'SOCIAL_COMMENTS.AI.RECORD.REJECTED');
    case 'withdrawn':
      return t('SOCIAL_COMMENTS.AI.RECORD.WITHDRAWN', { reason });
    default:
      return t('SOCIAL_COMMENTS.AI.RECORD.LEFT', { reason });
  }
});
// The words as they were read: with what the helpdesk added at both ends.
const words = computed(() => {
  const { introduction, sent_text: sent, text, marker } = props.proposal;
  const own = sent || text;
  return [introduction, own && [own, marker].filter(Boolean).join(' ')].filter(Boolean).join('\n\n');
});
const decision = computed(() => {
  if (!decided.value) return '';
  const { decided_by: person, decided_at: at, edited } = props.proposal;
  return t(edited ? 'SOCIAL_COMMENTS.AI.RECORD.DECIDED_EDITED' : 'SOCIAL_COMMENTS.AI.RECORD.DECIDED', { name: person?.name || t('SOCIAL_COMMENTS.AI.RECORD.SOMEBODY'), time: dateTime(at) });
});
const wentWrong = computed(() => ['failed', 'unknown'].includes(props.proposal.state));
</script>

<template>
  <div class="flex flex-col gap-1 rounded-md bg-n-alpha-2 px-2 py-1.5 text-xs text-n-slate-12" data-testid="inclamo-ai-record">
    <span class="flex items-start gap-1.5" :class="{ 'text-n-ruby-11': wentWrong }">
      <Bot class="size-3.5 shrink-0" aria-hidden="true" />
      <span data-testid="inclamo-ai-record-said">{{ said }}</span>
    </span>
    <p v-if="words" class="mb-0 whitespace-pre-line break-words text-n-slate-11" data-testid="inclamo-ai-record-words">{{ words }}</p>
    <span v-if="proposal.product?.title" class="break-words text-n-slate-11">{{ proposal.product.title }}</span>
    <span class="text-n-slate-11" data-testid="inclamo-ai-record-when">{{ decision || dateTime(proposal.created_at) }}</span>
  </div>
</template>
