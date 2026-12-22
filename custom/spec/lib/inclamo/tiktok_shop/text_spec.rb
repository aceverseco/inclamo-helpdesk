# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::TiktokShop::Text do
  describe '.messages' do
    let(:sentence) { 'Your parcel left our warehouse this morning and the carrier has it now, so it should arrive soon. ' }
    let(:long_reply) { (sentence * 31).strip }

    it 'sends a reply of 3,000 characters as two messages, split at a sentence boundary' do
      expect(long_reply.length).to be >= 3000

      messages = described_class.messages(long_reply)

      expect(messages.size).to eq(2)
      expect(messages).to all(satisfy { |message| message.length <= 2000 })
      expect(messages.first).to end_with('soon.')
      expect(messages.last).to start_with('Your parcel')
      expect(messages.join(' ')).to eq(long_reply)
    end

    it 'keeps a short reply as one message' do
      expect(described_class.messages('Thank you! Your order is on its way.')).to eq(['Thank you! Your order is on its way.'])
    end

    it 'cuts a sentence longer than a message between words, and a word longer than a message inside it' do
      words = described_class.messages(('word ' * 500).strip, limit: 100)
      word = described_class.messages('x' * 250, limit: 100)

      expect(words).to all(satisfy { |message| message.length <= 100 && !message.start_with?(' ') })
      expect(words.join(' ')).to eq(('word ' * 500).strip)
      expect(word.map(&:length)).to eq([100, 100, 50])
    end

    it 'counts characters outside the basic plane as TikTok may' do
      messages = described_class.messages("#{'😀' * 1500}.")

      expect(messages).to all(satisfy { |message| message.encode(Encoding::UTF_16LE).bytesize / 2 <= 2000 })
      expect(messages.join).to eq("#{'😀' * 1500}.")
    end

    it 'never gives an empty message' do
      expect(described_class.messages('   ')).to eq([])
      expect(described_class.messages('https://example.com')).to eq([])
    end
  end

  describe '.plain' do
    it 'takes markdown out and keeps its words' do
      text = "## Your order\n\n**Shipped** on *Monday*, see `TT000000001GB`.\n\n* first item\n* second item\n\n> quoted ~~old~~ text"

      expect(described_class.plain(text)).to eq("Your order\n\nShipped on Monday, see TT000000001GB.\n\n- first item\n- second item\n\nquoted old text")
    end

    it 'keeps the text of a link and removes the address' do
      expect(described_class.plain('Read [our returns policy](https://example.com/returns) first.')).to eq('Read our returns policy first.')
      expect(described_class.plain('Photo: ![the box](https://cdn.example.com/box.png)')).to eq('Photo: the box')
    end

    it 'removes web addresses, bare domains and email addresses' do
      text = 'Visit https://example-store.com/track?id=1 or www.example-store.com, write to help@example-store.com ' \
             'or go to example-store.co.uk/returns today.'

      expect(described_class.plain(text)).to eq('Visit or, write to or go to today.')
    end

    it 'leaves abbreviations and joined sentences alone' do
      text = 'Sizes run small, e.g. take one size up. Thanks.See you soon. Version 2.0 is out.'

      expect(described_class.plain(text)).to eq(text)
    end

    it 'removes addresses in any case, with other endings, by IP address or with a full-width dot' do
      {
        'Visit EXAMPLE-STORE.COM today.' => 'Visit today.',
        'Visit Example-Store.Com today.' => 'Visit today.',
        'Shop at example-store.club or example-store.top or example-store.vip.' => 'Shop at or or.',
        'Shop at shop24.VIP now.' => 'Shop at now.',
        'See example.boutique/sale for more.' => 'See for more.',
        'Go to 192.168.0.10/returns or example-store。com' => 'Go to or'
      }.each { |text, plain| expect(described_class.plain(text)).to eq(plain), text }
    end

    it 'removes contact links and phone numbers' do
      {
        'Open tel:+442079460000 or mailto:help or whatsapp://send?phone=442079460000 now.' => 'Open or or now.',
        'Write to us on WhatsApp +44 20 7946 0000 any time.' => 'Write to us on WhatsApp any time.',
        'Call 020 7946 0000 or (020) 7946 0000 or 07946 000000.' => 'Call or or.',
        'Call (555) 010-0000 or 555-010-0000.' => 'Call or.'
      }.each { |text, plain| expect(described_class.plain(text)).to eq(plain), text }
    end

    it 'keeps order numbers, tracking numbers, prices, dates and times' do
      text = 'Order 576000000000000001 (tracking TT000000001GB, 1Z999AA10123456784) of 05.10.2026 cost £24.90, ' \
             'delivered at 10.30am, 2 x 0.5 kg. Ref 0123 4567.'

      expect(described_class.plain(text)).to eq(text)
    end

    # What goes of a person's reply, whole.
    [
      # Ukrainian, written whole and in groups
      '0501234567', '380501234567', '38 0501234567', '+380501234567', '050 123 45 67', '050-123-45-67', '050 123-45-67', '050 1234567',
      '(050) 123-45-67', '(050)1234567', '38 050 123 45 67', '38(050)123-45-67', '+38 (050) 123-45-67', '380 50 123 45 67',
      '8 050 123 45 67', '0 800 50 10 20', '0 800 123 456', '044 123 45 67', '050 123 45-67', '0(50) 123-45-67', '380 (50) 123 45 67',
      "050\u00A0123\u00A045\u00A067",
      # British, French, North American
      '07946000000', '020 7946 0000', '07946 000 000', '0800 123 456', '06 98 12 34 56', '06.98.12.34.56', '+44 20 7946 0000',
      '0044 20 7946 0000', '44 20 7946 0000', '07946 00 00 00', '(0)20 7946 0000', '06 12 34 56 78', '01.23.40.50.60',
      '555 010 0000', '(555) 010 0000', '1 555 010 0000', '1-555-010-0000', '1 (555) 010-0000', '555-010-0000', '+1 555 010 0000',
      # German
      '030 12345678', '030/12345678', '0171/1234567', '0171 / 123 45 67', '0151 234 567 89', '0176 12 34 56 78', '+49 30 12345678',
      '+49 (0) 171 / 123 45 67', '0049 171 1234567', '0049 (0)171 1234567', '00491711234567',
      # Spanish and Polish
      '612 345 678', '612 34 56 78', '91 123 45 67', '+34 612 345 678', '34 612 345 678', '0034 612 34 56 78',
      '501 234 567', '501-234-567', '22 123 45 67', '(22) 123 45 67', '+48 501 234 567', '48 501 234 567', '0048 501 234 567',
      # accounts on other apps
      '@example_store', '@Example.Store', '@oak24'
    ].each do |contact|
      it "removes #{contact}" do
        expect(described_class.plain("Напишіть нам: #{contact}.")).to eq('Напишіть нам:.')
        expect(described_class.plain("Write to #{contact} today (#{contact}), please.")).to eq('Write to today, please.')
      end
    end

    # What stays as it was written.
    [
      # prices and amounts, with and without a currency
      '12 299 000', '12 299 000 UAH', '1 299 000 грн', '1 299,00', '299 000.00', '£1,299.00', '100 200 300', '450 000 000', '1.299,00 €',
      '12 999,99 zł', '12.299.000', '499 599 699',
      # order, product and tracking ids
      '576000000000000001', '5760 0000 0000 0000 01', '1729000000000000001', '20450000000000', '0500000000000', '59 0000 0000 0000',
      'TT000000001GB', '1Z999AA10123456784', 'RB 123 456 789 UA', 'SKU-0501234567', 'AB0501234567', '3801234567890', '036000291452',
      '1Z 999 AA1 01 2345 6784', 'RB 012 345 678 GB', 'RB 523 456 789 UA', '59 0512 3456 7890', '5760 0761 4418 5203 88', '612345678',
      # sizes, volumes and measures
      '36 38 40 42', '36-38-40-42', '06 08 10 12 14', '080 092 104 116', '34 36 38 40 42 44', '250 500 1000 ml', '375 750 1500',
      '120x60x75', '0.5', '1.0501234567', '90-60-90',
      # dates and times
      '05.10.2026', '05.10.2026 14:30', '05.10.2026 14.30', '05.10.26 14.30', '05 10 2026 14 30', '05-10-2026', '2026-10-05',
      '05.10-12.10.26', '05 10 2026', '09:00-18:00', '08.30-17.00', '24/7',
      # postcodes and short numbers
      '01001', '02139-4307', 'SW1A 1AA', '123 4567', '0123 4567', '101',
      # an @ that names no account
      'ready @10am', '2 @ 5 kg', 'help@localhost'
    ].each do |words|
      it "keeps #{words}" do
        ["It says #{words} here.", "It says: #{words}.", "#{words}, (#{words})"].each { |text| expect(described_class.plain(text)).to eq(text) }
      end
    end
  end

  describe '.removed' do
    it 'names the kinds of what was taken out, once each, and never what it was' do
      {
        'Your parcel left today.' => [],
        '**Good news!** It costs 12 299 000.' => [],
        'See https://example.com/a and www.example.com, then example-store.com.' => [:link],
        'Read [our policy](https://example.com/returns).' => [:link],
        'See <https://example.com/a>.' => [:link],
        'Write to help@example.com.' => [:email],
        'Write to [us](mailto:help@example.com).' => [:email],
        'Open tel:+442079460000.' => [:link],
        'Find us as @example_store.' => [:handle],
        'Call 050 123 45 67 or 020 7946 0000.' => [:phone],
        'Call 0501234567, write to help@example.com or @example_store, or see example.com.' => %i[link email handle phone]
      }.each { |text, kinds| expect(described_class.removed(text)).to eq(kinds), text }
    end
  end
end
