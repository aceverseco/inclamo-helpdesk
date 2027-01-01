<script setup>
// One thread: the publication with the product or link chosen for it, what the
// shopper and the store wrote under it, and the public reply being written: the
// person's own, or the AI's draft where the account has an AI service. The two
// are kept apart, and neither takes the other's place under somebody's hands.
// Made anew for each thread, so nothing written for one shopper reaches another.
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../../ui/button';
import NetworkMark from '../../publications/NetworkMark.vue';
import PublicationPreview from '../../publications/PublicationPreview.vue';
import { choiceOf, nameOf, productName, readableLink } from '../../publications/publication';
import AiDraft from './AiDraft.vue';
import AiPrepare from './AiPrepare.vue';
import CommentComposer from './CommentComposer.vue';
import CommentItem from './CommentItem.vue';
import ConfirmDialog from './ConfirmDialog.vue';
import ThreadOwner from './ThreadOwner.vue';
import { answerable, authorOf, explain, firstLevel, nextToAnswer, replying, saidIn, silentAfter, threadsApi, waits } from './threads';
import { useAiTurn } from './useAiTurn';
import { META_COMMENTS_ROUTE } from '../../routes';
import { t } from '../../i18n';
import { date, newActionId } from '../../format';

const props = defineProps({
  thread: { type: Object, required: true },
  // The thread is no longer this member's: it stays only to be read.
  gone: { type: Boolean, default: false },
  refreshing: { type: Boolean, default: false },
  administrator: { type: Boolean, default: false },
  // The person who looks at it.
  viewerId: { type: Number, default: null },
  accountId: { type: Number, required: true },
  // An account without a store is offered a link for the post, and no product.
  withoutStore: { type: Boolean, default: false },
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
const footer = ref(null);
const composer = ref(null);
const draftCard = ref(null);
const prepareBox = ref(null);
const discard = ref(null);
const deletion = ref(null);
const loss = ref(null);
const text = ref('');
// The comment the person has chosen to answer, or has begun to.
const chosen = ref(null);
// Why the person's own reply was not sent.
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
// The person writes a reply of their own although the AI's draft is there.
const own = ref(false);
// What has come by itself, for whoever does not see it come.
const said = ref('');
// { own, draft, maybeOut }: the words that leaving would lose, and whether some
// of them may be out already.
const atStake = ref({});
// What of the AI's would be lost: { question, what, words }, the first two as
// the texts name them.
const losing = ref(null);
let sent = Promise.resolve();
let left = false;
let shown = false;

const comments = computed(() => props.thread.comments);
const find = id => comments.value.find(comment => comment.id === id) || null;
const publication = computed(() => ({ ...props.thread.post.publication, ref: props.thread.post.ref }));
const choice = computed(() => choiceOf(publication.value.binding));
const published = computed(() => [publication.value.type === 'reel' && t('PUBLICATIONS.REEL'), date(publication.value.published_at)].filter(Boolean).join(' · '));

// Gives the keyboard the comment to go on from when what had its focus is gone.
const keepFocus = async id => {
  await nextTick();
  if (document.activeElement !== document.body) return;
  stream.value?.querySelector(`[data-comment="${id}"]`)?.focus();
};
// The same below the comments, where the draft on screen comes first.
const goOn = async id => {
  await nextTick();
  if (document.activeElement === document.body && draftCard.value) draftCard.value.focus();
  else keepFocus(id);
};
// Says what has become of a draft by itself. Called before it is on screen.
const tell = async (words, id) => {
  if (!shown) return;
  const here = footer.value.contains(document.activeElement);
  said.value = '';
  await nextTick();
  said.value = words;
  if (here) goOn(id);
};
// A draft never takes the place of a reply somebody is writing, not even of an
// empty field they have just gone to: they are told, and look when they like.
const arrived = (fresh, before) => {
  if (!before) own.value = Boolean(text.value) || Boolean(composer.value?.$el.contains(document.activeElement));
  tell(t(fresh.state === 'waiting' ? 'COMMENT_THREADS.DRAFT.WAITING' : 'COMMENT_THREADS.DRAFT.ARRIVED'), fresh.target_id);
};
const ended = ({ state, target_id: id }, how) => {
  // While it may be out, the doubt on screen says so.
  tell(how === 'unsure' ? '' : t(`COMMENT_THREADS.DRAFT.ENDED.${how === 'gone' ? state : how}`), id);
};
const ai = useAiTurn(props, { doing, arrived, ended });
const draftShown = computed(() => Boolean(ai.draft.value) && !own.value);

const target = computed(() => {
  const held = find(chosen.value);
  // Words that were not sent stay with their comment, whatever became of it.
  return held && (text.value || answerable(held)) ? held : nextToAnswer(comments.value);
});
// Who has not said whether an earlier reply to this comment is out, if so.
const unsaid = computed(() => {
  const { id } = target.value || {};
  if (replying(target.value) === 'unknown') return 'meta';
  return (attempt.value?.commentId === id && attempt.value?.open) || ai.unsaidOf(id);
});
const unchanged = computed(() => Boolean(unsaid.value) && attempt.value?.text === text.value.trim());
// The helpdesk publishes one and the same reply once, so only that one may go to
// it again without a look.
const repeats = computed(() => unsaid.value === 'helpdesk' && attempt.value?.open === 'helpdesk' && unchanged.value);
const again = computed(() => Boolean(unsaid.value) && !repeats.value && look.value === 'done');
// Why the last thing in the composer's place did not happen. What is said of a
// draft that is there stands with the draft.
const trouble = computed(() => problem.value || (ai.draft.value ? '' : ai.problem.value));
const doubt = computed(() => {
  if (!unsaid.value) return '';
  if (look.value === 'failed') return t('COMMENT_THREADS.COMPOSER.NOT_LOOKED');
  if (again.value) return t('COMMENT_THREADS.COMPOSER.STILL_UNKNOWN');
  return trouble.value || t(repeats.value ? 'COMMENT_THREADS.ERRORS.no_answer' : 'COMMENT_THREADS.COMPOSER.UNKNOWN');
});
// Whose reply it is that may be out while the draft stands on screen: the
// draft's 'own' or an 'earlier' one, over which the helpdesk publishes none. One
// to another comment of the shopper stands in the way when the helpdesk says so.
const unsaidDraft = computed(() => {
  if (ai.unsure.value) return 'own';
  const { target_id: id, problem: why } = ai.draft.value || {};
  if (!id || ai.outdated.value) return '';
  const open = comments.value.filter(comment => replying(comment) === 'unknown');
  return open.some(comment => comment.id === id) || (open.length && why === 'outcome_unknown') ? 'earlier' : '';
});
const draftDoubt = computed(() => unsaidDraft.value && t(`COMMENT_THREADS.DRAFT.DOUBT.${unsaidDraft.value}.${look.value || 'open'}`));
const aside = computed(() => {
  if (ai.unsure.value) return 'unsure';
  if (ai.outdated.value) return ai.newer.value ? 'newer' : 'kept';
  return ai.changed.value ? 'changed' : ai.draft.value.state;
});
const leaving = computed(() => {
  const { own: mine, draft, maybeOut } = atStake.value;
  // Words that may be out already are left behind differently.
  if (mine && draft) return `COMMENT_THREADS.${maybeOut ? 'DISCARD_BOTH_UNKNOWN' : 'DISCARD_BOTH'}`;
  if (maybeOut) return 'COMMENT_THREADS.DISCARD_UNKNOWN';
  return `COMMENT_THREADS.${draft ? 'DISCARD_DRAFT' : 'DISCARD'}`;
});
const notAllowed = computed(() => props.thread.answer.allowed === false && t(`COMMENT_THREADS.NOT_ALLOWED.${props.thread.answer.problem === 'reconnect' ? 'reconnect' : 'permission'}`));

const isMine = computed(() => ai.owner.value.kind === 'person' && ai.owner.value.id === props.viewerId);
const offersDraft = computed(() => !props.gone && (ai.asked.value || (ai.offered.value && !text.value)));
// A question that waits although the AI will not reply to it by itself.
const leftByAi = computed(() => (ai.owner.value.kind === 'ai' && !ai.asked.value && !ai.draft.value && comments.value.some(waits) && props.thread.ai_left) || null);
// The comment that the words below are for.
const answered = computed(() => (draftShown.value ? ai.draft.value.target_id : target.value?.id));

// What is written belongs to the comment that was in view when it was begun.
const write = words => {
  if (words && !text.value) chosen.value = target.value.id;
  text.value = words;
  problem.value = '';
  if (!ai.draft.value) ai.hush();
};
const forget = () => {
  text.value = '';
  chosen.value = null;
  problem.value = '';
  attempt.value = null;
};
// A look counts for the doubt it was made for.
watch([() => target.value?.id, unsaid, unsaidDraft], () => {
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
onMounted(() => {
  shown = true;
  toEnd();
});
onBeforeUnmount(() => {
  left = true;
});

const focus = () => (draftShown.value ? draftCard.value?.focusText() : composer.value?.focus());
const draftWords = () => (ai.changed.value ? ai.text.value.trim() : '');
// Whether words may be left behind: the person's own, and with `all` also what
// they have changed in the draft. A reply on its way is waited for: only then
// is it known whether there is anything to lose.
const mayDrop = async ({ all = false } = {}) => {
  await sent;
  const mine = text.value.trim();
  const draft = all ? draftWords() : '';
  atStake.value = { own: mine, draft, maybeOut: Boolean((mine && unchanged.value) || (draft && ai.maybeOut.value)) };
  if (!atStake.value.own && !atStake.value.draft) return true;
  // The question is made of the words at stake.
  await nextTick();
  if (!(await discard.value.ask())) {
    // The words it was about are in view.
    if (!atStake.value.own || !atStake.value.draft) own.value = Boolean(atStake.value.own);
    await nextTick();
    focus();
    return false;
  }
  const open = attempt.value?.open ? attempt.value : null;
  forget();
  if (all) ai.drop();
  // Only the words are dropped: the reply may be out all the same.
  attempt.value = open;
  return true;
};
const mayLeave = () => mayDrop({ all: true });
const writeOwn = async () => {
  own.value = true;
  await nextTick();
  composer.value?.focus();
};
const choose = async comment => {
  if (comment.id !== target.value?.id && !(await mayDrop())) return;
  chosen.value = comment.id;
  writeOwn();
};
const seeDraft = async () => {
  own.value = false;
  await nextTick();
  draftCard.value?.focus();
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
    // It stood beside the composer that the draft goes with the person's own
    // reply. Words that are only kept stay, and so does the line about them.
    ai.answered();
    own.value = Boolean(ai.draft.value);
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
const publishDraft = async () => {
  const { target_id: answers } = ai.draft.value;
  const id = await ai.publish();
  if (id) await toEnd();
  // The card, or only the button that was pressed, may be gone.
  if (id) keepFocus(id);
  else goOn(answers);
};
const approve = () => {
  if (doing.value) return;
  sent = publishDraft();
};
// Asks before the AI's reply, or what was made of it, is lost.
const mayLose = async (question, what, words) => {
  losing.value = { question: `COMMENT_THREADS.${question}`, what, words };
  await nextTick();
  return loss.value.ask();
};
const rejectDraft = async () => {
  if (doing.value || (draftWords() && !(await mayLose('REJECTION', 'changed', draftWords())))) return;
  // It may have ended while the question was open.
  if (doing.value || !ai.draft.value || ai.outdated.value) return;
  const { target_id: id } = ai.draft.value;
  await ai.reject();
  goOn(id);
};
const dropDraft = async () => {
  if (doing.value || !(await mayLose('DROPPING', ai.unsure.value ? 'unknown' : 'kept', ai.text.value.trim()))) return;
  // It may be itself again meanwhile, or found to be out.
  if (doing.value || !ai.outdated.value) return;
  const { target_id: id } = ai.draft.value;
  ai.drop();
  goOn(id);
};
// Taking the thread over ends what the AI has not sent; giving it back ends
// nothing.
const changeOwner = async what => {
  if (doing.value) return;
  const { draft } = props.thread;
  if (what === 'take' && draft) {
    const kept = ai.outdated.value;
    const what = !kept && ai.changed.value ? 'changed' : draft.state;
    if (!(await mayLose('TAKING', what, kept ? draft.text : ai.text.value)) || doing.value) return;
  }
  ai.change(what);
};
const prepareDraft = async () => {
  if (doing.value) return;
  const { id } = target.value;
  await ai.prepare();
  await nextTick();
  if (document.activeElement !== document.body) return;
  if (prepareBox.value) prepareBox.value.focus();
  else goOn(id);
};
const lookAgain = async () => {
  if (props.refreshing) return;
  const read = await props.refresh(props.thread.source);
  // What was read is on screen after that.
  await nextTick();
  if (unsaid.value || unsaidDraft.value) look.value = read.includes(props.thread.source) ? 'done' : 'failed';
};

const deletionText = computed(() => {
  const words = t(`COMMENT_THREADS.DELETION.TEXT.${props.thread.network}`);
  // Those of other shoppers stand in threads that are not on screen.
  return props.thread.network === 'instagram' && firstLevel(deleting.value) ? `${words} ${t('COMMENT_THREADS.DELETION.WITH_REPLIES')}` : words;
});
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

defineExpose({ mayLeave, hasText: () => Boolean(text.value.trim() || draftWords()), focus });
</script>

<template>
  <div class="flex h-full min-h-0 flex-col" data-testid="comment-detail" :data-thread="thread.id">
    <header class="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b border-n-weak px-4 py-3 lg:px-5">
      <Button type="button" variant="ghost" size="icon-sm" class="lg:hidden" :title="t('COMMENT_THREADS.BACK')" :aria-label="t('COMMENT_THREADS.BACK')" data-testid="comment-back" @click="emit('back')">
        <span class="i-lucide-arrow-left size-4 rtl:rotate-180" aria-hidden="true" />
      </Button>
      <Avatar :name="thread.author.name || ''" :size="36" rounded-full aria-hidden="true" />
      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
        <h2 class="m-0 truncate text-base font-semibold leading-5">{{ authorOf(thread) }}</h2>
        <span class="flex min-w-0 items-center gap-1.5 text-xs text-n-slate-11">
          <NetworkMark :network="thread.network" />
          <span class="min-w-0 truncate">· {{ thread.account_name }}</span>
        </span>
      </div>
      <ThreadOwner
        v-if="ai.present.value"
        class="basis-full xl:max-w-[60%] xl:basis-auto"
        :owner="ai.owner.value"
        :mine="isMine"
        :returnable="ai.available.value"
        :urgent="Boolean(thread.urgent)"
        :reason="thread.handoff_reason || ''"
        :left="leftByAi"
        :busy="Boolean(doing)"
        :doing="doing?.action"
        :problem="ai.ownerProblem.value"
        @press="changeOwner"
      />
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
                {{ t(withoutStore ? 'COMMENT_THREADS.BIND_LINK' : 'COMMENT_THREADS.BIND') }}
              </template>
              <template v-else>
                <span :class="choice === 'product' ? 'i-lucide-shopping-bag' : 'i-lucide-link'" class="size-3.5 shrink-0" aria-hidden="true" />
                <span class="min-w-0 truncate">{{ choice === 'product' ? productName(publication.binding.product) : readableLink(publication.binding.url) }}</span>
                <span class="sr-only">{{ t(withoutStore ? 'COMMENT_THREADS.CHANGE_LINK' : 'COMMENT_THREADS.CHANGE_CHOICE') }}</span>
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
            :chosen="!draftShown && comment.id === target?.id"
            :answered="comment.id === answered"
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

    <!-- However much it has to say, the comments stay in view and its buttons within reach. -->
    <footer ref="footer" class="max-h-[70%] shrink-0 overflow-y-auto border-t border-n-weak">
      <div class="mx-auto flex max-w-[51.25rem] flex-col gap-2 px-4 py-3 lg:px-5">
        <p v-if="gone" role="alert" class="mb-0 rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-gone">{{ t('COMMENT_THREADS.GONE') }}</p>
        <p v-if="notAllowed" class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-xs leading-5" data-testid="comment-not-allowed">
          {{ notAllowed }}
          <RouterLink v-if="administrator" :to="{ name: META_COMMENTS_ROUTE, params: { accountId } }" class="font-medium text-n-blue-11 underline">{{ t('COMMENT_THREADS.RENEW') }}</RouterLink>
          <template v-else>{{ t('PUBLICATIONS.PROBLEMS.ASK_ADMINISTRATOR') }}</template>
        </p>
        <p class="sr-only" role="status" data-testid="comment-ai-said">{{ said }}</p>
        <AiDraft
          v-if="draftShown"
          ref="draftCard"
          :draft="ai.draft.value"
          :text="ai.text.value"
          :outdated="ai.outdated.value"
          :newer="ai.newer.value"
          :rewritten="ai.rewritten.value"
          :doubt="draftDoubt"
          :refreshing="refreshing"
          :target="find(ai.draft.value.target_id)"
          :under="find(find(ai.draft.value.target_id)?.reply_place?.under_id)"
          :network="thread.network"
          :account-name="thread.account_name"
          :author-name="thread.author.name || ''"
          :problem="ai.problem.value"
          :busy="Boolean(doing)"
          :doing="doing?.action"
          @update:text="ai.write"
          @publish="approve"
          @reject="rejectDraft"
          @write="writeOwn"
          @drop="dropDraft"
          @refresh="lookAgain"
        />
        <template v-else>
          <div v-if="ai.draft.value" class="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg bg-n-iris-2 px-3 py-2 text-xs leading-5" data-testid="comment-draft-aside">
            <span class="flex min-w-[min(100%,14rem)] flex-1 items-start gap-1.5">
              <span class="i-lucide-sparkles mt-[0.1875rem] size-3.5 shrink-0 text-n-iris-11" aria-hidden="true" />
              {{ t(`COMMENT_THREADS.DRAFT.ASIDE.${aside}`) }}
            </span>
            <Button type="button" variant="outline" size="xs" data-testid="comment-draft-see" @click="seeDraft">{{ t('COMMENT_THREADS.DRAFT.SEE') }}</Button>
          </div>
          <AiPrepare
            v-else-if="offersDraft"
            ref="prepareBox"
            :asked="ai.asked.value"
            :missed="ai.missed.value"
            :unbound="choice === 'unbound' && publication.bindable"
            :without-store="withoutStore"
            :busy="Boolean(doing)"
            @prepare="prepareDraft"
            @bind="emit('edit', publication)"
          />
        </template>
        <CommentComposer
          v-if="target && !draftShown"
          ref="composer"
          :text="text"
          :target="target"
          :under="find(target.reply_place?.under_id)"
          :network="thread.network"
          :account-name="thread.account_name"
          :problem="trouble"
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
        <template v-else-if="!draftShown">
          <p v-if="trouble" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-xs leading-5 text-n-ruby-11" data-testid="comment-problem">{{ trouble }}</p>
          <p class="mb-0 py-2 text-center text-n-slate-11 max-md:min-h-12 max-md:ps-16" data-testid="comment-no-target">{{ t('COMMENT_THREADS.NO_TARGET') }}</p>
        </template>
      </div>
    </footer>

    <ConfirmDialog
      ref="discard"
      :title="t(`${leaving}.TITLE`)"
      :quote="atStake.own || atStake.draft || ''"
      :text="t(`${leaving}.TEXT`)"
      :yes="t(`${leaving}.YES`)"
      :no="t(`${leaving}.NO`)"
    />
    <ConfirmDialog
      v-if="losing"
      ref="loss"
      :title="t(`${losing.question}.TITLE`)"
      :quote="losing.words"
      :text="t(`${losing.question}.TEXT.${losing.what}`)"
      :yes="t(`${losing.question}.YES`)"
      :no="t(`${losing.question}.NO`)"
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
