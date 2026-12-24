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
  end
end
