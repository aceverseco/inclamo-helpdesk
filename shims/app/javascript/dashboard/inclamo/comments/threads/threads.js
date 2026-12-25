// Comments under the posts and Reels of the member's Facebook Pages and
// Instagram accounts, and what a person does with them in public: a reply,
// hiding, showing again and deleting. A thread is what one shopper wrote under
// one publication, with what the store answered. Where the account has an AI
// service, the thread also says who answers, and has the AI's draft.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { beginningOf } from '../../publications/publication';
import { has, t } from '../../i18n';
import { dateTime } from '../../format';

class CommentThreadsAPI extends ApiClient {
  constructor() {
    super('inclamo/meta', { accountScoped: true });
  }

  list({ filter, source, query, cursor } = {}) {
    return axios.get(`${this.url}/comment-threads`, { params: { filter, source: source || undefined, query: query || undefined, cursor: cursor || undefined } });
  }

  thread(id) {
    return axios.get(`${this.url}/comment-threads/${id}`);
  }

  // Asks Meta for new comments: of one source, or of all the member's.
  refresh(source) {
    return axios.post(`${this.url}/comment-threads/refresh`, { source: source || undefined });
  }

  // `operation_id` names one attempt: sent again, it cannot publish twice.
  // `again` says that a person repeats a reply of which Meta said nothing.
  // `seen`, the highest id of the store's comments on screen, keeps it from
  // going out over one a colleague has sent meanwhile.
  reply(commentId, { operationId, text, again, seen }) {
    return axios.post(`${this.url}/comment-items/${commentId}/replies`, { operation_id: operationId, text, again: again || undefined, seen });
  }

  // action: 'hide', 'show' or 'delete'.
  moderate(commentId, action) {
    const address = `${this.url}/comment-items/${commentId}`;
    return action === 'delete' ? axios.delete(address) : axios.post(`${address}/${action}`);
  }

  // Who answers the comments. what: 'take', from the AI, the team or a
  // colleague, or 'return', to the AI. Either ends what the AI has not sent.
  own(id, what) {
    return axios.post(`${this.url}/comment-threads/${id}/${what}`);
  }

  // Asks the AI for a draft; it comes with a later reading of the thread.
  prepare(id) {
    return axios.post(`${this.url}/comment-threads/${id}/draft`);
  }

  // Publishes a draft in the words the person leaves it in, or drops it.
  // Whoever is second to approve one gets what became of it with the first.
  approve(turnId, { operationId, text }) {
    return axios.post(`${this.url}/comment-turns/${turnId}/approve`, { operation_id: operationId, text });
  }

  reject(turnId) {
    return axios.post(`${this.url}/comment-turns/${turnId}/reject`);
  }
}

export const threadsApi = new CommentThreadsAPI();

export const codeOf = error => error.response?.data?.error;

// Whether nobody has said what became of the request: the connection broke,
// the helpdesk failed on the way, or a server before it answered instead. A
// refusal of its own has words. The request may have been carried out.
export const unanswered = ({ response }) => !response || (response.status >= 500 && !response.data?.message);

// The helpdesk's own words for a refusal: it knows what Meta said.
export const explain = error => {
  if (unanswered(error)) return t('COMMENT_THREADS.ERRORS.no_answer');
  return error.response.data?.message || t('COMMENT_THREADS.ERRORS.other');
};

// Who has not said what became of a reply once this has come back for it: the
// 'helpdesk', 'meta', or '' when that is known. `before`: the same of the reply
// when it was sent the last time.
export const silentAfter = (error, before) => {
  if (unanswered(error)) return 'helpdesk';
  const { error: code, message } = error.response.data || {};
  if (code === 'outcome_unknown') return 'meta';
  // Still under way, or turned away before anybody looked at it.
  return message && !['already_sending', 'not_found', 'not_offered'].includes(code) ? '' : before;
};

const ATTACHMENTS = [
  ['photo', /photo|image/],
  ['video', /video|reel/],
  ['sticker', /sticker/],
];
const attachmentOf = type => ATTACHMENTS.find(([, pattern]) => pattern.test(type))?.[0] || 'other';

// What a comment says, in one line: its text, or what stands in its place.
export const saidIn = ({ text, attachment_type: attachment, state }) => {
  if (state === 'deleted') return t('COMMENT_THREADS.DELETED');
  return beginningOf(text) || t(`COMMENT_THREADS.ATTACHMENTS.${attachmentOf(attachment || '')}`);
};

export const authorOf = ({ author }) => author.name || t('COMMENT_THREADS.NO_NAME');

// Whether the comment stands directly under the publication, as far as its
// network tells: on Instagram a reply to any other stands under another comment.
export const firstLevel = comment => comment.reply_place?.under_id === comment.id;

// Whether a person may still answer the comment.
export const answerable = comment => !comment.own && comment.state === 'visible';

// The comment the network puts the reply under is hidden: none goes there.
export const underHidden = comment => answerable(comment) && Boolean(comment.reply_place?.hidden);

// Whether the store still owes the comment an answer.
export const waits = comment => answerable(comment) && comment.kind === 'question' && !comment.answered_at;

// What Meta was asked last about a reply to the comment: 'sending' while it is
// under way, 'unknown' when nobody knows whether it is out, else ''.
export const replying = comment => (comment?.pending?.kind === 'reply' ? comment.pending.state : '');

// The comment a reply is for unless another one is chosen: the latest that
// waits for the store, else the latest of the shopper.
export const nextToAnswer = comments => {
  const open = comments.filter(answerable);
  return open.filter(waits).at(-1) || open.at(-1) || null;
};

// The words of a reply without what the helpdesk puts around them: the name the
// network needs before them and the marker after them.
const bare = (text, { prefix, marker }) => {
  let words = (text || '').replace(/\s+/g, ' ').trim();
  if (prefix && words.startsWith(prefix.trim())) words = words.slice(prefix.trim().length).trim();
  while (marker && words.endsWith(marker)) words = words.slice(0, -marker.length).trim();
  return words;
};
// Whether a reply of the store is a draft in the words it was approved in, by
// the person who looks. `approval`: { words, prefix, marker }. A marker of
// another language, typed at the end, is taken away by the helpdesk too.
export const isApproved = (comment, approval, viewerId) => {
  const out = bare(comment.text, approval);
  const words = bare(approval.words, approval);
  if (out === words) return true;
  return Boolean(comment.by_ai) && comment.sent_by?.id === viewerId && words.startsWith(out) && /^(\s*\([^()]*\))+$/.test(words.slice(out.length));
};

// Whether the account of a thread has an AI service. With one that does not know
// comments, what the AI has drafted and why the team has a thread stay in view.
export const hasAi = ({ ai }) => Boolean(ai) && (ai.available || ai.problem !== 'not_connected');

// Who answers the comments of a thread. `mine`: it is the person who reads this.
export const ownerName = ({ kind, name }, mine) => {
  if (kind !== 'person') return t(`COMMENT_THREADS.OWNER.${kind}`);
  if (mine) return t('COMMENT_THREADS.OWNER.you');
  return name ? t('COMMENT_THREADS.OWNER.person', { name }) : t('COMMENT_THREADS.OWNER.somebody');
};

// The words for one of the helpdesk's codes. A newer helpdesk may have codes
// this page does not know.
const worded = (group, code, values) => t(`COMMENT_THREADS.${group}.${has(`COMMENT_THREADS.${group}.${code}`) ? code : 'other'}`, values);

// Why the team has a thread.
export const handedWhy = reason => worded('HANDED', reason);

// Why a question that the AI has gets no reply of it: { reason: 'skipped' |
// 'no_answer' | 'not_asked', category }, as the thread gives it. The kind of
// comment says more than that it was skipped.
export const leftWhy = ({ reason, category }) => worded('LEFT', reason === 'skipped' ? category : reason);

// Why a reply of the AI waits and, when that is known, until when. One that
// nothing stands in the way of goes out next.
export const waitingWhy = ({ problem, due_at: due }) => {
  if (!problem) return t('COMMENT_THREADS.DRAFT.WHY.due');
  const why = worded('DRAFT.WHY', problem);
  return due ? `${why} ${t('COMMENT_THREADS.DRAFT.UNTIL', { time: dateTime(due) })}` : why;
};

// Why a draft is still one although it was to be published.
export const notPublishedWhy = (problem, network) => worded('DRAFT.NOT_PUBLISHED', problem, { network: t(`PUBLICATIONS.NETWORKS.${network}`) });
