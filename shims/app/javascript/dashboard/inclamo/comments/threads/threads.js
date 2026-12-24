// Comments under the posts and Reels of the member's Facebook Pages and
// Instagram accounts, and what a person does with them in public: a reply,
// hiding, showing again and deleting. A thread is what one shopper wrote under
// one publication, with what the store answered.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { beginningOf } from '../../publications/publication';
import { t } from '../../i18n';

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

// The comment a reply is for unless another one is chosen: the latest that
// waits for the store, else the latest of the shopper.
export const nextToAnswer = comments => {
  const open = comments.filter(answerable);
  return open.filter(comment => comment.kind === 'question' && !comment.answered_at).at(-1) || open.at(-1) || null;
};
