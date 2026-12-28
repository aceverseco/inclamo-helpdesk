<script setup>
// The AI's reply to one comment: a draft that a person publishes, in its own
// words or changed ones, or a reply that waits for its place. Whom it answers,
// from which account and who will see it stay in view beside the text. The
// mark that it began as the AI's stands outside the field: it is always added.
import { computed, nextTick, ref } from 'vue';
import { Button } from '../../ui/button';
import ReplyAudience from './ReplyAudience.vue';
import ReplyDoubt from './ReplyDoubt.vue';
import { useReadingTime } from './useReadingTime';
import { answerable, notPublishedWhy, underHidden, waitingWhy } from './threads';
import { t } from '../../i18n';

const props = defineProps({
  // As the helpdesk gave it: { turn_id, state, marker, due_at, problem, … }.
  draft: { type: Object, required: true },
  // The words as the person has them now.
  text: { type: String, required: true },
  // It ended while the person was changing its words: they are only kept.
  outdated: { type: Boolean, default: false },
  // Whether another draft is there in its place.
  newer: { type: Boolean, default: false },
  // Its words are others than those that stood here a moment ago.
  rewritten: { type: Boolean, default: false },
  // Why nobody knows whether this reply is out, or an earlier one to the comment.
  doubt: { type: String, default: '' },
  refreshing: { type: Boolean, default: false },
  // The comment it answers, unless that is gone.
  target: { type: Object, default: null },
  under: { type: Object, default: null },
  network: { type: String, required: true },
  accountName: { type: String, required: true },
  authorName: { type: String, default: '' },
  problem: { type: String, default: '' },
  busy: { type: Boolean, default: false },
  // 'approve' or 'reject', while it is under way.
  doing: { type: String, default: '' },
});
// write: a reply of the person's own; drop: the kept words are not needed.
const emit = defineEmits(['update:text', 'publish', 'reject', 'write', 'drop', 'refresh']);

const TITLE_ID = 'inclamo-comment-draft-title';
const NOTES_ID = 'inclamo-comment-draft-notes';
const MARKER_ID = 'inclamo-comment-draft-marker';
const heading = ref(null);
const field = ref(null);

const waiting = computed(() => props.draft.state === 'waiting');
const title = computed(() => {
  if (waiting.value) return t('COMMENT_THREADS.DRAFT.WAITING');
  return props.authorName ? t('COMMENT_THREADS.DRAFT.TITLE', { name: props.authorName }) : t('COMMENT_THREADS.DRAFT.TITLE_NO_NAME');
});
// The comment was hidden or deleted meanwhile, or stands under a hidden one.
const lost = computed(() => !props.target || !answerable(props.target));
const covered = computed(() => !lost.value && underHidden(props.target));
// Whatever changes by itself: the draft, its words, or what its buttons do.
const unread = useReadingTime(() => [props.draft.turn_id, props.draft.state, props.draft.text, props.outdated].join(' '));
const ready = computed(() => Boolean(props.text.trim()) && !props.busy && !unread.value && !props.outdated && !props.doubt && !lost.value && !covered.value);
// A long draft is to be read before it is published: the field grows with it.
// Browsers that cannot size it by its text get so many rows as it may need.
const LINE = 70; // characters
const rows = computed(() => {
  const lines = props.text.split('\n').reduce((sum, line) => sum + Math.max(1, Math.ceil(line.length / LINE)), 0);
  return Math.min(8, Math.max(3, lines));
});
const notice = computed(() => {
  // One that may be out is not called unpublished.
  if (props.outdated) return props.doubt ? '' : t(`COMMENT_THREADS.DRAFT.${props.newer ? 'OUTDATED_NEWER' : 'OUTDATED'}`);
  if (lost.value) return t('COMMENT_THREADS.DRAFT.LOST');
  if (covered.value) return t('COMMENT_THREADS.COMPOSER.UNDER_HIDDEN', { network: t(`PUBLICATIONS.NETWORKS.${props.network}`) });
  // For whoever comes after the one who has seen why, or when the AI was to send it.
  const why = props.draft.problem && !waiting.value && !props.problem && !props.doubt ? notPublishedWhy(props.draft.problem, props.network) : '';
  return [props.rewritten && t('COMMENT_THREADS.DRAFT.REWRITTEN'), why].filter(Boolean).join(' ');
});
const publish = () => {
  if (ready.value) emit('publish');
};
const reject = () => {
  if (!props.busy && !unread.value) emit('reject');
};
const drop = () => {
  if (!props.busy && !unread.value) emit('drop');
};
const focus = () => heading.value?.focus({ preventScroll: true });

defineExpose({ focus, focusText: () => (field.value || heading.value)?.focus() });
</script>

<template>
  <section class="flex flex-col gap-2 rounded-lg border border-n-iris-6 bg-n-iris-2 p-3" :aria-labelledby="TITLE_ID" data-testid="comment-draft" :data-state="draft.state" :data-target="draft.target_id">
    <div class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
      <h3 :id="TITLE_ID" ref="heading" tabindex="-1" class="m-0 flex min-w-0 items-center gap-1.5 text-sm font-semibold leading-5 outline-none">
        <span :class="waiting ? 'i-lucide-clock-3' : 'i-lucide-sparkles'" class="size-4 shrink-0 text-n-iris-11" aria-hidden="true" />
        <span class="min-w-0 break-words">{{ title }}</span>
      </h3>
      <Button type="button" variant="link" size="xs" class="h-auto px-0 py-0.5 text-n-blue-11" data-testid="comment-draft-write" @click="emit('write')">{{ t('COMMENT_THREADS.DRAFT.WRITE') }}</Button>
    </div>
    <p v-if="waiting && !outdated" class="mb-0 break-words text-xs leading-5" data-testid="comment-draft-why">{{ waitingWhy(draft) }}</p>
    <ReplyAudience v-if="target" :id="NOTES_ID" :target="target" :under="under" :network="network" :account-name="accountName" />
    <p v-if="notice" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-draft-notice">{{ notice }}</p>
    <ReplyDoubt v-if="doubt" :text="doubt" :refreshing="refreshing" @refresh="emit('refresh')" @left="nextTick(focus)" />
    <p v-else-if="problem" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-draft-problem">{{ problem }}</p>
    <p v-if="waiting && !outdated" class="mb-0 max-h-32 overflow-y-auto whitespace-pre-wrap break-words border-0 border-s-2 border-solid border-n-strong ps-3 leading-5 [overflow-wrap:anywhere]" data-testid="comment-draft-waiting-text">{{ text }} {{ draft.marker }}</p>
    <template v-else>
      <textarea
        ref="field"
        :rows="rows"
        class="!mb-0 !h-auto max-h-44 min-h-[4.75rem] w-full resize-none [field-sizing:content]"
        :value="text"
        :readonly="Boolean(doing) || outdated"
        :aria-label="t('COMMENT_THREADS.DRAFT.LABEL')"
        :aria-describedby="`${NOTES_ID} ${MARKER_ID}`"
        data-testid="comment-draft-text"
        @input="emit('update:text', $event.target.value)"
      />
      <p :id="MARKER_ID" class="mb-0 text-xs leading-5 text-n-slate-11">{{ t('COMMENT_THREADS.DRAFT.MARKER') }} <span class="font-medium text-n-slate-12" data-testid="comment-draft-marker">{{ draft.marker }}</span></p>
    </template>
    <!-- On a phone the button of the menu lies over the lower corner. -->
    <div class="flex flex-wrap items-center justify-end gap-2 max-md:min-h-12 max-md:ps-16">
      <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
      <Button v-if="outdated" type="button" variant="outline" class="aria-disabled:opacity-50" :aria-disabled="busy || unread" data-testid="comment-draft-drop" @click="drop">{{ t(`COMMENT_THREADS.DRAFT.${newer ? 'DROP_NEWER' : 'DROP'}`) }}</Button>
      <template v-else>
        <Button type="button" variant="ghost" class="aria-disabled:opacity-50" :aria-disabled="busy || unread" data-testid="comment-draft-reject" @click="reject">
          {{ t(`COMMENT_THREADS.DRAFT.${doing === 'reject' ? 'REJECTING' : 'REJECT'}`) }}
        </Button>
        <Button v-if="!waiting" type="button" class="aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="comment-draft-publish" @click="publish">
          <span class="i-lucide-send size-4" aria-hidden="true" />
          {{ t(`COMMENT_THREADS.DRAFT.${doing === 'approve' ? 'PUBLISHING' : 'PUBLISH'}`) }}
        </Button>
      </template>
    </div>
  </section>
</template>
