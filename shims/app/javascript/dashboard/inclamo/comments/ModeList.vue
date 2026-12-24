<script setup>
// Kinds of comments, each with what happens to it, and what holds back the
// replies that go out without a person.
import { computed } from 'vue';
import { t } from '../i18n';

const props = defineProps({
  // { product_question: 'draft', … }, in the order to show.
  modes: { type: Object, required: true },
});
const limited = computed(() => Object.values(props.modes).includes('automatic'));
</script>

<template>
  <dl class="m-0 flex flex-col gap-1.5">
    <div v-for="(mode, category) in modes" :key="category" class="flex flex-col gap-x-4 sm:grid sm:grid-cols-[14rem_1fr]" :data-category="category" :data-mode="mode">
      <dt class="font-medium text-n-slate-12">{{ t(`COMMENTS.CATEGORIES.${category}`) }}</dt>
      <dd class="m-0 text-n-slate-11">{{ t(`COMMENTS.MODES.${mode}`) }}</dd>
    </div>
  </dl>
  <p v-if="limited" class="mb-0 max-w-2xl leading-5 text-n-slate-11" data-testid="comments-limited">{{ t('COMMENTS.LIMITED') }}</p>
</template>
