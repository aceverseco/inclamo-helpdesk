<script setup>
// Who answers the comments of the thread: the AI, the team, with the reason it
// was handed to them, or one person. Shown where the account has an AI service.
import { computed } from 'vue';
import { Button } from '../../ui/button';
import { useReadingTime } from './useReadingTime';
import { handedWhy, leftWhy, ownerName } from './threads';
import { t } from '../../i18n';

const props = defineProps({
  // { kind: 'ai' | 'team' | 'person', id, name }
  owner: { type: Object, required: true },
  // Whether that person is the one who looks at it.
  mine: { type: Boolean, default: false },
  // Whether the AI takes comments now: one that does not would hand them back.
  returnable: { type: Boolean, default: true },
  urgent: { type: Boolean, default: false },
  // The helpdesk's code for why the team has it.
  reason: { type: String, default: '' },
  // Why the AI, which has it, does not reply: as leftWhy takes it.
  left: { type: Object, default: null },
  busy: { type: Boolean, default: false },
  // 'take' or 'return', while it is under way.
  doing: { type: String, default: '' },
  // Why the last press did not change it.
  problem: { type: String, default: '' },
});
// press: with 'take' or 'return'.
const emit = defineEmits(['press']);

const ICONS = { ai: 'i-lucide-bot', team: 'i-lucide-users', person: 'i-lucide-user-round' };
const action = computed(() => (props.mine ? 'return' : 'take'));
// One press must not take a thread and give it back again.
const unread = useReadingTime(action);
const press = one => {
  if (!props.busy && !unread.value) emit('press', one);
};
// The team's thread may go back to the AI without anybody taking it first.
const both = computed(() => props.owner.kind === 'team' && props.returnable);
const wordsOf = one => t(`COMMENT_THREADS.OWNER.ACTIONS.${props.doing === one ? `doing_${one}` : one}`);
</script>

<template>
  <div class="flex min-w-0 flex-wrap items-center gap-x-3 gap-y-1.5" data-testid="comment-owner" :data-owner="owner.kind">
    <div class="flex min-w-0 grow basis-56 flex-col gap-0.5 text-xs leading-5 xl:basis-0" role="status">
      <span class="flex min-w-0 flex-wrap items-center gap-1.5">
        <span :class="ICONS[owner.kind]" class="size-3.5 shrink-0 text-n-slate-11" aria-hidden="true" />
        <span class="min-w-0 break-words font-medium">{{ ownerName(owner, mine) }}</span>
        <span v-if="urgent" class="rounded bg-n-ruby-3 px-1.5 font-medium text-n-ruby-11" data-testid="comment-urgent">{{ t('COMMENT_THREADS.URGENT') }}</span>
      </span>
      <span v-if="reason" class="break-words text-n-slate-11" data-testid="comment-handed-why">{{ handedWhy(reason) }}</span>
      <span v-else-if="left" class="break-words text-n-slate-11" data-testid="comment-left-why">{{ leftWhy(left) }}</span>
    </div>
    <div class="flex shrink-0 flex-wrap gap-1.5">
      <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
      <Button v-if="!mine || returnable" type="button" variant="outline" size="sm" :class="{ 'opacity-60': busy }" :aria-disabled="busy || unread" :data-testid="`comment-${action}`" @click="press(action)">{{ wordsOf(action) }}</Button>
      <Button v-if="both" type="button" variant="ghost" size="sm" :class="{ 'opacity-60': busy }" :aria-disabled="busy || unread" data-testid="comment-return" @click="press('return')">{{ wordsOf('return') }}</Button>
    </div>
    <p v-if="problem" role="alert" class="mb-0 basis-full break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-owner-problem">{{ problem }}</p>
  </div>
</template>
