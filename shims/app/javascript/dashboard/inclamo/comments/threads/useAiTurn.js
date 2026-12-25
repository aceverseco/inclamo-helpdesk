// The AI's part in the open thread: its draft, with what the person has
// changed in it, a draft that was asked for, and who answers. It follows the
// helpdesk until a word of the draft is changed; from then on nothing replaces
// the words but the person.
import { computed, nextTick, onBeforeUnmount, ref, shallowRef, watch } from 'vue';
import { useAlert } from 'dashboard/composables';
import { explain, hasAi, isApproved, replying, silentAfter, threadsApi, waits } from './threads';
import { newActionId } from '../../format';

// A draft that was asked for is looked for more often than the page follows
// the helpdesk, and no longer than the helpdesk waits for the AI service.
const LOOK_MS = 3_000;
const WAIT_MS = 600_000;

// `props`: those of the thread on screen, with `took` and `reread`.
// `doing`: what is under way in it, one thing at a time. Called before the
// screen changes: `arrived(fresh, before)`, for a new draft; `ended(before,
// how)`, for one that ended by itself: 'gone', 'kept' with the words a person
// has changed in it, 'unsure' while it may be out, or 'published' although
// nobody had said so.
export function useAiTurn(props, { doing, arrived, ended }) {
  const draft = shallowRef(null);
  const text = ref('');
  // The draft has ended while the person was changing it.
  const outdated = ref(false);
  // Its words are others than those that stood on screen, and not the person's.
  const rewritten = ref(false);
  const asked = ref(false);
  // One that was asked for has not come.
  const missed = ref(false);
  const ownerProblem = ref('');
  // { turnId, text }: why the last thing did not happen, and to which draft.
  const failure = shallowRef(null);
  // The last approval that is not known to be out: { operationId, turnId, id,
  // words, prefix, marker, before, open, away, passed }. `open`: who has not
  // said what became of it, 'meta' or 'helpdesk'; `away`: the draft was gone
  // since; `passed`: the person has answered in their own words since.
  const attempt = shallowRef(null);
  let looking = null;
  let publishing = false;
  let left = false;
  // The draft the helpdesk had at the last reading.
  let known = null;

  const present = computed(() => hasAi(props.thread));
  // Whether it may be asked for something now.
  const available = computed(() => Boolean(props.thread.ai?.available));
  const owner = computed(() => props.thread.owner || { kind: 'ai' });
  // Whether there is something for the AI to draft an answer to.
  const wanted = computed(() => available.value && owner.value.kind === 'ai' && props.thread.comments.some(waits));
  const changed = computed(() => Boolean(draft.value) && text.value.trim() !== draft.value.text.trim());
  // Whether another draft stands where the kept one stood.
  const newer = computed(() => outdated.value && Boolean(props.thread.draft));
  // The approval that may be out although nobody has said so. A draft that is
  // there again is not.
  const unsettled = computed(() => (attempt.value?.open && props.thread.draft?.turn_id !== attempt.value.turnId ? attempt.value : null));
  // Whether that is the draft on screen.
  const unsure = computed(() => Boolean(unsettled.value) && draft.value?.turn_id === unsettled.value.turnId);
  // Whether the words on screen are those that may be out.
  const maybeOut = computed(() => Boolean(attempt.value?.open) && draft.value?.turn_id === attempt.value.turnId && text.value.trim() === attempt.value.words);
  // Who has not said whether a draft is out as the reply to this comment.
  const unsaidOf = id => (unsettled.value && unsettled.value.id === id && !unsettled.value.passed ? unsettled.value.open : '');
  // Whether a draft may be asked for: not over a reply that is on its way out,
  // or may be.
  const offered = computed(() => wanted.value && !props.thread.comments.some(comment => replying(comment) || unsaidOf(comment.id)));
  const problem = computed(() => failure.value?.text || '');

  const stopLooking = () => {
    clearInterval(looking);
    asked.value = false;
  };
  const look = () => {
    clearInterval(looking);
    asked.value = true;
    missed.value = false;
    const since = Date.now();
    looking = setInterval(() => {
      if (props.gone) stopLooking();
      else if (Date.now() - since >= WAIT_MS) {
        stopLooking();
        missed.value = true;
        // Whoever comes back to the page has the thread read by that.
      } else if (!document.hidden) props.reread({ join: true });
    }, LOOK_MS);
  };

  const put = fresh => {
    // What was said of another draft, or before there was one, is not true of this.
    if (fresh && fresh.turn_id !== draft.value?.turn_id) failure.value = null;
    draft.value = fresh;
    text.value = fresh?.text || '';
    outdated.value = false;
    rewritten.value = false;
  };
  const settle = changes => {
    attempt.value = { ...attempt.value, ...changes };
  };
  // What this reading of the thread says of a reply whose end nobody has told.
  const lookForReply = () => {
    const last = attempt.value;
    if (!last?.open) return;
    const { comments, draft: there } = props.thread;
    const since = comments.filter(comment => comment.own && !last.before.has(comment.id));
    // A thread has one draft at a time: one that this person sent is that.
    const mine = since.find(comment => isApproved(comment, last, props.viewerId) || (comment.by_ai && comment.sent_by?.id === props.viewerId));
    if (mine) {
      const here = draft.value?.turn_id === last.turnId;
      attempt.value = null;
      failure.value = null;
      // What was changed in them since then is not out.
      if (here && text.value.trim() !== last.words) return;
      ended({ target_id: mine.id }, 'published');
      if (here) put(null);
      return;
    }
    const back = there?.turn_id === last.turnId;
    // Handed back by the helpdesk; or a colleague's words went out instead; or
    // the helpdesk let the AI write another one, which it does not over a reply
    // that is being sent.
    const instead = since.some(comment => comment.by_ai) || (there && !back && !comments.some(replying));
    if ((back && (last.away || last.open === 'meta')) || instead) {
      settle({ open: '' });
      // What was said of the attempt is over, unless nothing else says it.
      if (!back || last.away || there.problem) failure.value = null;
    } else if (!back) {
      settle({ away: true });
      // The doubt says it better: there is nothing to try again.
      if (last.open === 'helpdesk') failure.value = null;
    }
  };
  // `pressed`: what is found has to do with what the person has just done, and
  // is said by the answer to it.
  const follow = (pressed = false) => {
    // What becomes of a draft on its way is said by the answer to it.
    if (publishing) return;
    lookForReply();
    const fresh = (present.value && props.thread.draft) || null;
    const before = draft.value;
    if (fresh) {
      stopLooking();
      missed.value = false;
      // Not needed any more: somebody has answered or has the thread meanwhile.
    } else if (asked.value && !wanted.value) stopLooking();
    // Why there is no draft is of no interest once nobody waits for an answer.
    if (!pressed && failure.value && !failure.value.turnId && !props.thread.comments.some(waits)) failure.value = null;

    const same = fresh?.turn_id === before?.turn_id && fresh?.state === before?.state;
    const over = Boolean(before) && fresh?.turn_id !== before.turn_id && !outdated.value && (changed.value || !fresh);
    if (over && !pressed) {
      if (failure.value?.turnId === before.turn_id && !unsure.value) failure.value = null;
      if (unsure.value) ended(before, 'unsure');
      else ended(before, changed.value ? 'kept' : 'gone');
    } else if (fresh && fresh.turn_id !== before?.turn_id && fresh.turn_id !== known) arrived(fresh, before);
    known = fresh?.turn_id || null;

    if (before && changed.value) {
      // It is itself again: what was said while it was not is over.
      if (same && outdated.value) failure.value = null;
      outdated.value = !same;
      if (same) draft.value = fresh;
    } else if (!same || fresh?.text !== before?.text) {
      put(fresh);
      rewritten.value = same && Boolean(fresh);
    } else draft.value = fresh;
  };
  watch(() => props.thread, () => follow(['reject', 'prepare'].includes(doing.value?.action)), { immediate: true });
  // Whoever has the comments now, the doubt about the last press is over.
  watch(() => `${owner.value.kind} ${owner.value.id}`, () => {
    ownerProblem.value = '';
  });
  onBeforeUnmount(() => {
    left = true;
    clearInterval(looking);
  });

  // What the helpdesk has said has been read.
  const hush = () => {
    failure.value = null;
  };
  // The person has sent a reply of their own: that ends the draft. Words that
  // are only kept have nothing to do with it.
  const answered = () => {
    hush();
    if (!outdated.value) put(null);
    if (attempt.value) settle({ passed: true });
  };
  const drop = () => {
    hush();
    put((present.value && props.thread.draft) || null);
  };
  const write = words => {
    text.value = words;
    rewritten.value = false;
    hush();
  };

  // Resolves with the thread as it is afterwards. `fail`: takes the words for
  // why it was refused, before the thread is read again.
  const act = async (what, request, fail) => {
    doing.value = what;
    fail('');
    try {
      return (await request()).data.thread;
    } catch (error) {
      // Whoever has left the thread is told where they are.
      if (left) useAlert(explain(error));
      fail(explain(error), error);
      await props.reread();
      throw error;
    } finally {
      doing.value = null;
    }
  };
  const failing = turnId => words => {
    failure.value = words ? { turnId, text: words } : null;
  };

  const approve = async () => {
    const { turn_id: turnId, target_id: id, marker } = draft.value;
    const words = text.value.trim();
    const { comments } = props.thread;
    rewritten.value = false;
    // The same words of the same draft are one attempt however often they are sent.
    if (attempt.value?.turnId !== turnId || attempt.value.words !== words) {
      const prefix = comments.find(comment => comment.id === id)?.reply_place?.prefix;
      attempt.value = { operationId: newActionId(), turnId, id, words, prefix, marker, before: new Set(comments.map(comment => comment.id)), open: '' };
    }
    const mine = attempt.value;
    const thread = await act(
      { id, action: 'approve' },
      () => threadsApi.approve(turnId, { operationId: mine.operationId, text: words }),
      (said, error) => {
        failing(turnId)(said);
        if (error) settle({ open: silentAfter(error, mine.open) });
      }
    );
    attempt.value = null;
    // A colleague was first, with other words: these did not go out and stay.
    const out = thread.comments.filter(comment => comment.own && !mine.before.has(comment.id));
    if (!out.length || out.some(comment => isApproved(comment, mine, props.viewerId))) put(null);
    props.took(thread);
    await nextTick();
    return out.at(-1)?.id || id;
  };
  // Resolves with the comment to go on from, or null when it was not published.
  const publish = async () => {
    publishing = true;
    try {
      return await approve();
    } catch (error) {
      return null;
    } finally {
      publishing = false;
      follow(true);
    }
  };
  // Each resolves with whether it was done.
  const reject = async () => {
    const { turn_id: turnId, target_id: id } = draft.value;
    try {
      const thread = await act({ id, action: 'reject' }, () => threadsApi.reject(turnId), failing(turnId));
      put(null);
      props.took(thread);
      return true;
    } catch (error) {
      return false;
    }
  };
  // what: 'take' or 'return'.
  const change = async what => {
    try {
      const thread = await act(
        { action: what },
        () => threadsApi.own(props.thread.id, what),
        words => {
          ownerProblem.value = words;
        }
      );
      stopLooking();
      if (!outdated.value) put(null);
      props.took(thread);
      return true;
    } catch (error) {
      return false;
    }
  };
  const prepare = async () => {
    try {
      const thread = await act({ action: 'prepare' }, () => threadsApi.prepare(props.thread.id), failing(null));
      look();
      if (thread) props.took(thread);
      return true;
    } catch (error) {
      return false;
    }
  };

  return {
    present,
    available,
    owner,
    offered,
    draft,
    text,
    changed,
    outdated,
    newer,
    rewritten,
    unsure,
    maybeOut,
    unsaidOf,
    asked,
    missed,
    problem,
    ownerProblem,
    write,
    hush,
    answered,
    drop,
    publish,
    reject,
    change,
    prepare,
  };
}
