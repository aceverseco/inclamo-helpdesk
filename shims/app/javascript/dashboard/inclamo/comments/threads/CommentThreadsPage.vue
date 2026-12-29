<script setup>
// Comments: what shoppers wrote under the posts and Reels of the member's
// Pages and Instagram accounts since comments were set up, and the store's
// public answers. The list and the open thread stand side by side; a narrow
// screen shows one of them.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue';
import { onBeforeRouteLeave } from 'vue-router';
import { useAccount } from 'dashboard/composables/useAccount';
import { useMapGetter } from 'dashboard/composables/store';
import { Button } from '../../ui/button';
import PublicationEditor from '../../publications/PublicationEditor.vue';
import ThreadDetail from './ThreadDetail.vue';
import ThreadList from './ThreadList.vue';
import { useThreads } from './useThreads';
import { useWithoutStore } from '../../withoutStore';
import { META_COMMENTS_ROUTE } from '../../routes';
import { t } from '../../i18n';

const { accountId } = useAccount();
const withoutStore = useWithoutStore(accountId);
const role = useMapGetter('getCurrentRole');
const administrator = computed(() => role.value === 'administrator');
const viewerId = useMapGetter('getCurrentUserID');
const { filters, filtered, threads, counts, sources, lost, hasAi, next, loading, failed, refreshing, openId, thread, threadFailed, load, open, readThread, took, chose, refresh, clearFilters } = useThreads(accountId);

const list = ref(null);
const pane = ref(null);
const detail = ref(null);
const editor = ref(null);
const editing = shallowRef(null);
// On a narrow screen: whether the thread is in view, not the list.
const reading = ref(false);

// Why there is no account at all, and so nothing to list.
const nothing = computed(() => {
  if (sources.value?.length !== 0) return '';
  if (administrator.value) return t('COMMENT_THREADS.EMPTY.NOT_SET_UP');
  return t(lost.value ? 'COMMENT_THREADS.EMPTY.LOST' : 'COMMENT_THREADS.EMPTY.NOT_SET_UP_AGENT');
});

// A no leads back to the words, on a narrow screen from the list too.
const mayLeave = async () => {
  if (!detail.value || (await detail.value.mayLeave())) return true;
  reading.value = true;
  await nextTick();
  detail.value?.focus();
  return false;
};
const select = async id => {
  if (id !== openId.value && !(await mayLeave())) return;
  if (id !== openId.value || threadFailed.value) open(id);
  reading.value = true;
  await nextTick();
  // The card that had the keyboard's focus is out of view with its list.
  if (!list.value?.$el.offsetParent) pane.value?.focus({ preventScroll: true });
};
const back = () => {
  reading.value = false;
  list.value.goBack();
};
// Something is open from the start, where there is room for it.
watch(threads, ([first]) => {
  if (first && !openId.value) open(first.id);
});

const showMore = async () => {
  if (loading.value) return;
  const shown = new Set(threads.value.map(({ id }) => id));
  await load({ more: true });
  // The button goes away with the last page.
  if (next.value) return;
  const added = threads.value.findIndex(({ id }) => !shown.has(id));
  list.value?.goOn(added < 0 ? threads.value.length - 1 : added);
};

const edit = async publication => {
  editing.value = publication;
  await nextTick();
  editor.value.open();
};

onBeforeRouteLeave(mayLeave);
const beforeUnload = event => {
  if (detail.value?.hasText()) event.preventDefault();
};
onMounted(() => window.addEventListener('beforeunload', beforeUnload));
onBeforeUnmount(() => window.removeEventListener('beforeunload', beforeUnload));
</script>

<template>
  <section class="flex h-full w-full min-w-0 bg-n-surface-1 text-sm text-n-slate-12" data-testid="comment-threads">
    <!-- An open thread stays, with the words being written in it, until the person leaves it. -->
    <div v-if="nothing && !thread" class="flex flex-1 flex-col items-center justify-center gap-3 px-6 text-center text-n-slate-11" data-testid="comments-not-set-up">
      <span class="i-lucide-message-square-text size-6" aria-hidden="true" />
      <h1 class="m-0 text-base font-semibold text-n-slate-12">{{ t('COMMENT_THREADS.TITLE') }}</h1>
      <p class="mb-0 max-w-md leading-5">{{ nothing }}</p>
      <RouterLink v-if="administrator" :to="{ name: META_COMMENTS_ROUTE, params: { accountId } }" class="font-medium text-n-blue-11 underline">{{ t('COMMENT_THREADS.EMPTY.SET_UP') }}</RouterLink>
    </div>
    <template v-else>
      <ThreadList
        ref="list"
        class="w-full shrink-0 border-n-weak lg:w-[20rem] lg:border-e xl:w-[22rem]"
        :class="{ 'max-lg:hidden': reading }"
        :filters="filters"
        :filtered="filtered"
        :threads="threads"
        :counts="counts"
        :sources="sources"
        :has-ai="hasAi"
        :nothing="nothing"
        :has-more="Boolean(next)"
        :loading="loading"
        :failed="failed"
        :refreshing="refreshing"
        :open-id="openId"
        :administrator="administrator"
        :account-id="accountId"
        @open="select"
        @load="load()"
        @more="showMore"
        @refresh="refresh()"
        @filter="change => Object.assign(filters, change)"
        @clear="clearFilters"
      />
      <div ref="pane" tabindex="-1" class="min-w-0 flex-1 outline-none" :class="{ 'max-lg:hidden': !reading }">
        <ThreadDetail
          v-if="thread"
          :key="thread.id"
          ref="detail"
          :thread="thread"
          :gone="threadFailed === 'gone'"
          :refreshing="refreshing"
          :administrator="administrator"
          :viewer-id="viewerId"
          :account-id="accountId"
          :without-store="withoutStore"
          :took="took"
          :reread="readThread"
          :refresh="refresh"
          @back="back"
          @edit="edit"
        />
        <div v-else class="flex h-full flex-col items-center justify-center gap-3 px-6 text-center text-n-slate-11" role="status" data-testid="comment-no-thread">
          <template v-if="threadFailed">
            <p class="mb-0">{{ t(threadFailed === 'gone' ? 'COMMENT_THREADS.GONE' : 'COMMENT_THREADS.THREAD_FAILED') }}</p>
            <Button v-if="threadFailed === 'failed'" type="button" variant="outline" size="sm" class="text-n-slate-12" @click="open(openId)">{{ t('PUBLICATIONS.RETRY') }}</Button>
            <Button type="button" variant="ghost" size="sm" class="lg:hidden" @click="back">{{ t('COMMENT_THREADS.BACK') }}</Button>
          </template>
          <p v-else class="mb-0">{{ t(openId ? 'COMMENT_THREADS.LOADING' : 'COMMENT_THREADS.CHOOSE') }}</p>
        </div>
      </div>
      <PublicationEditor v-if="editing" ref="editor" :publication="editing" :without-store="withoutStore" @changed="chose" />
    </template>
  </section>
</template>
