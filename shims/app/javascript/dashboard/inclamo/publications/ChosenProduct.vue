<script setup>
// The product chosen for a publication, with what the store says of it now.
import { productName } from './publication';
import { t } from '../i18n';

defineProps({
  product: { type: Object, required: true },
});
</script>

<template>
  <div class="flex items-center gap-3 rounded-lg border border-n-strong bg-n-blue-2 px-3 py-2.5" data-testid="publication-chosen">
    <img v-if="product.image_url" :src="product.image_url" alt="" class="size-10 shrink-0 rounded-md object-cover" />
    <span v-else class="i-lucide-shopping-bag size-5 shrink-0 text-n-slate-11" aria-hidden="true" />
    <span class="flex min-w-0 flex-col">
      <span class="text-xs text-n-slate-11">{{ t('PUBLICATIONS.EDITOR.CHOSEN') }}</span>
      <span class="break-words font-medium">{{ productName(product) }}</span>
      <span v-if="product.state !== 'active'" class="text-xs text-n-amber-11">{{ t(`PUBLICATIONS.PRODUCT.${product.state}`) }}</span>
    </span>
  </div>
</template>
