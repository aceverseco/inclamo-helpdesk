// The public answers being written and sent, each by the entry it is for: the
// person may look at another entry meanwhile, and comes back to a text that waits,
// to one that is under way or to nothing, once the helpdesk has it.
import { reactive, watch } from 'vue';
import { explain, publicTextsApi, unanswered } from './publicTexts';
import { newActionId } from '../format';

// took(entry): what an answer has made of the entry; reread(): asks for the open
// one again.
export function usePublicAnswers(accountId, { took, reread }) {
  const drafts = reactive({});
  // By entry: { id, text, sending } of the last press, and `problem`, what was
  // answered to it. The same words are the same press, however often the button is
  // pressed, until somebody has said what became of them: then `text` is gone.
  const attempts = reactive({});

  const write = (entryId, words) => {
    drafts[entryId] = words;
    if (attempts[entryId]) attempts[entryId].problem = '';
  };

  // `seen` is what was on screen when the button was pressed.
  const publish = async ({ id: entryId, seen }, text) => {
    const last = attempts[entryId];
    if (last?.sending) return;
    attempts[entryId] = { id: last?.text === text ? last.id : newActionId(), text, sending: true, problem: '' };
    const attempt = attempts[entryId];
    try {
      const { data } = await publicTextsApi.answer(entryId, { operationId: attempt.id, text, seen });
      delete attempts[entryId];
      if (drafts[entryId]?.trim() === text) delete drafts[entryId];
      took(data.entry);
    } catch (error) {
      attempt.problem = explain(error);
      if (!unanswered(error)) attempt.text = null;
      // What stands there now comes along with the refusal that is about it.
      if (error.response?.data?.entry) took(error.response.data.entry);
      else await reread();
    } finally {
      attempt.sending = false;
    }
  };

  watch(accountId, () => {
    [drafts, attempts].forEach(all => Object.keys(all).forEach(id => delete all[id]));
  });

  return { drafts, attempts, write, publish };
}
