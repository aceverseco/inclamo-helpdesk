<script setup>
// What keeps a WhatsApp number from working as it should, with a place for the
// one thing to do about it.
</script>

<template>
  <div class="flex flex-wrap items-center gap-x-4 gap-y-2 rounded-lg border border-n-amber-6 bg-n-amber-3 px-3 py-2.5 text-sm leading-5 text-n-slate-12">
    <div class="flex min-w-0 flex-1 basis-60 items-start gap-2.5">
      <span class="i-lucide-triangle-alert mt-0.5 size-4 shrink-0 text-n-amber-11" aria-hidden="true" />
      <p class="mb-0 min-w-0"><slot /></p>
    </div>
    <slot name="action" />
  </div>
</template>
