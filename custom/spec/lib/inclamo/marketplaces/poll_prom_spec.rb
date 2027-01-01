# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/prom_history')

# A shop on Prom from its answers to the conversations: what Prom may do that
# the list, the reading and the filing have to stand together. Every number,
# name and key is made up.
RSpec.describe Inclamo::Marketplaces::Poll do
  include_context 'with no marketplace calls counted'
  include PromHistory

  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, started_at: 1.day.ago, connected_at: 1.day.ago) }

  before do
    travel_to(Time.utc(2026, 12, 28, 10, 0, 0))
    stub_prom_history
    shop
  end

  def poll
    described_class.call(shop.id, shop.feeds.ids, Time.current)
  end

  def poll_again
    travel(30.seconds)
    poll
  end

  def dialog(id = '11_500_buyer')
    shop.threads.find_by(external_id: id)
  end

  def texts(id = '11_500_buyer')
    Message.unscoped.where(conversation_id: dialog(id)&.conversation_id).order(:created_at, :id).pluck(:content)
  end

  def calls
    prom_asked.count { |query| query.key?('room_ident') }
  end

  describe 'a message Prom shows later than the one after it' do
    before do
      prom_messages << prom_message(101, 5.seconds.ago)
      poll
    end

    it 'is filed too, though the last message, and with it the marker, is what it was' do
      prom_messages.push(prom_message(100, 10.seconds.ago), prom_message(102, 8.seconds.ago, room_ident: '12_500_buyer'))

      poll_again

      expect(texts).to eq(['Text 100', 'Text 101'])
      expect(texts('12_500_buyer')).to eq(['Text 102'])
      expect(shop.threads.waiting).to be_empty
    end

    it 'is filed too where the one after it is tried again and waits for its time' do
      prom_messages << prom_message(103, 4.seconds.ago, is_sender: 'yes')
      poll_again
      expect(dialog).to have_attributes(waiting?: true, failures: 1)
      prom_messages << prom_message(100, 45.seconds.ago)

      poll_again
      poll_again

      expect(texts).to eq(['Text 100', 'Text 101'])
      expect(dialog.message_keys.find_by(external_id: '103').attempts).to eq(2)
    end

    it 'makes no work of a dialog in which nothing is new' do
      asked = calls
      3.times { poll_again }

      expect(calls).to eq(asked)
      expect(texts).to eq(['Text 101'])
    end

    it 'does not bring an erased buyer back' do
      prom_messages << prom_message(100, 10.seconds.ago)
      travel(1.second)
      Inclamo::MarketplaceThread.forget!(shop.threads)

      poll_again

      expect(dialog).to have_attributes(conversation_id: nil, buyer_id: nil, waiting?: false)
    end
  end

  it "does not take a machine's lines for new each time, and files them once somebody writes" do
    allow(Inclamo::Marketplaces::Filing).to receive(:call).and_call_original
    prom_messages << prom_message(1, 10.seconds.ago, type: 'system')
    3.times { poll_again }
    expect(Inclamo::Marketplaces::Filing).to have_received(:call).once
    expect([dialog.message_keys.count, shop.threads.waiting.count]).to eq([0, 0])

    prom_messages << prom_message(2, 1.second.ago)
    poll_again
    expect(texts).to eq(['Text 1', 'Text 2'])
  end

  describe 'what does not fit into our tables' do
    let(:problem) { shop.reload.problem }

    before { prom_messages << prom_message(1, 5.seconds.ago, room_ident: '12_500_buyer') }

    it 'costs the dialog itself, not the others, and is told on the settings page for a week' do
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }
      room = "11_#{'5' * 300}_buyer"
      prom_messages << prom_message(2, 3.seconds.ago, room_ident: room)

      2.times { poll_again }

      expect(texts('12_500_buyer')).to eq(['Text 1'])
      expect(problem).to eq('message_passed_over')
      expect(shop.reload.problem_conversation).to be_nil
      expect(shop.threads.waiting).to be_empty
      expect(shop.threads.count).to eq(2)
      expect(logged.join).to include('was left out').and(satisfy { |text| text.exclude?(room) && text.exclude?('Text 2') })

      prom_messages.clear
      travel(7.days + 1.minute)
      poll
      expect(shop.reload.problem).to be_nil
    end

    it 'is given a name of ours where it is the number of a message, and left out where it is that of an order' do
      prom_messages.push(prom_message(2, 4.seconds.ago, id: 'x' * 300),
                         prom_message(3, 3.seconds.ago, context_item_type: 'order', context_item_id: '9' * 300))

      3.times { poll_again }

      expect(texts).to eq(['Text 2', 'Text 3'])
      expect(texts('12_500_buyer')).to eq(['Text 1'])
      expect(dialog).to have_attributes(subject_type: nil, waiting?: false)
      expect(problem).to be_nil
    end
  end

  it 'reads the half of an emoji as such, and everything else in the answer' do
    prom_messages.push(prom_message(1, 9.seconds.ago, body: 'Good day HALF', user_name: 'Pat HALF'),
                       prom_message(2, 5.seconds.ago, room_ident: '12_500_buyer'))
    stub_request(:get, PromHistory::HISTORY_URL).with(query: hash_including({})).to_return do |request|
      body = { status: 'ok', data: { messages: prom_page(Rack::Utils.parse_query(request.uri.query)) } }.to_json
      { status: 200, body: body.gsub('HALF', '\ud83d') }
    end

    poll

    expect(texts).to eq(["Good day \uFFFD"])
    expect(dialog.conversation.contact.name).to eq("Pat \uFFFD")
    expect(texts('12_500_buyer')).to eq(['Text 2'])
    expect(shop.reload.problem).to be_nil
  end
end
