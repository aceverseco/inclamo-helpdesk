// What the screens say about the AI agent in the comments: why something was not
// done or not sent, in words for a person of the store and not in codes.
import { explain } from './words';
import { dateTime } from '../format';
import { t, has } from '../i18n';

// Codes of the platforms and of the store's catalogue that mean the same to a reader.
const SAME = {
  private_message_sent: 'already_sent',
  private_message_too_late: 'too_late',
  unsupported: 'not_offered',
  product_not_found: 'product_not_available',
  tiktok_comment_hidden: 'comment_hidden',
  first_comment_hidden: 'comment_hidden',
  tiktok_reply_too_long: 'text_too_long',
  permission_missing: 'sign_in',
  page_sign_in: 'sign_in',
  page_not_connected: 'sign_in',
  tiktok_sign_in: 'sign_in',
  tiktok_not_connected: 'sign_in',
  tiktok_permission_missing: 'sign_in',
  store_unavailable: 'store',
  missing_scope: 'store',
  not_connected: 'store',
  connection_broken: 'store',
  not_receiving: 'comments_off',
  outcome_unknown: 'platform_unreachable',
};

// Why a proposal of the agent was refused, failed or was taken back.
export const reasonText = code => {
  const key = `SOCIAL_COMMENTS.AI.REASONS.${SAME[code] || code}`;
  return t(has(key) ? key : 'SOCIAL_COMMENTS.AI.REASONS.other');
};

const blockedText = code => {
  const key = `SOCIAL_COMMENTS.AI.DRAFT.BLOCKED.${code}`;
  return has(key) ? t(key) : '';
};

// Why a draft cannot be sent now ({ code, message }).
export const refusalText = refusal => (refusal ? blockedText(refusal.code) || refusal.message : '');

// Who changed a setting last and when ({ changed_by, changed_at }); '' when nobody did.
export const changedBy = ({ changed_by: person, changed_at: at }) =>
  at ? t('SOCIAL_COMMENTS.AI.SETTINGS.CHANGED', { name: person?.name || t('SOCIAL_COMMENTS.AI.RECORD.SOMEBODY'), time: dateTime(at) }) : '';

// Why the helpdesk did not take a decision about a draft.
export const decisionError = (error, platform) => blockedText(error?.response?.data?.error) || explain(error, t('SOCIAL_COMMENTS.AI.FAILED'), platform);
