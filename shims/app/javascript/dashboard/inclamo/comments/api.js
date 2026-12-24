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

  // { platforms, connectable, accounts }
  accounts() {
    return axios.get(`${this.url}/accounts`);
  }

  switchAccount(id, enabled) {
    return axios.patch(`${this.url}/accounts/${id}`, { enabled });
  }

  // where: 'basket', 'shop' or null, for a TikTok account.
  setWhereToBuy(id, where) {
    return axios.patch(`${this.url}/accounts/${id}`, { where_to_buy: where });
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

  // --- the AI agent in the comments ---

  // The switch, the modes, the turns used and what holds it back; so does the
  // answer of each change below.
  agent() {
    return axios.get(`${this.url}/agent`);
  }

  switchAgent(enabled) {
    return axios.put(`${this.url}/agent`, { enabled });
  }

  // changes: { mode: 'auto' | 'draft' | 'team_only', automatic_replies }
  setMode(category, changes) {
    return axios.put(`${this.url}/agent/modes/${category}`, changes);
  }

  liftStop(id) {
    return axios.post(`${this.url}/agent/stops/${id}/lift`);
  }

  // { turn, proposals, suggested_product } of a conversation, by its display id.
  proposals(conversationId) {
    return axios.get(`${this.url}/conversations/${conversationId}/agent`);
  }

  // Those that wait for a person, the oldest first.
  drafts(after) {
    return axios.get(`${this.url}/drafts`, { params: { after } });
  }

  // Without a text the draft goes as the agent wrote it.
  sendDraft(id, text) {
    return axios.post(`${this.url}/drafts/${id}/send`, text === undefined ? {} : { text });
  }

  rejectDraft(id) {
    return axios.post(`${this.url}/drafts/${id}/reject`);
  }

  // --- the product of a post ---

  // question: { query, after }
  products(question) {
    return axios.get(`${this.url}/products`, { params: question });
  }

  // The choice is the publication's (publications/publications.js), so both
  // changes say which revision of it the person saw; another one meanwhile
  // answers 409 binding_conflict with the choice as it now stands.
  confirmProduct(postId, productId, revision) {
    return axios.put(`${this.url}/posts/${postId}/product`, { product_id: productId, revision });
  }

  removeProduct(postId, revision) {
    return axios.delete(`${this.url}/posts/${postId}/product`, { params: { revision } });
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
