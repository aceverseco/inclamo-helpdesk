// Stands in for Chatwoot's facebookScopes.js (kept as
// facebookScopes.chatwoot.js): connecting or reauthorizing a Facebook page
// always asks for the Instagram scopes too, so one consent covers Messenger
// and the Instagram account linked to the page. What comments need is asked for
// by the comments page alone: until Meta approves those permissions for the
// app, only people with a role in it can grant them.
import { buildFacebookLoginScopes as buildChatwootScopes } from './facebookScopes.chatwoot';

const COMMENT_SCOPES = [
  'pages_read_user_content',
  'pages_manage_engagement',
  'instagram_manage_comments',
];

export const buildFacebookLoginScopes = ({
  includeCommentScopes = false,
  ...options
} = {}) =>
  [
    buildChatwootScopes({ ...options, includeInstagramScopes: true }),
    ...(includeCommentScopes ? COMMENT_SCOPES : []),
  ].join(',');

// The rest is Chatwoot's, as it is.
export {
  FACEBOOK_PAGE_SCOPES,
  INSTAGRAM_SCOPES,
} from './facebookScopes.chatwoot';
