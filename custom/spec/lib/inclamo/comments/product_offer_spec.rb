# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

# The product in a private message (capability social-comments): the text a
# person starts from and the address the helpdesk builds. Every product is made up.
RSpec.describe Inclamo::Comments::ProductOffer do
  let(:account) { create(:account) }
  let(:product) do
    { id: 'gid://shopify/Product/1', title: 'Desk lamp', image_url: nil, online_store_url: 'https://shop.example.com/products/desk-lamp',
      variants: [variant('49.00')], more_variants: false }
  end
  let(:offer) { described_class.new(account, product) }
  let(:facebook) { Inclamo::Comments::Platform.for('facebook') }
  let(:instagram) { Inclamo::Comments::Platform.for('instagram') }

  def variant(amount, currency: 'GBP', available: true)
    { id: 'gid://shopify/ProductVariant/1', title: nil, sku: nil, price: { amount: amount, currency: currency }, available_for_sale: available }
  end

  def action_on(platform, id: 77)
    comment = instance_double(Inclamo::Comment, platform: platform)
    instance_double(Inclamo::CommentAction, id: id, comment: comment)
  end

  def query_of(address)
    URI.decode_www_form(URI(address).query).to_h
  end

  describe 'the address' do
    it 'carries the marks of the platform and the action after the text of the person' do
      text, address = offer.message("  Here it is!\n", action_on('facebook')).split("\n")

      expect(text).to eq('Here it is!')
      expect(address).to start_with('https://shop.example.com/products/desk-lamp?')
      expect(query_of(address)).to eq('utm_source' => 'facebook', 'utm_medium' => 'comment_dm', 'utm_campaign' => 'inclamo_comments', 'utm_content' => '77')
      expect(query_of(offer.marked_link('instagram', 78))).to include('utm_source' => 'instagram', 'utm_content' => '78')
    end

    it 'keeps what the store put into it, but no marks of another campaign' do
      product[:online_store_url] = 'https://shop.example.com/products/desk-lamp?variant=5&utm_source=newsletter'

      expect(query_of(offer.marked_link('facebook', 77))).to include('variant' => '5', 'utm_source' => 'facebook')
    end

    it 'is left out for a product that is not in the online store' do
      product[:online_store_url] = nil

      expect(offer.message('Come and see it', action_on('facebook'))).to eq('Come and see it')
      expect(offer.draft(instagram)).to include(link: nil, text_limit: 1_000)
    end
  end

  describe 'the text to start from' do
    it 'names the product and its price of this moment' do
      expect(offer.text).to eq('Hello! Here is the product you asked about: Desk lamp, £49.00.')
    end

    it 'names the lowest price that can be bought now when the prices differ' do
      product[:variants] = [variant('9.00', available: false), variant('60.00'), variant('49.00')]

      expect(offer.price).to eq(amount: '49.00', currency: 'GBP', from: true)
      expect(offer.text).to end_with('Desk lamp, from £49.00.')
    end

    it 'says "from" when the product has more variants than were read' do
      product[:more_variants] = true
      expect(offer.price).to include(from: true)
    end

    it 'names the price of a sold-out product too, and says that it is sold out' do
      product[:variants] = [variant('49.00', available: false)]

      expect(offer.price).to eq(amount: '49.00', currency: 'GBP', from: false)
      expect(offer.draft(facebook)[:product]).to include(available_for_sale: false)
    end

    it "is in the account's language, with its way of writing money" do
      account.update!(locale: 'uk')
      product[:variants] = [variant('1299.00', currency: 'UAH')]

      expect(offer.text).to eq('Вітаємо! Ось товар, про який ви запитували: Desk lamp, 1 299,00 ₴.')
    end

    it 'writes a currency without a sign of its own by its code, with the decimals the store gives' do
      product[:variants] = [variant('4900', currency: 'JPY')]
      expect(offer.text).to end_with('Desk lamp, 4,900 JPY.')
    end
  end

  describe 'the length' do
    it 'counts the address with the text, by the measure of the platform' do
      left = offer.draft(instagram)[:text_limit]

      expect(offer.draft(instagram)).to include(text_unit: 'bytes')
      expect(offer.draft(facebook)).to include(text_unit: 'characters')
      expect(offer.text_refusal('a' * left, instagram)).to be_nil
      expect(offer.text_refusal('a' * (left + 1), instagram)).to eq(:text_too_long)
      expect(offer.text_refusal('щ' * left, instagram)).to eq(:text_too_long)
      expect(offer.text_refusal('щ' * left, facebook)).to be_nil
      # The longest id an action can have still fits.
      expect(offer.message('a' * left, action_on('instagram', id: (2**63) - 1)).bytesize).to eq(1_000)
    end

    it 'asks for words beside the address' do
      expect(offer.text_refusal(" \n", facebook)).to eq(:text_missing)
    end
  end

  describe '.find' do
    let(:node) do
      { id: 'gid://shopify/Product/1', title: 'Desk lamp', status: 'ACTIVE', onlineStoreUrl: 'https://shop.example.com/products/desk-lamp', featuredMedia: nil,
        variants: { pageInfo: { hasNextPage: false },
                    nodes: [{ id: 'gid://shopify/ProductVariant/1', title: 'Default Title', sku: 'LAMP', price: '49.00', availableForSale: true }] } }
    end

    def refusal
      described_class.find(account, 'gid://shopify/Product/1')
      nil
    rescue Inclamo::Comments::NotAllowed => e
      [e.code, e.http_status]
    end

    it 'reads the product from the store by its id' do
      create(:inclamo_shopify_connection, account: account, shop_currency: 'GBP')
      stub_shopify(:product_by_id, data: { product: node })

      expect(described_class.find(account, 'gid://shopify/Product/1').text).to end_with('Desk lamp, £49.00.')
      expect(a_request(:post, shopify_graphql_url).with { |request| JSON.parse(request.body)['variables'] == { 'id' => 'gid://shopify/Product/1' } })
        .to have_been_made.once
    end

    it 'refuses a product that is gone or not for sale, and asks nothing for an id that is none' do
      create(:inclamo_shopify_connection, account: account)
      expect { described_class.find(account, 'gid://shopify/Order/1') }.to raise_error(Inclamo::Comments::NotAllowed, 'product_not_found')
      expect(WebMock).not_to have_requested(:any, /myshopify/)

      stub_shopify(:product_by_id, data: { product: nil })
      expect(refusal).to eq(['product_not_found', :unprocessable_entity])
      stub_shopify(:product_by_id, data: { product: node.merge(status: 'DRAFT') })
      expect(refusal).to eq(['product_not_found', :unprocessable_entity])
      stub_shopify(:product_by_id, data: { product: node.merge(status: 'UNLISTED') })
      expect(refusal).to be_nil
    end

    it 'says when there is no store to ask' do
      expect(refusal).to eq(['not_connected', :conflict])

      connection = create(:inclamo_shopify_connection, account: account, scopes: %w[read_customers read_orders])
      expect(refusal).to eq(['missing_scope', :unprocessable_entity])

      connection.update!(scopes: %w[read_products])
      stub_shopify(:product_by_id, status: 503, data: {})
      expect(refusal).to eq(['store_unavailable', :bad_gateway])
      stub_shopify(:product_by_id, errors: [{ message: 'Refused', path: ['product'], extensions: { code: 'ACCESS_DENIED' } }])
      expect(refusal).to eq(['missing_scope', :unprocessable_entity])

      connection.update_columns(status: 'broken') # rubocop:disable Rails/SkipsModelValidations
      expect(refusal).to eq(['connection_broken', :conflict])
    end
  end
end
