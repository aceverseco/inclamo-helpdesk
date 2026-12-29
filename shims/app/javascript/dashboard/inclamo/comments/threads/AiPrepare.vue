<script setup>
// Offers a draft of the AI for a question that waits, or says that one is on
// its way. Without a product or a link for the post the AI knows neither the
// price nor what is asked about, so that is offered first.
import { computed, ref } from 'vue';
import { Button } from '../../ui/button';
import { useReadingTime } from './useReadingTime';
import { t } from '../../i18n';

const props = defineProps({
  // It has been asked for and is not there yet.
  asked: { type: Boolean, default: false },
  // The last one that was asked for has not come.
  missed: { type: Boolean, default: false },
  // Whether the post may still get a product or a link.
  unbound: { type: Boolean, default: false },
  // Then it may get a link only.
  withoutStore: { type: Boolean, default: false },
  busy: { type: Boolean, default: false },
});
const emit = defineEmits(['prepare', 'bind']);

const status = ref(null);
const words = computed(() => {
  if (props.asked) return t('COMMENT_THREADS.PREPARE.ASKED');
  if (props.missed) return t('COMMENT_THREADS.PREPARE.MISSED');
  if (!props.unbound) return t('COMMENT_THREADS.PREPARE.OFFER');
  return t(props.withoutStore ? 'COMMENT_THREADS.PREPARE.NO_LINK' : 'COMMENT_THREADS.PREPARE.UNBOUND');
});
const unread = useReadingTime(() => props.asked);
const prepare = () => {
  if (!props.busy && !unread.value) emit('prepare');
};

defineExpose({ focus: () => status.value?.focus({ preventScroll: true }) });
</script>

<template>
  <div class="flex flex-wrap items-center gap-x-3 gap-y-2 rounded-lg bg-n-iris-2 px-3 py-2 text-xs leading-5" data-testid="comment-prepare" :data-asked="asked">
    <span ref="status" tabindex="-1" class="flex min-w-[min(100%,14rem)] flex-1 items-start gap-1.5 outline-none">
      <span :class="asked ? 'i-lucide-loader-circle motion-safe:animate-spin' : 'i-lucide-sparkles'" class="mt-[0.1875rem] size-3.5 shrink-0 text-n-iris-11" aria-hidden="true" />
      {{ words }}
    </span>
    <div v-if="!asked" class="flex flex-wrap gap-1.5">
      <Button v-if="unbound" type="button" variant="outline" size="xs" data-testid="comment-prepare-bind" @click="emit('bind')">{{ t(withoutStore ? 'COMMENT_THREADS.BIND_LINK' : 'COMMENT_THREADS.BIND') }}</Button>
      <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
      <Button type="button" :variant="unbound ? 'ghost' : 'outline'" size="xs" :class="{ 'opacity-60': busy }" :aria-disabled="busy || unread" data-testid="comment-prepare-draft" @click="prepare">
        {{ t(unbound ? 'COMMENT_THREADS.PREPARE.ANYWAY' : 'COMMENT_THREADS.PREPARE.PREPARE') }}
      </Button>
    </div>
  </div>
</template>
