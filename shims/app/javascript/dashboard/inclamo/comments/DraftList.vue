<script setup>
// Every comment that waits for a decision about what the AI agent suggests: the
// comment, whose it is and under which post, and the draft itself.
import { onMounted } from 'vue';
import { useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import AgentProposal from './AgentProposal.vue';
import { agentOverview, agentWorks, loadAgent } from './agent';
import { useDrafts } from './drafts';
import { useCommentNews } from './news';
import { commentText, platformName } from './words';
import { COMMENTS_ROUTE } from '../routes';
import { dateTime } from '../format';
import { t } from '../i18n';

const props = defineProps({
  accountId: { type: [Number, String], required: true },
});

const { accountScopedRoute } = useAccount();
const { drafts, cursor, state, adding, addingFailed, load, refresh, more, settle } = useDrafts();

onMounted(load);
useCommentNews(refresh, useStore());

// The number beside the link follows at once.
const decided = proposal => {
  settle(proposal);
  loadAgent(props.accountId);
};
const stale = () => {
  refresh();
  loadAgent(props.accountId);
};
</script>

<template>
  <div class="flex h-full min-w-0 flex-col" data-testid="inclamo-ai-drafts" :data-state="state">
    <RouterLink :to="accountScopedRoute(COMMENTS_ROUTE)" class="px-4 pt-3 text-sm text-n-blue-text lg:hidden" data-testid="inclamo-ai-back">
      {{ t('SOCIAL_COMMENTS.POSTS.BACK') }}
    </RouterLink>
    <header class="border-b border-n-weak px-4 py-4">
      <h2 class="mb-0 text-base font-medium">{{ t('SOCIAL_COMMENTS.AI.DRAFTS.TITLE') }}</h2>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.DRAFTS.INTRO') }}</p>
    </header>

    <div class="min-h-0 flex-1 overflow-y-auto">
      <div v-if="state === 'loading'" class="flex justify-center p-8">
        <Spinner :size="24" class="text-n-brand" />
        <span class="sr-only">{{ t('SOCIAL_COMMENTS.AI.DRAFTS.LOADING') }}</span>
      </div>
      <div v-else-if="state === 'failed'" role="alert" class="flex flex-col items-start gap-2 p-4 text-sm" data-testid="inclamo-ai-drafts-failed">
        <span>{{ t('SOCIAL_COMMENTS.AI.DRAFTS.LOAD_FAILED') }}</span>
        <Button sm faded slate :label="t('SOCIAL_COMMENTS.AI.RETRY')" data-testid="inclamo-ai-drafts-retry" @click="load" />
      </div>
      <p v-else-if="!drafts.length" class="p-4 text-sm text-n-slate-11" data-testid="inclamo-ai-drafts-none">
        {{ agentOverview && !agentWorks ? t('SOCIAL_COMMENTS.AI.DRAFTS.NONE_OFF') : t('SOCIAL_COMMENTS.AI.DRAFTS.NONE') }}
      </p>
      <template v-else>
        <ul>
          <li
            v-for="draft in drafts"
            :key="draft.id"
            class="flex flex-col gap-2 border-b border-n-weak px-4 py-4 text-sm"
            data-testid="inclamo-ai-draft-row"
            :data-proposal-id="draft.id"
          >
            <div class="flex max-w-3xl flex-col gap-2">
              <span class="flex flex-wrap items-baseline justify-between gap-x-3">
                <strong class="min-w-0 truncate font-medium">{{ draft.author_name }}</strong>
                <span class="flex gap-2 text-xs text-n-slate-11">
                  <span>{{ platformName(draft.platform) }}</span>
                  <span v-if="draft.comment?.written_at">{{ dateTime(draft.comment.written_at) }}</span>
                </span>
              </span>
              <p
                class="mb-0 line-clamp-6 whitespace-pre-line break-words"
                :class="{ 'text-n-slate-11': !draft.comment?.text }"
                data-testid="inclamo-ai-draft-comment"
              >{{ commentText(draft.comment) }}</p>
              <span class="line-clamp-1 break-words text-xs text-n-slate-11">
                {{ t('SOCIAL_COMMENTS.AI.DRAFTS.UNDER', { caption: draft.post?.caption || t('SOCIAL_COMMENTS.POSTS.NO_CAPTION') }) }}
              </span>
              <AgentProposal :proposal="draft" @decided="decided" @stale="stale" />
              <span class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 text-xs">
                <span class="text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.DRAFT.KIND', { name: t(`SOCIAL_COMMENTS.AI.CATEGORIES.${draft.category}`) }) }}</span>
                <RouterLink
                  v-if="draft.conversation_id"
                  :to="accountScopedRoute('inbox_conversation', { conversation_id: draft.conversation_id })"
                  class="text-n-blue-text"
                  data-testid="inclamo-ai-draft-open"
                >
                  {{ t('SOCIAL_COMMENTS.AI.DRAFTS.OPEN') }}
                </RouterLink>
              </span>
            </div>
          </li>
        </ul>
        <div v-if="cursor" class="flex flex-col items-center gap-2 p-4">
          <p v-if="addingFailed" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-ai-drafts-more-failed">{{ t('SOCIAL_COMMENTS.AI.DRAFTS.LOAD_FAILED') }}</p>
          <Button sm faded slate :label="t('SOCIAL_COMMENTS.AI.DRAFTS.MORE')" :is-loading="adding" :disabled="adding" data-testid="inclamo-ai-drafts-more" @click="more" />
        </div>
      </template>
    </div>
  </div>
</template>
