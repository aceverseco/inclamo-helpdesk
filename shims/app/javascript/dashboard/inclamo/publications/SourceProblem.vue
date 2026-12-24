<script setup>
// A source whose posts could not be read, or not all of them: what happened
// and who can do what about it. The other sources stay usable.
import { computed } from 'vue';
import { Button } from '../ui/button';
import { needsReconnecting } from './usePageReconnect';
import { t } from '../i18n';

const props = defineProps({
  source: { type: Object, required: true },
  administrator: { type: Boolean, default: false },
  // Whether the installation has a Facebook app to log in with.
  canConnect: { type: Boolean, default: false },
  // The inbox being connected again now, if any.
  connecting: { type: Number, default: null },
});
const emit = defineEmits(['reconnect']);

const textId = computed(() => `inclamo-source-problem-${props.source.id}`);
const failed = computed(() => props.source.status && props.source.status !== 'ok');
const text = computed(() => {
  const words = { name: props.source.name, network: t(`PUBLICATIONS.NETWORKS.${props.source.network}`) };
  return failed.value ? t(`PUBLICATIONS.PROBLEMS.${props.source.status}`, words) : t('PUBLICATIONS.PROBLEMS.reels', words);
});
// Only a new authorization by an administrator helps here; the rest passes by itself.
const offered = computed(() => needsReconnecting(props.source) && props.administrator && props.canConnect);
const advice = computed(() => {
  if (!needsReconnecting(props.source) || offered.value) return '';
  return t(props.administrator ? 'PUBLICATIONS.RECONNECT.NO_APP' : 'PUBLICATIONS.PROBLEMS.ASK_ADMINISTRATOR');
});
</script>

<template>
  <li
    class="flex flex-col items-start gap-2 rounded-lg border border-n-amber-6 bg-n-amber-3 px-3 py-2.5 text-sm leading-5 text-n-slate-12 md:flex-row md:items-center md:gap-4"
    data-testid="publications-source-problem"
    :data-source="source.id"
    :data-status="source.status"
  >
    <span class="flex min-w-0 max-w-full items-start gap-2.5 md:flex-1">
      <span class="i-lucide-triangle-alert mt-0.5 size-4 shrink-0 text-n-amber-11" aria-hidden="true" />
      <span :id="textId" class="min-w-0 break-words">{{ text }} {{ advice }}</span>
    </span>
    <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
    <Button
      v-if="offered"
      type="button"
      variant="outline"
      size="sm"
      class="shrink-0 aria-disabled:opacity-60 max-md:ms-[1.625rem]"
      :aria-disabled="Boolean(connecting)"
      :aria-describedby="textId"
      data-testid="publications-reconnect"
      @click="emit('reconnect')"
    >
      {{ t(connecting === source.inbox_id ? 'PUBLICATIONS.RECONNECT.CONNECTING' : 'PUBLICATIONS.RECONNECT.CONNECT') }}
    </Button>
  </li>
</template>
