<script setup>
// Questions and reviews: what buyers wrote for everybody about the products of
// the member's shops and about the shops themselves, and the shops' answers. The
// list and the open entry stand side by side; a narrow screen shows one of them.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useAccount } from 'dashboard/composables/useAccount';
import { useMapGetter } from 'dashboard/composables/store';
import { Button } from '../ui/button';
import PublicTextDetail from './PublicTextDetail.vue';
import PublicTextList from './PublicTextList.vue';
import { usePublicAnswers } from './usePublicAnswers';
import { usePublicTexts } from './usePublicTexts';
import { t } from '../i18n';

const { accountId } = useAccount();
const role = useMapGetter('getCurrentRole');
const administrator = computed(() => role.value === 'administrator');
const { filters, filtered, entries, waiting, shops, next, loading, failed, openId, entry, entryFailed, load, open, readEntry, took, showAll } = usePublicTexts(accountId);
const { drafts, attempts, write, publish } = usePublicAnswers(accountId, { took, reread: readEntry });

const list = ref(null);
const pane = ref(null);
// On a narrow screen: whether the entry is in view, not the list.
const reading = ref(false);

const select = async id => {
  if (id !== openId.value || entryFailed.value) open(id);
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
watch(entries, ([first]) => {
  if (first && !openId.value) open(first.id);
});

const beforeUnload = event => {
  if (Object.values(drafts).some(text => text.trim())) event.preventDefault();
};
onMounted(() => window.addEventListener('beforeunload', beforeUnload));
onBeforeUnmount(() => window.removeEventListener('beforeunload', beforeUnload));
</script>

<template>
  <section class="flex h-full w-full min-w-0 bg-n-surface-1 text-sm text-n-slate-12" data-testid="public-texts">
    <PublicTextList
      ref="list"
      class="w-full shrink-0 border-n-weak lg:w-[20rem] lg:border-e xl:w-[22rem]"
      :class="{ 'max-lg:hidden': reading }"
      :filters="filters"
      :filtered="filtered"
      :entries="entries"
      :waiting="waiting"
      :shops="shops"
      :has-more="Boolean(next)"
      :loading="loading"
      :failed="failed"
      :open-id="openId"
      :administrator="administrator"
      :account-id="accountId"
      @open="select"
      @load="load()"
      @more="load({ more: true })"
      @filter="change => Object.assign(filters, change)"
      @show-all="showAll"
    />
    <div ref="pane" tabindex="-1" class="min-w-0 flex-1 outline-none" :class="{ 'max-lg:hidden': !reading }">
      <PublicTextDetail
        v-if="entry"
        :key="entry.id"
        :text="drafts[entry.id]"
        :attempt="attempts[entry.id]"
        :entry="entry"
        :gone="entryFailed === 'gone'"
        :publish="publish"
        @write="words => write(entry.id, words)"
        @back="back"
      />
      <div v-else class="flex h-full flex-col items-center justify-center gap-3 px-6 text-center text-n-slate-11" role="status" data-testid="public-no-entry">
        <template v-if="entryFailed">
          <p class="mb-0">{{ t(entryFailed === 'gone' ? 'PUBLIC_TEXTS.GONE' : 'PUBLIC_TEXTS.ENTRY_FAILED') }}</p>
          <Button v-if="entryFailed === 'failed'" type="button" variant="outline" size="sm" class="text-n-slate-12" @click="open(openId)">{{ t('PUBLICATIONS.RETRY') }}</Button>
          <Button type="button" variant="ghost" size="sm" class="lg:hidden" @click="back">{{ t('PUBLIC_TEXTS.BACK') }}</Button>
        </template>
        <p v-else class="mb-0">{{ t(openId ? 'PUBLIC_TEXTS.LOADING' : 'PUBLIC_TEXTS.CHOOSE') }}</p>
      </div>
    </div>
  </section>
</template>
