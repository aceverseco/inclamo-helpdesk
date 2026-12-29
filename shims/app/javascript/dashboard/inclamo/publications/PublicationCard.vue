<script setup>
// One published post or Reel: its picture, caption and the product or link
// chosen for it. The picture and the button below it open the editor.
import { computed } from 'vue';
import NetworkMark from './NetworkMark.vue';
import PublicationPreview from './PublicationPreview.vue';
import { choiceOf, nameOf, productName, publicationKey, readableLink } from './publication';
import { t } from '../i18n';
import { date } from '../format';

const props = defineProps({
  publication: { type: Object, required: true },
  // An account without a store is offered a link only.
  withoutStore: { type: Boolean, default: false },
});
const emit = defineEmits(['edit']);

const binding = computed(() => props.publication.binding);
const choice = computed(() => choiceOf(binding.value));
const name = computed(() => nameOf(props.publication));
</script>

<template>
  <article
    class="flex min-w-0 flex-1 flex-col overflow-hidden rounded-[0.875rem] border border-n-weak bg-n-surface-1 transition-shadow hover:shadow-md"
    data-testid="publication-card"
    :data-publication="publicationKey(publication)"
    :data-binding="choice"
  >
    <div class="relative aspect-[1.52] w-full overflow-hidden bg-n-slate-3">
      <button
        v-if="publication.bindable"
        type="button"
        class="block size-full rounded-none p-0 focus-visible:!-outline-offset-2"
        :aria-label="t(withoutStore ? 'PUBLICATIONS.CARD.OPEN_LINK' : 'PUBLICATIONS.CARD.OPEN', { name })"
        data-testid="publication-open"
        @click="emit('edit')"
      >
        <PublicationPreview :publication="publication" />
      </button>
      <PublicationPreview v-else :publication="publication" />
      <NetworkMark :network="publication.network" class="pointer-events-none absolute top-3 rounded-md bg-n-surface-1 px-1.5 py-1 shadow-sm ltr:left-3 rtl:right-3" />
      <span
        v-if="publication.type === 'reel'"
        class="pointer-events-none absolute top-3 inline-flex items-center gap-1 rounded-md bg-n-surface-1 px-1.5 py-1 text-xs font-medium text-n-slate-12 shadow-sm ltr:right-3 rtl:left-3"
      >
        <span class="i-lucide-clapperboard size-4" aria-hidden="true" />
        {{ t('PUBLICATIONS.REEL') }}
      </span>
    </div>

    <div class="flex flex-1 flex-col gap-1.5 p-4">
      <h2 class="line-clamp-2 break-words text-sm font-semibold" :class="publication.caption ? 'text-n-slate-12' : 'text-n-slate-11'">{{ name }}</h2>
      <div class="flex items-center gap-1.5 text-xs text-n-slate-11">
        <time class="shrink-0" :datetime="publication.published_at">{{ date(publication.published_at) }}</time>
        <span aria-hidden="true">·</span>
        <span class="min-w-0 truncate" :title="publication.account_name">{{ publication.account_name }}</span>
        <a
          v-if="publication.permalink"
          :href="publication.permalink"
          target="_blank"
          rel="noopener noreferrer"
          class="ms-auto inline-flex shrink-0 rounded p-1 text-n-slate-11 hover:text-n-slate-12"
          :title="t(`PUBLICATIONS.ORIGINAL.${publication.network}`)"
          :aria-label="t('PUBLICATIONS.CARD.ORIGINAL', { where: t(`PUBLICATIONS.ORIGINAL.${publication.network}`), name })"
          data-testid="publication-original"
        >
          <span class="i-lucide-external-link size-3.5" aria-hidden="true" />
        </a>
      </div>

      <p v-if="!publication.bindable" class="mb-0 mt-auto pt-1.5 text-xs text-n-slate-11">{{ t('PUBLICATIONS.CARD.NOT_BINDABLE') }}</p>
      <button
        v-else
        type="button"
        class="mt-auto flex min-h-11 w-full items-center gap-2.5 border px-3 py-2 text-start text-xs font-medium"
        :class="
          choice === 'unbound'
            ? 'justify-center border-dashed border-n-blue-8 bg-n-blue-2 text-n-blue-11 hover:bg-n-blue-3'
            : 'border-solid border-n-weak text-n-slate-12 hover:bg-n-alpha-1'
        "
        data-testid="publication-bind"
        @click="emit('edit')"
      >
        <template v-if="choice === 'unbound'">
          <span class="i-lucide-plus size-4 shrink-0" aria-hidden="true" />
          {{ t(withoutStore ? 'PUBLICATIONS.EDITOR.LINK' : 'PUBLICATIONS.CARD.BIND') }}
        </template>
        <template v-else-if="choice === 'product'">
          <img v-if="binding.product.image_url" :src="binding.product.image_url" alt="" class="size-7 shrink-0 rounded object-cover" />
          <span v-else class="i-lucide-shopping-bag size-4 shrink-0 text-n-slate-11" aria-hidden="true" />
          <span class="flex min-w-0 flex-1 flex-col">
            <span class="truncate" :title="binding.product.title">{{ productName(binding.product) }}</span>
            <span v-if="binding.product.state !== 'active'" class="font-normal text-n-amber-11">{{ t(`PUBLICATIONS.PRODUCT.${binding.product.state}`) }}</span>
          </span>
        </template>
        <template v-else>
          <span class="i-lucide-link size-4 shrink-0 text-n-slate-11" aria-hidden="true" />
          <span class="min-w-0 flex-1 truncate" :title="binding.url">{{ readableLink(binding.url) }}</span>
        </template>
        <span class="sr-only">{{ t('PUBLICATIONS.CARD.CHOICE_FOR', { name }) }}</span>
        <span v-if="choice !== 'unbound'" class="i-lucide-chevron-right size-4 shrink-0 text-n-slate-11 rtl:rotate-180" aria-hidden="true" />
      </button>
    </div>
  </article>
</template>
