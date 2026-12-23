// The AI agent in the comments of the account on screen, asked once for all the
// screens that speak of it: its settings (AgentSettings), and how many of its
// drafts wait for a decision, for the links to both (AgentLinks).
import { computed, reactive } from 'vue';
import { commentsApi } from './api';

const NOTHING = { overview: null, failed: false, waiting: null, more: false };
const state = reactive({ accountId: null, ...NOTHING });
let asked = 0;

const answerOf = async call => (await call()).data;

// An answer for an account the member has left is dropped, and so is one older
// than a change made meanwhile (showAgent).
export async function loadAgent(accountId) {
  const id = Number(accountId);
  if (state.accountId !== id) Object.assign(state, NOTHING, { accountId: id });
  asked += 1;
  const ticket = asked;
  state.failed = false;
  const [overview, drafts] = await Promise.allSettled([answerOf(() => commentsApi.agent()), answerOf(() => commentsApi.drafts())]);
  if (state.accountId !== id) return;
  if (drafts.value?.drafts) Object.assign(state, { waiting: drafts.value.drafts.length, more: Boolean(drafts.value.page?.has_more) });
  if (ticket !== asked) return;
  if (overview.value?.modes) state.overview = overview.value;
  // A failed refresh keeps what the last answer showed.
  else state.failed = !state.overview;
}

// What a change of the settings answered.
export const showAgent = overview => {
  asked += 1;
  state.overview = overview;
};

export const agentOverview = computed(() => state.overview);
export const agentFailed = computed(() => state.failed);
// '3', or '25+' when there are more than one page; '' until it is known.
export const draftsWaiting = computed(() => (state.waiting === null ? '' : `${state.waiting}${state.more ? '+' : ''}`));
export const agentWorks = computed(() => Boolean(state.overview?.available && state.overview.enabled));
