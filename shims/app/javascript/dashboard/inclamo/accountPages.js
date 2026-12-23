// The pages the overlay adds to the workspace itself, beside the inbox, the
// customers and the knowledge base. Chatwoot gives every entry a route; the
// navigation shows its line while `visible` says yes for the member's inboxes.
// Load the page only when its route opens.
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import { t } from './i18n';
import { PUBLICATIONS_ROUTE } from './routes';

export default [
  {
    name: PUBLICATIONS_ROUTE,
    path: 'posts',
    label: () => t('PUBLICATIONS.TITLE'),
    icon: 'i-lucide-layout-grid',
    component: () => import('./publications/PublicationsPage.vue'),
    permissions: ['administrator', 'agent'],
    // Posts are read through a Page's inbox, its Instagram account included.
    visible: inboxes => inboxes.some(inbox => inbox.channel_type === INBOX_TYPES.FB),
  },
];
