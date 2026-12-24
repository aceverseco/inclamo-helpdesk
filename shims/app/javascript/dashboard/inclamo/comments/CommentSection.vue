<script setup>
// The section of a conversation of comments in its sidebar: the post, its
// product, the thread's comments with what may be done with each, what the AI
// agent made of them, and the private message. In a direct conversation that continues one, the way back.
import { computed, ref, watch } from 'vue';
import { useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import { LOCAL_STORAGE_KEYS } from 'dashboard/constants/localStorage';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { LocalStorage } from 'shared/helpers/localStorage';
import { emitter } from 'shared/helpers/mitt';
import AgentInComment from './AgentInComment.vue';
import PostProduct from './PostProduct.vue';
import PostSummary from './PostSummary.vue';
import PrivateMessageDialog from './PrivateMessageDialog.vue';
import { commentsApi } from './api';
import { useCommentNews } from './news';
import { waits } from './proposals';
import { commentConversationOf, isCommentConversation } from './state';
import { commentText, explain, isDeleted, platformName } from './words';
import { COMMENTS_POST_ROUTE } from '../routes';
import { dateTime } from '../format';
import { t } from '../i18n';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  contactId: { type: [Number, String], default: undefined },
});

const CALLS = {
  hide: id => commentsApi.hide(id),
  show: id => commentsApi.showAgain(id),
  like: id => commentsApi.like(id),
  unlike: id => commentsApi.unlike(id),
  remove: id => commentsApi.remove(id),
};
// Reasons the card shows in its own way: the comment's state, the private message's state.
const SHOWN_ELSEWHERE = ['comment_deleted', 'private_message_sent'];

const store = useStore();
const { accountScopedRoute } = useAccount();
const conversation = computed(() => store.getters.getConversationById(props.conversationId));
const ofComments = computed(() => isCommentConversation(conversation.value));
const continued = computed(() => commentConversationOf(conversation.value));

const card = ref(null);
// What the AI agent proposed here ({ turn, proposals }), and whether that is not known.
const agent = ref(null);
const agentFailed = ref(false);
const state = ref('loading');
const chosenId = ref(null);
const busy = ref('');
const notice = ref('');
const problem = ref('');
const deleteDialog = ref(null);
const deleting = ref(null);
const privateDialog = ref(null);
let asked = 0;

const post = computed(() => card.value?.post);
const platform = computed(() => platformName(post.value?.platform));
const comments = computed(() => (card.value?.comments || []).filter(comment => !comment.own));
const chosen = computed(() => comments.value.find(comment => comment.id === chosenId.value));
const hasDraft = comment => waits(agent.value?.proposals, comment.id);
const can = action => Boolean(chosen.value?.actions.includes(action));

const answerOf = async call => (await call(props.conversationId)).data;

// Only the latest answer for the conversation on screen is shown.
const read = async () => {
  if (!ofComments.value) return;
  asked += 1;
  const ticket = asked;
  const [answer, proposed] = await Promise.allSettled([answerOf(id => commentsApi.card(id)), answerOf(id => commentsApi.proposals(id))]);
  if (ticket !== asked) return;
  if (proposed.value?.proposals) agent.value = proposed.value;
  agentFailed.value = !agent.value;
  if (!answer.value) {
    if (!card.value) state.value = 'failed';
    return;
  }
  card.value = answer.value;
  state.value = 'ready';
  // The newest comment that waits for a decision, else the newest still on the
  // platform, and it stays the chosen one: one that comes later must not slip
  // under a button being pressed.
  if (chosen.value) return;
  const newest = test => comments.value.filter(test).pop();
  chosenId.value = (newest(hasDraft) || newest(comment => !isDeleted(comment)) || newest(() => true))?.id;
};
const reload = () => {
  state.value = 'loading';
  read();
};

watch(
  [() => props.conversationId, ofComments],
  () => {
    asked += 1;
    card.value = null;
    agent.value = null;
    agentFailed.value = false;
    chosenId.value = null;
    busy.value = '';
    notice.value = '';
    problem.value = '';
    reload();
  },
  { immediate: true }
);
useCommentNews(read, store, message => message?.conversation_id === Number(props.conversationId));

const replace = changed => {
  if (changed && card.value) card.value = { ...card.value, comments: card.value.comments.map(comment => (comment.id === changed.id ? changed : comment)) };
};

const perform = async (kind, comment) => {
  if (busy.value) return;
  const { conversationId } = props;
  const here = () => conversationId === props.conversationId;
  busy.value = kind;
  notice.value = '';
  problem.value = '';
  try {
    const { data } = await CALLS[kind](comment.id);
    if (here()) {
      replace(data.comment);
      notice.value = t(`SOCIAL_COMMENTS.CARD.DONE.${kind}`);
    }
  } catch (error) {
    if (here()) problem.value = explain(error, t('SOCIAL_COMMENTS.CARD.ACTION_FAILED'), post.value?.platform);
  } finally {
    if (here()) busy.value = '';
  }
  // The post's counters, and what became of an action without an answer.
  if (here()) read();
};
const askToDelete = () => {
  deleting.value = chosen.value;
  deleteDialog.value.open();
};
const remove = async () => {
  await perform('remove', deleting.value);
  deleteDialog.value?.close();
};

const privateSent = comment => {
  replace(comment);
  read();
};
const decided = proposal => {
  if (agent.value) agent.value = { ...agent.value, proposals: agent.value.proposals.map(one => (one.id === proposal.id ? proposal : one)) };
  read();
};
const productChanged = changed => {
  if (card.value) card.value = { ...card.value, post: changed };
};

// Chatwoot's own "Reply to": the public reply goes under this comment.
const repliable = computed(
  () => comments.value.length > 1 && can('public_reply') && Boolean(conversation.value?.messages?.some(message => message.id === chosen.value.message_id))
);
const replyToThis = () => {
  LocalStorage.updateJsonStore(LOCAL_STORAGE_KEYS.MESSAGE_REPLY_TO, props.conversationId, chosen.value.message_id);
  emitter.emit(BUS_EVENTS.TOGGLE_REPLY_TO_MESSAGE);
};
// The reply box answers the comment that is chosen here, not another one.
const choose = comment => {
  chosenId.value = comment.id;
  notice.value = '';
  problem.value = '';
  if (repliable.value) replyToThis();
};

const reasons = computed(() => {
  const refusals = chosen.value?.refusals || {};
  return ['public_reply', 'private_message'].flatMap(action => {
    const refusal = refusals[action];
    return refusal && !SHOWN_ELSEWHERE.includes(refusal.code) ? [refusal.message] : [];
  });
});
// Instagram tells of no deletion: a comment it stopped showing may also be one of a person it restricted.
const stateOf = comment => {
  const unsure = comment.state === 'deleted_by_author' && post.value?.platform === 'instagram';
  return t(`SOCIAL_COMMENTS.CARD.STATES.${unsure ? 'deleted_by_author_instagram' : comment.state}`);
};
const marksOf = comment =>
  [
    hasDraft(comment) && t('SOCIAL_COMMENTS.AI.DRAFT.MARK'),
    comment.state !== 'visible' && stateOf(comment),
    comment.liked && t('SOCIAL_COMMENTS.CARD.LIKED'),
    comment.edited_at && t('SOCIAL_COMMENTS.CARD.EDITED'),
    comment.from_ad && t('SOCIAL_COMMENTS.CARD.UNDER_AD'),
  ].filter(Boolean);
</script>

<template>
  <div class="inclamo-ref flex flex-col gap-3 text-sm text-n-slate-12" data-testid="inclamo-comment-section" :data-state="ofComments ? state : 'direct'">
    <template v-if="!ofComments">
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.CARD.FROM_COMMENT') }}</p>
      <RouterLink
        v-if="continued"
        :to="accountScopedRoute('inbox_conversation', { conversation_id: continued })"
        class="self-start text-n-blue-text"
        data-testid="inclamo-comment-origin"
      >
        {{ t('SOCIAL_COMMENTS.CARD.OPEN_COMMENT') }}
      </RouterLink>
    </template>

    <div v-else-if="state === 'loading'" class="flex justify-center p-4">
      <Spinner :size="24" class="text-n-brand" />
      <span class="sr-only">{{ t('SOCIAL_COMMENTS.CARD.LOADING') }}</span>
    </div>
    <div v-else-if="state === 'failed'" role="alert" class="flex flex-col items-start gap-2" data-testid="inclamo-comment-failed">
      <span>{{ t('SOCIAL_COMMENTS.CARD.FAILED') }}</span>
      <Button sm faded slate :label="t('SOCIAL_COMMENTS.POSTS.RETRY')" data-testid="inclamo-comment-retry" @click="reload" />
    </div>

    <template v-else>
      <PostSummary :post="post" />
      <RouterLink :to="accountScopedRoute(COMMENTS_POST_ROUTE, { postId: post.id })" class="self-start text-xs text-n-blue-text" data-testid="inclamo-comment-post-link">
        {{ t('SOCIAL_COMMENTS.CARD.ALL_OF_POST') }}
      </RouterLink>
      <PostProduct :post="post" @changed="productChanged" />

      <section v-if="chosen" class="flex flex-col gap-2" data-testid="inclamo-comment-actions" :data-comment-id="chosen.id">
        <h5 class="mb-0 text-xs font-medium text-n-slate-11">{{ comments.length > 1 ? t('SOCIAL_COMMENTS.CARD.CHOOSE') : t('SOCIAL_COMMENTS.CARD.COMMENT') }}</h5>
        <ul class="flex max-h-64 flex-col gap-1 overflow-y-auto">
          <li v-for="comment in comments" :key="comment.id">
            <component
              :is="comments.length > 1 ? 'button' : 'div'"
              :type="comments.length > 1 ? 'button' : undefined"
              :aria-pressed="comments.length > 1 ? comment.id === chosen.id : undefined"
              class="flex w-full flex-col gap-0.5 rounded-md border border-solid px-2 py-1.5 text-start"
              :class="comment.id === chosen.id ? 'border-n-brand bg-n-alpha-1' : 'border-n-weak hover:bg-n-alpha-1'"
              data-testid="inclamo-comment"
              :data-comment-id="comment.id"
              @click="comments.length > 1 && choose(comment)"
            >
              <span class="line-clamp-3 break-words" :class="{ 'text-n-slate-11': !comment.text }">{{ commentText(comment) }}</span>
              <span class="flex flex-wrap gap-x-2 text-xs text-n-slate-11">
                <span v-if="comment.written_at">{{ dateTime(comment.written_at) }}</span>
                <span v-for="mark in marksOf(comment)" :key="mark" class="font-medium" data-testid="inclamo-comment-mark">{{ mark }}</span>
              </span>
            </component>
          </li>
        </ul>

        <!-- One for each comment, so that words written for one never stand under another. -->
        <AgentInComment
          v-if="agent"
          :key="chosen.id"
          :comment="chosen"
          :agent="agent"
          :platform="post.platform"
          :pending="conversation?.status === 'pending'"
          @decided="decided"
          @stale="read"
        />
        <div v-else-if="agentFailed" role="alert" class="flex flex-wrap items-baseline gap-2 text-xs text-n-slate-11" data-testid="inclamo-ai-comment-failed">
          <span>{{ t('SOCIAL_COMMENTS.AI.DRAFT.NOT_LOADED') }}</span>
          <button type="button" class="p-0 text-xs text-n-blue-text" data-testid="inclamo-ai-comment-retry" @click="read">{{ t('SOCIAL_COMMENTS.AI.RETRY') }}</button>
        </div>

        <div v-if="chosen.private_message" class="flex flex-col gap-1 rounded-md bg-n-alpha-2 px-2 py-1.5 text-xs" data-testid="inclamo-private-state" :data-private-state="chosen.private_message.state">
          <span>{{ t(`SOCIAL_COMMENTS.PRIVATE_MESSAGE.STATES.${chosen.private_message.state}`, { platform }) }}</span>
          <span v-if="chosen.private_message.at" class="text-n-slate-11">{{ dateTime(chosen.private_message.at) }}</span>
          <RouterLink
            v-if="chosen.private_message.conversation_id"
            :to="accountScopedRoute('inbox_conversation', { conversation_id: chosen.private_message.conversation_id })"
            class="self-start text-n-blue-text"
            data-testid="inclamo-private-open"
          >
            {{ t('SOCIAL_COMMENTS.PRIVATE_MESSAGE.OPEN') }}
          </RouterLink>
        </div>

        <Button
          v-if="can('private_message')"
          sm
          :label="post.binding.product ? t('SOCIAL_COMMENTS.CARD.PRIVATE_WITH_PRODUCT') : t('SOCIAL_COMMENTS.CARD.PRIVATE')"
          :disabled="Boolean(busy)"
          data-testid="inclamo-comment-private"
          @click="privateDialog.open(chosen)"
        />
        <div class="flex flex-wrap gap-2">
          <Button v-if="repliable" sm faded slate :label="t('SOCIAL_COMMENTS.CARD.REPLY')" data-testid="inclamo-comment-reply" @click="replyToThis" />
          <Button v-if="can('hide')" sm faded slate :label="t('SOCIAL_COMMENTS.CARD.HIDE')" :is-loading="busy === 'hide'" :disabled="Boolean(busy)" data-testid="inclamo-comment-hide" @click="perform('hide', chosen)" />
          <Button v-if="can('show')" sm faded slate :label="t('SOCIAL_COMMENTS.CARD.SHOW')" :is-loading="busy === 'show'" :disabled="Boolean(busy)" data-testid="inclamo-comment-show" @click="perform('show', chosen)" />
          <Button v-if="can('like')" sm faded slate :label="t('SOCIAL_COMMENTS.CARD.LIKE')" :is-loading="busy === 'like'" :disabled="Boolean(busy)" data-testid="inclamo-comment-like" @click="perform('like', chosen)" />
          <Button v-if="can('unlike')" sm faded slate :label="t('SOCIAL_COMMENTS.CARD.UNLIKE')" :is-loading="busy === 'unlike'" :disabled="Boolean(busy)" data-testid="inclamo-comment-unlike" @click="perform('unlike', chosen)" />
          <Button v-if="can('delete')" sm faded ruby :label="t('SOCIAL_COMMENTS.CARD.DELETE')" :disabled="Boolean(busy)" data-testid="inclamo-comment-delete" @click="askToDelete" />
        </div>
        <p v-for="reason in reasons" :key="reason" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-comment-reason">{{ reason }}</p>
      </section>
      <p v-if="notice" role="status" class="mb-0 text-xs text-n-teal-11" data-testid="inclamo-comment-notice">{{ notice }}</p>
      <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-comment-problem">{{ problem }}</p>

      <PrivateMessageDialog ref="privateDialog" :post="post" :limits="card.private_message" @sent="privateSent" @failed="read" />
      <Dialog
        ref="deleteDialog"
        type="alert"
        :title="t('SOCIAL_COMMENTS.CARD.DELETE_TITLE', { platform })"
        :confirm-button-label="t('SOCIAL_COMMENTS.CARD.DELETE_CONFIRM')"
        :cancel-button-label="t('DIALOG.BACK')"
        :disable-confirm-button="Boolean(busy)"
        :is-loading="busy === 'remove'"
        @confirm="remove"
      >
        <div class="flex flex-col gap-2 text-sm text-n-slate-12">
          <blockquote v-if="deleting" class="mb-0 line-clamp-4 break-words border-s-2 border-n-weak ps-3 text-n-slate-11">{{ commentText(deleting) }}</blockquote>
          <p class="mb-0">{{ t('SOCIAL_COMMENTS.CARD.DELETE_TEXT') }}</p>
        </div>
      </Dialog>
    </template>
  </div>
</template>
