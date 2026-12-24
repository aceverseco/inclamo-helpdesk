<script setup>
// Writes a public reply to one comment. Who says it, who will see it and where
// it lands stay in view beside the text, and the text stays until Meta has it.
import { computed, nextTick, ref, watch } from 'vue';
import { Button } from '../../ui/button';
import { answerable, firstLevel, saidIn } from './threads';
import { t } from '../../i18n';

const props = defineProps({
  text: { type: String, required: true },
  target: { type: Object, required: true },
  // The comment the network puts the reply under, when that is another one on screen.
  under: { type: Object, default: null },
  network: { type: String, required: true },
  accountName: { type: String, required: true },
  problem: { type: String, default: '' },
  // Why nobody knows whether an earlier reply to this comment is out…
  doubt: { type: String, default: '' },
  // …whether the text has to wait until that is looked at…
  held: { type: Boolean, default: false },
  // …or the look has not shown it, so that it would go out once more.
  again: { type: Boolean, default: false },
  busy: { type: Boolean, default: false },
  sending: { type: Boolean, default: false },
  refreshing: { type: Boolean, default: false },
});
const emit = defineEmits(['update:text', 'send', 'refresh']);

const NOTES_ID = 'inclamo-comment-composer-notes';
const field = ref(null);

const network = computed(() => t(`PUBLICATIONS.NETWORKS.${props.network}`));
const place = computed(() => {
  const { prefix } = props.target.reply_place || {};
  const words = [];
  // Also when the helpdesk does not have the comment it will stand under.
  if (!firstLevel(props.target)) {
    words.push(props.under ? t('COMMENT_THREADS.COMPOSER.PLACE', { network: network.value, text: saidIn(props.under) }) : t('COMMENT_THREADS.COMPOSER.PLACE_FIRST', { network: network.value }));
  }
  if (prefix) words.push(t('COMMENT_THREADS.COMPOSER.PREFIX', { name: prefix.trim() }));
  return words.join(' ');
});
// The comment was hidden or deleted while the reply was being written.
const lost = computed(() => !answerable(props.target));
// The one the reply would stand under is hidden: Instagram takes none there.
const covered = computed(() => !lost.value && Boolean(props.target.reply_place?.hidden));
const ready = computed(() => Boolean(props.text.trim()) && !props.busy && !lost.value && !covered.value && !props.held);
const send = () => {
  if (ready.value) emit('send');
};
const refreshButton = ref(null);
// The button goes away with the doubt: the keyboard goes on in the text.
watch(
  () => Boolean(props.doubt),
  async there => {
    if (there || document.activeElement !== refreshButton.value?.$el) return;
    await nextTick();
    field.value?.focus();
  }
);

defineExpose({ focus: () => field.value?.focus() });
</script>

<template>
  <div class="flex flex-col gap-2" data-testid="comment-composer" :data-target="target.id">
    <div :id="NOTES_ID" class="flex flex-col gap-0.5 text-xs leading-5 text-n-slate-11">
      <p class="mb-0 line-clamp-2 break-words" data-testid="comment-audience">
        <span class="i-lucide-globe me-1 inline-block size-3.5 align-[-0.1875rem]" aria-hidden="true" />{{ t('COMMENT_THREADS.COMPOSER.AUDIENCE', { account: accountName, text: saidIn(target) }) }}
      </p>
      <p v-if="place" class="mb-0 break-words" data-testid="comment-place">{{ place }}</p>
    </div>
    <p v-if="lost" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-target-lost">{{ t('COMMENT_THREADS.COMPOSER.LOST') }}</p>
    <p v-else-if="covered" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-under-hidden">{{ t('COMMENT_THREADS.COMPOSER.UNDER_HIDDEN', { network }) }}</p>
    <div v-if="doubt" role="alert" class="flex flex-wrap items-center gap-2 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-doubt">
      <span class="min-w-0 break-words">{{ doubt }}</span>
      <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
      <Button ref="refreshButton" type="button" variant="outline" size="xs" class="aria-disabled:opacity-60" :aria-disabled="refreshing" data-testid="comment-doubt-refresh" @click="emit('refresh')">
        {{ t(refreshing ? 'COMMENT_THREADS.COMPOSER.REFRESHING' : 'PUBLICATIONS.REFRESH') }}
      </Button>
    </div>
    <p v-else-if="problem && !covered" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-problem">{{ problem }}</p>
    <textarea
      ref="field"
      rows="3"
      class="!mb-0 !h-auto resize-none"
      :value="text"
      :readonly="sending"
      :placeholder="t('COMMENT_THREADS.COMPOSER.PLACEHOLDER')"
      :aria-label="t('COMMENT_THREADS.COMPOSER.LABEL')"
      :aria-describedby="NOTES_ID"
      data-testid="comment-text"
      @input="emit('update:text', $event.target.value)"
    />
    <!-- On a phone the button of the menu lies over the lower corner. -->
    <div class="flex items-center justify-end max-md:min-h-12 max-md:ps-16">
      <Button type="button" class="aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="comment-send" @click="send">
        <span class="i-lucide-send size-4" aria-hidden="true" />
        {{ t(`COMMENT_THREADS.COMPOSER.${sending ? 'SENDING' : again ? 'SEND_AGAIN' : 'SEND'}`) }}
      </Button>
    </div>
  </div>
</template>
