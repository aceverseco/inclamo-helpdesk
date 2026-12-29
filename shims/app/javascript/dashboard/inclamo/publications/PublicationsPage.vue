<script setup>
// Posts & Reels: what the member's Facebook Pages and Instagram accounts have
// published, and the product or link chosen for each. Looking, refreshing and
// choosing send nothing to anyone.
import { computed, nextTick, ref, shallowRef } from 'vue';
import { useAccount } from 'dashboard/composables/useAccount';
import { useMapGetter } from 'dashboard/composables/store';
import { Button } from '../ui/button';
import PublicationCard from './PublicationCard.vue';
import PublicationEditor from './PublicationEditor.vue';
import SourceProblem from './SourceProblem.vue';
import { publicationKey } from './publication';
import { useGallery } from './useGallery';
import { needsReconnecting, usePageReconnect } from './usePageReconnect';
import { useWithoutStore } from '../withoutStore';
import { t } from '../i18n';
import { date } from '../format';

const CHOICES = ['all', 'unbound', 'product', 'link'];

const { accountId } = useAccount();
const role = useMapGetter('getCurrentRole');
const administrator = computed(() => role.value === 'administrator');
const withoutStore = useWithoutStore(accountId);
const { filters, filtered, publications, sources, catalogue, page, loading, failed, load, apply, clearFilters } = useGallery(accountId);

const heading = ref(null);
const grid = ref(null);
const editor = ref(null);
const editing = shallowRef(null);

const problems = computed(() => sources.value.filter(source => (source.status && source.status !== 'ok') || source.missing.length));
const nothing = computed(() => !loading.value && !failed.value && !publications.value.length && !page.value.has_more);
const nothingText = computed(() => {
  if (!sources.value.length) return t(administrator.value ? 'PUBLICATIONS.EMPTY.NO_SOURCES' : 'PUBLICATIONS.EMPTY.NO_SOURCES_AGENT');
  if (filtered.value) return t('PUBLICATIONS.EMPTY.NOTHING_FOUND');
  return t(problems.value.length ? 'PUBLICATIONS.EMPTY.NOTHING_READ' : 'PUBLICATIONS.EMPTY.NOTHING_PUBLISHED');
});

// Gives the keyboard a place to go on from when what had the focus is gone:
// a card, or the heading. Whoever has moved on meanwhile is left where they are.
// The list does not move: a new card stands where the button was.
const keepFocus = async index => {
  await nextTick();
  if (document.activeElement !== document.body) return;
  const card = grid.value?.children[index];
  (card?.querySelector('button, a') || heading.value)?.focus({ preventScroll: true });
};

const refresh = () => {
  if (loading.value !== 'list') load({ fresh: true });
};
const showMore = async () => {
  if (loading.value) return;
  const shown = new Set(publications.value.map(publicationKey));
  await load({ more: true });
  // The button goes away with the last page.
  if (page.value.has_more) return;
  const added = publications.value.findIndex(publication => !shown.has(publicationKey(publication)));
  keepFocus(added < 0 ? publications.value.length - 1 : added);
};

const { canConnect, connecting, reconnect } = usePageReconnect({
  needed: computed(() => administrator.value && problems.value.some(needsReconnecting)),
  connected: async inboxId => {
    await load({ fresh: true });
    keepFocus();
    return problems.value.some(source => source.inbox_id === inboxId && needsReconnecting(source));
  },
});

// Where the card the editor was opened from stands in the list.
let place = 0;
const edit = async (publication, index) => {
  place = index;
  editing.value = publication;
  await nextTick();
  editor.value.open();
};
const changed = (publication, binding) => apply(publicationKey(publication), binding);
// The card may have left the list by the filter: the one now in its place goes on.
const closed = () => keepFocus(Math.min(place, publications.value.length - 1));
</script>

<template>
  <section class="flex h-full w-full min-w-0 flex-col overflow-y-auto bg-n-surface-1 text-sm text-n-slate-12" data-testid="publications-page">
    <div class="mx-auto flex w-full max-w-[84.375rem] flex-col gap-5 px-4 pb-24 pt-5 md:px-8 md:pb-8 md:pt-7">
      <header class="flex flex-wrap items-center gap-3">
        <h1 ref="heading" tabindex="-1" class="me-auto text-[1.375rem] font-semibold leading-8 tracking-tight outline-none">{{ t('PUBLICATIONS.TITLE') }}</h1>
        <div class="flex w-full min-w-0 items-center gap-3 md:w-auto">
          <select v-model="filters.source" class="!mb-0 min-w-0 flex-1 truncate md:!w-auto md:max-w-xs md:flex-none" :aria-label="t('PUBLICATIONS.SOURCE')" data-testid="publications-source">
            <option value="">{{ t('PUBLICATIONS.ALL_SOURCES') }}</option>
            <option v-for="source in sources" :key="source.id" :value="source.id">{{ source.name }} · {{ t(`PUBLICATIONS.NETWORKS.${source.network}`) }}</option>
          </select>
          <Button type="button" variant="outline" size="icon-lg" :title="t('PUBLICATIONS.REFRESH')" :aria-label="t('PUBLICATIONS.REFRESH')" data-testid="publications-refresh" @click="refresh">
            <span class="i-lucide-refresh-cw size-4" :class="{ 'motion-safe:animate-spin': loading === 'list' }" aria-hidden="true" />
          </Button>
        </div>
      </header>

      <div class="flex flex-col-reverse gap-3 md:flex-row md:items-center md:justify-between">
        <div class="-mx-1 flex gap-1 overflow-x-auto px-1 py-1" role="group" :aria-label="t('PUBLICATIONS.FILTER')">
          <button
            v-for="one in CHOICES"
            :key="one"
            type="button"
            class="shrink-0 whitespace-nowrap px-3 py-1.5 text-sm font-medium"
            :class="filters.binding === one ? 'bg-n-blue-4 text-n-slate-12' : 'text-n-slate-11 hover:bg-n-alpha-1'"
            :aria-pressed="filters.binding === one"
            :data-testid="`publications-filter-${one}`"
            @click="filters.binding = one"
          >
            {{ t(`PUBLICATIONS.FILTERS.${one}`) }}
          </button>
        </div>
        <div class="relative w-full md:w-60">
          <span class="i-lucide-search pointer-events-none absolute top-1/2 size-4 -translate-y-1/2 text-n-slate-11 ltr:left-3 rtl:right-3" aria-hidden="true" />
          <input
            v-model="filters.query"
            type="search"
            class="!mb-0 ltr:!pl-9 rtl:!pr-9"
            :placeholder="t('PUBLICATIONS.SEARCH')"
            :aria-label="t('PUBLICATIONS.SEARCH_LABEL')"
            data-testid="publications-search"
            @keydown.enter.prevent="load()"
          />
        </div>
      </div>

      <div v-if="problems.length" role="status">
        <ul class="reset-base m-0 flex list-none flex-col gap-2 p-0">
          <SourceProblem v-for="source in problems" :key="source.id" :source="source" :administrator="administrator" :can-connect="canConnect" :connecting="connecting" @reconnect="reconnect(source)" />
        </ul>
      </div>

      <div v-if="failed === 'list'" role="alert" class="flex flex-wrap items-center gap-3 rounded-lg bg-n-ruby-3 px-3 py-2.5 text-n-ruby-11">
        {{ t('PUBLICATIONS.FAILED') }}
        <Button type="button" variant="outline" size="sm" class="text-n-slate-12" @click="load()">{{ t('PUBLICATIONS.RETRY') }}</Button>
      </div>

      <p v-if="loading === 'list' && !publications.length" role="status" class="mb-0 py-10 text-center text-n-slate-11">{{ t('PUBLICATIONS.LOADING') }}</p>
      <div v-else-if="nothing" role="status" class="flex flex-col items-center gap-3 py-12 text-center text-n-slate-11" data-testid="publications-empty">
        <span class="i-lucide-image size-6" aria-hidden="true" />
        <p class="mb-0 max-w-md">{{ nothingText }}</p>
        <RouterLink v-if="!sources.length && administrator" :to="{ name: 'settings_inbox_new', params: { accountId } }" class="font-medium text-n-blue-11 underline">{{ t('PUBLICATIONS.EMPTY.CONNECT') }}</RouterLink>
        <Button v-else-if="sources.length && filtered" type="button" variant="outline" size="sm" class="text-n-slate-12" @click="clearFilters">{{ t('PUBLICATIONS.CLEAR_FILTERS') }}</Button>
      </div>

      <ul
        v-if="publications.length"
        ref="grid"
        class="reset-base m-0 grid list-none grid-cols-1 gap-4 p-0 transition-opacity min-[516px]:grid-cols-2 lg:grid-cols-3 xl:gap-5"
        :class="{ 'opacity-60': loading === 'list' }"
        :aria-busy="loading === 'list'"
      >
        <li v-for="(publication, index) in publications" :key="publicationKey(publication)" class="flex min-w-0">
          <PublicationCard :publication="publication" :without-store="withoutStore" @edit="edit(publication, index)" />
        </li>
      </ul>

      <div v-if="page.has_more && loading !== 'list'" class="flex flex-col items-center gap-2 text-center">
        <p v-if="page.searched_to" role="status" class="mb-0 text-n-slate-11">{{ t('PUBLICATIONS.SEARCHED_TO', { date: date(page.searched_to) }) }}</p>
        <p v-if="failed === 'more'" role="alert" class="mb-0 text-n-ruby-11">{{ t('PUBLICATIONS.MORE_FAILED') }}</p>
        <Button type="button" variant="outline" :aria-disabled="loading === 'more'" class="aria-disabled:opacity-60" data-testid="publications-more" @click="showMore">
          {{ loading === 'more' ? t('PUBLICATIONS.LOADING') : t(page.searched_to ? 'PUBLICATIONS.SEARCH_FURTHER' : 'PUBLICATIONS.MORE') }}
        </Button>
      </div>
    </div>

    <PublicationEditor v-if="editing" ref="editor" :publication="editing" :catalogue="catalogue" :without-store="withoutStore" @changed="changed" @close="closed" />
  </section>
</template>
