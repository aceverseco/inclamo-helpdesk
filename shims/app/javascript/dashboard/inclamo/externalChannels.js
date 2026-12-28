// External channels in the dashboard (docs/behavior/external-channels): which
// section stands in for the store's orders in a conversation of a platform.
// The helpdesk decides whose conversation it is, by its inbox
// (Inclamo::ExternalChannels), and says so in the panel's `state`; the
// conversation's `inclamo_channel` attribute can be edited by hand, so it only
// chooses what to show until that answer is there.
import TiktokShopSection from './components/TiktokShopSection.vue';

const SECTIONS = new Map([['tiktok_shop', TiktokShopSection]]);

// The section of a channel, or null for one this dashboard does not know.
export const externalSection = channel => SECTIONS.get(channel) || null;

// The channel the conversation says it came by.
export const channelOf = conversation => conversation?.custom_attributes?.inclamo_channel || null;
