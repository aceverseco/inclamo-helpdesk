<script setup>
// The network a publication or a source belongs to: its sign and its name.
import { computed } from 'vue';
import { t } from '../i18n';

const props = defineProps({
  network: { type: String, required: true },
});

const icon = computed(() => (props.network === 'instagram' ? 'i-woot-instagram-color' : 'i-logos-facebook'));
</script>

<template>
  <span class="inline-flex shrink-0 items-center gap-1.5 text-xs font-medium text-n-slate-12">
    <span :class="icon" class="size-4" aria-hidden="true" />
    {{ t(`PUBLICATIONS.NETWORKS.${network}`) }}
  </span>
</template>
