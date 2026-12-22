import { mount, enableAutoUnmount } from '@vue/test-utils';
import TiktokShopSection from '../components/TiktokShopSection.vue';
import OrdersSection from '../components/OrdersSection.vue';
import InclamoAPI from '../api';
import { tiktokShopApi } from '../tiktokShop';
import { clearCommerce } from '../widgets/commerce';
import { stubs, flush } from './helpers';
enableAutoUnmount(afterEach);

vi.mock('../tiktokShop', () => ({
  tiktokShopApi: { panel: vi.fn(), order: vi.fn(), products: vi.fn(), sendCard: vi.fn() },
  isTiktokShopConversation: conversation => conversation?.custom_attributes?.inclamo_channel === 'tiktok_shop',
}));

vi.mock('../api', () => ({
  default: { getPanel: vi.fn(), lookup: vi.fn(), chooseCustomer: vi.fn(), markOrder: vi.fn(), clearOrder: vi.fn() },
}));

// The dashboard's store, reduced to the conversations it holds.
const storeWith = conversations => ({ getters: { getConversationById: id => conversations.find(one => one.id === id) || null } });
const dashboard = { store: storeWith([]) };
vi.mock('dashboard/composables/store', () => ({ useStore: () => dashboard.store }));

const ORDER_ID = '576000000000000101';
const CARD_ORDER_ID = '576000000000000102';

const tiktokOrder = (overrides = {}) => ({
  id: ORDER_ID,
  status: 'IN_TRANSIT',
  created_at: '2026-12-01T10:00:00Z',
  updated_at: '2026-12-02T10:00:00Z',
  total: { amount: '24.90', currency: 'GBP' },
  items: [{ product_id: '1729000000000000001', sku_id: '1729000000000000011', title: 'Example Lamp (Blue)', quantity: 2 }],
  packages: [{ id: '1152000000000000001', status: 'FULFILLING', carrier: 'Example Post', tracking_number: 'EX000000001GB' }],
  after_sales: [],
  ...overrides,
});

const ready = (overrides = {}) => ({
  state: 'ready',
  connection: { status: 'connected', shop_name: 'Example Shop', shop_region: 'GB' },
  orders: [
    tiktokOrder(),
    tiktokOrder({
      id: '576000000000000103',
      status: 'AWAITING_SHIPMENT',
      packages: [],
      after_sales: [
        { id: '4035000000000000001', type: 'BUYER_CANCEL', status: 'CANCELLATION_REQUEST_PENDING' },
        { id: '4035100000000000001', type: 'REFUND', status: 'A_STATUS_NEW_TO_THE_HELPDESK' },
      ],
    }),
  ],
  card_order: null,
  ...overrides,
});

const show = async data => {
  tiktokShopApi.panel.mockResolvedValue({ data });
  const wrapper = mount(TiktokShopSection, { props: { conversationId: 12 }, global: { stubs } });
  await flush();
  return wrapper;
};
const find = (wrapper, id) => wrapper.find(`[data-testid="${id}"]`);
const orderCard = (wrapper, id) => wrapper.find(`[data-testid="inclamo-tiktok-shop-order"][data-order-id="${id}"]`);

describe('TiktokShopSection', () => {
  beforeEach(() => vi.clearAllMocks());

  it("lists the buyer's TikTok Shop orders read only: status, total, items, packages and after-sales", async () => {
    const wrapper = await show(ready());

    expect(tiktokShopApi.panel).toHaveBeenCalledWith(12);
    expect(find(wrapper, 'inclamo-tiktok-shop-section').attributes('data-state')).toBe('ready');
    expect(find(wrapper, 'inclamo-tiktok-shop-read-only').exists()).toBe(true);
    const first = orderCard(wrapper, ORDER_ID);
    expect(first.text()).toContain(`Order ${ORDER_ID}`);
    expect(first.find('[data-testid="inclamo-tiktok-shop-order-status"]').text()).toBe('In transit');
    expect(first.text()).toContain('24.90');
    expect(first.text()).toContain('2 × Example Lamp (Blue)');
    const pack = first.find('[data-testid="inclamo-tiktok-shop-package"]').text();
    expect(pack).toContain('With the carrier');
    expect(pack).toContain('Example Post');
    expect(pack).toContain('Tracking number EX000000001GB');
    const second = orderCard(wrapper, '576000000000000103');
    expect(second.find('[data-testid="inclamo-tiktok-shop-order-status"]').text()).toBe('Awaiting shipment');
    // Each request in TikTok's words, TikTok's own word where the helpdesk has none.
    expect(second.findAll('[data-testid="inclamo-tiktok-shop-after-sale"]').map(line => line.text())).toEqual([
      'Cancellation requested by the buyer · awaiting review',
      'Refund without return · A_STATUS_NEW_TO_THE_HELPDESK',
    ]);
    expect(first.find('[data-testid="inclamo-tiktok-shop-after-sale"]').exists()).toBe(false);
    expect(wrapper.find('[data-testid="inclamo-tiktok-shop-after-sales-unavailable"]').exists()).toBe(false);
    // Read only: no order of the store, no action on an order.
    expect(wrapper.text()).not.toMatch(/Shopify/);
    expect(wrapper.findAll('button').map(button => button.text()).join(' ')).not.toMatch(/Cancel|Refund|Return/i);
    expect(wrapper.findAll('button').map(button => button.attributes('data-testid'))).toEqual([
      'inclamo-tiktok-shop-product-open',
      'inclamo-tiktok-shop-refresh',
      'inclamo-tiktok-shop-tracking-toggle',
      'inclamo-tiktok-shop-send-order-card',
      'inclamo-tiktok-shop-tracking-toggle',
      'inclamo-tiktok-shop-send-order-card',
    ]);
  });

  it('says when TikTok did not answer for the cancellation, return and refund requests of an order', async () => {
    const wrapper = await show(ready({ orders: [tiktokOrder({ after_sales: null })] }));

    const order = orderCard(wrapper, ORDER_ID);
    expect(order.find('[data-testid="inclamo-tiktok-shop-order-status"]').text()).toBe('In transit');
    expect(order.find('[data-testid="inclamo-tiktok-shop-after-sale"]').exists()).toBe(false);
    expect(order.find('[data-testid="inclamo-tiktok-shop-after-sales-unavailable"]').text()).toBe(
      "TikTok did not answer, so this order's cancellation, return and refund requests are not shown."
    );
  });

  it("shows the order of the buyer's order card with its tracking", async () => {
    const cardOrder = tiktokOrder({ id: CARD_ORDER_ID, tracking: [{ time: '2026-12-02T09:00:00Z', description: 'Out for delivery' }] });
    const wrapper = await show(ready({ card_order: cardOrder }));

    const section = find(wrapper, 'inclamo-tiktok-shop-card-order');
    expect(section.exists()).toBe(true);
    expect(section.text()).toContain(`Order ${CARD_ORDER_ID}`);
    expect(section.findAll('[data-testid="inclamo-tiktok-shop-tracking-event"]').map(event => event.text())).toEqual([expect.stringContaining('Out for delivery')]);
    expect(section.find('[data-testid="inclamo-tiktok-shop-tracking-toggle"]').exists()).toBe(false);
  });

  it("opens and closes an order's tracking", async () => {
    const wrapper = await show(ready());
    tiktokShopApi.order.mockResolvedValue({ data: { order: tiktokOrder({ tracking: [{ time: '2026-12-01T12:00:00Z', description: 'Picked up by the carrier' }] }) } });

    await orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-tracking-toggle"]').trigger('click');
    await flush();

    expect(tiktokShopApi.order).toHaveBeenCalledWith(12, ORDER_ID);
    expect(orderCard(wrapper, ORDER_ID).text()).toContain('Picked up by the carrier');
    expect(orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-tracking-toggle"]').text()).toBe('Hide tracking');

    await orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-tracking-toggle"]').trigger('click');
    expect(orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-tracking"]').exists()).toBe(false);
    expect(tiktokShopApi.order).toHaveBeenCalledTimes(1);
  });

  it("says when an order's tracking could not be read", async () => {
    const wrapper = await show(ready());
    tiktokShopApi.order.mockRejectedValue({ response: { status: 404, data: { error: 'order_not_found' } } });

    await orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-tracking-toggle"]').trigger('click');
    await flush();

    expect(orderCard(wrapper, ORDER_ID).text()).toContain('The tracking could not be read.');
  });

  it('sends an order card and tells when TikTok refuses one', async () => {
    const wrapper = await show(ready());
    tiktokShopApi.sendCard.mockResolvedValueOnce({ data: { id: 501 } });

    await orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-send-order-card"]').trigger('click');
    await flush();

    expect(tiktokShopApi.sendCard).toHaveBeenCalledWith(12, { type: 'order', order_id: ORDER_ID });
    expect(find(wrapper, 'inclamo-tiktok-shop-notice').text()).toBe('The order card was sent to the buyer.');

    tiktokShopApi.sendCard.mockRejectedValueOnce({ response: { status: 404, data: { error: 'order_not_found' } } });
    await orderCard(wrapper, ORDER_ID).find('[data-testid="inclamo-tiktok-shop-send-order-card"]').trigger('click');
    await flush();

    expect(find(wrapper, 'inclamo-tiktok-shop-notice').exists()).toBe(false);
    expect(find(wrapper, 'inclamo-tiktok-shop-problem').text()).toBe("This is not one of the buyer's orders.");
  });

  it('sends a TikTok product card from the search, never a link', async () => {
    const wrapper = await show(ready());
    tiktokShopApi.products.mockResolvedValue({
      data: {
        products: [
          { product_id: '1729000000000000001', sku_id: '1729000000000000011', title: 'Example Lamp (Blue)', price: { amount: '24.90', currency: 'GBP' }, stock: 7, status: 'ACTIVATE' },
        ],
      },
    });

    await find(wrapper, 'inclamo-tiktok-shop-product-open').trigger('click');
    await flush();
    expect(tiktokShopApi.products).toHaveBeenCalledWith(12, '');

    await find(wrapper, 'inclamo-tiktok-shop-product-query').setValue('lamp');
    await find(wrapper, 'inclamo-tiktok-shop-product-query').trigger('keydown', { key: 'Enter' });
    await flush();
    expect(tiktokShopApi.products).toHaveBeenLastCalledWith(12, 'lamp');
    const product = find(wrapper, 'inclamo-tiktok-shop-product');
    expect(product.text()).toContain('Example Lamp (Blue)');
    expect(product.text()).toContain('In stock: 7');
    expect(product.text()).not.toContain('http');

    tiktokShopApi.sendCard.mockResolvedValueOnce({ data: { id: 502 } });
    await find(wrapper, 'inclamo-tiktok-shop-product-send').trigger('click');
    await flush();

    expect(tiktokShopApi.sendCard).toHaveBeenCalledWith(12, { type: 'product', product_id: '1729000000000000001' });
    expect(find(wrapper, 'inclamo-tiktok-shop-product-dialog').exists()).toBe(false);
    expect(find(wrapper, 'inclamo-tiktok-shop-notice').text()).toBe('The product card was sent to the buyer.');
  });

  it('keeps the product search open with the reason when the product is no longer live', async () => {
    const wrapper = await show(ready());
    tiktokShopApi.products.mockResolvedValue({ data: { products: [{ product_id: '1729000000000000001', sku_id: '1729000000000000011', title: 'Example Lamp', price: null, stock: 0 }] } });
    tiktokShopApi.sendCard.mockRejectedValueOnce({ response: { status: 422, data: { error: 'product_not_live' } } });

    await find(wrapper, 'inclamo-tiktok-shop-product-open').trigger('click');
    await flush();
    await find(wrapper, 'inclamo-tiktok-shop-product-send').trigger('click');
    await flush();

    expect(find(wrapper, 'inclamo-tiktok-shop-product-problem').text()).toBe('This product is not live in the shop on TikTok, so it cannot be sent.');
    expect(find(wrapper, 'inclamo-tiktok-shop-notice').exists()).toBe(false);
  });

  it('says so when the shop is no longer connected', async () => {
    const wrapper = await show({ state: 'not_connected', connection: { status: 'revoked' }, orders: [], card_order: null });

    expect(find(wrapper, 'inclamo-tiktok-shop-not-connected').exists()).toBe(true);
    expect(find(wrapper, 'inclamo-tiktok-shop-orders').exists()).toBe(false);
  });

  it('says when TikTok did not answer and reads again on retry', async () => {
    const wrapper = await show({ state: 'unavailable', reason: 'unavailable', connection: { status: 'connected' }, orders: [], card_order: null });
    expect(find(wrapper, 'inclamo-tiktok-shop-unavailable').exists()).toBe(true);

    tiktokShopApi.panel.mockResolvedValueOnce({ data: ready() });
    await find(wrapper, 'inclamo-tiktok-shop-retry').trigger('click');
    await flush();

    expect(tiktokShopApi.panel).toHaveBeenCalledTimes(2);
    expect(orderCard(wrapper, ORDER_ID).exists()).toBe(true);
  });

  it('says when TikTok named no buyer', async () => {
    const wrapper = await show({ state: 'no_buyer', connection: { status: 'connected' }, orders: [], card_order: null });

    expect(find(wrapper, 'inclamo-tiktok-shop-no-buyer').exists()).toBe(true);
  });
});

describe('OrdersSection in a TikTok Shop conversation', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    clearCommerce();
    dashboard.store = storeWith([]);
    tiktokShopApi.panel.mockResolvedValue({ data: ready() });
  });

  it("shows the TikTok Shop section when the store's panel names the conversation a TikTok Shop one", async () => {
    InclamoAPI.getPanel.mockResolvedValue({ data: { state: 'tiktok_shop', viewer: { administrator: false, can_act_on_orders: false }, connection: { connected: true } } });
    const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs } });
    await flush();

    expect(wrapper.find('[data-testid="inclamo-tiktok-shop-section"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="inclamo-orders-section"]').exists()).toBe(false);
  });

  it('shows the TikTok Shop section at once for a conversation the dashboard knows is a TikTok Shop one', async () => {
    InclamoAPI.getPanel.mockReturnValue(new Promise(() => {}));
    dashboard.store = storeWith([{ id: 12, custom_attributes: { inclamo_channel: 'tiktok_shop' } }]);
    const wrapper = mount(OrdersSection, { props: { conversationId: 12 }, global: { stubs } });
    await flush();

    expect(wrapper.find('[data-testid="inclamo-tiktok-shop-section"]').exists()).toBe(true);
    expect(tiktokShopApi.panel).toHaveBeenCalledWith(12);
  });
});
