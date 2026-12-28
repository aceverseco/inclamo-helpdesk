<script setup>
// One answer to a question of the wizard, with what it means. What depends on
// the answer stands in the slot.
defineProps({
  // Of the question: the same for all of its answers.
  name: { type: String, required: true },
  value: { type: String, required: true },
  title: { type: String, required: true },
  hint: { type: String, required: true },
  testId: { type: String, required: true },
});
const chosen = defineModel({ type: String, required: true });
</script>

<template>
  <div class="flex flex-col gap-3 rounded-lg border p-3.5" :class="chosen === value ? 'border-n-blue-8 bg-n-blue-2' : 'border-n-weak'">
    <label class="!mb-0 flex cursor-pointer items-start gap-3 !leading-5">
      <input v-model="chosen" type="radio" :name="name" class="!m-0 !mt-0.5 !size-4 shrink-0" :value="value" :data-testid="testId" />
      <span class="flex min-w-0 flex-col gap-0.5">
        <span class="font-medium text-n-slate-12">{{ title }}</span>
        <span class="font-normal text-n-slate-11">{{ hint }}</span>
      </span>
    </label>
    <slot />
  </div>
</template>
