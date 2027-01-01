// The pages the overlay adds to the account settings. Chatwoot gives every
// entry a route and a line in the sidebar's Settings group; an entry whose
// `visible` says no keeps its route and has no line. It is told what only the
// sidebar knows: `comments`, whether they are offered to this account, and
// `withoutStore`, whether the account is one without a store. Load the page
// only when its route opens: the settings frame itself imports the router.
import { t } from './i18n';
import { ORDER_ROLES_ROUTE, RULE_PRESETS_ROUTE, DISCOUNT_SETTINGS_ROUTE, SLA_POLICIES_ROUTE, AI_AGENT_ROUTE, SETUP_ROUTE, TEAM_QUEUES_ROUTE, TIKTOK_SHOP_ROUTE, MARKETPLACES_ROUTE, META_COMMENTS_ROUTE } from './routes';

// A page about the orders of a store.
const withStore = ({ withoutStore }) => !withoutStore;

export default [
  {
    name: SETUP_ROUTE,
    path: 'setup',
    label: () => t('SETUP.TITLE'),
    icon: 'i-lucide-list-checks',
    component: () => import('./components/SetupPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: 'inclamo_website_widget',
    path: 'website-widget',
    label: () => t('WEBSITE_WIDGET.WEBSITE_WIDGET'),
    icon: 'i-lucide-message-circle',
    component: () => import('./website-widget/WebsiteWidgetPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: 'inclamo_workspace_widgets',
    path: 'workspace-widgets',
    label: () => t('WIDGETS.ADMIN_TITLE'),
    icon: 'i-lucide-layout-dashboard',
    component: () => import('./widgets/WorkspaceWidgetsPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: ORDER_ROLES_ROUTE,
    path: 'order-actions',
    label: () => t('SETTINGS.ORDER_ROLES.MENU'),
    icon: 'i-lucide-shopping-bag',
    component: () => import('./components/OrderRolesPage.vue'),
    permissions: ['administrator'],
    visible: withStore,
  },
  {
    name: RULE_PRESETS_ROUTE,
    path: 'preset-rules',
    label: () => t('SETTINGS.RULE_PRESETS.MENU'),
    icon: 'i-lucide-list-checks',
    component: () => import('./components/RulePresetsPage.vue'),
    permissions: ['administrator'],
    visible: withStore,
  },
  {
    name: DISCOUNT_SETTINGS_ROUTE,
    path: 'discount-codes',
    label: () => t('SETTINGS.DISCOUNTS.MENU'),
    icon: 'i-lucide-ticket-percent',
    component: () => import('./components/DiscountSettingsPage.vue'),
    permissions: ['administrator'],
    visible: withStore,
  },
  {
    name: TEAM_QUEUES_ROUTE,
    path: 'team-queues',
    label: () => t('SETTINGS.TEAM_QUEUES.MENU'),
    icon: 'i-lucide-list-tree',
    component: () => import('./components/TeamQueuesPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: SLA_POLICIES_ROUTE,
    // Not settings/sla: Chatwoot's own (paid) SLA page owns that address.
    path: 'sla-policies',
    label: () => t('SETTINGS.SLA.MENU'),
    icon: 'i-lucide-timer',
    component: () => import('./components/SlaPoliciesPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: AI_AGENT_ROUTE,
    path: 'ai-agent',
    label: () => t('SETTINGS.AI_AGENT.MENU'),
    icon: 'i-lucide-bot',
    component: () => import('./components/AiAgentPage.vue'),
    permissions: ['administrator'],
  },
  {
    name: TIKTOK_SHOP_ROUTE,
    // The address TikTok's authorization comes back to, through the
    // helpdesk's callback (Inclamo::TiktokShop::CallbacksController).
    path: 'tiktok-shop',
    label: () => t('TIKTOK_SHOP.SETTINGS.MENU'),
    icon: 'i-lucide-shopping-cart',
    component: () => import('./components/TikTokShopPage.vue'),
    permissions: ['administrator'],
    // The page clears the result out of its address: without this Chatwoot's
    // settings frame would build it anew then, and the result would be gone.
    meta: { reuseOnQueryChange: true },
    // Only an installation with a TikTok Shop app offers the channel
    // (Inclamo::TiktokShop::DashboardConfig).
    visible: () => window.globalConfig?.INCLAMO_TIKTOK_SHOP === true,
  },
  {
    name: MARKETPLACES_ROUTE,
    // A marketplace's own sign-in comes back to this address, through the helpdesk.
    path: 'marketplaces',
    label: () => t('MARKETPLACES.TITLE'),
    icon: 'i-lucide-store',
    component: () => import('./components/MarketplacesPage.vue'),
    permissions: ['administrator'],
    // As TikTok Shop's page, this one takes the result of a sign-in out of its address.
    meta: { reuseOnQueryChange: true },
    // Offered where the operator has named a marketplace, or a shop is still
    // connected to one named before.
    visible: () => window.globalConfig?.INCLAMO_MARKETPLACES === true,
  },
  {
    name: META_COMMENTS_ROUTE,
    path: 'comments',
    label: () => t('COMMENTS.TITLE'),
    icon: 'i-lucide-message-square-text',
    component: () => import('./comments/CommentsPage.vue'),
    permissions: ['administrator'],
    visible: ({ comments }) => comments,
  },
];
