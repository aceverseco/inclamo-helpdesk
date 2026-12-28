# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Shopify::ProductOffer do
  let(:account) { create(:account) }

  before { create(:inclamo_shopify_connection, account: account) }

  def offer
    described_class.of(account.id, CommentAgentStubs::PRODUCT)
  end

  it 'gives the price, whether it can be bought, and the options that can' do
    stub_product

    expect(offer).to eq(title: 'Winter boots', url: CommentAgentStubs::PRODUCT_URL, price: '99.00', currency: 'EUR', available: true,
                        options: [{ name: 'Size', values: ['42'] }], variants: [[['42'], true], [['43'], false]])
  end

  it 'does not pretend to know every variant when the store has more than were read' do
    stub_product(more: true)

    expect(offer).to include(available: true, options: [{ name: 'Size', values: %w[42 43] }], variants: nil)
  end

  it 'has no single price for variants that cost differently' do
    stub_product(price: '99.0', most: '120.0')

    expect(offer).to include(price: nil, currency: 'EUR')
  end

  it 'is sold out when no variant can be bought' do
    stub_product(variants: [['42', false]])

    expect(offer).to include(available: false, options: [{ name: 'Size', values: [] }])
  end

  it 'is nothing for a draft, a gift card and a product that is gone' do
    stub_product(status: 'DRAFT')
    expect(offer).to be_nil

    stub_product(isGiftCard: true)
    expect(offer).to be_nil

    stub_shopify(:product_offer, data: { product: nil })
    expect(offer).to be_nil
  end

  it 'is nothing while the store does not answer, or without a store' do
    stub_shopify(:product_offer, data: nil, status: 503)
    expect(offer).to be_nil

    expect(described_class.of(create(:account).id, CommentAgentStubs::PRODUCT)).to be_nil
  end

  it 'asks the store once in a minute' do
    asked = stub_product

    2.times { expect(offer).to include(price: '99.00') }

    expect(asked).to have_been_requested.once
  end
end
