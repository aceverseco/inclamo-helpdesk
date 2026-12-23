# frozen_string_literal: true

require 'rails_helper'

# The words of the AI agent in public (capability social-comments): what they may
# not hold, what they end with, and when a comment names a product.
RSpec.describe 'The words of the AI agent in the comments' do # rubocop:disable RSpec/DescribeClass
  describe Inclamo::Comments::Agent::Guard do
    def refusals(texts)
      texts.index_with { |text| described_class.refusal(text) }.reject { |_text, reason| reason == expected }
    end

    context 'with an address' do
      let(:expected) { 'link_in_text' }

      it 'names it' do
        expect(refusals(['See https://example.com/lamp', 'on www.example.com', 'at example-store.co.uk today', 'example (dot) com', 'ｅｘａｍｐｌｅ．ｃｏｍ', "exam\u200Bple.com",
                         'Сайт example.com.ua', '10.0.0.1/pay'])).to eq({})
      end

      it 'names one that is spelled out, spaced, or of any country or kind' do
        expect(refusals(['info at example dot com', 'example[.]com', 'example (.) com', 'example . com', 'at example.berlin', 'example.moda', 'example.fashion', 'EXAMPLE.BERLIN',
                         'Example.De', 'пример.рф', 'приклад.укр', 'shop.example.in', 'at example.it today'])).to eq({})
      end
    end

    context 'with a contact' do
      let(:expected) { 'contact_in_text' }

      it 'names it' do
        expect(refusals(['Write to help@example.com', 'help (at) example (dot) com', 'Call +44 20 7946 0000', '020 7946 0000', '07946000000', 'Телефон 067 123 45 67',
                         '(555) 010-0000', 'Find us at @example.store', 'tel:02079460000', 'whatsapp:447946000000'])).to eq({})
      end

      it 'names a phone in the digits of any language, with commas, in pairs, or a short one after a word that says so' do
        expect(refusals(['اتصل ٠٢٠ ٧٩٤٦ ٠٠٠٠', '۰۲۰ ۷۹۴۶ ۰۰۰۰', '०२० ७९४६ ००००', 'call 555-1234', 'Phone: 555 1234', 'Телефон 555-12-34', '07946,000,000', '06 12 34 56 78',
                         '612 34 56 78', '912 345 678', '612345678', '+44 (0)20 7946 0000'])).to eq({})
      end
    end

    context 'with an order number' do
      let(:expected) { 'order_number_in_text' }

      it 'names it' do
        expect(refusals(['Your order 10045 is on its way', 'Order no. DE-10045', 'about #1004', 'Ваше замовлення № 10045', 'Замовлення 10045 в дорозі', 'Заказ №1004',
                         'Ihre Bestellnummer: 10045', 'Votre commande n° 10045', 'Zamówienie nr 10045'])).to eq({})
      end

      it 'names one with words between it and the order' do
        expect(refusals(['Your order number is 12345', 'Your order is 12345', 'The order with number 12345', 'Die Bestellnummer lautet 10045', 'Замовлення під номером 10045',
                         'Su pedido es el 10045', 'Про №10045', 'order 10045 UPS'])).to eq({})
      end
    end

    context 'with nothing of the kind' do
      let(:expected) { nil }

      it 'lets prices, sizes and ordinary words through' do
        expect(refusals(['£1,299.00, in stock.', 'It is 1 299,50 zł', '120 x 60 x 45 cm, 7.5 kg', 'In stock, e.g. in oak.', 'You can order it in our shop.', 'Order 2 and the second is free',
                         'Thanks!See you', 'Так, є в наявності, 49 фунтів.', 'We sent you the link in Direct.', 'From 2026 on, 24/7', 'Замовити можна у Shop'])).to eq({})
      end

      it 'lets rows of sizes, quantities, large amounts, dates and colours through' do
        expect(refusals(['We have sizes 38 39 40 41 42', 'Sizes 36-38-40-42-44', '200 300 400 mm', '129.000.000 IDR', '₫129.000.000', '12 299 000 грн', '12.12.2026 10:30', 'On 2026-12-24 10:00',
                         'If you order 100 pieces, it is cheaper', 'Free delivery for orders 100 EUR and more', 'Order 500 ml or 750 ml', 'Your order is £1299', '#100 grit', 'color #000000',
                         '49.95.it is in stock', 'Thanks.See you', 'Lamp.It is new', 'A polka dot top', '49.95.We have it'])).to eq({})
      end
    end
  end

  describe Inclamo::Comments::Agent::Marker do
    it 'ends the text once, in the language of the comment, else in English' do
      expect(described_class.add('In stock.', 'en-GB')).to eq('In stock. (AI assistant)')
      expect(described_class.add('Auf Lager. ', 'de')).to eq('Auf Lager. (KI-Assistent)')
      expect(described_class.add('Є в наявності.', 'uk')).to eq('Є в наявності. (ШІ-асистент)')
      expect(described_class.add('In stock. (AI assistant)', 'en')).to eq('In stock. (AI assistant)')
      expect(described_class.add('In stock.', 'xh')).to eq('In stock. (AI assistant)')
    end
  end

  describe Inclamo::Comments::Agent::Product do
    let(:account) { build(:account) }

    def product(title, sku: nil)
      variants = [{ id: 'gid://shopify/ProductVariant/1', title: 'Default Title', sku: sku, price: { amount: '49.00', currency: 'GBP' }, available_for_sale: true },
                  { id: 'gid://shopify/ProductVariant/2', title: 'Black', sku: nil, price: { amount: '59.00', currency: 'GBP' }, available_for_sale: false }]
      Inclamo::Comments::ProductOffer.new(account, { id: 'gid://shopify/Product/1', title: title, variants: variants })
    end

    it 'is named by two words of its title or its article number, not by one word of several' do
      lamp = described_class.new(product('Oak Desk Lamp for the Office', sku: 'LMP-204'), nil)

      ['is the oak lamp in stock?', 'desk lamps?', 'price of LMP-204', 'OAK DESK'].each { |text| expect(lamp.named_in?(text)).to be(true), text }
      ['how much is the lamp?', 'for the office?', 'nice', ''].each { |text| expect(lamp.named_in?(text)).to be(false), text }
      expect(described_class.new(product('Nightlight'), nil).named_in?('two nightlights please')).to be(true)
    end

    it 'has the price and the stock of the variant it names' do
      expect(described_class.new(product('Desk lamp'), 'gid://shopify/ProductVariant/2').as_json)
        .to eq(product_id: 'gid://shopify/Product/1', variant_id: 'gid://shopify/ProductVariant/2', title: 'Desk lamp', price: { amount: '59.00', currency: 'GBP' }, available: false)
      expect(described_class.new(product('Desk lamp'), 'gid://shopify/ProductVariant/9')).not_to be_available
      expect(described_class.new(product('Desk lamp'), 'gid://shopify/ProductVariant/2').line('en')).to eq('Desk lamp, Black, £59.00')
      expect(described_class.new(product('Desk lamp'), nil).line('en')).to eq('Desk lamp, £49.00')
    end
  end
end
