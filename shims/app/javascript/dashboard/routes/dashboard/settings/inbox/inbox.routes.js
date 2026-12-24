// Stands in for Chatwoot's inbox.routes.js (kept as inbox.routes.chatwoot.js):
// the settings of one inbox open in the overlay's page, which renders
// Chatwoot's below what a WhatsApp number lacks to work.
import InboxSettings from 'dashboard/inclamo/whatsapp/InboxSettings.vue';
import chatwoot from './inbox.routes.chatwoot';

export default {
  ...chatwoot,
  routes: chatwoot.routes.map(route => ({
    ...route,
    children: route.children.map(child =>
      child.name === 'settings_inbox_show'
        ? { ...child, component: InboxSettings }
        : child
    ),
  })),
};
