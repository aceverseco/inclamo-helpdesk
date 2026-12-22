// Stands in for Chatwoot's facebookScopes.js (kept as
// facebookScopes.chatwoot.js): connecting or reauthorizing a Facebook page
// always asks for the Instagram scopes too, so one consent covers Messenger
// and the Instagram account linked to the page. An account comments are offered
// to is asked for their permissions beside those (docs/social-comments.md);
// every other account's window is the same as without comments.
import { commentPermissions } from 'dashboard/inclamo/comments/state';
import { buildFacebookLoginScopes as buildChatwootScopes } from './facebookScopes.chatwoot';

export const buildFacebookLoginScopes = (options = {}) =>
  [buildChatwootScopes({ ...options, includeInstagramScopes: true }), ...commentPermissions()].join(',');

// The rest is Chatwoot's, as it is.
export {
  FACEBOOK_PAGE_SCOPES,
  INSTAGRAM_SCOPES,
} from './facebookScopes.chatwoot';
