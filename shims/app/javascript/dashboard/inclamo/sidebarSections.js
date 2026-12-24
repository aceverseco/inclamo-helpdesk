// The sections the overlay adds to the conversation sidebar. The customer panel
// (workspace/CustomerSidePanel.vue) renders every entry like one of its own,
// and hides one whose `visible` says no.
import CallSection from './components/CallSection.vue';
import CommentSection from './comments/CommentSection.vue';
import OrdersSection from './components/OrdersSection.vue';
import ShopperRequestSection from './components/ShopperRequestSection.vue';
import SlaSection from './components/SlaSection.vue';
import { t } from './i18n';
import { isCall } from './calls';
import { hasCommentSection } from './comments/state';
import { isShopperRequest } from './shopperRequests';
import { hasTimer } from './slaTimers';

export default [
  {
    name: 'inclamo_orders',
    openKey: 'is_inclamo_orders_open',
    title: () => t('ORDERS.TITLE'),
    component: OrdersSection,
  },
  {
    name: 'inclamo_shopper_request',
    openKey: 'is_inclamo_shopper_request_open',
    title: () => t('SHOPPER_REQUEST.TITLE'),
    component: ShopperRequestSection,
    // Only a ticket about a shopper's data has the section.
    visible: conversationId => isShopperRequest(conversationId),
  },
  {
    name: 'inclamo_call',
    openKey: 'is_inclamo_call_open',
    title: () => t('CALL.TITLE'),
    component: CallSection,
    // Only a conversation filed as a call has the section.
    visible: conversationId => isCall(conversationId),
  },
  {
    name: 'inclamo_sla',
    openKey: 'is_inclamo_sla_open',
    title: () => t('SLA.TITLE'),
    component: SlaSection,
    // Only a conversation with a timer has the section.
    visible: conversationId => hasTimer(conversationId),
  },
  {
    name: 'inclamo_comments',
    openKey: 'is_inclamo_comments_open',
    title: () => t('SOCIAL_COMMENTS.CARD.TITLE'),
    component: CommentSection,
    // Only a conversation of comments, or a direct one that continues it, has the section.
    visible: conversationId => hasCommentSection(conversationId),
  },
];
