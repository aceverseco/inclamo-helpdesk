<script setup>
// Beside every public reply, whoever wrote it: from whom it goes, who will see
// it, and where the network puts it.
import { computed } from 'vue';
import { firstLevel, saidIn } from './threads';
import { t } from '../../i18n';

const props = defineProps({
  target: { type: Object, required: true },
  // The comment the network puts the reply under, when that is another one on screen.
  under: { type: Object, default: null },
  network: { type: String, required: true },
  accountName: { type: String, required: true },
});

const place = computed(() => {
  const { prefix } = props.target.reply_place || {};
  const network = t(`PUBLICATIONS.NETWORKS.${props.network}`);
  const words = [];
  // Also when the helpdesk does not have the comment it will stand under.
  if (!firstLevel(props.target)) {
    words.push(props.under ? t('COMMENT_THREADS.COMPOSER.PLACE', { network, text: saidIn(props.under) }) : t('COMMENT_THREADS.COMPOSER.PLACE_FIRST', { network }));
  }
  if (prefix) words.push(t('COMMENT_THREADS.COMPOSER.PREFIX', { name: prefix.trim() }));
  return words.join(' ');
});
</script>

<template>
  <div class="flex flex-col gap-0.5 text-xs leading-5 text-n-slate-11">
    <p class="mb-0 line-clamp-2 break-words" data-testid="comment-audience">
      <span class="i-lucide-globe me-1 inline-block size-3.5 align-[-0.1875rem]" aria-hidden="true" />{{ t('COMMENT_THREADS.COMPOSER.AUDIENCE', { account: accountName, text: saidIn(target) }) }}
    </p>
    <p v-if="place" class="mb-0 break-words" data-testid="comment-place">{{ place }}</p>
  </div>
</template>
