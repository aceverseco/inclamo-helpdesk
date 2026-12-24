# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::Signature do
  describe '.request' do
    # The worked example of TikTok Shop's "Sign your API request" page.
    it "matches TikTok's worked example" do
      sign = described_class.request(path: '/authorization/202309/shops',
                                     query: { app_key: '29a39d', timestamp: '1623812664' }, secret: 'e59af819cc')

      expect(sign).to eq('b596b73e0cc6de07ac26f036364178ab16b0a907af13d43f0a0cd2345f582dc8')
    end

    it 'leaves sign and access_token out, and sorts the parameters by name' do
      plain = described_class.request(path: '/p', query: { b: '2', a: '1' }, secret: 's')
      with_extras = described_class.request(path: '/p', query: { 'a' => '1', 'sign' => 'x', 'access_token' => 't', 'b' => '2' }, secret: 's')

      expect(with_extras).to eq(plain)
      expect(plain).to eq(OpenSSL::HMAC.hexdigest('SHA256', 's', 's/pa1b2s'))
    end

    it 'signs a JSON body, and not a multipart one' do
      body = '{"buyer_user_id":"7000000000000000001"}'
      signed = described_class.request(path: '/p', query: { a: '1' }, body: body, secret: 's')
      multipart = described_class.request(path: '/p', query: { a: '1' }, body: body, multipart: true, secret: 's')

      expect(signed).to eq(OpenSSL::HMAC.hexdigest('SHA256', 's', "s/pa1#{body}s"))
      expect(multipart).to eq(described_class.request(path: '/p', query: { a: '1' }, secret: 's'))
    end

    it 'refuses to sign without a secret' do
      expect { described_class.request(path: '/p', query: {}, secret: '') }.to raise_error(ArgumentError)
    end
  end

  describe 'webhooks' do
    # The worked example of TikTok Shop's Webhooks overview.
    let(:body) do
      '{"type":1,"tts_notification_id":"7380066284010030890","shop_id":"7495540735365777507","timestamp":1718305585,' \
        '"data":{"is_on_hold_order":true,"order_id":"576653688135258178","order_status":"UNPAID","update_time":1718305585}}'
    end
    let(:expected) { '5dec0f11ec2f6783b8deee53c9ffbf8d024302f7c7e7fa55a35d17629031ac05' }

    it "matches TikTok's worked example" do
      expect(described_class.webhook(raw_body: body, app_key: 'abcdef', secret: '123')).to eq(expected)
    end

    it 'accepts the signature of the raw body only' do
      expect(described_class.webhook_valid?(raw_body: body, authorization: expected, app_key: 'abcdef', secret: '123')).to be(true)
      expect(described_class.webhook_valid?(raw_body: "#{body} ", authorization: expected, app_key: 'abcdef', secret: '123')).to be(false)
      expect(described_class.webhook_valid?(raw_body: JSON.parse(body).to_json.sub('1718305585', '1718305586'), authorization: expected,
                                            app_key: 'abcdef', secret: '123')).to be(false)
      expect(described_class.webhook_valid?(raw_body: body, authorization: expected, app_key: 'abcdef', secret: '124')).to be(false)
    end

    it 'refuses a missing header, key or secret' do
      expect(described_class.webhook_valid?(raw_body: body, authorization: nil, app_key: 'abcdef', secret: '123')).to be(false)
      expect(described_class.webhook_valid?(raw_body: body, authorization: '', app_key: 'abcdef', secret: '123')).to be(false)
      expect(described_class.webhook_valid?(raw_body: body, authorization: expected, app_key: nil, secret: '123')).to be(false)
      expect(described_class.webhook_valid?(raw_body: body, authorization: expected, app_key: 'abcdef', secret: nil)).to be(false)
    end

    it 'reads a body with non-ASCII text as the bytes received' do
      text = '{"data":{"content":"{\"content\":\"Привіт\"}"}}'.dup.force_encoding(Encoding::BINARY)
      signature = OpenSSL::HMAC.hexdigest('SHA256', '123', "abcdef#{text}")

      expect(described_class.webhook_valid?(raw_body: text, authorization: signature, app_key: 'abcdef', secret: '123')).to be(true)
      expect(described_class.webhook_valid?(raw_body: text.dup.force_encoding(Encoding::UTF_8), authorization: signature,
                                            app_key: 'abcdef', secret: '123')).to be(true)
    end
  end
end
