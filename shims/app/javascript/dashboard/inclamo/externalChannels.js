// External channels in the dashboard (docs/behavior/external-channels): which
// section stands in for the store's orders in a conversation of a platform.
// The helpdesk decides whose conversation it is, by its inbox
// (Inclamo::ExternalChannels), and says so in the panel's `state`; the
// conversation's `inclamo_channel` attribute can be edited by hand, so it only
// chooses what to show until that answer is there.
import MarketplaceSection from './components/MarketplaceSection.vue';
import TiktokShopSection from './components/TiktokShopSection.vue';

const SECTIONS = new Map([
  ['marketplace', MarketplaceSection],
  ['tiktok_shop', TiktokShopSection],
]);

// The section of a state the panel answers, or null for the store's own.
export const externalSection = state => SECTIONS.get(state) || null;

// The channel the conversation says it came by.
export const channelOf = conversation => conversation?.custom_attributes?.inclamo_channel || null;

// Whether that is a marketplace, whose adapter names the channel. TikTok Shop's
// messages arrive as they are written.
export const ofMarketplace = conversation => {
  const channel = channelOf(conversation);
  return !!channel && !SECTIONS.has(channel);
};

// The section to show until the panel has answered: TikTok Shop's reads its
// orders by itself. The marketplaces' has only what the panel says.
export const earlySection = conversation => {
  const channel = channelOf(conversation);
  return channel === 'marketplace' ? null : externalSection(channel);
};

// The section that stands in for the store's orders: by the panel's answer, and
// by the conversation until that is there. Null where the store's own belong.
export const sectionFor = (state, conversation) => (state ? externalSection(state) : earlySection(conversation));
