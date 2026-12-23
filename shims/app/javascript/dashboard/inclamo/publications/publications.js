// Published posts and Reels of the member's Facebook Pages and Instagram
// accounts, and the one product or link chosen for each
// (docs/posts-and-reels.md). The helpdesk names a publication by the `ref` it
// signed when it listed it; the browser never sends a publication's own id.
// Nothing here sends a message or changes anything at Meta.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';

class PublicationsAPI extends ApiClient {
  constructor() {
    super('inclamo/meta', { accountScoped: true });
  }

  // filters: { source, binding, query }; `cursor` asks for the next page,
  // `fresh` asks Meta again instead of taking its answer of the last minute.
  list({ source, binding, query, cursor, fresh } = {}) {
    const question = { source: source || undefined, binding, query: query || undefined, fresh: fresh ? 1 : undefined };
    // With several Pages a cursor is longer than an address may be.
    if (cursor) return axios.post(`${this.url}/publications/more`, { ...question, cursor });
    return axios.get(`${this.url}/publications`, { params: question });
  }

  // The store's catalogue, searched for whoever may see the source.
  products(source, { query, after } = {}) {
    return axios.get(`${this.url}/products`, { params: { source, query, after } });
  }

  // The choice as the helpdesk holds it now.
  binding(ref) {
    return axios.get(`${this.url}/binding`, { params: { publication: ref } });
  }

  // choice: { product_id } or { url }; `revision` is the last one the person saw.
  choose(ref, revision, choice) {
    return axios.put(`${this.url}/binding`, { publication: ref, revision, ...choice });
  }

  clear(ref, revision) {
    return axios.delete(`${this.url}/binding`, { params: { publication: ref, revision } });
  }

  // What anyone has changed since that moment.
  changes(since) {
    return axios.get(`${this.url}/bindings`, { params: { since } });
  }
}

export const publicationsApi = new PublicationsAPI();
