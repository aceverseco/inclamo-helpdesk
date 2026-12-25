// What Meta's answer about a source, and the setup of it, come to for whoever
// looks at the comments page.
import { has, t } from '../i18n';

// The kinds of comments an administrator chooses for, and the kinds that
// always go one way, in the order they are shown.
export const CHOSEN = ['product_question', 'link_request'];
export const FIXED = { complaint: 'staff', criticism: 'staff', insult: 'staff', team_request: 'staff', spam: 'skip' };

// What may happen to a question the AI has no answer to: the team gets it, or
// it stays without a reply. The first one holds until somebody chooses.
export const NO_ANSWER = ['staff', 'skip'];

// off, on, permission, reconnect, failed or unread. A source that may not be
// answered still takes its comments in, so that alone does not change it.
export const stateOf = ({ access, setup }) => {
  if (access.status === 'reconnect') return 'reconnect';
  if (access.receive === false) return 'permission';
  if (!access.receive) return 'unread';
  if (!setup) return 'off';
  return setup.subscription.status === 'failed' ? 'failed' : 'on';
};

// The login that helps the source, in usePageReconnect's words, if one does.
export const loginFor = ({ access }) => {
  if (access.status === 'reconnect') return 'reconnect';
  return access.receive === false || access.answer === false ? 'permission' : null;
};

// The words for a refusal. Meta's names of permissions are never shown.
export const explain = error => {
  if (!error.response) return t('COMMENTS.ERRORS.no_answer');
  const { error: code, lost = [] } = error.response.data || {};
  const words = t(`COMMENTS.ERRORS.${has(`COMMENTS.ERRORS.${code}`) ? code : 'other'}`);
  const abilities = lost.filter(name => has(`COMMENTS.ABILITIES.${name}`)).map(name => t(`COMMENTS.ABILITIES.${name}`));
  return abilities.length ? `${words} ${t('COMMENTS.LOST', { abilities: abilities.join('; ') })}` : words;
};
