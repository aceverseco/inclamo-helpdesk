// The pages the overlay adds to the workspace itself, beside the inbox, the
// customers and the knowledge base. Chatwoot gives every entry a route; the
// navigation shows its line while `visible` says yes for the member's inboxes
// and for whether comments are offered to the account (useCommentsOffered) and
// the member has public questions and reviews (usePublicTextsOffered).
// Load the page only when its route opens.
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import { t } from './i18n';
import { COMMENT_THREADS_ROUTE, PUBLIC_TEXTS_ROUTE, PUBLICATIONS_ROUTE } from './routes';

// Posts and their comments are read through a Page's inbox, its Instagram account included.
const withPage = inboxes => inboxes.some(inbox => inbox.channel_type === INBOX_TYPES.FB);

export default [
  {
    name: PUBLICATIONS_ROUTE,
    path: 'posts',
    label: () => t('PUBLICATIONS.TITLE'),
    icon: 'i-lucide-layout-grid',
    component: () => import('./publications/PublicationsPage.vue'),
    permissions: ['administrator', 'agent'],
    visible: withPage,
  },
  {
    name: COMMENT_THREADS_ROUTE,
    path: 'comments',
    label: () => t('COMMENT_THREADS.TITLE'),
    icon: 'i-lucide-message-square-text',
    component: () => import('./comments/threads/CommentThreadsPage.vue'),
    permissions: ['administrator', 'agent'],
    visible: (inboxes, { comments }) => comments && withPage(inboxes),
  },
  {
    name: PUBLIC_TEXTS_ROUTE,
    path: 'questions-and-reviews',
    label: () => t('PUBLIC_TEXTS.TITLE'),
    icon: 'i-lucide-message-circle-question',
    component: () => import('./publicTexts/PublicTextsPage.vue'),
    permissions: ['administrator', 'agent'],
    visible: (inboxes, { publicTexts }) => publicTexts === true,
  },
];
