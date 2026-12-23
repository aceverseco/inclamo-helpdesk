// The comments under the account's Facebook, Instagram and TikTok posts
// (docs/social-comments.md): the calls of the Comments section. A refused
// action answers { error, message, reason }: `message` is said to the member as
// it is, `reason` is the platform's own words.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';

class CommentsAPI extends ApiClient {
  constructor() {
    super('inclamo/comments', { accountScoped: true });
  }

  // --- Pages, Instagram and TikTok accounts ---

  // { platforms, permissions, connectable, accounts }
  accounts() {
    return axios.get(`${this.url}/accounts`);
  }

  switchAccount(id, enabled) {
    return axios.patch(`${this.url}/accounts/${id}`, { enabled });
  }

  recheckAccount(id) {
    return axios.post(`${this.url}/accounts/${id}/recheck`);
  }

  // { authorize_url }: TikTok's page where the owner of an account allows the app.
  connectTiktok() {
    return axios.post(`${this.url}/tiktok/connect`);
  }

  disconnectTiktok(id) {
    return axios.delete(`${this.url}/tiktok/accounts/${id}`);
  }

  // --- posts and their conversations ---

  // params: { comment_account_id, platform, after }
  posts(params = {}) {
    return axios.get(`${this.url}/posts`, { params });
  }

  post(id) {
    return axios.get(`${this.url}/posts/${id}`);
  }

  // params: { filter: 'all' | 'hidden', after }
  conversations(postId, params = {}) {
    return axios.get(`${this.url}/posts/${postId}/conversations`, { params });
  }

  // { waiting }: the open conversations of comments, for the menu.
  waiting() {
    return axios.get(`${this.url}/waiting`);
  }

  // The card beside a conversation, by its display id.
  card(conversationId) {
    return axios.get(`${this.url}/conversations/${conversationId}/card`);
  }

  // --- the product of a post ---

  products(query, after) {
    return axios.get(`${this.url}/products`, { params: { query, after } });
  }

  confirmProduct(postId, productId) {
    return axios.put(`${this.url}/posts/${postId}/product`, { product_id: productId });
  }

  removeProduct(postId) {
    return axios.delete(`${this.url}/posts/${postId}/product`);
  }

  // --- one comment, by the helpdesk's id ---

  hide(id) {
    return axios.post(`${this.url}/items/${id}/hide`);
  }

  showAgain(id) {
    return axios.delete(`${this.url}/items/${id}/hide`);
  }

  like(id) {
    return axios.post(`${this.url}/items/${id}/like`);
  }

  unlike(id) {
    return axios.delete(`${this.url}/items/${id}/like`);
  }

  remove(id) {
    return axios.delete(`${this.url}/items/${id}`);
  }

  // What a private message with this product starts from; nothing is sent.
  privateDraft(id, productId) {
    return axios.get(`${this.url}/items/${id}/private_message/draft`, { params: { product_id: productId } });
  }

  // message: { private_text, product_id }
  sendPrivately(id, message) {
    return axios.post(`${this.url}/items/${id}/private_message`, message);
  }
}

export const commentsApi = new CommentsAPI();
