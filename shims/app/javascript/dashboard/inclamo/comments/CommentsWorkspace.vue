<script setup>
// The Comments section: the posts with their counters and, for the post that is
// open (`postId`), its commenters' conversations; or, in their place, the AI
// agent's drafts or its settings (`view`). A conversation opens in
// Chatwoot's own view, with CommentSection beside it.
import { computed, onMounted, ref, watch } from 'vue';
import { useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import ActivityTime from '../workspace/ActivityTime.vue';
import AgentLinks from './AgentLinks.vue';
import AgentSettings from './AgentSettings.vue';
import CommentAccounts from './CommentAccounts.vue';
import DraftList from './DraftList.vue';
import PostConversations from './PostConversations.vue';
import PostPreview from './PostPreview.vue';
import TiktokConnect from './TiktokConnect.vue';
import { loadAgent } from './agent';
import { commentsApi } from './api';
import { useCommentNews } from './news';
import { usePages } from './pages';
import { canConnectTiktok, commentAccounts, loadComments } from './state';
import { COMMENTS_POST_ROUTE } from '../routes';
import { t } from '../i18n';

const props = defineProps({
  accountId: { type: [Number, String], required: true },
  postId: { type: [Number, String], default: undefined },
  // 'drafts', 'agent' or none.
  view: { type: String, default: undefined },
  // How the way through TikTok's sign-in ended, on the first page after it.
  tiktok: { type: String, default: undefined },
});
const tiktokOutcome = props.tiktok;

const { accountScopedRoute } = useAccount();
// The Page or Instagram account whose posts are shown; '' is all of them.
const chosenAccount = ref('');

const { items: posts, cursor, state, adding, addingFailed, load, refresh, more, replace } = usePages(async after => {
  const { data } = await commentsApi.posts({ comment_account_id: chosenAccount.value || undefined, after });
  return { items: data.posts, page: data.page };
});

onMounted(() => {
  loadComments(props.accountId);
  loadAgent(props.accountId);
  load();
});
watch(chosenAccount, load);
watch(
  () => props.accountId,
  id => {
    loadComments(id);
    loadAgent(id);
    if (chosenAccount.value) chosenAccount.value = '';
    else load();
  }
);
useCommentNews(() => {
  loadComments(props.accountId);
  loadAgent(props.accountId);
  refresh();
}, useStore());

const isOpen = post => String(post.id) === String(props.postId);
const manyAccounts = computed(() => commentAccounts.value.length > 1);
const accountName = post => commentAccounts.value.find(account => account.id === post.comment_account_id)?.name;
const seconds = time => Math.floor(new Date(time).getTime() / 1000);
</script>

<template>
  <section class="inclamo-ref flex h-full w-full min-w-0 text-n-slate-12" data-testid="inclamo-comments">
    <div class="flex h-full w-full min-w-0 flex-col border-e border-n-weak lg:w-96 lg:shrink-0" :class="{ 'hidden lg:flex': postId || view }">
      <header class="flex flex-col gap-3 border-b border-n-weak px-4 py-4">
        <div>
          <h1 class="text-base font-medium">{{ t('SOCIAL_COMMENTS.POSTS.TITLE') }}</h1>
          <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.POSTS.INTRO') }}</p>
        </div>
        <AgentLinks :view="view" />
        <CommentAccounts />
        <TiktokConnect v-if="canConnectTiktok || tiktokOutcome" :outcome="tiktokOutcome" />
        <select
          v-if="manyAccounts"
          v-model="chosenAccount"
          :aria-label="t('SOCIAL_COMMENTS.POSTS.ACCOUNT')"
          class="mb-0"
          data-testid="inclamo-comments-account"
        >
          <option value="">{{ t('SOCIAL_COMMENTS.POSTS.ALL_ACCOUNTS') }}</option>
          <option v-for="account in commentAccounts" :key="account.id" :value="account.id">{{ account.name }}</option>
        </select>
      </header>

      <div class="min-h-0 flex-1 overflow-y-auto" :data-state="state" data-testid="inclamo-posts">
        <div v-if="state === 'loading'" class="flex justify-center p-8">
          <Spinner :size="24" class="text-n-brand" />
          <span class="sr-only">{{ t('SOCIAL_COMMENTS.POSTS.LOADING') }}</span>
        </div>
        <div v-else-if="state !== 'ready'" role="alert" class="flex flex-col items-start gap-2 p-4 text-sm" data-testid="inclamo-posts-failed">
          <span>{{ t('SOCIAL_COMMENTS.POSTS.FAILED') }}</span>
          <Button sm faded slate :label="t('SOCIAL_COMMENTS.POSTS.RETRY')" data-testid="inclamo-posts-retry" @click="load" />
        </div>
        <p v-else-if="!posts.length" class="p-4 text-sm text-n-slate-11" data-testid="inclamo-posts-none">{{ t('SOCIAL_COMMENTS.POSTS.NONE') }}</p>
        <template v-else>
          <ul>
            <li v-for="post in posts" :key="post.id">
              <RouterLink
                :to="accountScopedRoute(COMMENTS_POST_ROUTE, { postId: post.id })"
                class="flex gap-3 border-b border-n-weak px-4 py-3 text-sm hover:bg-n-alpha-1"
                :class="{ 'bg-n-alpha-2': isOpen(post) }"
                :aria-current="isOpen(post) ? 'page' : undefined"
                data-testid="inclamo-post"
                :data-post-id="post.id"
              >
                <PostPreview :post="post" />
                <span class="flex min-w-0 flex-1 flex-col gap-1">
                  <span class="flex items-start justify-between gap-2">
                    <span class="line-clamp-2 min-w-0 break-words" :class="post.caption ? 'font-medium' : 'text-n-slate-11'">
                      {{ post.caption || t('SOCIAL_COMMENTS.POSTS.NO_CAPTION') }}
                    </span>
                    <ActivityTime v-if="post.active_at" :timestamp="seconds(post.active_at)" class="shrink-0 text-xs text-n-slate-11" />
                  </span>
                  <span class="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-n-slate-11">
                    <span v-if="post.ad" class="rounded bg-n-alpha-2 px-1.5 py-0.5" data-testid="inclamo-post-ad">{{ t('SOCIAL_COMMENTS.POSTS.AD') }}</span>
                    <span v-if="manyAccounts && accountName(post)" class="truncate">{{ accountName(post) }}</span>
                    <span>{{ t('SOCIAL_COMMENTS.POSTS.RECEIVED', { count: post.counts.received }) }}</span>
                    <span
                      v-if="post.counts.waiting"
                      class="ms-auto rounded-full bg-n-brand px-2 py-0.5 font-medium text-white"
                      :title="t('SOCIAL_COMMENTS.POSTS.WAITING_HINT')"
                      data-testid="inclamo-post-waiting"
                    >
                      {{ t('SOCIAL_COMMENTS.POSTS.WAITING', { count: post.counts.waiting }) }}
                    </span>
                  </span>
                </span>
              </RouterLink>
            </li>
          </ul>
          <div v-if="cursor" class="flex flex-col items-center gap-2 p-4">
            <p v-if="addingFailed" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-posts-more-failed">{{ t('SOCIAL_COMMENTS.POSTS.FAILED') }}</p>
            <Button sm faded slate :label="t('SOCIAL_COMMENTS.POSTS.MORE')" :is-loading="adding" :disabled="adding" data-testid="inclamo-posts-more" @click="more" />
          </div>
        </template>
      </div>
    </div>

    <DraftList v-if="view === 'drafts'" :key="accountId" :account-id="accountId" class="min-w-0 flex-1" />
    <AgentSettings v-else-if="view === 'agent'" :key="accountId" :account-id="accountId" class="min-w-0 flex-1" />
    <PostConversations v-else-if="postId" :key="postId" :post-id="postId" class="min-w-0 flex-1" @changed="replace" />
    <div v-else class="hidden flex-1 items-center justify-center p-8 text-sm text-n-slate-11 lg:flex" data-testid="inclamo-comments-choose">
      {{ t('SOCIAL_COMMENTS.POSTS.CHOOSE') }}
    </div>
  </section>
</template>
