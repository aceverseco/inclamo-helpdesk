<script setup>
// One comment: what was said, by whom and when, what has become of it, and
// what a person may do with it in public.
import { computed } from 'vue';
import { Button } from '../../ui/button';
import { answerable, firstLevel, saidIn } from './threads';
import { t } from '../../i18n';
import { dateTime } from '../../format';

const props = defineProps({
  comment: { type: Object, required: true },
  // The comment it stands under, when that is on screen.
  parent: { type: Object, default: null },
  network: { type: String, required: true },
  accountName: { type: String, required: true },
  // Whether the person's own reply being written is for this comment, and
  // whether whatever stands below, a draft of the AI too, is.
  chosen: { type: Boolean, default: false },
  answered: { type: Boolean, default: false },
  // Whether something is under way in the thread, and what of it is this comment's.
  busy: { type: Boolean, default: false },
  doing: { type: String, default: '' },
  // Why the last press did not do what was wanted.
  refusal: { type: String, default: '' },
});
// moderate: with 'hide', 'show' or 'delete'.
const emit = defineEmits(['reply', 'moderate', 'refresh']);

const id = computed(() => `inclamo-comment-${props.comment.id}`);
const deleted = computed(() => props.comment.state === 'deleted');
const hidden = computed(() => props.comment.state === 'hidden');
// The text whole, or the words for what stands in its place.
const said = computed(() => (!deleted.value && props.comment.text) || saidIn(props.comment));
// It answers a comment that is not on screen: of another shopper's thread, or
// one that the helpdesk does not have.
const elsewhere = computed(() => !deleted.value && !props.parent && Boolean(props.comment.parent_id || !firstLevel(props.comment)));
// Who answered for the store: a person, the AI, or a person with its draft;
// the account itself when it was written at the network.
const writer = computed(() => {
  const { by_ai: byAi, sent_by: by } = props.comment;
  if (!byAi) return by?.name || props.accountName;
  return by ? t('COMMENT_THREADS.BY_AI_AND', { name: by.name }) : t('COMMENT_THREADS.BY_AI');
});
const pending = computed(() => {
  const { pending: action } = props.comment;
  return action && t(`COMMENT_THREADS.PENDING.${action.state}.${action.kind}`, { text: action.text });
});
// Meta said nothing: only asking it again shows what has become of the comment.
// Beside a reply that is offered where it was written.
const doubtful = computed(() => props.comment.pending?.state === 'unknown' && props.comment.pending.kind !== 'reply');
const nameOf = action => t(`COMMENT_THREADS.ACTIONS.${props.doing === action ? `doing_${action}` : action}`);
const visibility = computed(() => (hidden.value ? 'show' : 'hide'));
</script>

<template>
  <li
    class="flex min-w-0 flex-col gap-1 outline-none"
    :class="comment.own ? 'items-end' : 'items-start'"
    tabindex="-1"
    :aria-labelledby="`${id}-text`"
    data-testid="comment-item"
    :data-comment="comment.id"
    :data-state="comment.state"
    :data-kind="comment.kind"
  >
    <div class="flex max-w-full flex-wrap items-center gap-x-1.5 gap-y-0.5 text-xs text-n-slate-11" :class="{ 'justify-end': comment.own }">
      <template v-if="comment.own">
        <span class="i-lucide-globe size-3.5 shrink-0" aria-hidden="true" />
        <span>{{ t('COMMENT_THREADS.PUBLIC') }} · {{ writer }}</span>
        <span aria-hidden="true">·</span>
      </template>
      <time :datetime="comment.written_at">{{ dateTime(comment.written_at) }}</time>
      <span v-if="comment.kind === 'aside'" class="rounded bg-n-slate-3 px-1.5 py-0.5">{{ t('COMMENT_THREADS.ASIDE') }}</span>
      <span v-if="hidden" class="inline-flex items-center gap-1 rounded bg-n-slate-3 px-1.5 py-0.5"><span class="i-lucide-eye-off size-3" aria-hidden="true" />{{ t('COMMENT_THREADS.HIDDEN') }}</span>
    </div>
    <div v-if="deleted" :id="`${id}-text`" class="italic text-n-slate-11">{{ said }}</div>
    <div
      v-else
      class="max-w-[min(100%,36rem)] rounded-[0.625rem] border px-3 py-2 leading-5"
      :class="[comment.own ? 'border-n-strong bg-n-blue-2 ltr:rounded-tr-sm rtl:rounded-tl-sm' : ['ltr:rounded-tl-sm rtl:rounded-tr-sm', answered ? 'border-n-blue-8' : 'border-n-weak'], { 'opacity-60': hidden }]"
    >
      <p v-if="parent" class="mb-1 truncate border-0 border-s-2 border-solid border-n-strong ps-2 text-xs text-n-slate-11" data-testid="comment-parent">{{ saidIn(parent) }}</p>
      <p v-else-if="elsewhere" class="mb-1 border-0 border-s-2 border-solid border-n-strong ps-2 text-xs text-n-slate-11" data-testid="comment-elsewhere">
        {{ t('COMMENT_THREADS.ELSEWHERE') }}
        <a v-if="comment.permalink" :href="comment.permalink" target="_blank" rel="noopener noreferrer" class="text-n-blue-11 hover:underline">{{ t(`PUBLICATIONS.ORIGINAL.${network}`) }}</a>
      </p>
      <p :id="`${id}-text`" class="mb-0 whitespace-pre-wrap break-words [overflow-wrap:anywhere]" :class="{ 'text-n-slate-11': !comment.text }">{{ said }}</p>
    </div>

    <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
    <div v-if="!deleted" class="-mx-1.5 flex flex-wrap items-center gap-0.5 text-n-slate-11">
      <template v-if="!comment.own">
        <Button v-if="answerable(comment)" type="button" variant="ghost" size="xs" class="gap-1 px-1.5 text-xs" :class="{ 'text-n-blue-11': chosen }" :aria-pressed="chosen" :aria-describedby="`${id}-text`" data-testid="comment-reply" @click="emit('reply')">
          <span :class="chosen ? 'i-lucide-check' : 'i-lucide-reply'" class="size-3.5" aria-hidden="true" />
          {{ t(chosen ? 'COMMENT_THREADS.ACTIONS.chosen' : 'COMMENT_THREADS.ACTIONS.reply') }}
        </Button>
        <Button type="button" variant="ghost" size="xs" class="gap-1 px-1.5 text-xs aria-disabled:opacity-60" :aria-disabled="busy" :aria-describedby="`${id}-text`" :data-testid="`comment-${visibility}`" @click="emit('moderate', visibility)">
          <span :class="hidden ? 'i-lucide-eye' : 'i-lucide-eye-off'" class="size-3.5" aria-hidden="true" />
          {{ nameOf(visibility) }}
        </Button>
        <Button type="button" variant="ghost" size="xs" class="gap-1 px-1.5 text-xs aria-disabled:opacity-60" :aria-disabled="busy" :aria-describedby="`${id}-text`" data-testid="comment-delete" @click="emit('moderate', 'delete')">
          <span class="i-lucide-trash-2 size-3.5" aria-hidden="true" />
          {{ nameOf('delete') }}
        </Button>
      </template>
      <a
        v-if="comment.permalink"
        :href="comment.permalink"
        target="_blank"
        rel="noopener noreferrer"
        class="inline-flex size-7 items-center justify-center rounded text-n-slate-11 hover:bg-n-alpha-1 hover:text-n-slate-12"
        :title="t(`PUBLICATIONS.ORIGINAL.${network}`)"
        :aria-label="t(`PUBLICATIONS.ORIGINAL.${network}`)"
        :aria-describedby="`${id}-text`"
        data-testid="comment-original"
      >
        <span class="i-lucide-external-link size-3.5" aria-hidden="true" />
      </a>
    </div>

    <p v-if="pending" role="status" class="mb-0 flex max-w-full flex-wrap items-center gap-2 break-words text-xs leading-5 text-n-amber-11" data-testid="comment-pending">
      {{ pending }}
      <Button v-if="doubtful" type="button" variant="outline" size="xs" class="text-n-slate-12" @click="emit('refresh')">{{ t('PUBLICATIONS.REFRESH') }}</Button>
    </p>
    <p v-if="refusal" role="alert" class="mb-0 max-w-full break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-refusal">{{ refusal }}</p>
  </li>
</template>
