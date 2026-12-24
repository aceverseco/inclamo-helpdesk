// The version of what a browser keeps of an account. A higher one makes every
// browser drop its list of inboxes, which held the access tokens of WhatsApp
// numbers until 24 December 2026.
import { INBOX_CACHE_INVALIDATION_VERSION as CHATWOOT_VERSION } from './version.chatwoot';

const WITHOUT_WHATSAPP_SECRETS = 1798070400;

export const INBOX_CACHE_INVALIDATION_VERSION = Math.max(CHATWOOT_VERSION, WITHOUT_WHATSAPP_SECRETS);
export const DATA_VERSION = INBOX_CACHE_INVALIDATION_VERSION;
