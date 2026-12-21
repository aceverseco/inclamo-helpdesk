import { isTiktokShopConversation, tiktokShopApi } from '../tiktokShop';

describe('TikTok Shop calls', () => {
  const get = vi.fn(() => Promise.resolve({ data: {} }));
  const post = vi.fn(() => Promise.resolve({ data: {} }));
  const del = vi.fn(() => Promise.resolve({ data: {} }));

  beforeEach(() => {
    vi.stubGlobal('axios', { get, post, delete: del });
    get.mockClear();
    post.mockClear();
    del.mockClear();
  });
  afterEach(() => vi.unstubAllGlobals());

  it('reach the routes of the account and of the conversation', () => {
    tiktokShopApi.connections();
    tiktokShopApi.connect();
    tiktokShopApi.disconnect(7);
    tiktokShopApi.panel(12);
    tiktokShopApi.order(12, '576000000000000001');
    tiktokShopApi.products(12, 'lamp');
    tiktokShopApi.sendCard(12, { type: 'order', order_id: '576000000000000001' });

    expect(get.mock.calls.map(call => call[0].replace(/^.*\/inclamo\//, ''))).toEqual([
      'tiktok_shop/connections',
      'tiktok_shop/conversations/12/panel',
      'tiktok_shop/conversations/12/orders/576000000000000001',
      'tiktok_shop/conversations/12/products',
    ]);
    expect(get.mock.calls[3][1]).toEqual({ params: { query: 'lamp' } });
    expect(post.mock.calls.map(call => call[0].replace(/^.*\/inclamo\//, ''))).toEqual([
      'tiktok_shop/connections/connect',
      'tiktok_shop/conversations/12/cards',
    ]);
    expect(post.mock.calls[1][1]).toEqual({ type: 'order', order_id: '576000000000000001' });
    expect(del.mock.calls[0][0]).toMatch(/\/inclamo\/tiktok_shop\/connections\/7$/);
  });

  it('tell a TikTok Shop conversation by its channel attribute', () => {
    expect(isTiktokShopConversation({ custom_attributes: { inclamo_channel: 'tiktok_shop' } })).toBe(true);
    expect(isTiktokShopConversation({ custom_attributes: {} })).toBe(false);
    expect(isTiktokShopConversation(null)).toBe(false);
  });
});
