// Comments of the account's Facebook Pages and Instagram accounts: what Meta
// lets the helpdesk do with them now, and the setup an administrator has
// finished for each. Nothing is taken in before that setup.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';

class CommentsAPI extends ApiClient {
  constructor() {
    super('inclamo/meta/comments', { accountScoped: true });
  }

  // `fresh` asks Meta again instead of taking its answer of the last minute.
  list({ fresh } = {}) {
    return axios.get(this.url, { params: { fresh: fresh ? 1 : undefined } });
  }

  // modes: { product_question, link_request }, each 'draft' or 'automatic'.
  setUp(source, modes) {
    return axios.post(this.url, { source, modes });
  }

  // The token of a person's Facebook login, for the source's Page.
  renewAccess(source, token) {
    return axios.post(`${this.url}/access`, { source, user_token: token });
  }

  // Asks Meta once more to send the comments of a source that is set up.
  subscribe(source) {
    return axios.post(`${this.url}/subscription`, { source });
  }

  // Whether comments are offered to this account. The menu asks while the
  // address may still be another account's, so the account is named.
  offered(accountId) {
    return axios.get(`${this.apiVersion}/accounts/${accountId}/inclamo/status`);
  }
}

export const commentsApi = new CommentsAPI();
