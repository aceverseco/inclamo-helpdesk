<script setup>
// The list of questions and reviews: which are shown, what stands in the way of
// new ones, and one card for each.
import { computed, nextTick, ref } from 'vue';
import { Button } from '../ui/button';
import ActivityTime from '../workspace/ActivityTime.vue';
import { MARKETPLACES_ROUTE } from '../routes';
import { authorOf, KINDS, problemsOf, saidIn, stateLabel, titleOf } from './publicTexts';
import { t } from '../i18n';

const props = defineProps({
  // { waiting, kind, shop }, as asked for now.
  filters: { type: Object, required: true },
  filtered: { type: Boolean, default: false },
  entries: { type: Array, required: true },
  waiting: { type: Number, default: 0 },
  shops: { type: Array, default: null },
  hasMore: { type: Boolean, default: false },
  loading: { type: String, default: '' },
  failed: { type: Object, default: null },
  openId: { type: Number, default: null },
  administrator: { type: Boolean, default: false },
  accountId: { type: Number, required: true },
});
// filter: with what of the filters changes.
const emit = defineEmits(['open', 'load', 'more', 'filter', 'showAll']);

const STATES = {
  in_review: 'bg-n-slate-3 text-n-slate-11',
  published: 'bg-n-teal-3 text-n-teal-11',
  unknown: 'bg-n-amber-3 text-n-slate-12',
  blocked: 'bg-n-ruby-3 text-n-ruby-11',
  refused: 'bg-n-ruby-3 text-n-ruby-11',
};

const heading = ref(null);
const cards = ref(null);

const problems = computed(() => (props.shops || []).flatMap(shop => problemsOf(shop).map((problem, n) => ({ id: `${shop.id}-${n}`, ...problem }))));
const settings = computed(() => ({ name: MARKETPLACES_ROUTE, params: { accountId: props.accountId } }));
// New ones are promised only where some shop's lists come.
const nothingYet = computed(() => {
  const connected = (props.shops || []).filter(({ status }) => status === 'connected');
  if (!connected.length) return 'NOT_CONNECTED';
  return connected.some(shop => !problemsOf(shop).length) ? 'NOTHING_YET' : 'NOTHING';
});
const empty = computed(() => {
  if (props.shops?.length === 0) return 'NO_SHOP';
  if (!props.filtered) return nothingYet.value;
  return props.filters.waiting && !props.filters.kind && !props.filters.shop ? 'NOTHING_WAITS' : 'NOTHING_FOUND';
});
const secondsOf = time => Date.parse(time) / 1000;

// Where the person was in the list before the entry took its place.
const goBack = async () => {
  await nextTick();
  (cards.value?.querySelector('[aria-current="true"]') || heading.value)?.focus();
};
defineExpose({ goBack });
</script>

<template>
  <section class="flex min-h-0 flex-col" :aria-label="t('PUBLIC_TEXTS.LIST')">
    <div class="flex shrink-0 flex-col gap-3 px-4 pb-3 pt-4">
      <h1 ref="heading" tabindex="-1" class="m-0 text-[1.1875rem] font-semibold leading-7 tracking-tight outline-none">{{ t('PUBLIC_TEXTS.TITLE') }}</h1>
      <button
        type="button"
        class="flex items-center gap-2 self-start rounded-md px-2 py-1 text-xs font-medium"
        :class="filters.waiting ? 'bg-n-blue-4 text-n-slate-12' : 'text-n-slate-11 hover:bg-n-alpha-1'"
        :aria-pressed="filters.waiting"
        data-testid="public-waiting"
        @click="emit('filter', { waiting: !filters.waiting })"
      >
        {{ t('PUBLIC_TEXTS.WAITING') }} <span class="font-normal" data-testid="public-waiting-count">{{ waiting }}</span>
      </button>
      <select
        v-if="shops?.length > 1"
        :value="filters.shop"
        class="!mb-0 truncate"
        :aria-label="t('PUBLIC_TEXTS.SHOP')"
        data-testid="public-shop"
        @change="emit('filter', { shop: $event.target.value })"
      >
        <option value="">{{ t('PUBLIC_TEXTS.ALL_SHOPS') }}</option>
        <option v-for="shop in shops" :key="shop.id" :value="shop.id">{{ shop.name }} · {{ shop.title }}</option>
      </select>
      <div class="-mx-1 flex flex-wrap gap-0.5" role="group" :aria-label="t('PUBLIC_TEXTS.FILTER')">
        <button
          v-for="kind in ['', ...KINDS]"
          :key="kind"
          type="button"
          class="shrink-0 whitespace-nowrap rounded-md px-2 py-1 text-xs font-medium"
          :class="filters.kind === kind ? 'bg-n-blue-4 text-n-slate-12' : 'text-n-slate-11 hover:bg-n-alpha-1'"
          :aria-pressed="filters.kind === kind"
          :data-testid="`public-kind-${kind || 'all'}`"
          @click="emit('filter', { kind })"
        >
          {{ t(kind ? `PUBLIC_TEXTS.KINDS.${kind}` : 'PUBLIC_TEXTS.ALL_KINDS') }}
        </button>
      </div>
    </div>

    <div class="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto px-2 pb-4 max-md:pb-24">
      <ul v-if="problems.length" role="status" class="reset-base m-0 flex list-none flex-col gap-2 p-0">
        <li
          v-for="problem in problems"
          :key="problem.id"
          class="flex items-start gap-2 rounded-lg border border-n-amber-6 bg-n-amber-3 px-3 py-2 text-xs leading-5"
          data-testid="public-shop-problem"
          :data-problem="problem.code"
        >
          <span class="i-lucide-triangle-alert mt-0.5 size-4 shrink-0 text-n-amber-11" aria-hidden="true" />
          <span class="min-w-0 break-words">
            {{ problem.text }}
            <template v-if="problem.settings">
              <RouterLink v-if="administrator" :to="settings" class="font-medium text-n-blue-11 underline">{{ t('PUBLIC_TEXTS.PROBLEMS.SETTINGS') }}</RouterLink>
              <template v-else>{{ t('PUBLICATIONS.PROBLEMS.ASK_ADMINISTRATOR') }}</template>
            </template>
          </span>
        </li>
      </ul>

      <div v-if="failed?.at === 'list'" role="alert" class="flex flex-wrap items-center gap-2 rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="public-list-failed">
        {{ failed.text }}
        <Button type="button" variant="outline" size="xs" class="text-n-slate-12" @click="emit('load')">{{ t('PUBLICATIONS.RETRY') }}</Button>
      </div>

      <p v-if="loading === 'list' && !entries.length" role="status" class="mb-0 px-3 py-8 text-center text-n-slate-11">{{ t('PUBLIC_TEXTS.LOADING') }}</p>
      <div v-else-if="!entries.length && !failed" role="status" class="flex flex-col items-center gap-3 px-3 py-8 text-center text-n-slate-11" data-testid="public-empty">
        <p class="mb-0">{{ t(`PUBLIC_TEXTS.EMPTY.${empty}`) }}</p>
        <Button v-if="filtered && shops?.length" type="button" variant="outline" size="sm" class="text-n-slate-12" data-testid="public-show-all" @click="emit('showAll')">{{ t('PUBLIC_TEXTS.EMPTY.SHOW_ALL') }}</Button>
      </div>

      <ul v-if="entries.length" ref="cards" class="reset-base m-0 flex list-none flex-col gap-0.5 p-0 transition-opacity" :class="{ 'opacity-60': loading === 'list' }" :aria-busy="loading === 'list'">
        <li v-for="entry in entries" :key="entry.id">
          <button
            type="button"
            class="flex w-full flex-col gap-1 rounded-lg border border-solid px-2.5 py-3 text-start focus-visible:!-outline-offset-2"
            :class="entry.id === openId ? 'border-n-blue-6 bg-n-blue-2' : 'border-transparent hover:bg-n-alpha-1'"
            :aria-current="entry.id === openId ? 'true' : undefined"
            data-testid="public-entry"
            :data-entry="entry.id"
            :data-kind="entry.kind"
            :data-waits="entry.waits"
            @click="emit('open', entry.id)"
          >
            <span class="flex items-baseline justify-between gap-2">
              <span class="min-w-0 truncate font-medium" :class="{ 'text-n-slate-11': !entry.author_name }">{{ authorOf(entry) }}</span>
              <ActivityTime :timestamp="secondsOf(entry.last_written_at)" class="shrink-0 text-xs text-n-slate-11" />
            </span>
            <span class="line-clamp-2 break-words text-n-slate-11">{{ saidIn(entry) }}</span>
            <span class="flex min-w-0 items-center gap-1.5 text-xs text-n-slate-11">
              <span class="shrink-0">{{ t(`PUBLIC_TEXTS.KINDS.${entry.kind}`) }}</span>
              <span class="min-w-0 truncate" :title="titleOf(entry)">· {{ titleOf(entry) }}</span>
              <span v-if="entry.waits" class="ms-auto size-2 shrink-0 rounded-full bg-n-blue-9" role="img" :aria-label="t('PUBLIC_TEXTS.WAITING')" :title="t('PUBLIC_TEXTS.WAITING')" data-testid="public-waits" />
              <span v-else-if="entry.answer_state" class="ms-auto shrink-0 rounded px-1.5 py-0.5 font-medium" :class="STATES[entry.answer_state]" data-testid="public-state">{{ stateLabel(entry.answer_state, entry.shop.title) }}</span>
            </span>
          </button>
        </li>
      </ul>

      <div v-if="hasMore && loading !== 'list'" class="flex flex-col items-center gap-2 py-2 text-center">
        <p v-if="failed?.at === 'more'" role="alert" class="mb-0 text-xs text-n-ruby-11">{{ failed.text }}</p>
        <Button type="button" variant="outline" size="sm" class="aria-disabled:opacity-60" :aria-disabled="loading === 'more'" data-testid="public-more" @click="loading || emit('more')">
          {{ t(loading === 'more' ? 'PUBLIC_TEXTS.LOADING' : 'PUBLICATIONS.MORE') }}
        </Button>
      </div>
    </div>
  </section>
</template>
