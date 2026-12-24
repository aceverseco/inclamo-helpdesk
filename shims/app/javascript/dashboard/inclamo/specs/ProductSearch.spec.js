import { mount } from '@vue/test-utils';
import ProductSearch from '../components/ProductSearch.vue';
import InclamoAPI from '../api';
import { flush } from './helpers';
import { allById, byId, later } from './publicationHelpers';

vi.mock('../api', () => ({ default: { searchProducts: vi.fn() } }));

const variant = (sku, overrides = {}) => ({ id: `gid://shopify/ProductVariant/${sku}`, title: null, sku, price: { amount: '18.0', currency: 'EUR' }, available_for_sale: true, ...overrides });
const lamp = { id: 'gid://shopify/Product/1', title: 'Brass lamp', image_url: null, online_store_url: 'https://shop.example.com/lamp', variants: [variant('LAMP-1')] };
const mug = { id: 'gid://shopify/Product/2', title: 'Blue mug', image_url: null, online_store_url: null, variants: [variant('MUG-S', { available_for_sale: false }), variant('MUG-L')] };
const found = (products, page = { has_more: false, cursor: null }) => ({ data: { products, page } });

const typeAndWait = async (wrapper, text) => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
  await byId(wrapper, 'inclamo-product-query').setValue(text);
  await vi.advanceTimersByTimeAsync(350);
  vi.useRealTimers();
  await flush();
};

// The search inside a conversation is told in NewOrder.spec.js.
describe('ProductSearch for whole products, without a conversation', () => {
  const show = (lookup, props = {}) => mount(ProductSearch, { props: { lookup, wholeProduct: true, ...props } });

  it('asks where it is told to, and gives the product itself', async () => {
    const lookup = vi.fn().mockResolvedValue(found([lamp, mug]));
    const wrapper = show(lookup);
    await typeAndWait(wrapper, 'lamp');

    expect(lookup).toHaveBeenCalledWith({ query: 'lamp', after: undefined });
    expect(InclamoAPI.searchProducts).not.toHaveBeenCalled();
    expect(allById(wrapper, 'inclamo-product-choice').map(one => one.attributes('data-product-id'))).toEqual([lamp.id, mug.id]);
    expect(byId(wrapper, 'inclamo-product-variant').exists()).toBe(false);
    await allById(wrapper, 'inclamo-product-choice')[1].trigger('click');
    expect(wrapper.emitted('select')).toEqual([[{ product: mug }]]);
  });

  it('tells products apart by their SKUs, and names a price only where there is one', async () => {
    const wrapper = show(vi.fn().mockResolvedValue(found([lamp, mug])), { showStorefront: true });
    await typeAndWait(wrapper, 'm');
    const [first, second] = allById(wrapper, 'inclamo-product-choice');

    expect(first.text()).toContain('LAMP-1 · €18.00');
    expect(second.text()).toContain('MUG-S, MUG-L');
    expect(second.text()).not.toContain('€');
    expect(allById(wrapper, 'inclamo-product-no-link')).toHaveLength(1);
    expect(second.find('[data-testid="inclamo-product-no-link"]').exists()).toBe(true);
  });

  it('marks the product chosen already', async () => {
    const wrapper = show(vi.fn().mockResolvedValue(found([lamp, mug])), { chosenId: mug.id });
    await typeAndWait(wrapper, 'm');

    expect(allById(wrapper, 'inclamo-product-choice').map(one => one.attributes('aria-pressed'))).toEqual(['false', 'true']);
  });

  it('drops an answer to an older text', async () => {
    const slow = later();
    const lookup = vi.fn().mockReturnValueOnce(slow.promise).mockResolvedValueOnce(found([mug]));
    const wrapper = show(lookup);
    await typeAndWait(wrapper, 'lamp');
    await typeAndWait(wrapper, 'mug');
    slow.resolve(found([lamp]));
    await flush();

    expect(allById(wrapper, 'inclamo-product-choice').map(one => one.attributes('data-product-id'))).toEqual([mug.id]);
  });

  it('offers no further page of a text that was cleared', async () => {
    const wrapper = show(vi.fn().mockResolvedValue(found([lamp], { has_more: true, cursor: 'c1' })));
    await typeAndWait(wrapper, 'lamp');
    expect(byId(wrapper, 'inclamo-product-more').exists()).toBe(true);

    await typeAndWait(wrapper, '');
    expect(byId(wrapper, 'inclamo-product-more').exists()).toBe(false);
    expect(byId(wrapper, 'inclamo-product-choice').exists()).toBe(false);
  });

  it.each([
    ['not_connected', 'No Shopify store is connected'],
    ['connection_broken', 'no longer accepts it'],
    [undefined, 'did not answer'],
  ])('says why the catalogue cannot be searched (%s)', async (error, words) => {
    const wrapper = show(vi.fn().mockRejectedValue({ response: { data: { error } } }));
    await typeAndWait(wrapper, 'lamp');

    expect(byId(wrapper, 'inclamo-product-problem').text()).toContain(words);
  });
});
