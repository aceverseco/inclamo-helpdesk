# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')

RSpec.describe Inclamo::MetaPostBinding do
  let(:account) { create(:account) }
  let(:source) { Inclamo::Meta::Source.new(network: 'facebook', external_id: MetaStubs::PAGE_ID) }

  def build_one(**facts)
    described_class.new(account: account, network: 'facebook', source_id: '1', publication_id: '1_2', revision: 1, **facts)
  end

  it 'holds a product, a link or nothing, never both' do
    expect(build_one(product_gid: 'gid://shopify/Product/501')).to be_valid
    expect(build_one(url: 'https://shop.example.com/')).to be_valid
    expect(build_one).to be_valid
    expect(build_one(product_gid: 'gid://shopify/Product/501', url: 'https://shop.example.com/')).not_to be_valid
  end

  it 'refuses what is not a product, a web address or a network' do
    expect(build_one(product_gid: 'gid://shopify/ProductVariant/501')).not_to be_valid
    expect(build_one(product_gid: "gid://shopify/Product/501\n")).not_to be_valid
    expect(build_one(url: 'javascript:alert(1)')).not_to be_valid
    expect(build_one(url: 'https://maya:secret@example.com/')).not_to be_valid
    expect(build_one(network: 'threads')).not_to be_valid
    expect(build_one(revision: 0)).not_to be_valid
  end

  it 'finds the bindings of the sources asked for, in one account' do
    mine = bind_publication(account, 'a')
    bind_publication(account, 'b', source_id: '2')
    bind_publication(account, 'c', network: 'instagram')
    bind_publication(create(:account), 'a')

    expect(described_class.of_sources(account.id, [source])).to eq([mine])
    expect(described_class.of_sources(account.id, [])).to eq([])
  end
end
