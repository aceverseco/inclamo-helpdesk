<script setup>
// A field for a token or a secret: what is typed is not shown, the browser is
// not asked to keep it, and what is wrong with it is said right under it.
import { ref, useId } from 'vue';
import Input from 'dashboard/components-next/input/Input.vue';

defineProps({
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  error: { type: String, default: '' },
});
const value = defineModel({ type: String, default: '' });

const root = ref(null);
const id = useId();
defineExpose({ focus: () => root.value?.querySelector('input')?.focus() });
</script>

<template>
  <div ref="root" class="flex min-w-0 flex-col gap-1.5">
    <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
      <label :for="id" class="!mb-0 text-heading-3 text-n-slate-12">{{ label }}</label>
      <slot name="state" />
    </div>
    <Input
      :id="id"
      v-model="value"
      type="password"
      autocomplete="off"
      spellcheck="false"
      :message-type="error ? 'error' : 'info'"
      :aria-invalid="Boolean(error)"
      :aria-describedby="`${id}-error ${id}-hint`"
    />
    <p v-if="error" :id="`${id}-error`" role="alert" class="mb-0 break-words text-sm text-n-ruby-11">{{ error }}</p>
    <p v-if="hint" :id="`${id}-hint`" class="mb-0 text-sm text-n-slate-11">{{ hint }}</p>
  </div>
</template>
