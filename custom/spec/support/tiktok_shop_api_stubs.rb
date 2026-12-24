# frozen_string_literal: true

# TikTok Shop's open API as the specs of the orders, products and cards of a
# TikTok Shop conversation see it: the installation's app, TikTok's answers
# in its own shape, and orders and products in TikTok's field names. Every
# id, name and number is made up.
module TiktokShopApiStubs
  TIKTOK_API = 'https://open-api.tiktokglobalshop.com'
  TIKTOK_APP_ENV = {
    TIKTOK_SHOP_APP_KEY: 'app-key-for-specs', TIKTOK_SHOP_APP_SECRET: 'app-secret-for-specs',
    TIKTOK_SHOP_SERVICE_ID: '7000000000000000999', TIKTOK_SHOP_AUTH_REGION: nil
  }.freeze
  BUYER_ID = '7000000000000000001'
  OTHER_BUYER_ID = '7000000000000000002'

  # Answers `data` (or TikTok's error `code`) at the path; each request it
  # answered is pushed to `seen`.
  def stub_tiktok(method, path, data = {}, code: 0, status: 200, seen: nil)
    stub_request(method, %r{\A#{Regexp.escape(TIKTOK_API + path)}\?}).to_return do |request|
      seen&.push(request)
      body = { code: code, message: code.zero? ? 'Success' : 'Refused for specs', request_id: 'req-for-specs' }
      body[:data] = data if code.zero?
      { status: status, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def tiktok_query(request)
    URI.decode_www_form(request.uri.query.to_s).to_h
  end

  def tiktok_order(id: '576000000000000001', user_id: BUYER_ID, status: 'IN_TRANSIT', **overrides)
    {
      'id' => id, 'user_id' => user_id, 'status' => status, 'create_time' => 1_764_579_600, 'update_time' => 1_764_669_600,
      'payment' => { 'currency' => 'GBP', 'total_amount' => '24.90', 'sub_total' => '24.90' },
      'shipping_provider' => 'Example Post', 'tracking_number' => 'TT000000001GB',
      'packages' => [{ 'id' => '1152000000000000001' }],
      'line_items' => [
        { 'id' => '577000000000000001', 'product_id' => '1729000000000000001', 'sku_id' => '1729100000000000001', 'product_name' => 'Desk lamp',
          'sku_name' => 'Black', 'package_id' => '1152000000000000001', 'package_status' => 'FULFILLING',
          'shipping_provider_name' => 'Example Post', 'tracking_number' => 'TT000000001GB' },
        { 'id' => '577000000000000002', 'product_id' => '1729000000000000001', 'sku_id' => '1729100000000000001', 'product_name' => 'Desk lamp',
          'sku_name' => 'Black', 'package_id' => '1152000000000000001', 'package_status' => 'FULFILLING',
          'shipping_provider_name' => 'Example Post', 'tracking_number' => 'TT000000001GB' }
      ],
      'is_buyer_request_cancel' => false
    }.merge(overrides.stringify_keys)
  end

  # Search Cancellations and Search Returns, answering these requests (in
  # TikTok's shape, see tiktok_cancellation and tiktok_return) to any order ids.
  def stub_tiktok_after_sales(cancellations: [], returns: [], seen: nil)
    stub_tiktok(:post, '/return_refund/202602/cancellations/search', { 'cancellations' => cancellations, 'total_count' => cancellations.size }, seen: seen)
    stub_tiktok(:post, '/return_refund/202610/returns/search', returns.empty? ? { 'total_count' => 0 } : { 'return_orders' => returns, 'total_count' => returns.size },
                seen: seen)
  end

  def tiktok_cancellation(id: '4035000000000000001', order_id: '576000000000000001', type: 'BUYER_CANCEL', status: 'CANCELLATION_REQUEST_PENDING',
                          create_time: 1_764_600_000, **overrides)
    { 'cancel_id' => id, 'order_id' => order_id, 'cancel_type' => type, 'cancel_status' => status, 'role' => 'BUYER',
      'cancel_reason' => 'ecom_order_to_ship_canceled_reason_created_by_mistakes', 'cancel_reason_text' => 'Order created by mistake',
      'create_time' => create_time, 'update_time' => create_time }.merge(overrides.stringify_keys)
  end

  def tiktok_return(id: '4035100000000000001', order_id: '576000000000000001', type: 'RETURN_AND_REFUND', status: 'RETURN_OR_REFUND_REQUEST_PENDING',
                    create_time: 1_764_700_000, **overrides)
    { 'return_id' => id, 'order_id' => order_id, 'return_type' => type, 'return_status' => status, 'role' => 'BUYER',
      'return_reason_text' => 'Damaged item', 'create_time' => create_time, 'update_time' => create_time,
      'refund_amount' => { 'currency' => 'GBP', 'refund_total' => '24.90' } }.merge(overrides.stringify_keys)
  end

  def tiktok_tracking
    { 'tracking' => [{ 'description' => 'Parcel collected by the carrier', 'update_time_millis' => 1_764_590_400_000, 'action_code' => 10_101 },
                     { 'description' => 'Parcel at the local depot', 'update_time_millis' => 1_764_669_600_000, 'action_code' => 10_201 }] }
  end

  def tiktok_product(id: '1729000000000000001', status: 'ACTIVATE', title: 'Desk lamp', skus: nil)
    skus ||= [tiktok_sku(id: '1729100000000000001', seller_sku: 'LAMP-BLK', external_sku_id: '44000000000001', barcode: '05000000000017',
                         price: '24.90', quantity: 12, value: 'Black')]
    { 'id' => id, 'title' => title, 'status' => status, 'skus' => skus }
  end

  def tiktok_sku(id:, seller_sku: nil, external_sku_id: nil, barcode: nil, price: '24.90', quantity: 5, value: nil, sku_status: 'NORMAL')
    {
      'id' => id, 'seller_sku' => seller_sku, 'external_sku_id' => external_sku_id,
      'identifier_code' => barcode && { 'code' => barcode, 'type' => 'EAN' },
      'price' => { 'currency' => 'GBP', 'sale_price' => price, 'tax_exclusive_price' => '20.75' },
      'inventory' => [{ 'warehouse_id' => '6900000000000000001', 'quantity' => quantity }],
      'sales_attributes' => value ? [{ 'id' => '100000', 'name' => 'Colour', 'value_id' => '100001', 'value_name' => value }] : [],
      'status_info' => { 'status' => sku_status }
    }.compact
  end
end
