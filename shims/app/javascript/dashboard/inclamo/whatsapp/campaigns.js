// Campaigns over WhatsApp are offered only in the accounts the operator names
// (docs/whatsapp.md). The page says whether this account is one of them; the
// server refuses such a campaign in every other.
export const offersWhatsappCampaigns = () => window.globalConfig?.INCLAMO_WHATSAPP_CAMPAIGNS === true;
