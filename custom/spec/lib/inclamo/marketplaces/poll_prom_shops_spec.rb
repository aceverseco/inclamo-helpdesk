# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/prom_history')

# The name of a dialog on Prom holds the number of the shop it was written to.
# One that our people began in another shop is nobody's question to us. The shop
# is 500, the others 900 and 901; every number, name and key is made up.
RSpec.describe Inclamo::Marketplaces::ShopNumber do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with a shop on Prom'

  let(:logged) { [] }

  def write(id, room, at = 5.seconds.ago, **more)
    prom_messages << prom_message(id, at, room_ident: room, **more)
  end

  # The dialogs that have a conversation, each with its texts.
  def answered
    shop.threads.where.not(conversation_id: nil).order(:external_id).pluck(:external_id, :site).to_h { |id, site| [id, texts(id, site: site)] }
  end

  # As the check of the key does.
  def remember(*names)
    shop.update!(external_account_id: '500')
    shop.remember_dialogs!(names.map do |name|
      Inclamo::Marketplaces::Values::ThreadSummary.new(site: 'prom', kind: 'chat', external_id: name, marker: nil, last_message_at: 3.days.ago,
                                                       buyer: nil, subject: nil, account_id: nil, messages: nil)
    end)
  end

  before { allow(Rails.logger).to receive(:info) { |line = nil| logged << line.to_s } }

  describe 'a dialog in another shop' do
    before { remember('12_500_buyer', '13_500_buyer') }

    it 'is not filed on either site, nor asked for, and its row waits' do
      write(1, '11_500_buyer')
      write(2, '21_900_buyer')
      write(3, '22_900_buyer', project: 'biglua')

      2.times { poll_again }

      expect(answered).to eq('11_500_buyer' => ['Text 1'])
      others = shop.threads.where(external_id: %w[21_900_buyer 22_900_buyer])
      expect(others).to all(have_attributes(waiting?: true, failures: 0, conversation_id: nil))
      expect(Inclamo::MarketplaceMessageKey.where(thread_id: shop.threads.select(:id)).count).to eq(1)
      expect(prom_asked.pluck('room_ident').compact.uniq).to eq(['11_500_buyer'])
      expect(shop.reload).to have_attributes(external_account_id: '500', problem: nil)
    end

    it 'is counted in the log, which names nobody' do
      write(1, '11_500_buyer')
      write(2, '21_900_buyer')
      write(3, 'support-chat-77')

      poll

      lines = logged.grep(/connection #{shop.id},/)
      expect(lines).to contain_exactly(a_string_including('1 dialogs of prom', 'of other shops'),
                                       a_string_including('1 dialogs of prom', 'do not say'))
      expect(%w[21_900 support-chat Pat Text].select { |word| logged.join.include?(word) }).to be_empty
    end

    it 'gives the AI agent no turn' do
      connect_ai_agent(shop.account, [shop.inbox])
      write(1, '11_500_buyer')
      write(2, '21_900_buyer')

      perform_enqueued_jobs(only: EventDispatcherJob) { poll }

      told = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job['job_class'] == 'AgentBots::WebhookJob' }
      expect(told.to_s).to include('Text 1').and(satisfy { |text| text.exclude?('Text 2') })
    end

    it 'is no trouble of the shop where it could not be read before its number was known' do
      write(2, '21_900_buyer')
      shop.threads.create!(site: 'prom', kind: 'chat', external_id: '21_900_buyer', seen_marker: '1', failures: 3, read_after: 1.minute.from_now,
                           last_message_at: 1.hour.ago)
      shop.note_troubles!
      expect(shop.reload.problem).to eq('dialog_unreadable')

      poll

      expect(shop.reload.problem).to be_nil
      expect(calls).to eq(0)
    end
  end

  describe 'a name of another form' do
    it 'is filed all the same' do
      shop.update!(external_account_id: '500')
      write(1, 'support-chat-77')

      poll

      expect(answered).to eq('support-chat-77' => ['Text 1'])
    end
  end

  describe 'a shop whose number is not certain' do
    it 'has every dialog filed, its first one too' do
      write(1, '11_500_buyer')
      poll
      write(2, '21_900_buyer', 1.second.from_now)
      poll_again

      expect(answered.keys).to eq(%w[11_500_buyer 21_900_buyer])
      expect(shop.reload.external_account_id).to be_nil
    end

    it 'leaves a dialog that was filed before as it is once the number is known, and files no more of it' do
      write(1, '21_900_buyer')
      poll
      write(2, '11_500_buyer', 1.second.from_now)
      write(3, '12_500_buyer', 1.second.from_now)
      write(4, '21_900_buyer', 2.seconds.from_now)

      poll_again

      expect(shop.reload.external_account_id).to eq('500')
      expect(answered).to eq('11_500_buyer' => ['Text 2'], '12_500_buyer' => ['Text 3'], '21_900_buyer' => ['Text 1'])
    end
  end

  describe 'a shop for which the number of another one was taken' do
    # Two of its people had written to one supplier before its first buyer came.
    before do
      write(1, '21_900_buyer', 1.hour.ago)
      write(2, '22_900_buyer', 1.hour.ago)
      poll
      expect(shop.reload.external_account_id).to eq('900')
    end

    it 'has the dialogs of all its buyers once they outnumber the others, each message once' do
      write(3, '11_500_buyer', 1.second.from_now)
      poll_again
      expect(answered.keys).to eq(%w[21_900_buyer 22_900_buyer])

      # As many as the others: nobody can tell, and nobody is left out.
      write(4, '12_500_buyer', 40.seconds.from_now)
      poll_again
      expect(answered.keys).to include('11_500_buyer', '12_500_buyer')
      expect(shop.reload.external_account_id).to eq('900')

      # One more than the others is not enough for the number to change.
      write(5, '13_500_buyer', 70.seconds.from_now)
      write(6, '11_500_buyer', 71.seconds.from_now)
      2.times { poll_again }
      expect(answered).to include('11_500_buyer' => ['Text 3', 'Text 6'], '12_500_buyer' => ['Text 4'], '13_500_buyer' => ['Text 5'])
      expect(shop.reload.external_account_id).to eq('900')

      write(8, '14_500_buyer', 100.seconds.from_now)
      poll_again
      expect(shop.reload.external_account_id).to eq('500')
      expect(answered['14_500_buyer']).to eq(['Text 8'])

      write(7, '21_900_buyer', 3.minutes.from_now)
      travel(4.minutes)
      poll
      expect(answered['21_900_buyer']).to eq(['Text 1'])
    end

    it 'has what a buyer wrote on the first day also days later' do
      write(3, '11_500_buyer', 1.second.from_now)
      poll_again
      expect(answered).not_to include('11_500_buyer')

      travel(3.days)
      write(4, '12_500_buyer')
      write(5, '13_500_buyer', project: 'biglua')
      poll

      expect(answered).to include('11_500_buyer' => ['Text 3'], '12_500_buyer' => ['Text 4'], '13_500_buyer' => ['Text 5'])
    end
  end

  # The two dialogs by which the check of the key told whose shop it is.
  describe 'a shop whose number the key check found' do
    before { remember('11_500_buyer', '12_500_buyer') }

    it 'asks for none of those dialogs, and keeps the number beside one of its people who writes to a supplier' do
      write(1, '21_900_buyer')

      poll

      expect(shop.reload.external_account_id).to eq('500')
      expect(answered).to be_empty
      expect(calls).to eq(0)
    end

    [2, 3].each do |colleagues|
      it "loses no buyer where #{colleagues} of its people write to one supplier, whoever writes first" do
        colleagues.times { |n| write(1 + n, "2#{n}_900_buyer") }
        poll
        write(5, '11_500_buyer', 10.seconds.from_now)
        poll_again
        write(6, '13_500_buyer', 40.seconds.from_now)
        poll_again
        write(7, '11_500_buyer', 70.seconds.from_now)
        write(8, '12_500_buyer', 70.seconds.from_now)
        3.times { poll_again }

        expect(shop.reload.external_account_id).to eq('500')
        expect(answered).to include('11_500_buyer' => ['Text 5', 'Text 7'], '12_500_buyer' => ['Text 8'], '13_500_buyer' => ['Text 6'])
      end
    end

    it 'files nothing of the supplier once it has more buyers than people who write there' do
      connect_ai_agent(shop.account, [shop.inbox])
      write(1, '21_900_buyer')
      write(2, '22_900_buyer')
      write(3, '13_500_buyer')

      poll

      expect(answered.keys).to eq(['13_500_buyer'])
    end
  end

  it 'keeps a number that was found before its dialogs were remembered beside two of its people' do
    shop.update!(external_account_id: '500')
    write(1, '21_900_buyer')
    write(2, '22_900_buyer')
    poll
    write(3, '11_500_buyer', 10.seconds.from_now)

    poll_again

    expect(shop.reload.external_account_id).to eq('500')
    expect(answered).to include('11_500_buyer' => ['Text 3'])
  end

  # The supplier is connected here too, by anybody. It talks with others as well.
  describe 'the shop our people write to' do
    let(:supplier) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, external_account_id: '900', connected_at: connected_at) }

    before do
      %w[21 22 23 31 32].each do |user|
        create(:inclamo_marketplace_thread, connection: supplier, site: 'prom', external_id: "#{user}_900_buyer", last_message_at: 1.hour.ago,
                                             shown_at: Time.current)
      end
    end

    { 'before ours' => 3.days, 'after ours' => 1.hour }.each do |order, ago|
      context "when it was connected #{order}" do
        let(:connected_at) { ago.ago }

        it 'goes on being read, and so does ours, whose number is not known' do
          write(1, '21_900_buyer')
          write(2, '22_900_buyer')
          poll
          write(3, '23_900_buyer', 10.seconds.from_now)
          write(4, '11_500_buyer', 10.seconds.from_now)
          poll_again

          expect(supplier.reload).to have_attributes(status: 'connected', external_account_id: '900')
          expect(shop.reload).to have_attributes(status: 'connected', external_account_id: nil)
          expect(answered).to include('11_500_buyer' => ['Text 4'])
        end

        it 'and so does ours whose number is known, which keeps it and leaves out nobody' do
          shop.update!(external_account_id: '500')
          (1..4).each { |n| write(n, "2#{n}_900_buyer") }
          poll
          write(5, '11_500_buyer', 10.seconds.from_now)
          poll_again

          expect(supplier.reload).to have_attributes(status: 'connected', external_account_id: '900')
          expect(shop.reload).to have_attributes(status: 'connected', external_account_id: '500')
          expect(answered).to include('11_500_buyer' => ['Text 5'])
        end
      end
    end
  end

  describe 'a second key of the shop' do
    let(:other) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, started_at: 2.days.ago, connected_at: connected_at) }
    let(:connected_at) { 2.days.ago }

    before do
      other
      write(1, '11_500_buyer')
      write(2, '12_500_buyer')
      Inclamo::Marketplaces::Poll.call(other.id, other.feeds.ids, Time.current)
      poll
    end

    def with_a_third_buyer
      write(3, '13_500_buyer', 10.seconds.from_now)
      travel(30.seconds)
      Inclamo::Marketplaces::Poll.call(other.id, other.feeds.ids, Time.current)
      poll
    end

    it 'is not told from another shop by two dialogs, and is stopped once a third is the same' do
      expect([shop, other].map { |one| one.reload.status }).to eq(%w[connected connected])

      with_a_third_buyer

      expect(shop.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere', external_account_id: nil)
      expect(other.reload).to have_attributes(status: 'connected', external_account_id: '500')
    end

    it 'stops nobody where the shop had a number before, though it now opens the same dialogs' do
      shop.update!(external_account_id: '800')
      write(4, '14_500_buyer')

      with_a_third_buyer

      expect(shop.reload).to have_attributes(status: 'connected', external_account_id: '800')
      expect(other.reload).to have_attributes(status: 'connected', external_account_id: '500')
    end

    it 'is none any more once it is replaced with a key of another shop, whatever the first one opened' do
      write(3, '13_500_buyer')
      travel(30.seconds)
      Inclamo::Marketplaces::Poll.call(other.id, other.feeds.ids, Time.current)
      other.update!(key_entered_at: 1.second.from_now)

      poll

      expect([shop, other].map { |one| one.reload.status }).to eq(%w[connected connected])
    end

    context 'when it was connected later' do
      let(:connected_at) { 1.hour.ago }

      it 'is the one that is stopped' do
        with_a_third_buyer

        expect(other.reload).to have_attributes(status: 'refused', problem: 'connected_elsewhere')
        expect(shop.reload).to have_attributes(status: 'connected', external_account_id: '500')
      end
    end
  end
end
