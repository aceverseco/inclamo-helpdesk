<script setup>
// The picture of a publication, from the address Meta gave. Some posts have
// none, and an address expires: a placeholder stands in until a refresh
// brings a new one.
import { ref, watch } from 'vue';
import { t } from '../i18n';

const props = defineProps({
  publication: { type: Object, required: true },
});

const broken = ref(false);
watch(
  () => props.publication,
  () => {
    broken.value = false;
  }
);
</script>

<template>
  <!-- Meta is not told which page of the helpdesk shows its picture. -->
  <img
    v-if="publication.preview_url && !broken"
    :src="publication.preview_url"
    alt=""
    loading="lazy"
    referrerpolicy="no-referrer"
    class="block size-full object-cover"
    data-testid="publication-preview"
    @error="broken = true"
  />
  <span v-else class="flex size-full flex-col items-center justify-center gap-2 bg-n-slate-3 p-2 text-center text-xs text-n-slate-11" data-testid="publication-placeholder">
    <span class="i-lucide-image-off size-6" aria-hidden="true" />
    <span>{{ t('PUBLICATIONS.NO_PREVIEW') }}</span>
  </span>
</template>
