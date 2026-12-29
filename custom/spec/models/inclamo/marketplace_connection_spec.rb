# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::MarketplaceConnection do
  include_context 'with the test marketplace'

  let(:key) { { 'token' => 'marketplace-key-for-specs' } }

  def row(record)
    described_class.connection.select_one("SELECT * FROM inclamo_marketplace_connections WHERE id = #{record.id}")
  end

  describe 'the key' do
    it 'is encrypted at rest, and no column of the row holds it' do
      record = create(:inclamo_marketplace_connection, credentials: key)

      expect(row(record).values.join(' ')).not_to include('marketplace-key-for-specs')
      expect(row(record)['credentials']).to be_present
      expect(record.reload.credentials).to eq(key)
    end

    it 'is never printed, nor is its digest' do
      record = create(:inclamo_marketplace_connection, credentials: key)

      expect("#{record.inspect} #{record.pretty_inspect}").not_to match(/marketplace-key-for-specs|#{record.credential_digest}/)
    end

    it 'is kept as it was meant, not as it was pasted' do
      record = create(:inclamo_marketplace_connection, credentials: { token: " marketplace-key-for-specs\n", other: '' })

      expect(record.credentials).to eq(key)
      expect(record.reload.credentials).to eq(key)
    end

    it 'is refused on an installation without encryption keys' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

      expect(build(:inclamo_marketplace_connection)).not_to be_valid
      expect(build(:inclamo_marketplace_connection).tap(&:validate).errors.details[:base]).to include(error: :encryption_missing)
    end

    it 'brings its digest along, and another key another one' do
      record = create(:inclamo_marketplace_connection, credentials: key)
      first = record.credential_digest

      record.update!(credentials: { 'token' => 'another-key-for-specs' })

      expect(first).to eq(Inclamo::Marketplaces.credential_digest('prom', key))
      expect(record.reload.credential_digest).to eq(Inclamo::Marketplaces.credential_digest('prom', { 'token' => 'another-key-for-specs' }))
      expect(record.credential_digest).not_to eq(first)
    end

    it 'leaves the digest alone where a sign-in brings tokens and there is no form' do
      test_market.signs_in = true
      record = create(:inclamo_marketplace_connection, platform: 'test', credentials: { 'access_token' => 'first' },
                                                       credential_digest: 'of-the-account')

      record.update!(credentials: { 'access_token' => 'second' })

      expect(record.reload.credential_digest).to eq('of-the-account')
    end
  end

  it 'gives back the day the key ends as it was entered' do
    record = create(:inclamo_marketplace_connection, credential_expires_on: Date.new(2027, 3, 31))

    expect(record.reload.credential_expires_on).to eq(Date.new(2027, 3, 31))
    expect(record.credential_expires_at).to be > Time.utc(2027, 3, 31, 23, 59)
    record.update!(credential_expires_on: nil)
    expect(record.reload).to have_attributes(credential_expires_on: nil, credential_expires_at: nil)
  end

  it 'asks for a name and a platform this version knows' do
    expect(build(:inclamo_marketplace_connection, name: ' ')).not_to be_valid
    expect(build(:inclamo_marketplace_connection, platform: 'no-such-market')).not_to be_valid
  end

  describe 'a shop is connected once on the installation' do
    let!(:first) { create(:inclamo_marketplace_connection, credentials: key, external_account_id: '500') }

    it 'refuses the same key, in another account too' do
      second = build(:inclamo_marketplace_connection, credentials: key)

      expect(second).not_to be_valid
      expect(second.errors.details[:credential_digest]).to include(error: :connected_elsewhere)
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'refuses another key of the same shop where its number is known' do
      second = build(:inclamo_marketplace_connection, external_account_id: '500')

      expect(second).not_to be_valid
      expect(second.errors.details[:external_account_id]).to include(error: :connected_elsewhere)
      expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'takes shops whose number is not known, and the same key and number of another platform' do
      create_list(:inclamo_marketplace_connection, 2, external_account_id: nil)

      expect(create(:inclamo_marketplace_connection, platform: 'test', credentials: key, external_account_id: '500')).to be_connected
    end

    it 'still holds the shop when the platform refused its key' do
      first.update!(status: 'refused')

      expect(build(:inclamo_marketplace_connection, credentials: key)).not_to be_valid
      expect(described_class.live).to contain_exactly(first)
    end

    it 'lets go of it once it is disconnected' do
      first.disconnect!

      expect(create(:inclamo_marketplace_connection, credentials: key, external_account_id: '500')).to be_connected
      expect(described_class.live).not_to include(first)
      expect(first.update!(status: 'disconnected', name: 'Renamed')).to be(true)
      expect { first.update!(status: 'connected') }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe '#disconnect!' do
    let(:connection) do
      create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, :refused, credentials: key, external_account_id: '500',
                                                                                  credential_expires_on: 5.days.from_now.to_date)
    end

    it 'erases the key and what is known of it, and keeps the shop and its inbox' do
      inbox = connection.inbox

      connection.disconnect!

      expect(row(connection)).to include('credentials' => nil, 'credential_digest' => nil, 'credential_expires_at' => nil,
                                         'renewal_expires_at' => nil)
      expect(connection.reload).to be_disconnected
      expect(connection).to have_attributes(inbox: inbox, external_account_id: '500', problem: nil, disconnected_at: be_present)
      expect(connection.feeds.count).to eq(2)
    end

    it 'keeps the first time when it is asked twice' do
      connection.disconnect!
      first = connection.reload.disconnected_at

      travel_to(1.hour.from_now) { described_class.find(connection.id).disconnect! }

      expect(connection.reload.disconnected_at).to eq(first)
    end

    it 'works for a platform this version no longer knows' do
      connection.update_columns(platform: 'no-such-market')

      expect(described_class.find(connection.id).disconnect!).to be_disconnected
    end
  end

  describe '#refuse!' do
    it 'stops a connected shop, keeps what it was read with, and says why' do
      record = create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :with_feeds)
      kept = row(record).slice('credentials', 'credential_digest', 'external_account_id', 'inbox_id', 'started_at')

      record.refuse!

      expect(row(record)).to include('status' => 'refused', 'problem' => 'key_refused', 'problem_at' => be_present, **kept)
      expect(record.feeds.count).to eq(1)
    end

    it 'leaves a shop alone that was disconnected meanwhile, or stopped for another reason' do
      gone = create(:inclamo_marketplace_connection)
      stopped = create(:inclamo_marketplace_connection, :refused, problem: 'connected_elsewhere')
      described_class.find(gone.id).disconnect!

      expect(gone.refuse!).to have_attributes(status: 'disconnected', problem: nil)
      expect(stopped.refuse!.reload.problem).to eq('connected_elsewhere')
    end

    it 'does what belongs to the refusal only where it refuses' do
      record = create(:inclamo_marketplace_connection)
      earlier = described_class.find(record.id)
      done = []

      record.update!(credentials: { 'token' => 'another-key-for-specs' })
      earlier.refuse! { done << :with_the_earlier_key }
      described_class.find(record.id).refuse! { done << :with_the_present_key }

      expect(done).to eq([:with_the_present_key])
    end
  end

  describe '#undo_key!' do
    let(:record) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, key_entered_at: 1.hour.ago) }

    def dialog(**)
      create(:inclamo_marketplace_thread, connection: record, seen_marker: 'new', read_marker: 'old', failures: 2, read_after: 1.day.from_now, **)
    end

    it 'takes away the dialogs the key has brought, and no other ones' do
      dialog(shown_at: 1.minute.ago)
      kept = [dialog(shown_at: 2.hours.ago), dialog(shown_at: nil),
              create(:inclamo_marketplace_thread, shown_at: 1.minute.ago, connection: create(:inclamo_marketplace_connection))]

      record.undo_key!

      expect(Inclamo::MarketplaceThread.where(id: [*record.threads.ids, kept.last.id])).to match_array(kept)
      expect(kept.map(&:reload)).to all(be_waiting)
    end

    # Or it would come again with the next key.
    it 'keeps a dialog that was filed, or whose conversation or buyer was erased, and waits no more for it' do
      conversation = create(:conversation, account: record.account, inbox: record.inbox)
      kept = [dialog(shown_at: 1.minute.ago, conversation: conversation), dialog(shown_at: 1.minute.ago), dialog(shown_at: 1.minute.ago)]
      create(:inclamo_marketplace_message_key, thread: kept.second, chatwoot_message_id: 1)
      create(:inclamo_marketplace_message_key, thread: kept.third, kind: 'skipped', reason: Inclamo::MarketplaceThread::ERASED)
      create(:inclamo_marketplace_message_key, thread: dialog(shown_at: 1.minute.ago))

      record.undo_key!

      expect(record.threads).to match_array(kept)
      expect(kept.map(&:reload)).to all(have_attributes(seen_marker: 'old', read_marker: 'old', failures: 0, read_after: nil))
    end

    # Or an erased text would come in again with the next key, and nobody would
    # know of the answer.
    it 'keeps a question that was here before the key, or that has an erased text or an answer of ours' do
      question = ->(**fields) { create(:inclamo_marketplace_thread, :question, connection: record, shown_at: 1.minute.ago, **fields) }
      earlier = question.call(created_at: 1.day.ago)
      erased, answered, brought = Array.new(3) { question.call }
      [earlier, brought].each { |entry| create(:inclamo_marketplace_public_text, thread: entry) }
      create(:inclamo_marketplace_public_text, :of_shop, thread: brought)
      create(:inclamo_marketplace_public_text, thread: erased, author_name: nil, text: nil, erased_at: 1.minute.ago)
      create(:inclamo_marketplace_public_text, :unnamed, thread: answered)

      record.undo_key!

      expect(record.threads.reload).to contain_exactly(earlier, erased, answered)
      expect([earlier, erased, answered].map { |entry| entry.public_texts.count }).to eq([1, 1, 1])
    end

    # Its messages are still to be filed: nothing of it is here.
    it 'sees a dialog anew that was here before the key and of which nothing was filed' do
      dialog(shown_at: 1.minute.ago, created_at: 1.day.ago)

      record.undo_key!

      expect(record.threads.reload).to be_empty
    end

    it 'takes each list back to where it stood when the key was entered' do
      feed = record.feeds.first
      feed.update!(cursor: '900', cursor_at_key: '500', baseline_at: 1.day.ago)
      record.undo_key!
      expect(feed.reload).to have_attributes(cursor: '500', baseline_at: be_present)

      feed.update!(cursor: '900', cursor_at_key: nil)
      record.undo_key!
      expect(feed.reload).to have_attributes(cursor: nil, baseline_at: nil)
    end
  end

  it 'knows since when it has its key' do
    expect(create(:inclamo_marketplace_connection, connected_at: 3.days.ago)).to have_attributes(key_entered_at: be_within(1.minute).of(3.days.ago))
    expect(create(:inclamo_marketplace_connection, connected_at: nil)).to have_attributes(key_entered_at: be_within(1.minute).of(Time.current))
  end

  it 'erases the access of an account that signed in, and keeps its country' do
    record = create(:inclamo_marketplace_connection, :signed_in)
    expect(row(record)['credentials']).not_to match(/access-for-specs|refresh-for-specs/)

    record.disconnect!

    expect(row(record)).to include('credentials' => nil, 'credential_digest' => nil, 'credential_expires_at' => nil, 'renewal_expires_at' => nil)
    expect(record.country).to eq('ua')
    expect(build(:inclamo_marketplace_connection).country).to be_nil
  end

  describe '.readable' do
    let!(:shop) { create(:inclamo_marketplace_connection, :with_inbox) }

    it 'has the shops the platform may be asked about' do
      create(:inclamo_marketplace_connection, :with_inbox, :refused)
      create(:inclamo_marketplace_connection, :with_inbox, :disconnected)
      create(:inclamo_marketplace_connection)
      create(:inclamo_marketplace_connection, :with_inbox).account.suspended!
      create(:inclamo_marketplace_connection, :with_inbox).update_columns(platform: 'no-such-market')

      expect(described_class.readable).to contain_exactly(shop)
    end

    it 'has a shop on a platform that is no longer offered' do
      with_modified_env(INCLAMO_MARKETPLACES: '') { expect(described_class.readable).to contain_exactly(shop) }
    end
  end

  describe '#refuse!' do
    let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, credentials: key) }

    it 'stops the reading and keeps the key, the inbox and since when' do
      freeze_time
      connection.refuse!

      expect(connection.reload).to have_attributes(status: 'refused', problem: 'key_refused', problem_at: Time.current, credentials: key,
                                                   inbox: be_present)
    end

    it 'does not touch a shop that got another key or was disconnected meanwhile' do
      stale = described_class.find(connection.id)
      connection.update!(credentials: { 'token' => 'another-key-for-specs' })
      stale.refuse!
      expect(connection.reload).to be_connected

      stale = described_class.find(connection.id)
      connection.disconnect!
      stale.refuse!
      expect(connection.reload).to be_disconnected
    end
  end

  describe 'the conversations of a shop that is stopped' do
    let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, credentials: key) }
    let(:bot) { create(:agent_bot, account: connection.account) }
    let!(:with_the_ai) do
      create(:agent_bot_inbox, inbox: connection.inbox, agent_bot: bot)
      create_list(:conversation, 2, account: connection.account, inbox: connection.inbox)
    end
    let!(:elsewhere) { create(:conversation, account: connection.account).tap(&:pending!) }

    { 'the platform refuses its key' => :refuse!, 'an administrator disconnects it' => :disconnect! }.each do |what, how|
      it "go to the team when #{what}, and others stay as they are" do
        resolved = with_the_ai.last.tap(&:resolved!)
        expect(with_the_ai.first).to have_attributes(status: 'pending', ai_assignee: bot)
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

        connection.public_send(how)

        expect(with_the_ai.first.reload).to have_attributes(status: 'open', ai_assignee: nil)
        expect([resolved.reload.status, elsewhere.reload.status]).to eq(%w[resolved pending])
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with('conversation.bot_handoff', any_args).once
      end
    end

    it 'do not keep the shop from being stopped when one of them cannot be saved' do
      with_the_ai.first.update_columns(custom_attributes: { long: 'x' * 100_000 })
      expect(with_the_ai.first.reload).not_to be_valid

      connection.refuse!

      expect(connection.reload).to be_refused
      expect(with_the_ai.map { |one| one.reload.status }).to eq(%w[pending open])
    end

    it 'stay with the AI agent when the refusal was of an earlier key' do
      stale = described_class.find(connection.id)
      connection.update!(credentials: { 'token' => 'another-key-for-specs' })

      stale.refuse!

      expect(with_the_ai.map { |one| one.reload.status }.uniq).to eq(['pending'])
    end
  end

  describe '#while_connected' do
    let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, credentials: key) }

    it 'answers what the block does for a connected shop, and writes all of it or nothing' do
      expect(connection.while_connected { :written }).to eq(:written)

      expect { connection.while_connected { connection.update!(name: 'Renamed') && raise('stopped') } }.to raise_error('stopped')
      expect(connection.reload.name).to eq('Example Shop')
    end

    it 'leaves the block out for a shop that was refused, disconnected or deleted meanwhile' do
      stops = [->(shop) { shop.refuse! }, ->(shop) { shop.disconnect! }, ->(shop) { shop.inbox.destroy! }]

      stops.each do |stop|
        shop = create(:inclamo_marketplace_connection, :with_inbox)
        stale = described_class.find(shop.id)
        stop.call(shop)

        expect { |block| stale.while_connected(&block) }.not_to yield_control
      end
    end
  end

  describe '#note_troubles!' do
    let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, platform: 'test') }
    let!(:orders) { create(:inclamo_marketplace_feed, connection: connection, key: 'orders') }
    let!(:reviews) { create(:inclamo_marketplace_feed, connection: connection, key: 'reviews') }

    def problem
      connection.note_troubles!
      connection.reload.problem
    end

    it 'keeps the worst of what is wrong, until nothing is' do
      expect(problem).to be_nil
      dialog = create(:inclamo_marketplace_thread, connection: connection, failures: 1)
      expect(problem).to eq('dialog_unreadable')
      orders.update!(problem: 'no_answer')
      expect(problem).to eq('no_answer')
      reviews.update!(problem: 'right_missing')
      expect(problem).to eq('right_missing')
      orders.update!(problem: 'application_refused')
      expect(problem).to eq('application_refused')
      [orders, reviews].each { |feed| feed.update!(problem: nil) }
      dialog.read!(dialog.seen_marker)
      expect(problem).to be_nil
      expect(connection.problem_at).to be_nil
    end

    it 'names last of all a message that was passed over, and none that was left out for another reason' do
      thread = create(:inclamo_marketplace_thread, :read, connection: connection)
      %w[past gone erased].each { |reason| create(:inclamo_marketplace_message_key, thread: thread, kind: 'skipped', reason: reason) }
      create(:inclamo_marketplace_message_key, kind: 'skipped', reason: 'passed_over')
      expect(problem).to be_nil
      create(:inclamo_marketplace_message_key, thread: thread, kind: 'skipped', reason: 'passed_over')
      expect(problem).to eq('message_passed_over')
      thread.update!(seen_marker: 'later', failures: 1)
      expect(problem).to eq('dialog_unreadable')
    end

    it 'keeps since when it is so' do
      since = 2.hours.ago.floor
      orders.update!(problem: 'no_answer')
      travel_to(since) { problem }

      expect(problem).to eq('no_answer')
      expect(connection.problem_at).to eq(since)
    end

    it 'leaves the refusal of a key as it is' do
      connection.refuse!

      expect(problem).to eq('key_refused')
    end

    it 'has no word for a list this shop does not have' do
      reviews.update!(problem: 'not_given')

      expect(problem).to be_nil
      expect(connection.problem_site).to be_nil
    end
  end

  describe 'a shop with one key for two sites' do
    let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds) }

    def site_of(problem)
      connection.update!(problem: problem)
      connection.problem_site
    end

    it 'names the one its trouble is on, and none where it is on both or the whole shop' do
      expect(connection.problem_site).to be_nil
      connection.feeds.where(key: 'bigl').update_all(problem: 'no_answer')
      expect(site_of('no_answer')).to eq('bigl')
      connection.feeds.update_all(problem: 'no_answer')
      expect(site_of('no_answer')).to be_nil
      expect(site_of('key_refused')).to be_nil
    end

    it 'names the site of the dialogs that cannot be read, or hold a message that was passed over' do
      create(:inclamo_marketplace_thread, connection: connection, site: 'bigl', failures: 1)
      expect(site_of('dialog_unreadable')).to eq('bigl')
      thread = create(:inclamo_marketplace_thread, :read, connection: connection, site: 'prom')
      create(:inclamo_marketplace_message_key, thread: thread, kind: 'skipped', reason: 'passed_over')
      expect(site_of('message_passed_over')).to eq('prom')
      create(:inclamo_marketplace_thread, connection: connection, site: 'prom', failures: 1)
      expect(site_of('dialog_unreadable')).to be_nil
    end

    it 'names none for a platform with one site, or one this version does not know' do
      one_site = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
      one_site.feeds.first.update!(problem: 'no_answer')
      one_site.update!(problem: 'no_answer')
      expect(one_site.problem_site).to be_nil

      one_site.update_columns(platform: 'no-such-market')
      expect(described_class.find(one_site.id).problem_site).to be_nil
    end
  end

  it 'takes its feeds along, and goes with its account' do
    connection = create(:inclamo_marketplace_connection, :with_feeds)
    other = create(:inclamo_marketplace_connection, :with_feeds)

    connection.destroy!
    Account.where(id: other.account_id).delete_all

    expect([described_class.count, Inclamo::MarketplaceFeed.count]).to eq([0, 0])
  end
end
