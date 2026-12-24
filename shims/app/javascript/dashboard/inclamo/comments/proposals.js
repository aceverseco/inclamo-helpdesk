// Which of the agent's proposals the card of a comment shows. The agent may be
// refused and then do something else, so a refusal is told only when it explains
// why the comment is with the team: the newest one, if nothing else came of the
// comment or if the store's settings or a limit stood in the way.
import { platformName } from './words';
import { t, has } from '../i18n';

const FOR_THE_TEAM = ['team_only', 'topic_off', 'limit', 'paused'];

export const waits = (proposals, commentId) => (proposals || []).some(one => one.comment_id === commentId && one.state === 'draft');

// The newest first, as the helpdesk answers them.
export const shownProposals = (proposals, commentId) => {
  const own = (proposals || []).filter(one => one.comment_id === commentId);
  const others = own.filter(one => one.state !== 'refused');
  const refused = own.find(one => one.state === 'refused' && FOR_THE_TEAM.includes(one.reason)) || (others.length ? undefined : own[0]);
  return refused ? [...others, refused] : others;
};

// Why a comment went past the agent: a limit of its turns, or no words in it.
export const reasonOfPass = (kind, platform) => {
  if (kind === 'no_text') return t('SOCIAL_COMMENTS.AI.RECORD.NO_TEXT');
  const key = `SOCIAL_COMMENTS.AI.STOPS.KINDS.${kind}`;
  return has(key) ? t(key, { platform: platformName(platform) }) : '';
};
