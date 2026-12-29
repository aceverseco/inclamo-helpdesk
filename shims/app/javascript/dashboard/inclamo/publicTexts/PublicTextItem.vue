<script setup>
// One text under a question or a review: what a buyer said, with what a review
// has beside its words, or an answer of the shop and what became of it.
import { computed } from 'vue';
import { authorOf, reasonOf, stateLabel } from './publicTexts';
import { t } from '../i18n';
import { dateTime } from '../format';

const props = defineProps({
  item: { type: Object, required: true },
  // The marketplace, as people call it.
  platform: { type: String, required: true },
});

const VOTES = ['convenience', 'manager', 'delivery', 'payment'];

const ofShop = computed(() => props.item.author === 'shop');
const author = computed(() => {
  if (!ofShop.value) return authorOf(props.item);
  if (props.item.author_name) return t('PUBLIC_TEXTS.BY', { name: props.item.author_name });
  return t(props.item.here ? 'PUBLIC_TEXTS.TEAM' : 'PUBLIC_TEXTS.CABINET', { platform: props.platform });
});
const details = computed(() => props.item.details || {});
const votes = computed(() => VOTES.filter(what => details.value.votes?.[what]));
const reason = computed(() => reasonOf(props.item, props.platform));
</script>

<template>
  <li
    class="flex flex-col gap-1.5 rounded-lg border border-solid px-3 py-2.5"
    :class="ofShop ? 'border-n-blue-4 bg-n-blue-2 ms-6' : 'border-n-weak bg-n-surface-2 me-6'"
    data-testid="public-text"
    :data-author="item.author"
    :data-state="item.state"
  >
    <span class="flex flex-wrap items-baseline justify-between gap-x-3 text-xs text-n-slate-11">
      <span class="min-w-0 break-words font-medium text-n-slate-12" data-testid="public-author">{{ author }}</span>
      <time :datetime="item.written_at">{{ dateTime(item.written_at) }}</time>
    </span>
    <p v-if="item.erased" class="mb-0 italic text-n-slate-11">{{ t('PUBLIC_TEXTS.ERASED') }}</p>
    <template v-else>
      <p v-if="details.mark" class="mb-0 text-n-slate-11">{{ t('PUBLIC_TEXTS.MARK', { mark: details.mark }) }}</p>
      <p v-if="details.opinion" class="mb-0 text-n-slate-11">{{ t(`PUBLIC_TEXTS.OPINION.${details.opinion}`) }}</p>
      <p v-if="item.text" class="mb-0 whitespace-pre-wrap break-words leading-5" data-testid="public-words">{{ item.text }}</p>
      <dl v-if="details.advantages || details.shortcomings || votes.length" class="m-0 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 leading-5" data-testid="public-details">
        <template v-for="what in ['advantages', 'shortcomings']" :key="what">
          <template v-if="details[what]">
            <dt class="text-n-slate-11">{{ t(`PUBLIC_TEXTS.${what.toUpperCase()}`) }}</dt>
            <dd class="m-0 min-w-0 whitespace-pre-wrap break-words">{{ details[what] }}</dd>
          </template>
        </template>
        <template v-for="what in votes" :key="what">
          <dt class="text-n-slate-11">{{ t(`PUBLIC_TEXTS.VOTES.${what}`) }}</dt>
          <dd class="m-0">{{ t(`PUBLIC_TEXTS.VOTE.${details.votes[what]}`) }}</dd>
        </template>
      </dl>
      <p v-if="details.pictures" class="mb-0 text-xs text-n-slate-11">{{ t('PUBLIC_TEXTS.PICTURES', { count: details.pictures, platform }) }}</p>
    </template>
    <p v-if="ofShop" class="mb-0 text-xs text-n-slate-11">
      <span class="font-medium" :class="{ 'text-n-ruby-11': ['blocked', 'refused'].includes(item.state) }" data-testid="public-text-state">{{ stateLabel(item.state, platform) }}</span>
      <template v-if="reason"> · {{ reason }}</template>
    </p>
  </li>
</template>
