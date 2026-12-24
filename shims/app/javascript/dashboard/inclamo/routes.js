// Names of the routes the overlay adds, for links from its own components.
export const ORDER_ROLES_ROUTE = 'inclamo_order_roles';
export const RULE_PRESETS_ROUTE = 'inclamo_rule_presets';
export const DISCOUNT_SETTINGS_ROUTE = 'inclamo_discount_codes';
export const SLA_POLICIES_ROUTE = 'inclamo_sla_policies';
export const AI_AGENT_ROUTE = 'inclamo_ai_agent';
export const SETUP_ROUTE = 'inclamo_setup';
export const TEAM_QUEUES_ROUTE = 'inclamo_team_queues';
export const TIKTOK_SHOP_ROUTE = 'inclamo_tiktok_shop';
export const COMMENTS_ROUTE = 'inclamo_comments';
export const COMMENTS_POST_ROUTE = 'inclamo_comments_post';
export const COMMENTS_DRAFTS_ROUTE = 'inclamo_comments_drafts';
export const COMMENTS_AGENT_ROUTE = 'inclamo_comments_agent';
export const PUBLICATIONS_ROUTE = 'inclamo_publications';
export const META_COMMENTS_ROUTE = 'inclamo_meta_comments';
// Chatwoot's own folder routes; a team queue opens on them (design D4).
export const FOLDER_ROUTE = 'folder_conversations';
export const FOLDER_CONVERSATION_ROUTE = 'conversations_through_folders';

// The pages of the Comments section, unlike the settings page of the same subject.
export const isCommentsRoute = name =>
  [COMMENTS_ROUTE, COMMENTS_POST_ROUTE, COMMENTS_DRAFTS_ROUTE, COMMENTS_AGENT_ROUTE].includes(name);
