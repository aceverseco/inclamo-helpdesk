// TikTok Shop (docs/tiktok-shop-channel.md): the account's connections and a
// TikTok Shop conversation's section. The helpdesk decides whether a
// conversation is a TikTok Shop conversation by its inbox; the dashboard
// reads the conversation's `inclamo_channel` attribute only to choose what to
// show, and the calls below refuse any other conversation (409
// `not_tiktok_shop`).
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';

export const TIKTOK_SHOP_CHANNEL = 'tiktok_shop';

class TiktokShopAPI extends ApiClient {
  constructor() {
    super('inclamo/tiktok_shop', { accountScoped: true });
  }

  // --- connections (Settings) ---

  connections() {
    return axios.get(`${this.url}/connections`);
  }

  // Answers { authorize_url }: TikTok's page where the seller authorizes the app.
  connect() {
    return axios.post(`${this.url}/connections/connect`);
  }

  disconnect(id) {
    return axios.delete(`${this.url}/connections/${id}`);
  }

  // --- a conversation's section ---

  conversation(id) {
    return `${this.url}/conversations/${id}`;
  }

  panel(conversationId) {
    return axios.get(`${this.conversation(conversationId)}/panel`);
  }

  order(conversationId, orderId) {
    return axios.get(`${this.conversation(conversationId)}/orders/${encodeURIComponent(orderId)}`);
  }

  products(conversationId, query) {
    return axios.get(`${this.conversation(conversationId)}/products`, { params: { query } });
  }

  // card: { type: 'product', product_id } or { type: 'order', order_id }
  sendCard(conversationId, card) {
    return axios.post(`${this.conversation(conversationId)}/cards`, card);
  }
}

export const tiktokShopApi = new TiktokShopAPI();

export const isTiktokShopConversation = conversation =>
  conversation?.custom_attributes?.inclamo_channel === TIKTOK_SHOP_CHANNEL;
