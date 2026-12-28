<script setup>
// Writes a public reply to one comment. Who says it, who will see it and where
// it lands stay in view beside the text, and the text stays until Meta has it.
import { computed, nextTick, ref } from 'vue';
import { Button } from '../../ui/button';
import ReplyAudience from './ReplyAudience.vue';
import ReplyDoubt from './ReplyDoubt.vue';
import { useReadingTime } from './useReadingTime';
import { answerable, underHidden } from './threads';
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

// The comment was hidden or deleted while the reply was being written.
const lost = computed(() => !answerable(props.target));
const covered = computed(() => underHidden(props.target));
// Words that were here before the composer was: it has come back in place of a
// draft, and with Send where Publish stood. What is typed here needs no reading.
const unread = props.text ? useReadingTime(() => props.target.id) : ref(false);
const ready = computed(() => Boolean(props.text.trim()) && !props.busy && !unread.value && !lost.value && !covered.value && !props.held);
const send = () => {
  if (ready.value) emit('send');
};
const focus = () => field.value?.focus();

defineExpose({ focus });
</script>

<template>
  <div class="flex flex-col gap-2" data-testid="comment-composer" :data-target="target.id">
    <ReplyAudience :id="NOTES_ID" :target="target" :under="under" :network="network" :account-name="accountName" />
    <p v-if="lost" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-target-lost">{{ t('COMMENT_THREADS.COMPOSER.LOST') }}</p>
    <p v-else-if="covered" role="status" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-under-hidden">{{ t('COMMENT_THREADS.COMPOSER.UNDER_HIDDEN', { network: t(`PUBLICATIONS.NETWORKS.${network}`) }) }}</p>
    <ReplyDoubt v-if="doubt" :text="doubt" :refreshing="refreshing" @refresh="emit('refresh')" @left="nextTick(focus)" />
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
