<script setup>
// Kinds of comments, each with what happens to it, what happens when the AI
// has no answer, and what holds back the replies that go out without a person.
import { computed } from 'vue';
import { t } from '../i18n';

const props = defineProps({
  // { product_question: 'draft', … }, in the order to show.
  modes: { type: Object, required: true },
  // 'staff' or 'skip', one of NO_ANSWER.
  noAnswer: { type: String, required: true },
  // The id of what stands in the slot to change that, which the words then name.
  control: { type: String, default: '' },
});
const limited = computed(() => Object.values(props.modes).includes('automatic'));
const ROW = 'flex flex-col gap-x-4 sm:grid sm:grid-cols-[14rem_1fr]';
</script>

<template>
  <dl class="m-0 flex flex-col gap-1.5">
    <div v-for="(mode, category) in modes" :key="category" :class="ROW" :data-category="category" :data-mode="mode">
      <dt class="font-medium text-n-slate-12">{{ t(`COMMENTS.CATEGORIES.${category}`) }}</dt>
      <dd class="m-0 text-n-slate-11">{{ t(`COMMENTS.MODES.${mode}`) }}</dd>
    </div>
    <div :class="[ROW, { 'gap-y-1 sm:items-center': control }]" :data-no-answer="noAnswer">
      <dt class="font-medium text-n-slate-12">
        <label v-if="control" :id="`${control}-label`" :for="control" class="!mb-0 !leading-5">{{ t('COMMENTS.NO_ANSWER.TITLE') }}</label>
        <template v-else>{{ t('COMMENTS.NO_ANSWER.TITLE') }}</template>
      </dt>
      <dd class="m-0 min-w-0 text-n-slate-11"><slot>{{ t(`COMMENTS.NO_ANSWER.WAYS.${noAnswer}`) }}</slot></dd>
    </div>
  </dl>
  <p v-if="limited" class="mb-0 max-w-2xl leading-5 text-n-slate-11" data-testid="comments-limited">{{ t('COMMENTS.LIMITED') }}</p>
</template>
