// What the screens of comments say the same way everywhere: the platform's name
// and mark, an address that may be opened, and why a call was refused.
import { Facebook, Instagram, MessageCircle, Music2 } from 'lucide-vue-next';
import { t } from '../i18n';

const PLATFORMS = {
  facebook: { name: 'Facebook', icon: Facebook },
  instagram: { name: 'Instagram', icon: Instagram },
  tiktok: { name: 'TikTok', icon: Music2 },
};

export const platformName = platform => PLATFORMS[platform]?.name || platform || '';
export const platformIcon = platform => PLATFORMS[platform]?.icon || MessageCircle;

// An address that came from a platform or from the store is opened only when it
// is a page of the web.
export const webPage = address => (/^https:\/\//i.test(address || '') ? address : undefined);

// How long a text is as the platform counts it: `text_unit` of a limit.
const LENGTHS = {
  bytes: text => new TextEncoder().encode(text).length,
  utf16: text => text.length,
};
export const lengthIn = (unit, text) => LENGTHS[unit]?.(text) ?? [...text].length;

// A refused call: the helpdesk's sentence, then the platform's own words.
export const explain = (error, fallback, platform) => {
  const { message, reason } = error?.response?.data || {};
  const said = reason ? t('SOCIAL_COMMENTS.CARD.PLATFORM_SAYS', { platform: platformName(platform), reason }) : '';
  return [message || fallback, said].filter(Boolean).join(' ');
};

const DELETED = ['deleted_by_author', 'deleted_by_store'];
export const isDeleted = comment => DELETED.includes(comment?.state);

// What a comment is shown as when it has no words left or never had any. One
// that is still public is not called deleted because the helpdesk keeps no text.
export const commentText = comment => {
  if (comment?.text) return comment.text;
  if (isDeleted(comment)) return t('SOCIAL_COMMENTS.CARD.NO_TEXT');
  return t(comment?.attachment_type ? 'SOCIAL_COMMENTS.CARD.ATTACHMENT' : 'SOCIAL_COMMENTS.CARD.EMPTY');
};
