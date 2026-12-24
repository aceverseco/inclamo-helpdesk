<script setup>
// The list of threads: which are shown, what stands in the way of new
// comments, and one card for each shopper under each publication.
import { computed, nextTick, ref } from 'vue';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import { Button } from '../../ui/button';
import NetworkMark from '../../publications/NetworkMark.vue';
import ActivityTime from '../../workspace/ActivityTime.vue';
import { META_COMMENTS_ROUTE } from '../../routes';
import { authorOf, hasAi as isWithAi, saidIn } from './threads';
import { t } from '../../i18n';

const props = defineProps({
  // { filter, source, query }, as asked for now.
  filters: { type: Object, required: true },
  filtered: { type: Boolean, default: false },
  threads: { type: Array, required: true },
  counts: { type: Object, required: true },
  sources: { type: Array, default: null },
  // Whether the account has an AI service: only then is it spoken of.
  hasAi: { type: Boolean, default: false },
  // Why the member has none of them, when that is so.
  nothing: { type: String, default: '' },
  hasMore: { type: Boolean, default: false },
  loading: { type: String, default: '' },
  failed: { type: Object, default: null },
  refreshing: { type: Boolean, default: false },
  openId: { type: Number, default: null },
  administrator: { type: Boolean, default: false },
  accountId: { type: Number, required: true },
});
// filter: with what of the filters changes.
const emit = defineEmits(['open', 'load', 'more', 'refresh', 'filter', 'clear']);

const FILTERS = ['all', 'needs_reply', 'answered', 'hidden'];
const FILTERS_WITH_AI = ['all', 'needs_reply', 'drafts', 'handed', 'answered', 'hidden'];
const STATUSES = {
  needs_reply: 'bg-n-blue-3 text-n-blue-11',
  answered: 'bg-n-teal-3 text-n-teal-11',
  hidden: 'bg-n-slate-3 text-n-slate-11',
  urgent: 'bg-n-ruby-3 text-n-ruby-11',
  draft: 'bg-n-iris-3 text-n-iris-11',
  waiting: 'bg-n-amber-3 text-n-slate-12',
  handed: 'bg-n-blue-3 text-n-blue-11',
};

const heading = ref(null);
const cards = ref(null);

const problems = computed(() => (props.sources || []).filter(source => source.problem));
// What only an administrator can help with; the rest passes by itself.
const needsAccess = ({ problem }) => ['permission', 'reconnect'].includes(problem);
const settings = computed(() => ({ name: META_COMMENTS_ROUTE, params: { accountId: props.accountId } }));
const networkOf = ({ network }) => t(`PUBLICATIONS.NETWORKS.${network}`);
// The one thing about a thread that says best what it needs now.
const statusOf = ({ status, urgent, draft, owner, ai }) => {
  if (!isWithAi({ ai }) || status !== 'needs_reply') return status;
  if (urgent) return 'urgent';
  if (draft) return draft.state;
  return owner?.kind === 'team' ? 'handed' : status;
};
const secondsOf = time => Date.parse(time) / 1000;
const saidLast = ({ last_comment: last }) => (last.own ? t('COMMENT_THREADS.STORE_SAID', { text: saidIn(last) }) : saidIn(last));

// Where the person was in the list before the thread took its place.
const goBack = async () => {
  await nextTick();
  (cards.value?.querySelector('[aria-current="true"]') || heading.value)?.focus();
};
// Gives the keyboard a card to go on from when what had the focus is gone.
// The list does not move: a new card stands where the button was.
const goOn = async index => {
  await nextTick();
  if (document.activeElement !== document.body) return;
  (cards.value?.children[index]?.querySelector('button') || heading.value)?.focus({ preventScroll: true });
};
defineExpose({ goBack, goOn });
</script>

<template>
  <section class="flex min-h-0 flex-col" :aria-label="t('COMMENT_THREADS.LIST')">
    <div class="flex shrink-0 flex-col gap-3 px-4 pb-3 pt-4">
      <header class="flex items-center gap-2">
        <h1 ref="heading" tabindex="-1" class="text-[1.1875rem] font-semibold leading-7 tracking-tight outline-none">{{ t('COMMENT_THREADS.TITLE') }}</h1>
        <span class="rounded border border-n-weak px-1.5 text-xs leading-5 text-n-slate-11" :title="t('COMMENT_THREADS.COUNT')" data-testid="comment-count">{{ counts[filters.filter] }}</span>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button
          type="button"
          variant="ghost"
          size="icon-sm"
          class="ms-auto"
          :title="t('PUBLICATIONS.REFRESH')"
          :aria-label="t('PUBLICATIONS.REFRESH')"
          :aria-busy="refreshing"
          data-testid="comment-refresh"
          @click="emit('refresh')"
        >
          <span class="i-lucide-refresh-cw size-4" :class="{ 'motion-safe:animate-spin': refreshing }" aria-hidden="true" />
        </Button>
      </header>

      <div class="relative">
        <span class="i-lucide-search pointer-events-none absolute top-1/2 size-4 -translate-y-1/2 text-n-slate-11 ltr:left-3 rtl:right-3" aria-hidden="true" />
        <input
          :value="filters.query"
          type="search"
          class="!mb-0 ltr:!pl-9 rtl:!pr-9"
          :placeholder="t('COMMENT_THREADS.SEARCH')"
          :aria-label="t('COMMENT_THREADS.SEARCH_LABEL')"
          data-testid="comment-search"
          @input="emit('filter', { query: $event.target.value })"
          @keydown.enter.prevent="emit('load')"
        />
      </div>
      <select
        v-if="sources?.length > 1"
        :value="filters.source"
        class="!mb-0 truncate"
        :aria-label="t('PUBLICATIONS.SOURCE')"
        data-testid="comment-source"
        @change="emit('filter', { source: $event.target.value })"
      >
        <option value="">{{ t('PUBLICATIONS.ALL_SOURCES') }}</option>
        <option v-for="source in sources" :key="source.id" :value="source.id">{{ source.name }} · {{ networkOf(source) }}</option>
      </select>
      <div class="-mx-1 flex flex-wrap gap-0.5" role="group" :aria-label="t('COMMENT_THREADS.FILTER')">
        <button
          v-for="one in hasAi ? FILTERS_WITH_AI : FILTERS"
          :key="one"
          type="button"
          class="shrink-0 whitespace-nowrap rounded-md px-2 py-1 text-xs font-medium"
          :class="filters.filter === one ? 'bg-n-blue-4 text-n-slate-12' : 'text-n-slate-11 hover:bg-n-alpha-1'"
          :aria-pressed="filters.filter === one"
          :data-testid="`comment-filter-${one}`"
          @click="emit('filter', { filter: one })"
        >
          {{ t(`COMMENT_THREADS.FILTERS.${one}`) }} <span class="font-normal">{{ counts[one] }}</span>
        </button>
      </div>
    </div>

    <div class="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto px-2 pb-4 max-md:pb-24">
      <div v-if="problems.length" role="status">
        <ul class="reset-base m-0 flex list-none flex-col gap-2 p-0">
          <li
            v-for="source in problems"
            :key="source.id"
            class="flex items-start gap-2 rounded-lg border border-n-amber-6 bg-n-amber-3 px-3 py-2 text-xs leading-5"
            data-testid="comment-source-problem"
            :data-source="source.id"
            :data-problem="source.problem"
          >
            <span class="i-lucide-triangle-alert mt-0.5 size-4 shrink-0 text-n-amber-11" aria-hidden="true" />
            <span class="min-w-0 break-words">
              {{ t(`COMMENT_THREADS.PROBLEMS.${source.problem}`, { name: source.name, network: networkOf(source) }) }}
              <template v-if="needsAccess(source)">
                <RouterLink v-if="administrator" :to="settings" class="font-medium text-n-blue-11 underline">{{ t('COMMENT_THREADS.RENEW') }}</RouterLink>
                <template v-else>{{ t('PUBLICATIONS.PROBLEMS.ASK_ADMINISTRATOR') }}</template>
              </template>
            </span>
          </li>
        </ul>
      </div>

      <div v-if="failed && failed.at !== 'more'" role="alert" class="flex flex-wrap items-center gap-2 rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-list-failed">
        {{ failed.text }}
        <Button v-if="failed.at === 'list'" type="button" variant="outline" size="xs" class="text-n-slate-12" @click="emit('load')">{{ t('PUBLICATIONS.RETRY') }}</Button>
      </div>

      <p v-if="loading === 'list' && !threads.length" role="status" class="mb-0 px-3 py-8 text-center text-n-slate-11">{{ t('COMMENT_THREADS.LOADING') }}</p>
      <div v-else-if="!threads.length && !failed" role="status" class="flex flex-col items-center gap-3 px-3 py-8 text-center text-n-slate-11" data-testid="comment-threads-empty">
        <p class="mb-0">{{ nothing || t(filtered ? 'COMMENT_THREADS.EMPTY.NOTHING_FOUND' : 'COMMENT_THREADS.EMPTY.NOTHING_YET') }}</p>
        <Button v-if="filtered && !nothing" type="button" variant="outline" size="sm" class="text-n-slate-12" @click="emit('clear')">{{ t('PUBLICATIONS.CLEAR_FILTERS') }}</Button>
      </div>

      <ul v-if="threads.length" ref="cards" class="reset-base m-0 flex list-none flex-col gap-0.5 p-0 transition-opacity" :class="{ 'opacity-60': loading === 'list' }" :aria-busy="loading === 'list'">
        <li v-for="thread in threads" :key="thread.id">
          <button
            type="button"
            class="flex w-full items-start gap-2.5 rounded-lg border border-solid px-2.5 py-3 text-start focus-visible:!-outline-offset-2"
            :class="thread.id === openId ? 'border-n-blue-6 bg-n-blue-2' : 'border-transparent hover:bg-n-alpha-1'"
            :aria-current="thread.id === openId ? 'true' : undefined"
            data-testid="comment-thread"
            :data-thread="thread.id"
            :data-status="thread.status"
            @click="emit('open', thread.id)"
          >
            <Avatar :name="thread.author.name || ''" :size="32" rounded-full aria-hidden="true" />
            <span class="flex min-w-0 flex-1 flex-col gap-1">
              <span class="flex items-baseline justify-between gap-2">
                <span class="min-w-0 truncate font-medium" :class="{ 'text-n-slate-11': !thread.author.name }">{{ authorOf(thread) }}</span>
                <ActivityTime :timestamp="secondsOf(thread.last_comment_at)" class="shrink-0 text-xs text-n-slate-11" />
              </span>
              <span class="truncate text-n-slate-11" :class="{ italic: thread.last_comment.state === 'deleted' }">{{ saidLast(thread) }}</span>
              <span class="flex min-w-0 items-center gap-1.5 text-xs text-n-slate-11">
                <NetworkMark :network="thread.network" />
                <span class="min-w-0 truncate" :title="thread.account_name">· {{ thread.account_name }}</span>
                <span v-if="STATUSES[statusOf(thread)]" class="ms-auto shrink-0 rounded px-1.5 py-0.5 font-medium" :class="STATUSES[statusOf(thread)]" data-testid="comment-status">{{ t(`COMMENT_THREADS.STATUSES.${statusOf(thread)}`) }}</span>
              </span>
            </span>
          </button>
        </li>
      </ul>

      <div v-if="hasMore && loading !== 'list'" class="flex flex-col items-center gap-2 py-2 text-center">
        <p v-if="failed?.at === 'more'" role="alert" class="mb-0 text-xs text-n-ruby-11">{{ failed.text }}</p>
        <Button type="button" variant="outline" size="sm" class="aria-disabled:opacity-60" :aria-disabled="loading === 'more'" data-testid="comment-more" @click="emit('more')">
          {{ t(loading === 'more' ? 'COMMENT_THREADS.LOADING' : 'PUBLICATIONS.MORE') }}
        </Button>
      </div>
    </div>
  </section>
</template>
