# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::Client do
  let(:base) { 'https://open-api.tiktokglobalshop.com' }
  let(:client) do
    described_class.new(access_token: 'tiktok-access-token-for-specs', shop_cipher: 'ROW_cipher-for-specs', app_key: 'app-key-for-specs',
                        app_secret: 'app-secret-for-specs', base_url: base, clock: -> { 1_766_300_000 })
  end
  let(:json) { { 'Content-Type' => 'application/json' } }

  def ok(data)
    { status: 200, body: { code: 0, message: 'Success', request_id: 'req-1', data: data }.to_json, headers: json }
  end

  def query_of(request)
    URI.decode_www_form(request.uri.query.to_s).to_h
  end

  # What TikTok computes for the request as it reached the server.
  def expected_sign(request, multipart: false)
    params = query_of(request)
    Inclamo::TiktokShop::Signature.request(path: request.uri.path, query: params, body: request.body, multipart: multipart,
                                           secret: 'app-secret-for-specs')
  end

  # Answers `data` at the address, and keeps each request it answered.
  def capture(method, address, data)
    seen = []
    stub_request(method, address).to_return do |request|
      seen << request
      ok(data)
    end
    seen
  end

  it "marks the buyer's messages of a conversation as read with a signed, empty body" do
    seen = capture(:post, %r{\A#{base}/customer_service/202309/conversations/7400000000000000001/messages/read\?}, {})

    expect(client.mark_messages_read('7400000000000000001')).to eq({})
    request = seen.sole
    expect(request.body).to eq('{}')
    expect(query_of(request)).to include('shop_cipher' => 'ROW_cipher-for-specs', 'sign' => expected_sign(request))
    expect { client.mark_messages_read('../shops') }.to raise_error(ArgumentError)
  end

  it 'signs a shop call, with the token in its header and the cipher in the query' do
    seen = capture(:get, %r{\A#{base}/customer_service/202601/conversations/7400000000000000001\?}, 'conversation' => { 'id' => '1' })

    expect(client.conversation('7400000000000000001')).to eq('conversation' => { 'id' => '1' })
    request = seen.sole
    params = query_of(request)
    expect(params.slice('app_key', 'timestamp', 'shop_cipher'))
      .to eq('app_key' => 'app-key-for-specs', 'timestamp' => '1766300000', 'shop_cipher' => 'ROW_cipher-for-specs')
    expect(params['sign']).to eq(expected_sign(request))
    expect(params).not_to have_key('access_token')
    expect(request.headers['X-Tts-Access-Token']).to eq('tiktok-access-token-for-specs')
  end

  it 'asks for the authorized shops without a shop cipher' do
    seen = capture(:get, %r{\A#{base}/authorization/202309/shops\?}, 'shops' => [])

    client.authorized_shops

    expect(query_of(seen.sole)).not_to have_key('shop_cipher')
    expect(query_of(seen.sole)['sign']).to eq(expected_sign(seen.sole))
  end

  it "sends a message with its content serialized and the sender's role, the body signed" do
    seen = capture(:post, %r{\A#{base}/customer_service/202606/conversations/7400000000000000001/messages\?}, 'message_id' => '7300000000000000099')

    result = client.send_message('7400000000000000001', type: 'TEXT', content: { content: 'Your parcel is on its way.' }, sender_role: 'ROBOT')

    expect(result).to eq('message_id' => '7300000000000000099')
    request = seen.sole
    expect(JSON.parse(request.body)).to eq('type' => 'TEXT', 'content' => '{"content":"Your parcel is on its way."}', 'sender_role' => 'ROBOT')
    expect(request.headers['Content-Type']).to eq('application/json')
    expect(query_of(request)['sign']).to eq(expected_sign(request))
  end

  it "lists a buyer's orders newest first, the buyer in the body" do
    seen = capture(:post, %r{\A#{base}/order/202309/orders/search\?}, 'orders' => [])

    client.order_list(buyer_user_id: '7000000000000000001')

    request = seen.sole
    expect(query_of(request).slice('page_size', 'sort_field', 'sort_order')).to eq('page_size' => '10', 'sort_field' => 'create_time', 'sort_order' => 'DESC')
    expect(JSON.parse(request.body)).to eq('buyer_user_id' => '7000000000000000001')
    expect(query_of(request)['sign']).to eq(expected_sign(request))
  end

  it 'reads orders by id, tracking and products at their addresses' do
    detail = capture(:get, %r{\A#{base}/order/202507/orders\?}, 'orders' => [])
    tracking = capture(:get, %r{\A#{base}/fulfillment/202309/orders/576000000000000001/tracking\?}, 'tracking' => [])
    product = capture(:get, %r{\A#{base}/product/202309/products/1729000000000000001\?}, 'id' => '1729000000000000001')
    search = capture(:post, %r{\A#{base}/product/202502/products/search\?}, 'products' => [])

    client.order_detail(%w[576000000000000001 576000000000000002])
    client.order_tracking('576000000000000001')
    client.product('1729000000000000001')
    client.search_products(status: 'ACTIVATE')

    expect(query_of(detail.sole)['ids']).to eq('576000000000000001,576000000000000002')
    expect([tracking, product].map(&:size)).to eq([1, 1])
    expect(JSON.parse(search.sole.body)).to eq('status' => 'ACTIVATE')
  end

  it 'searches the cancellations and the returns of orders by their ids, the ids in the signed body' do
    cancellations = capture(:post, %r{\A#{base}/return_refund/202602/cancellations/search\?}, 'cancellations' => [])
    returns = capture(:post, %r{\A#{base}/return_refund/202610/returns/search\?}, 'total_count' => 0)

    client.search_cancellations(order_ids: %w[576000000000000001 576000000000000002])
    client.search_returns(order_ids: ['576000000000000001'], page_token: 'next')

    expect(JSON.parse(cancellations.sole.body)).to eq('order_ids' => %w[576000000000000001 576000000000000002])
    expect(JSON.parse(returns.sole.body)).to eq('order_ids' => ['576000000000000001'])
    expect(query_of(cancellations.sole).slice('page_size', 'sort_field', 'sort_order'))
      .to eq('page_size' => '50', 'sort_field' => 'create_time', 'sort_order' => 'DESC')
    expect(query_of(returns.sole)['page_token']).to eq('next')
    expect([cancellations.sole, returns.sole].map { |request| query_of(request)['sign'] }).to eq([expected_sign(cancellations.sole), expected_sign(returns.sole)])
    expect { client.search_returns(order_ids: []) }.to raise_error(ArgumentError)
  end

  it 'uploads an image as multipart without signing its body' do
    seen = capture(:post, %r{\A#{base}/customer_service/202309/images/upload\?}, 'url' => 'https://p16.example.com/i.png')

    client.upload_image('PNGBYTES', filename: 'box photo.png', content_type: 'image/png')

    request = seen.sole
    expect(request.headers['Content-Type']).to start_with('multipart/form-data; boundary=inclamo-')
    expect(request.body).to include('name="data"; filename="box_photo.png"')
    expect(query_of(request)['sign']).to eq(expected_sign(request, multipart: true))
  end

  it 'refuses an id that would change the path' do
    expect { client.conversation('../orders') }.to raise_error(ArgumentError)
    expect { client.order_tracking('1/2') }.to raise_error(ArgumentError)
  end

  it 'is not made without the app or a token' do
    expect { described_class.new(access_token: 't', app_key: nil, app_secret: 's') }.to raise_error(Inclamo::TiktokShop::Error::NotConfigured)
    expect { described_class.new(access_token: nil, app_key: 'k', app_secret: 's') }.to raise_error(Inclamo::TiktokShop::Error::NotConfigured)
  end

  describe 'errors' do
    let(:path) { %r{\A#{base}/customer_service/202606/conversations/7400000000000000001/messages\?} }

    def answer(code, status: 200, message: 'refused')
      stub_request(:post, path).to_return(status: status, body: { code: code, message: message, request_id: 'req-2', data: nil }.to_json, headers: json)
    end

    def send_text
      client.send_message('7400000000000000001', type: 'TEXT', content: { content: 'Hello' })
    end

    {
      45_101_006 => Inclamo::TiktokShop::Error::SensitiveContent,
      45_109_001 => Inclamo::TiktokShop::Error::ConversationClosed,
      45_101_004 => Inclamo::TiktokShop::Error::QuotaExceeded,
      36_009_002 => Inclamo::TiktokShop::Error::Throttled,
      45_101_003 => Inclamo::TiktokShop::Error::NotFound,
      21_008_111 => Inclamo::TiktokShop::Error::NotFound,
      105_002 => Inclamo::TiktokShop::Error::Unauthorized,
      36_009_003 => Inclamo::TiktokShop::Error::Unavailable,
      12_345_678 => Inclamo::TiktokShop::Error::Refused
    }.each do |code, error|
      it "maps TikTok's code #{code} to #{error.name.demodulize}" do
        answer(code)

        expect { send_text }.to raise_error(error) { |raised| expect([raised.code, raised.request_id]).to eq([code, 'req-2']) }
      end
    end

    it 'maps HTTP statuses without a readable body' do
      stub_request(:post, path).to_return({ status: 429, body: '' }, { status: 401, body: '' }, { status: 502, body: '<html></html>' },
                                          { status: 200, body: 'not json' })

      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error::Throttled)
      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error::Unauthorized)
      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error::Unavailable)
      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error::InvalidResponse)
    end

    it 'says whether TikTok may have acted on a request that failed' do
      stub_request(:post, path).to_timeout

      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error) { |error| expect(error.outcome_unknown?).to be(true) }
    end

    it 'never repeats the token or the secret in an error' do
      answer(12_345_678, message: 'refused')

      expect { send_text }.to raise_error(Inclamo::TiktokShop::Error) { |error|
        expect(error.message).not_to include('tiktok-access-token-for-specs')
        expect(error.message).not_to include('app-secret-for-specs')
      }
    end
  end
end
