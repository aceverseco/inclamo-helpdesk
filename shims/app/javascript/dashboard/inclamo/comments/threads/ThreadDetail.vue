<script setup>
// One thread: the publication with the product or link chosen for it, what the
// shopper and the store wrote under it, and the public reply being written.
// Made anew for each thread, so nothing written for one shopper reaches another.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../../ui/button';
import NetworkMark from '../../publications/NetworkMark.vue';
import PublicationPreview from '../../publications/PublicationPreview.vue';
import { choiceOf, nameOf, productName, readableLink } from '../../publications/publication';
import CommentComposer from './CommentComposer.vue';
import CommentItem from './CommentItem.vue';
import ConfirmDialog from './ConfirmDialog.vue';
import { answerable, authorOf, explain, firstLevel, nextToAnswer, saidIn, silentAfter, threadsApi } from './threads';
import { META_COMMENTS_ROUTE } from '../../routes';
import { t } from '../../i18n';
import { date, newActionId } from '../../format';

const props = defineProps({
  thread: { type: Object, required: true },
  // The thread is no longer this member's: it stays only to be read.
  gone: { type: Boolean, default: false },
  refreshing: { type: Boolean, default: false },
  administrator: { type: Boolean, default: false },
  accountId: { type: Number, required: true },
  // Not events: their end is waited for, also after the page was left.
  // took(thread): what an action has made of the thread; reread(): asks the
  // helpdesk for it again; refresh(source): asks Meta for its comments, and
  // resolves with the sources that were read.
  took: { type: Function, required: true },
  reread: { type: Function, required: true },
  refresh: { type: Function, required: true },
});
// edit: with the publication as its editor takes it.
const emit = defineEmits(['back', 'edit']);

const stream = ref(null);
const composer = ref(null);
const discard = ref(null);
const deletion = ref(null);
const text = ref('');
// The comment the person has chosen to answer, or has begun to.
const chosen = ref(null);
const problem = ref('');
// { id, action }: what is under way, one thing at a time.
const doing = ref(null);
// { id, text }: why the last moderation did not happen.
const refusal = ref({});
const deleting = ref(null);
// The last reply that was sent and is not known to be out:
// { id, commentId, text, again, before, open, listed }. `open`: who has not said
// what became of it, 'meta' or 'helpdesk'; `listed`: the helpdesk has it on hand.
const attempt = ref(null);
// What a look at the comments since then came to: 'done', or 'failed' when they
// could not be read.
const look = ref('');
let sent = Promise.resolve();
let left = false;

const comments = computed(() => props.thread.comments);
const find = id => comments.value.find(comment => comment.id === id) || null;
const publication = computed(() => ({ ...props.thread.post.publication, ref: props.thread.post.ref }));
const choice = computed(() => choiceOf(publication.value.binding));
const published = computed(() => [publication.value.type === 'reel' && t('PUBLICATIONS.REEL'), date(publication.value.published_at)].filter(Boolean).join(' · '));
const target = computed(() => {
  const held = find(chosen.value);
  // Words that were not sent stay with their comment, whatever became of it.
  return held && (text.value || answerable(held)) ? held : nextToAnswer(comments.value);
});
// Who has not said whether an earlier reply to this comment is out, if so.
const unsaid = computed(() => {
  const { pending, id } = target.value || {};
  if (pending?.kind === 'reply' && pending.state === 'unknown') return 'meta';
  return attempt.value && attempt.value.commentId === id ? attempt.value.open : '';
});
const unchanged = computed(() => Boolean(unsaid.value) && attempt.value?.text === text.value.trim());
// The helpdesk publishes one and the same reply once, so only that one may go to
// it again without a look.
const repeats = computed(() => unsaid.value === 'helpdesk' && unchanged.value);
const again = computed(() => Boolean(unsaid.value) && !repeats.value && look.value === 'done');
const doubt = computed(() => {
  if (!unsaid.value) return '';
  if (look.value === 'failed') return t('COMMENT_THREADS.COMPOSER.NOT_LOOKED');
  if (again.value) return t('COMMENT_THREADS.COMPOSER.STILL_UNKNOWN');
  return problem.value || t(repeats.value ? 'COMMENT_THREADS.ERRORS.no_answer' : 'COMMENT_THREADS.COMPOSER.UNKNOWN');
});
// Words that may be out already are left behind differently.
const leaving = computed(() => `COMMENT_THREADS.${unchanged.value ? 'DISCARD_UNKNOWN' : 'DISCARD'}`);
const notAllowed = computed(() => props.thread.answer.allowed === false && t(`COMMENT_THREADS.NOT_ALLOWED.${props.thread.answer.problem === 'reconnect' ? 'reconnect' : 'permission'}`));

// What is written belongs to the comment that was in view when it was begun.
const write = words => {
  if (words && !text.value) chosen.value = target.value.id;
  text.value = words;
  problem.value = '';
};
const forget = () => {
  text.value = '';
  chosen.value = null;
  problem.value = '';
  attempt.value = null;
};
// A look counts for the doubt it was made for.
watch([() => target.value?.id, unsaid], () => {
  look.value = '';
});
// A reply that went out although nobody said so: its words are not kept, so
// that they are not sent a second time. One that the helpdesk had on hand and
// has no more was settled, whatever its words look like at the network.
watch(comments, () => {
  const last = attempt.value;
  if (!last) return;
  const { pending, reply_place: place } = find(last.commentId) || {};
  const words = [last.text, `${place?.prefix || ''}${last.text}`];
  if (pending?.kind === 'reply') last.listed = true;
  else if (comments.value.some(comment => comment.own && !last.before.includes(comment.id) && words.includes(comment.text))) {
    if (text.value.trim() === last.text) forget();
    else attempt.value = null;
  } else if (last.listed) last.open = '';
});

const toEnd = async () => {
  await nextTick();
  if (stream.value) stream.value.scrollTop = stream.value.scrollHeight;
};
onMounted(toEnd);
onBeforeUnmount(() => {
  left = true;
});

// Whether the words may be left behind. A reply on its way is waited for: only
// then is it known whether there is anything to lose.
const mayLeave = async () => {
  await sent;
  if (!text.value.trim()) return true;
  if (!(await discard.value.ask())) {
    composer.value?.focus();
    return false;
  }
  const open = attempt.value?.open ? attempt.value : null;
  forget();
  // Only the words are dropped: the reply may be out all the same.
  attempt.value = open;
  return true;
};
const choose = async comment => {
  if (comment.id !== target.value?.id && !(await mayLeave())) return;
  chosen.value = comment.id;
  await nextTick();
  composer.value?.focus();
};

const publish = async () => {
  const commentId = target.value.id;
  const words = text.value.trim();
  const ours = comments.value.filter(({ own }) => own).map(({ id }) => id);
  const last = attempt.value;
  // The same words to the same comment are one attempt however often they are
  // sent: the helpdesk publishes it once. Only a person sends them once more.
  const same = last && !again.value && last.commentId === commentId && last.text === words;
  const mine = same ? last : { id: newActionId(), commentId, text: words, again: again.value, before: ours, open: '' };
  attempt.value = mine;
  chosen.value = commentId;
  problem.value = '';
  look.value = '';
  doing.value = { id: commentId, action: 'reply' };
  try {
    const { data } = await threadsApi.reply(commentId, { operationId: mine.id, text: words, again: mine.again, seen: Math.max(0, ...ours) });
    forget();
    props.took(data.thread);
    toEnd();
  } catch (error) {
    problem.value = explain(error);
    if (attempt.value) attempt.value.open = silentAfter(error, attempt.value.open);
    await props.reread();
  } finally {
    doing.value = null;
  }
};
const send = () => {
  if (doing.value) return;
  sent = publish();
};
const lookAgain = async () => {
  if (props.refreshing) return;
  const read = await props.refresh(props.thread.source);
  // What was read is on screen after that.
  await nextTick();
  if (unsaid.value) look.value = read.includes(props.thread.source) ? 'done' : 'failed';
};

const deletionText = computed(() => {
  const words = t(`COMMENT_THREADS.DELETION.TEXT.${props.thread.network}`);
  // Those of other shoppers stand in threads that are not on screen.
  return props.thread.network === 'instagram' && firstLevel(deleting.value) ? `${words} ${t('COMMENT_THREADS.DELETION.WITH_REPLIES')}` : words;
});
const keepFocus = async id => {
  await nextTick();
  if (document.activeElement !== document.body) return;
  stream.value?.querySelector(`[data-comment="${id}"]`)?.focus();
};
const moderate = async (comment, action) => {
  if (doing.value) return;
  if (action === 'delete') {
    deleting.value = comment;
    await nextTick();
    if (!(await deletion.value.ask())) return;
  }
  refusal.value = {};
  doing.value = { id: comment.id, action };
  try {
    const { data } = await threadsApi.moderate(comment.id, action);
    props.took(data.thread);
  } catch (error) {
    // Whoever has left the thread is told where they are.
    if (left) useAlert(explain(error));
    refusal.value = { id: comment.id, text: explain(error) };
    await props.reread();
  } finally {
    doing.value = null;
    keepFocus(comment.id);
  }
};

defineExpose({ mayLeave, hasText: () => Boolean(text.value.trim()), focus: () => composer.value?.focus() });
</script>

<template>
  <div class="flex h-full min-h-0 flex-col" data-testid="comment-detail" :data-thread="thread.id">
    <header class="flex shrink-0 items-center gap-3 border-b border-n-weak px-4 py-3 lg:px-5">
      <Button type="button" variant="ghost" size="icon-sm" class="lg:hidden" :title="t('COMMENT_THREADS.BACK')" :aria-label="t('COMMENT_THREADS.BACK')" data-testid="comment-back" @click="emit('back')">
        <span class="i-lucide-arrow-left size-4 rtl:rotate-180" aria-hidden="true" />
      </Button>
      <Avatar :name="thread.author.name || ''" :size="36" rounded-full aria-hidden="true" />
      <div class="flex min-w-0 flex-col gap-0.5">
        <h2 class="m-0 truncate text-base font-semibold leading-5">{{ authorOf(thread) }}</h2>
        <span class="flex min-w-0 items-center gap-1.5 text-xs text-n-slate-11">
          <NetworkMark :network="thread.network" />
          <span class="min-w-0 truncate">· {{ thread.account_name }}</span>
        </span>
      </div>
    </header>

    <div ref="stream" class="min-h-0 flex-1 overflow-y-auto">
      <div class="mx-auto flex max-w-[51.25rem] flex-col gap-5 px-4 py-4 lg:px-5">
        <section class="flex gap-3 rounded-lg border border-n-weak bg-n-slate-2 p-3" :aria-label="t('COMMENT_THREADS.POST')" data-testid="comment-post">
          <div class="size-[4.25rem] shrink-0 overflow-hidden rounded-md"><PublicationPreview :publication="publication" /></div>
          <div class="flex min-w-0 flex-1 flex-col items-start gap-1">
            <div class="flex w-full items-center gap-1.5 text-xs text-n-slate-11">
              <span class="min-w-0 truncate">{{ published }}</span>
              <a
                v-if="publication.permalink"
                :href="publication.permalink"
                target="_blank"
                rel="noopener noreferrer"
                class="ms-auto inline-flex shrink-0 items-center gap-1 text-n-blue-11 hover:underline"
                data-testid="comment-post-original"
              >
                {{ t(`PUBLICATIONS.ORIGINAL.${publication.network}`) }}
                <span class="i-lucide-external-link size-3.5" aria-hidden="true" />
              </a>
            </div>
            <p class="mb-0 line-clamp-2 break-words leading-5" :class="publication.caption ? 'font-medium' : 'text-n-slate-11'" :title="publication.caption">{{ nameOf(publication) }}</p>
            <p v-if="!publication.bindable" class="mb-0 text-xs text-n-slate-11">{{ t('PUBLICATIONS.CARD.NOT_BINDABLE') }}</p>
            <Button v-else type="button" variant="link" size="xs" class="h-auto max-w-full gap-1.5 px-0 py-0.5 text-xs text-n-blue-11" data-testid="comment-bind" :data-binding="choice" @click="emit('edit', publication)">
              <template v-if="choice === 'unbound'">
                <span class="i-lucide-plus size-3.5 shrink-0" aria-hidden="true" />
                {{ t('COMMENT_THREADS.BIND') }}
              </template>
              <template v-else>
                <span :class="choice === 'product' ? 'i-lucide-shopping-bag' : 'i-lucide-link'" class="size-3.5 shrink-0" aria-hidden="true" />
                <span class="min-w-0 truncate">{{ choice === 'product' ? productName(publication.binding.product) : readableLink(publication.binding.url) }}</span>
                <span class="sr-only">{{ t('COMMENT_THREADS.CHANGE_CHOICE') }}</span>
              </template>
            </Button>
            <span v-if="choice === 'product' && publication.binding.product.state !== 'active'" class="text-xs text-n-amber-11">{{ t(`PUBLICATIONS.PRODUCT.${publication.binding.product.state}`) }}</span>
          </div>
        </section>

        <ul class="reset-base m-0 flex list-none flex-col gap-4 p-0" :aria-label="t('COMMENT_THREADS.COMMENTS')">
          <CommentItem
            v-for="comment in comments"
            :key="comment.id"
            :comment="comment"
            :parent="find(comment.parent_id)"
            :network="thread.network"
            :account-name="thread.account_name"
            :chosen="comment.id === target?.id"
            :busy="Boolean(doing)"
            :doing="doing?.id === comment.id ? doing.action : ''"
            :refusal="refusal.id === comment.id ? refusal.text : ''"
            @reply="choose(comment)"
            @moderate="action => moderate(comment, action)"
            @refresh="refresh(thread.source)"
          />
        </ul>
      </div>
    </div>

    <footer class="shrink-0 border-t border-n-weak">
      <div class="mx-auto flex max-w-[51.25rem] flex-col gap-2 px-4 py-3 lg:px-5">
        <p v-if="gone" role="alert" class="mb-0 rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-gone">{{ t('COMMENT_THREADS.GONE') }}</p>
        <p v-if="notAllowed" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-not-allowed">
          {{ notAllowed }}
          <RouterLink v-if="administrator" :to="{ name: META_COMMENTS_ROUTE, params: { accountId } }" class="font-medium text-n-blue-11 underline">{{ t('COMMENT_THREADS.RENEW') }}</RouterLink>
          <template v-else>{{ t('PUBLICATIONS.PROBLEMS.ASK_ADMINISTRATOR') }}</template>
        </p>
        <CommentComposer
          v-if="target"
          ref="composer"
          :text="text"
          :target="target"
          :under="find(target.reply_place?.under_id)"
          :network="thread.network"
          :account-name="thread.account_name"
          :problem="problem"
          :doubt="doubt"
          :held="Boolean(unsaid) && !repeats && !again"
          :again="again"
          :busy="Boolean(doing)"
          :sending="doing?.action === 'reply'"
          :refreshing="refreshing"
          @update:text="write"
          @send="send"
          @refresh="lookAgain"
        />
        <p v-else class="mb-0 py-2 text-center text-n-slate-11 max-md:min-h-12 max-md:ps-16" data-testid="comment-no-target">{{ t('COMMENT_THREADS.NO_TARGET') }}</p>
      </div>
    </footer>

    <ConfirmDialog
      ref="discard"
      :title="t(`${leaving}.TITLE`)"
      :quote="text"
      :text="t(`${leaving}.TEXT`)"
      :yes="t(`${leaving}.YES`)"
      :no="t(`${leaving}.NO`)"
    />
    <ConfirmDialog
      v-if="deleting"
      ref="deletion"
      :title="t('COMMENT_THREADS.DELETION.TITLE')"
      :quote="saidIn(deleting)"
      :text="deletionText"
      :yes="t('COMMENT_THREADS.ACTIONS.delete')"
      :no="t('COMMENT_THREADS.DELETION.NO')"
    />
  </div>
</template>
