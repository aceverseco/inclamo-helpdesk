// Publications, choices and answers in the shapes the helpdesk gives them.
export const FACEBOOK = 'facebook:10';
export const INSTAGRAM = 'instagram:20';

export const choice = (overrides = {}) => ({ revision: 0, product: null, url: null, updated_at: null, updated_by: null, ...overrides });

export const product = (overrides = {}) => ({
  id: 'gid://shopify/Product/1',
  title: 'Brass lamp',
  image_url: 'https://cdn.example.com/lamp.jpg',
  online_store_url: 'https://shop.example.com/products/lamp',
  state: 'active',
  ...overrides,
});

export const publication = (id, overrides = {}) => ({
  ref: `ref-${id}`,
  id,
  source: FACEBOOK,
  network: 'facebook',
  type: 'post',
  caption: `Caption of ${id}`,
  account_name: 'Example Lamps',
  permalink: `https://www.facebook.com/${id}`,
  preview_url: `https://pictures.example.com/${id}.jpg`,
  published_at: '2026-12-01T10:00:00Z',
  bindable: true,
  binding: choice(),
  ...overrides,
});

export const sources = ({ facebook = {}, instagram = {} } = {}) => [
  { id: FACEBOOK, network: 'facebook', inbox_id: 3, name: 'Example Lamps', status: 'ok', missing: [], ...facebook },
  { id: INSTAGRAM, network: 'instagram', inbox_id: 3, name: 'Example Lamps', status: 'ok', missing: [], ...instagram },
];

export const CHECKED_AT = '2026-12-23T09:00:00.000000Z';
export const lastPage = { has_more: false, cursor: null, searched_to: null };
export const openCatalogue = { available: true, error: null, missing_scopes: [] };
export const answer = (publications, overrides = {}) => ({
  data: { publications, page: lastPage, sources: sources(), catalogue: openCatalogue, checked_at: CHECKED_AT, ...overrides },
});

export const refusal = (status, data = {}) => Object.assign(new Error(`status ${status}`), { response: { status, data } });

// An answer that comes when the test says so.
export const later = () => {
  let resolve;
  let reject;
  const promise = new Promise((yes, no) => {
    resolve = yes;
    reject = no;
  });
  return { promise, resolve, reject };
};

// The helpdesk behind the screen. Every request goes through `axios`, so what
// a screen writes, or sends, cannot pass unseen.
export const startHelpdesk = () => {
  // The next part of the list is asked for by a POST that changes nothing.
  const isMore = url => url.endsWith('/publications/more');
  const reads = { publications: vi.fn(), products: vi.fn(), binding: vi.fn(), bindings: vi.fn() };
  const axios = {
    get: vi.fn((url, { params }) => reads[url.split('/').at(-1)](params)),
    put: vi.fn(),
    delete: vi.fn(),
    post: vi.fn((url, body) => (isMore(url) ? reads.publications(body) : undefined)),
    patch: vi.fn(),
  };
  vi.stubGlobal('axios', axios);
  const writes = () =>
    ['put', 'delete', 'post', 'patch'].flatMap(method =>
      axios[method].mock.calls.filter(([url]) => !isMore(url)).map(([url, payload]) => [method, url.replace(/^.*\/inclamo\//, ''), payload])
    );
  return { ...reads, axios, writes };
};

// jsdom has the dialog element without its methods. As in a browser, an open
// one takes the focus, and gives it back when it closes.
export const teachDialog = () => {
  let before = null;
  HTMLDialogElement.prototype.showModal = function showModal() {
    this.open = true;
    before = document.activeElement;
    before.blur();
  };
  HTMLDialogElement.prototype.close = function close() {
    if (!this.open) return;
    this.open = false;
    document.activeElement.blur();
    before.focus();
    queueMicrotask(() => this.dispatchEvent(new Event('close')));
  };
};

// Chatwoot's own dialog is shown where it stands, and what it takes from
// @vueuse/components as its slot: that package brings a Vue of its own here.
export const dialogStubs = { teleport: true, OnClickOutside: { template: '<div><slot /></div>' } };

export const byId = (wrapper, id) => wrapper.find(`[data-testid="${id}"]`);
export const allById = (wrapper, id) => wrapper.findAll(`[data-testid="${id}"]`);
