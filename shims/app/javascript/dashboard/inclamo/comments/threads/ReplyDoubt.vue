<script setup>
// Says that nobody knows whether a reply is out, beside what has to wait until
// that is looked at, and has Meta asked for it.
import { onBeforeUnmount, ref } from 'vue';
import { Button } from '../../ui/button';
import { t } from '../../i18n';

defineProps({
  text: { type: String, required: true },
  refreshing: { type: Boolean, default: false },
});
// left: the doubt is over, and the keyboard's focus is going with it.
const emit = defineEmits(['refresh', 'left']);

const box = ref(null);
onBeforeUnmount(() => {
  if (box.value.contains(document.activeElement)) emit('left');
});
</script>

<template>
  <div ref="box" role="alert" class="flex flex-wrap items-center gap-2 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-doubt">
    <span class="min-w-0 break-words">{{ text }}</span>
    <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
    <Button type="button" variant="outline" size="xs" class="aria-disabled:opacity-60" :aria-disabled="refreshing" data-testid="comment-doubt-refresh" @click="emit('refresh')">
      {{ t(refreshing ? 'COMMENT_THREADS.COMPOSER.REFRESHING' : 'PUBLICATIONS.REFRESH') }}
    </Button>
  </div>
</template>
