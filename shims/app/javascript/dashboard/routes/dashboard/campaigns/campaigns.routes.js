// Stands in for Chatwoot's campaigns.routes.js (kept as
// campaigns.routes.chatwoot.js): the pages of WhatsApp campaigns lead to those
// of live chat where the account is not offered them
// (dashboard/inclamo/whatsapp/campaigns).
import { offersWhatsappCampaigns } from 'dashboard/inclamo/whatsapp/campaigns';
import chatwoot from './campaigns.routes.chatwoot';

const beforeEnter = to =>
  offersWhatsappCampaigns() || {
    name: 'campaigns_livechat_index',
    params: { accountId: to.params.accountId },
    replace: true,
  };

const guarded = page =>
  page.name?.startsWith('campaigns_whatsapp_')
    ? { ...page, beforeEnter }
    : page;

export default {
  ...chatwoot,
  routes: chatwoot.routes.map(route => ({
    ...route,
    children: route.children.map(guarded),
  })),
};
