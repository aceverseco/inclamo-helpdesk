<script setup>
// One post of the Comments section: what it is, its product and the
// conversations of the people who commented under it.
import { onMounted, ref, watch } from 'vue';
import { useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import ActivityTime from '../workspace/ActivityTime.vue';
import PostProduct from './PostProduct.vue';
import PostSummary from './PostSummary.vue';
import { commentsApi } from './api';
import { useCommentNews } from './news';
import { usePages } from './pages';
import { commentAccounts } from './state';
import { commentText } from './words';
import { COMMENTS_ROUTE } from '../routes';
import { t } from '../i18n';

const props = defineProps({
  postId: { type: [Number, String], required: true },
});
const emit = defineEmits(['changed']);

const { accountScopedRoute } = useAccount();
const post = ref(null);
const filter = ref('all');

const readPost = async () => {
  const { data } = await commentsApi.post(props.postId);
  post.value = data;
  emit('changed', data);
};
const { items: conversations, cursor, state, adding, addingFailed, load, refresh, more } = usePages(async after => {
  const [{ data }] = await Promise.all([commentsApi.conversations(props.postId, { filter: filter.value, after }), after ? undefined : readPost()]);
  return { items: data.conversations, page: data.page };
});

onMounted(load);
watch(filter, load);
useCommentNews(refresh, useStore());

const productChanged = changed => {
  post.value = changed;
  emit('changed', changed);
};

// Beside the other conversations of its inbox; without the inbox, on its own.
const routeOf = conversation => {
  const inbox = commentAccounts.value.find(account => account.id === post.value?.comment_account_id)?.inbox_id;
  return inbox
    ? accountScopedRoute('conversation_through_inbox', { inbox_id: inbox, conversation_id: conversation.id })
    : accountScopedRoute('inbox_conversation', { conversation_id: conversation.id });
};
const seconds = time => Math.floor(new Date(time).getTime() / 1000);
</script>

<template>
  <div class="flex h-full min-w-0 flex-col" data-testid="inclamo-post-page" :data-state="state">
    <RouterLink :to="accountScopedRoute(COMMENTS_ROUTE)" class="px-4 pt-3 text-sm text-n-blue-text lg:hidden" data-testid="inclamo-post-back">
      {{ t('SOCIAL_COMMENTS.POSTS.BACK') }}
    </RouterLink>
    <p v-if="state === 'gone'" class="p-4 text-sm text-n-slate-11" data-testid="inclamo-post-gone">{{ t('SOCIAL_COMMENTS.CONVERSATIONS.GONE') }}</p>
    <div v-else-if="state === 'failed' && !post" role="alert" class="flex flex-col items-start gap-2 p-4 text-sm" data-testid="inclamo-post-failed">
      <span>{{ t('SOCIAL_COMMENTS.POSTS.FAILED') }}</span>
      <Button sm faded slate :label="t('SOCIAL_COMMENTS.POSTS.RETRY')" data-testid="inclamo-post-retry" @click="load" />
    </div>
    <template v-else>
      <header v-if="post" class="flex flex-col gap-3 border-b border-n-weak px-4 py-4">
        <PostSummary :post="post" />
        <PostProduct :post="post" @changed="productChanged" />
        <div class="flex gap-1" role="group" :aria-label="t('SOCIAL_COMMENTS.CONVERSATIONS.FILTER')">
          <button
            v-for="name in ['all', 'hidden']"
            :key="name"
            type="button"
            class="rounded-md px-3 py-1 text-xs"
            :class="filter === name ? 'bg-n-alpha-2 font-medium text-n-slate-12' : 'text-n-slate-11 hover:bg-n-alpha-1'"
            :aria-pressed="filter === name"
            :data-testid="`inclamo-filter-${name}`"
            @click="filter = name"
          >
            {{ name === 'all' ? t('SOCIAL_COMMENTS.CONVERSATIONS.ALL') : t('SOCIAL_COMMENTS.POSTS.HIDDEN', { count: post.counts.hidden }) }}
          </button>
        </div>
      </header>

      <div class="min-h-0 flex-1 overflow-y-auto" data-testid="inclamo-post-conversations">
        <div v-if="state === 'loading'" class="flex justify-center p-8">
          <Spinner :size="24" class="text-n-brand" />
          <span class="sr-only">{{ t('SOCIAL_COMMENTS.CONVERSATIONS.LOADING') }}</span>
        </div>
        <div v-else-if="state === 'failed'" role="alert" class="flex flex-col items-start gap-2 p-4 text-sm" data-testid="inclamo-conversations-failed">
          <span>{{ t('SOCIAL_COMMENTS.POSTS.FAILED') }}</span>
          <Button sm faded slate :label="t('SOCIAL_COMMENTS.POSTS.RETRY')" @click="load" />
        </div>
        <p v-else-if="!conversations.length" class="p-4 text-sm text-n-slate-11" data-testid="inclamo-conversations-none">
          {{ filter === 'hidden' ? t('SOCIAL_COMMENTS.CONVERSATIONS.NONE_HIDDEN') : t('SOCIAL_COMMENTS.CONVERSATIONS.NONE') }}
        </p>
        <template v-else>
          <ul>
            <li v-for="conversation in conversations" :key="conversation.id">
              <RouterLink
                :to="routeOf(conversation)"
                class="flex gap-3 border-b border-n-weak px-4 py-3 text-sm hover:bg-n-alpha-1"
                data-testid="inclamo-commenter"
                :data-conversation-id="conversation.id"
              >
                <Avatar :name="conversation.commenter.name || ''" :src="conversation.commenter.thumbnail || ''" :size="32" rounded-full />
                <span class="flex min-w-0 flex-1 flex-col gap-1">
                  <span class="flex items-start justify-between gap-2">
                    <strong class="truncate font-medium">{{ conversation.commenter.name }}</strong>
                    <ActivityTime v-if="conversation.last_comment?.written_at" :timestamp="seconds(conversation.last_comment.written_at)" class="shrink-0 text-xs text-n-slate-11" />
                  </span>
                  <span class="line-clamp-2 break-words" :class="conversation.last_comment?.text ? '' : 'text-n-slate-11'">{{ commentText(conversation.last_comment) }}</span>
                  <span class="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-n-slate-11">
                    <span
                      class="rounded px-1.5 py-0.5"
                      :class="conversation.status === 'open' ? 'bg-n-brand/10 text-n-blue-text' : 'bg-n-alpha-2'"
                      data-testid="inclamo-commenter-status"
                    >
                      {{ t(`SOCIAL_COMMENTS.CONVERSATIONS.STATUS.${conversation.status}`) }}
                    </span>
                    <span v-if="conversation.comments > 1">{{ t('SOCIAL_COMMENTS.POSTS.RECEIVED', { count: conversation.comments }) }}</span>
                    <span v-if="conversation.hidden" class="text-n-amber-11" data-testid="inclamo-commenter-hidden">{{ t('SOCIAL_COMMENTS.POSTS.HIDDEN', { count: conversation.hidden }) }}</span>
                    <span v-if="conversation.assignee" class="truncate">{{ t('SOCIAL_COMMENTS.CONVERSATIONS.ASSIGNEE', { name: conversation.assignee.name }) }}</span>
                  </span>
                </span>
              </RouterLink>
            </li>
          </ul>
          <div v-if="cursor" class="flex flex-col items-center gap-2 p-4">
            <p v-if="addingFailed" role="alert" class="mb-0 text-xs text-n-ruby-11">{{ t('SOCIAL_COMMENTS.POSTS.FAILED') }}</p>
            <Button sm faded slate :label="t('SOCIAL_COMMENTS.CONVERSATIONS.MORE')" :is-loading="adding" :disabled="adding" data-testid="inclamo-conversations-more" @click="more" />
          </div>
        </template>
      </div>
    </template>
  </div>
</template>
