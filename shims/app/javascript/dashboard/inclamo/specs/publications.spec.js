import { publicationsApi } from '../publications/publications';
import { choiceOf, linkProblem, nameOf, productName, publicationKey, readableLink } from '../publications/publication';
import { explainCatalogue } from '../catalogue';
import accountPages from '../accountPages';
import conversationRoutes from 'dashboard/routes/dashboard/conversation/conversation.routes';
import { choice, product } from './publicationHelpers';

// Chatwoot's own routes and the page itself are not what is tested here.
vi.mock('dashboard/routes/dashboard/conversation/conversation.routes.chatwoot', () => ({ default: { routes: [{ name: 'home', path: '/app/accounts/:accountId/dashboard' }] } }));
vi.mock('../publications/PublicationsPage.vue', () => ({ default: { __name: 'PublicationsPage' } }));

describe('the calls about publications', () => {
  const axios = { get: vi.fn(), post: vi.fn(), put: vi.fn(), delete: vi.fn() };
  const asked = method => axios[method].mock.calls.map(([url, ...rest]) => [url.replace(/^.*\/inclamo\/meta\//, ''), ...rest]);
  beforeEach(() => {
    vi.clearAllMocks();
    vi.stubGlobal('axios', axios);
  });
  afterEach(() => vi.unstubAllGlobals());

  it('ask for a list with the filters that are set, and name Meta only for a refresh', () => {
    publicationsApi.list({ source: '', binding: 'all', query: '' });
    publicationsApi.list({ source: 'facebook:10', binding: 'link', query: 'lamp', fresh: true });

    const [first, second] = axios.get.mock.calls.map(call => JSON.parse(JSON.stringify(call[1].params)));
    expect(first).toEqual({ binding: 'all' });
    expect(second).toEqual({ source: 'facebook:10', binding: 'link', query: 'lamp', fresh: 1 });
    expect(asked('get').map(call => call[0])).toEqual(['publications', 'publications']);
  });

  it('send the place in the list in the body: with several Pages it is longer than an address may be', () => {
    publicationsApi.list({ source: '', binding: 'link', query: 'lamp', cursor: 'c1' });

    expect(JSON.parse(JSON.stringify(asked('post')))).toEqual([['publications/more', { binding: 'link', query: 'lamp', cursor: 'c1' }]]);
    expect(axios.get).not.toHaveBeenCalled();
  });

  it('name a publication only by the ref the helpdesk gave, and say which revision was seen', () => {
    publicationsApi.binding('ref-1');
    publicationsApi.choose('ref-1', 4, { product_id: 'gid://shopify/Product/1' });
    publicationsApi.choose('ref-1', 5, { url: 'https://shop.example.com/a' });
    publicationsApi.clear('ref-1', 6);
    publicationsApi.products('facebook:10', { query: 'lamp', after: 'p1' });
    publicationsApi.changes('2026-12-23T09:00:00Z');

    expect(asked('get')).toEqual([
      ['binding', { params: { publication: 'ref-1' } }],
      ['products', { params: { source: 'facebook:10', query: 'lamp', after: 'p1' } }],
      ['bindings', { params: { since: '2026-12-23T09:00:00Z' } }],
    ]);
    expect(asked('put')).toEqual([
      ['binding', { publication: 'ref-1', revision: 4, product_id: 'gid://shopify/Product/1' }],
      ['binding', { publication: 'ref-1', revision: 5, url: 'https://shop.example.com/a' }],
    ]);
    expect(asked('delete')).toEqual([['binding', { params: { publication: 'ref-1', revision: 6 } }]]);
  });
});

describe('what is said of a publication', () => {
  it('tells publications of two sources apart by the source, not by the id alone', () => {
    expect(publicationKey({ source: 'facebook:10', id: '7' })).not.toBe(publicationKey({ source: 'instagram:10', id: '7' }));
  });

  it('knows a choice by what it holds', () => {
    expect(choiceOf(choice())).toBe('unbound');
    expect(choiceOf(choice({ revision: 3 }))).toBe('unbound');
    expect(choiceOf(choice({ url: 'https://shop.example.com' }))).toBe('link');
    expect(choiceOf(choice({ product: product({ title: null, state: 'missing' }) }))).toBe('product');
  });

  it('calls a publication by the beginning of its caption, in whole letters', () => {
    expect(nameOf({ caption: ' New\n\nlamps ' })).toBe('New lamps');
    expect(nameOf({ caption: null })).toBe('No caption');
    expect(nameOf({ caption: '🪔'.repeat(100) })).toBe(`${'🪔'.repeat(80)}…`);
  });

  it('has a name for a product the store said nothing of', () => {
    expect(productName(product())).toBe('Brass lamp');
    expect(productName(product({ title: null }))).toBe('Product');
  });

  it('shows a link without its scheme and percent codes, and a broken one as it is', () => {
    expect(readableLink('https://shop.example.com/')).toBe('shop.example.com');
    expect(readableLink('https://shop.example.com/%D0%BB%D0%B0%D0%BC%D0%BF%D0%B0')).toBe('shop.example.com/лампа');
    expect(readableLink('http://shop.example.com/%E0%A4%A')).toBe('shop.example.com/%E0%A4%A');
  });

  it.each(['https://shop.example.com', 'HTTP://shop.example.com/a?b=c#d', 'https://магазин.укр/лампа'])('lets %s be saved', link => {
    expect(linkProblem(link)).toBe('');
  });

  it.each([
    ['', 'invalid_url'],
    ['shop.example.com/lamp', 'invalid_url'],
    ['ftp://files.example.com', 'invalid_url'],
    ['javascript:alert(1)', 'invalid_url'],
    ['https://', 'invalid_url'],
    ['https:///lamp', 'invalid_url'],
    ['https://shop.example.com/a lamp', 'invalid_url'],
    ['https://user:secret@shop.example.com', 'link_with_password'],
    [`https://shop.example.com/${'a'.repeat(2100)}`, 'link_too_long'],
  ])('does not let %.40s be saved', (link, problem) => {
    expect(linkProblem(link)).toBe(problem);
  });
});

describe('why the catalogue cannot be searched', () => {
  it('is said for each reason the helpdesk gives, and for none', () => {
    expect(explainCatalogue({ error: 'missing_scope', missing_scopes: ['read_products'] })).toContain('read_products');
    expect(explainCatalogue({ error: 'not_connected' })).toContain('No Shopify store is connected');
    expect(explainCatalogue({ error: 'connection_broken' })).toContain('no longer accepts it');
    expect(explainCatalogue({ error: 'source_not_found' })).toContain('no longer available to you');
    expect(explainCatalogue(undefined)).toContain('did not answer');
  });
});

describe('the page of publications', () => {
  const page = accountPages.find(one => one.path === 'posts');

  it('has an address in the account for administrators and agents, after Chatwoot\'s own', async () => {
    const [home, posts] = conversationRoutes.routes;

    expect(home.name).toBe('home');
    expect(posts).toMatchObject({ name: 'inclamo_publications', path: '/app/accounts/:accountId/posts', meta: { permissions: ['administrator', 'agent'] } });
    expect((await posts.component()).default.__name).toBe('PublicationsPage');
  });

  it('is offered to whoever has a Facebook Page inbox', () => {
    expect(page.visible([{ channel_type: 'Channel::WebWidget' }, { channel_type: 'Channel::FacebookPage' }])).toBe(true);
    // An Instagram account connected without a Page is not read.
    expect(page.visible([{ channel_type: 'Channel::Instagram' }])).toBe(false);
    expect(page.visible([])).toBe(false);
  });
});
