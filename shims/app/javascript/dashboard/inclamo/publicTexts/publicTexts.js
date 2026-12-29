// Public questions and reviews of the member's shops on marketplaces
// (docs/marketplaces.md), and the shop's answers to them. Everybody reads both,
// so they stand apart from the conversations.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { dateTime } from '../format';
import { t } from '../i18n';

class PublicTextsAPI extends ApiClient {
  constructor() {
    super('inclamo/marketplaces/public-texts', { accountScoped: true });
  }

  list({ waiting, kind, shop, cursor } = {}) {
    return axios.get(this.url, { params: { waiting: waiting || undefined, kind: kind || undefined, shop: shop || undefined, cursor: cursor || undefined } });
  }

  entry(id) {
    return axios.get(`${this.url}/${id}`);
  }

  // `operationId` names one press of the button: sent again, it cannot publish
  // twice. `seen`, which the helpdesk gave with the entry on screen, keeps an
  // answer from going out over something that has changed meanwhile.
  answer(id, { operationId, text, seen }) {
    return axios.post(`${this.url}/${id}/answers`, { operation_id: operationId, text, seen });
  }
}

export const publicTextsApi = new PublicTextsAPI();

export const KINDS = ['question', 'product_review', 'shop_review'];

// Whether nobody has said what became of the request, as in comments: it may
// have been carried out.
export const unanswered = ({ response }) => !response || (response.status >= 500 && !response.data?.message);

// The helpdesk's own words for a refusal: it knows what the platform said.
export const explain = error => {
  if (unanswered(error)) return t('PUBLIC_TEXTS.ERRORS.no_answer');
  return error.response.data?.message || t('PUBLIC_TEXTS.ERRORS.other');
};

// All that keeps the questions and reviews of a shop from coming in, each as
// { code, text, settings }. `settings`: an administrator can do something about
// it. That a shop was disconnected is no trouble: somebody wanted it.
const PROBLEMS = { refused: ['connected_elsewhere', 'key_refused'], connected: ['right_missing', 'no_answer', 'other'] };
export const problemsOf = ({ name, title, status, problems = [] }) => {
  const known = PROBLEMS[status];
  if (!known) return [];
  return problems.map(({ problem, problem_at: since, lists = [] }) => {
    const code = known.includes(problem) ? problem : known.at(-1);
    // One list may fail alone: then nothing is said of the other.
    const missing = t(`PUBLIC_TEXTS.PROBLEMS.LISTS.${lists.length === 1 ? lists[0] : 'all'}`);
    const text = t(`PUBLIC_TEXTS.PROBLEMS.${code}`, { shop: name, platform: title, lists: missing, time: dateTime(since) });
    return { code, text, settings: status === 'refused' || code === 'right_missing' };
  });
};

export const authorOf = ({ author_name: name }) => name || t('PUBLIC_TEXTS.NO_NAME');

// What it is about: the product, else the shop itself.
export const titleOf = ({ subject, shop }) => subject?.title || shop.name;

// What a buyer said, in one line. A review may have no text of its own.
export const saidIn = ({ text, details }) => {
  const words = [text, details?.advantages, details?.shortcomings].find(Boolean);
  return words ? words.replace(/\s+/g, ' ').trim() : t('PUBLIC_TEXTS.NO_WORDS');
};

export const stateLabel = (state, platform) => t(`PUBLIC_TEXTS.STATES.${state}`, { platform });

// Why an answer of the shop did not come through, where that is known.
export const reasonOf = ({ state, reason }, platform) => {
  if (reason === 'gone') return t(`PUBLIC_TEXTS.REASONS.${state}_gone`, { platform });
  return state === 'blocked' && reason ? t('PUBLIC_TEXTS.REASONS.words', { platform, reason }) : '';
};

// Why there is no field for an answer.
export const notAnswerable = ({ answer, shop }) => {
  if (answer.allowed) return '';
  if (answer.problem === 'unconfirmed') return t('PUBLIC_TEXTS.UNKNOWN', { platform: shop.title });
  return t(`PUBLIC_TEXTS.NOT_ANSWERABLE.${answer.problem}`, { platform: shop.title });
};
