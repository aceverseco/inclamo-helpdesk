<script setup>
// Kinds of comments, each with what happens to it.
import { t } from '../i18n';

defineProps({
  // { product_question: 'draft', … }, in the order to show.
  modes: { type: Object, required: true },
});
</script>

<template>
  <dl class="m-0 flex flex-col gap-1.5">
    <div v-for="(mode, category) in modes" :key="category" class="flex flex-col gap-x-4 sm:grid sm:grid-cols-[14rem_1fr]" :data-category="category" :data-mode="mode">
      <dt class="font-medium text-n-slate-12">{{ t(`COMMENTS.CATEGORIES.${category}`) }}</dt>
      <dd class="m-0 text-n-slate-11">{{ t(`COMMENTS.MODES.${mode}`) }}</dd>
    </div>
  </dl>
</template>
