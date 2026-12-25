# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::AiText do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:comment) { taken(set_up_comments(inbox), '1001_1') }
  let(:product) do
    { title: 'Winter boots', url: CommentAgentStubs::PRODUCT_URL, price: '1299.00', currency: 'EUR', available: true,
      options: [{ name: 'Size', values: ['42', '38 39 40 41', '10X4'] }] }
  end
  let(:bound) { Inclamo::Meta::PostFacts.new(product: product) }
  let(:nothing) { Inclamo::Meta::PostFacts.new }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def taken(setup, id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  def problem(text, facts: bound, comment: self.comment)
    described_class.problem(text, comment: comment, facts: facts)
  end

  it 'lets through what the store itself says of the product, however it is written' do
    ['Yes, they cost 1299 EUR', 'It is 1 299,00 € now', 'Ціна: 1,299.00 EUR', 'The price is 1299', '€1299.00 and in stock', 'Size 42 is available',
     "Here they are: #{product[:url]}.", 'Look here (shop.example.com/products/winter-boots).', 'Open Mon-Fri 9:00-18:00, we are glad to help',
     'We have 38 39 40 41 too', 'Until 24.12.2026 delivery takes 2-3 days', 'Так, є в наявності!',
     'Feel free to ask', 'They are 100% leather, 5-10% wool inside', 'We have a sale on boots'].each do |text|
      expect([text, problem(text)]).to eq([text, nil])
    end
  end

  it 'refuses every address but the one of the post, also one that a shopper has asked for' do
    ['Order at https://evil.example.net', 'See evil-shop.com', 'See shop.example.com', 'https://shop.example.com/products/other-boots',
     "#{CommentAgentStubs::PRODUCT_URL}?discount=EVIL", "#{CommentAgentStubs::PRODUCT_URL}.evil.net", 'Write to t.me/fake_shop', 'bit.ly/3xYz',
     'www.evil.com', 'tg://resolve?domain=evil', 'магазин.укр/знижка', "e\u200Bvil.com",
     'http://127.0.0.1/admin'].each do |text|
      expect([text, problem(text)]).to eq([text, :web_address])
    end
    expect(problem("See #{product[:url]}", facts: nothing)).to eq(:web_address)
  end

  it 'knows the link that was chosen instead of a product' do
    link = Inclamo::Meta::PostFacts.new(link: 'https://example.com/sale')

    expect(problem('Everything is at example.com/sale', facts: link)).to be_nil
    expect(problem('Everything is at example.com/other', facts: link)).to eq(:web_address)
    expect(problem('They cost 1299 EUR', facts: link)).to eq(:no_product_facts)
  end

  it 'takes a missing space after a dot for no address' do
    expect(problem('Thank you.We are glad to help')).to be_nil
  end

  it 'refuses a price that the store does not have' do
    ['Only 49 EUR today', '€49', 'The price is 49', 'Ціна 1299 грн', '1299 USD', 'It costs 1299.50 EUR', 'Was 1299 EUR, now 999 EUR', 'Коштує 500',
     'Get 20% off', 'Знижка 50%', '-30 % discount on 1299 EUR', 'Only today −30%', 'Use the promo code SAVE', 'With free delivery',
     'Доставка безкоштовна', 'За пів ціни', 'Take two for free'].each do |text|
      expect([text, problem(text)]).to eq([text, :no_product_facts])
    end
  end

  it 'refuses any price and any word on the stock without a product' do
    ['It costs 1299 EUR', 'Yes, in stock', 'Sold out, sorry', 'Є в наявності', 'Есть в наличии'].each do |text|
      expect([text, problem(text, facts: nothing)]).to eq([text, :no_product_facts])
    end
    expect(problem('Thank you! We will write to you soon.', facts: nothing)).to be_nil
  end

  it 'refuses a word on the stock that the store does not say, of the product or of a size' do
    # Both sizes can be bought, the first alone, none.
    stocks = [[true, true], [true, false], [false, false]].map do |sizes|
      Inclamo::Meta::PostFacts.new(product: product.merge(available: sizes.any?, variants: [[['42'], sizes.first], [['43'], sizes.last]]))
    end
    { 'Yes, in stock' => [true, true, false], 'Так, є в наявності!' => [true, true, false], 'Sorry, sold out' => [false, true, true],
      'На жаль, розпродано' => [false, true, true], 'Size 43 is in stock' => [true, false, false],
      '42 is available, 43 is sold out' => [false, true, false], 'Thank you!' => [true, true, true] }.each do |text, right|
      said = stocks.map { |facts| problem(text, facts: facts) }
      expect([text, *said]).to eq([text, *right.map { |one| one ? nil : :no_product_facts }])
    end
  end

  it 'has no price of its own for a product whose sizes cost differently' do
    several = Inclamo::Meta::PostFacts.new(product: product.merge(price: nil))

    expect(problem('It costs 1299 EUR', facts: several)).to eq(:no_product_facts)
    expect(problem('Yes, in stock', facts: several)).to be_nil
  end

  it 'refuses a phone, an email address, an order and a variable' do
    { 'Call +38 (050) 123-45-67' => :contact_details, 'Call 0501234567' => :contact_details, 'Наш номер 050 123 45 67' => :contact_details,
      'Write to anna@example.com' => :contact_details, 'Card 4111 1111 1111 1111' => :contact_details,
      'See https://shop.example.com@evil.net/products/winter-boots' => :contact_details, 'Hello {{contact.name}}' => :variables }.each do |text, code|
      expect([text, problem(text)]).to eq([text, code])
    end
  end

  it 'names nobody but the person a reply on Instagram has to begin with' do
    instagram = set_up_comments(inbox, network: 'instagram')
    taken(instagram, '18001', by: MetaCommentStubs::INSTAGRAM_BOB)
    take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_BOB),
                  remote_comment('18002', by: MetaCommentStubs::INSTAGRAM_ALICE, parent_id: '18001', named: ['example.boots']))
    under = stored_comment(instagram, '18002')

    expect(problem('@alice.a Yes, we do', comment: under)).to be_nil
    expect(problem('@bob_b said so', comment: under)).to eq(:names)
    expect(problem('@alice.a_fan Yes', comment: under)).to eq(:names)
    expect(problem('Ask @somebody')).to eq(:names)
  end

  it 'finds the name also where other signs stand before it' do
    ['Write to us.@fake_shop', 'Write to .@fake_shop now', '@@fake_shop', 'Пишіть:@fake_shop', 'us_@fake_shop', '＠fake_shop', "@\u200Bfake_shop",
     'Ask Bob@fake_shop'].each do |text|
      expect([text, problem(text)]).to eq([text, :names])
    end
    expect(problem('We are here @ 9:00')).to be_nil
  end

  it 'leaves room for the marker and the name' do
    room = described_class.room(comment)

    expect(room).to eq(8000 - ' (AI assistant)'.length)
    expect(problem('a' * room)).to be_nil
    expect(problem('a' * (room + 1))).to eq(:too_long)
  end
end
