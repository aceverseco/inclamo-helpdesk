# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

# The one list of fields Meta keeps for the helpdesk's app and a Page. In
# these specs a write replaces it, as it may at Meta.
RSpec.describe Inclamo::Meta::PageSubscription do
  let(:account) { create(:account) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:messages) { MetaAccessStubs::MESSAGES }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def reconcile(page_id = MetaStubs::PAGE_ID, **)
    described_class.reconcile(page_id, **)
  end

  def state(setup)
    setup.reload.values_at(:subscription_status, :subscription_problem)
  end

  def writes
    a_request(:post, subscribed_apps)
  end

  def calls_with(token)
    a_request(:any, subscribed_apps).with(headers: { 'Authorization' => "Bearer #{token}" })
  end

  it 'adds the comments to the private messages and to every field it does not know, and reads the list again' do
    setup = set_up_comments(inbox)
    page = stub_subscription([*messages, 'message_reactions', 'a_field_of_tomorrow'])

    freeze_time do
      reconcile

      expect(page.writes).to contain_exactly(match_array([*messages, 'message_reactions', 'a_field_of_tomorrow', 'feed']))
      expect(page.reads).to eq(2)
      expect(state(setup)).to eq(['active', nil])
      expect(setup.subscription_checked_at).to eq(Time.current)
    end
    proof = OpenSSL::HMAC.hexdigest('SHA256', MetaAccessStubs::APP_SECRET, MetaStubs::PAGE_TOKEN)
    proven = writes.with(headers: { 'Authorization' => "Bearer #{MetaStubs::PAGE_TOKEN}" }) { |request| request.body.include?(proof) }
    expect(proven).to have_been_made.once
  end

  it 'writes nothing when the list is right already' do
    setup = set_up_comments(inbox)
    page = stub_subscription(['feed', *messages.reverse])

    reconcile

    expect(page).to have_attributes(writes: [], reads: 1)
    expect(state(setup)).to eq(['active', nil])
  end

  it 'subscribes a Page the app is not subscribed to at all, and never takes the fields of another app for its own' do
    setup = set_up_comments(inbox)
    page = stub_subscription(nil)

    reconcile

    expect(page.writes).to contain_exactly(match_array([*messages, 'feed']))
    expect(state(setup)).to eq(['active', nil])
  end

  it 'asks for no field for Instagram, only that the app is there' do
    setup = set_up_comments(inbox, network: 'instagram')
    page = stub_subscription(messages)
    reconcile
    expect(page.writes).to eq([])
    expect(state(setup)).to eq(['active', nil])

    page.fields = nil
    reconcile
    expect(page.writes).to contain_exactly(match_array(messages))
    expect(state(setup)).to eq(['active', nil])
  end

  it 'restores the private messages of a Page that nobody set up' do
    page = stub_subscription(messages - ['messages'])

    reconcile

    expect(page.fields).to match_array(messages)
  end

  describe 'a refusal' do
    let!(:page_setup) { set_up_comments(inbox) }
    let!(:instagram_setup) { set_up_comments(inbox, network: 'instagram') }

    it 'of the write is recorded with the Page, while Instagram has what it needs' do
      page = stub_subscription(messages)
      stub_request(:post, subscribed_apps).to_return(status: 403, body: meta_fixture('subscription_refused').to_json)

      reconcile

      expect(state(page_setup)).to eq(%w[failed permission])
      expect(state(instagram_setup)).to eq(['active', nil])
      expect(page.fields).to eq(messages)
      expect(inbox.channel).not_to be_reauthorization_required
    end

    it 'of the reading leaves the list as it is and is recorded with both' do
      { 190 => 'reconnect', 200 => 'permission', 4 => 'rate_limited', 2 => 'unavailable' }.each do |code, problem|
        stub_request(:get, subscribed_apps).to_return(status: 400, body: meta_error(code).to_json)

        reconcile

        expect([page_setup, instagram_setup].map { |setup| state(setup) }).to eq([['failed', problem]] * 2)
      end
      expect(writes).not_to have_been_made
      expect(inbox.channel).not_to be_reauthorization_required
    end

    it 'does not end what comes in when Meta was not heard at all, and is asked about again within the hour' do
      Inclamo::MetaCommentSource.update_all(subscription_status: 'active', subscription_checked_at: 25.hours.ago) # rubocop:disable Rails/SkipsModelValidations
      [[500, 2], [400, 4]].each do |status, code|
        stub_request(:get, subscribed_apps).to_return(status: status, body: meta_error(code).to_json)

        reconcile

        [page_setup, instagram_setup].each do |setup|
          expect(state(setup)).to eq(['active', nil])
          expect(setup).to be_subscription_due
        end
      end
    end

    it 'ends it when Meta refuses, or answers without the comments' do
      active = -> { Inclamo::MetaCommentSource.update_all(subscription_status: 'active') } # rubocop:disable Rails/SkipsModelValidations
      active.call
      stub_request(:get, subscribed_apps).to_return(status: 401, body: meta_error(190).to_json)
      reconcile
      expect(state(page_setup)).to eq(%w[failed reconnect])

      active.call
      stub_subscription(messages)
      stub_request(:post, subscribed_apps).to_return(status: 500, body: meta_error(2).to_json)
      reconcile
      expect(state(page_setup)).to eq(%w[failed unavailable])
      expect(state(instagram_setup)).to eq(['active', nil])
    end

    it 'is what an answer without the fields comes to: they could not be written back' do
      stub_request(:get, subscribed_apps).to_return(status: 200, body: { data: [{ id: MetaAccessStubs::APP_ID, name: 'Example Helpdesk' }] }.to_json)

      reconcile

      expect(state(page_setup)).to eq(%w[failed unavailable])
      expect(writes).not_to have_been_made
    end

    it 'is recorded when Meta took the list and still does not have the comments in it' do
      page = stub_subscription(messages)
      stub_request(:post, subscribed_apps).to_return(status: 200, body: '{"success":true}')

      reconcile

      expect(writes).to have_been_made.once
      expect(page.reads).to eq(2)
      expect(state(page_setup)).to eq(%w[failed unavailable])
      expect(state(instagram_setup)).to eq(['active', nil])
    end

    it 'is recorded when Meta took the list and lost a private message field' do
      page = stub_subscription(messages)
      stub_request(:post, subscribed_apps).to_return do
        page.fields = [*messages, 'feed'] - ['messages']
        { status: 200, body: '{"success":true}' }
      end

      reconcile

      expect(state(page_setup)).to eq(%w[failed unavailable])
    end

    it 'is over with the next try that goes well' do
      page = stub_subscription(messages)
      stub_request(:post, subscribed_apps).to_timeout.then.to_return do |request|
        page.write(request.body)
        { status: 200, body: '{"success":true}' }
      end

      reconcile
      expect(state(page_setup)).to eq(%w[failed unavailable])
      reconcile
      expect(state(page_setup)).to eq(['active', nil])
    end

    it 'is what no time left and no Facebook app come to, without a call' do
      reconcile(deadline: Inclamo::Meta::Deadline.new(0))
      expect(state(page_setup)).to eq(%w[failed unavailable])

      page_setup.update!(subscription_status: 'pending', subscription_problem: nil)
      use_facebook_app(id: nil)
      reconcile
      expect(state(page_setup)).to eq(%w[failed unavailable])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'is logged by its code, without a token or the words of Meta' do
      stub_request(:get, subscribed_apps).to_return(status: 400, body: meta_error(190, subcode: 460).to_json)

      log = everything_logged { reconcile }

      expect(log).to include("Page #{MetaStubs::PAGE_ID} is not in order. Meta: reconnect 190 460")
      expect(log).not_to match(/token-for-specs|Refused for specs|#{MetaAccessStubs::APP_SECRET}/)
    end
  end

  describe 'a Page connected in two accounts' do
    let(:other_account) { create(:account) }
    let!(:other_inbox) { create_page_inbox(other_account, token: 'other-token-for-specs') }

    it 'keeps the comments one of them set up, and is looked after with the token of that one' do
      setup = set_up_comments(inbox)
      page = stub_subscription(messages)

      reconcile

      expect(page.fields).to include('feed')
      expect(state(setup)).to eq(['active', nil])
      expect(calls_with('other-token-for-specs')).not_to have_been_made
    end

    it 'is looked after with the token connected last when none of them set comments up' do
      stub_subscription(messages)

      reconcile

      expect(calls_with('other-token-for-specs')).to have_been_made.once
      expect(calls_with(MetaStubs::PAGE_TOKEN)).not_to have_been_made
    end

    it "is looked after with the other token when Meta refuses the first, and both accounts learn the Page's state" do
      setups = [set_up_comments(inbox), set_up_comments(other_inbox)]
      stub_subscription(messages)
      stub_request(:get, subscribed_apps).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })
                                         .to_return(status: 400, body: meta_error(190).to_json)

      reconcile

      expect(setups.map { |setup| state(setup) }).to eq([['active', nil]] * 2)
    end

    it 'is not asked about again with the other token when Meta is not answering' do
      setups = [set_up_comments(inbox), set_up_comments(other_inbox)]
      stub_request(:any, subscribed_apps).to_return(status: 500, body: meta_error(2).to_json)

      reconcile

      expect(a_request(:any, subscribed_apps)).to have_been_made.once
      expect(setups.map { |setup| state(setup) }).to eq([%w[failed unavailable]] * 2)
    end

    # The newer inbox's token is tried first.
    it 'takes a silence after the refusal of one token for what it is' do
      stub_request(:any, subscribed_apps).to_return(status: 500, body: meta_error(2).to_json)
      stub_request(:any, subscribed_apps).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })
                                         .to_return(status: 401, body: meta_error(190).to_json)
      expect(reconcile).to be(true)

      setups = [inbox, other_inbox].map { |one| set_up_comments(one, subscription_status: 'active') }
      reconcile
      expect(setups.map { |setup| state(setup) }).to eq([['active', nil]] * 2)
      expect(setups).to all(be_subscription_due)
    end

    # As it does a token of another Facebook app.
    it 'goes on to the other token whatever Meta refuses the first with' do
      page = stub_subscription(nil)
      [100, 104].each do |code|
        page.fields = nil
        stub_request(:get, subscribed_apps).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })
                                           .to_return(status: 400, body: meta_error(code).to_json)

        expect(reconcile).to be_falsey
        expect(page.fields).to match_array(messages)
      end
    end

    it 'goes on to the other token when the first cannot be sent' do
      ["two\nlines", ''].each do |token|
        other_inbox.channel.update!(page_access_token: token)
        page = stub_subscription(nil)

        reconcile

        expect(page.fields).to match_array(messages)
      end
    end

    it 'does not take a refusal with an unfamiliar code for a silence' do
      setup = set_up_comments(inbox, subscription_status: 'active')
      stub_request(:get, subscribed_apps).to_return(status: 400, body: meta_error(100).to_json)

      expect(reconcile).to be(false)

      expect(state(setup)).to eq(%w[failed unavailable])
    end

    it 'keeps the comments while one of the two is still offered them' do
      setups = [set_up_comments(inbox, subscription_status: 'active'), set_up_comments(other_inbox, subscription_status: 'active')]
      page = stub_subscription([*messages, 'feed'])

      offering_comments(accounts: other_account.id) { reconcile }

      expect(page.writes).to eq([])
      expect(setups.map { |setup| state(setup) }).to eq([['pending', nil], ['active', nil]])
    end
  end

  describe 'taking the offer back' do
    let!(:setup) { set_up_comments(inbox, subscription_status: 'active') }

    it 'takes the comments alone off the Page, and keeps what was set up' do
      page = stub_subscription([*messages, 'message_reactions', 'feed'])
      saved = setup.reload.attributes.slice('modes', 'activated_at', 'created_at')

      offering_comments(accounts: '') { reconcile }

      expect(page.fields).to match_array([*messages, 'message_reactions'])
      expect(state(setup)).to eq(['pending', nil])
      expect(setup.attributes).to include(saved)
    end

    it 'does the same when the helpdesk no longer takes comments in' do
      page = stub_subscription([*messages, 'feed'])

      offering_comments(receiver: false) { reconcile }

      expect(page.fields).to match_array(messages)
      expect(state(setup)).to eq(['pending', nil])
    end

    it 'stays open while Meta still has them' do
      stub_subscription([*messages, 'feed'])
      stub_request(:post, subscribed_apps).to_return(status: 200, body: '{"success":true}')

      offering_comments(accounts: '') { reconcile }

      expect(state(setup)).to eq(%w[failed unavailable])
    end
  end

  describe 'the lock' do
    let(:key) { "inclamo:meta:subscription:#{MetaStubs::PAGE_ID}" }

    after { Redis::Alfred.delete(key) }

    it 'leaves the Page to whoever is at it, says nothing of its own and looks again later' do
      setup = set_up_comments(inbox)
      Redis::Alfred.set(key, 'someone', nx: true, ex: 60)

      freeze_time do
        expect { reconcile }.to have_enqueued_job(Inclamo::Meta::SubscriptionJob).with(MetaStubs::PAGE_ID).at(20.seconds.from_now)
      end

      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
      expect(state(setup)).to eq(['pending', nil])
      expect(Redis::Alfred.get(key)).to eq('someone')
    end

    it 'is of one Page, held during the calls and let go after a failure too' do
      set_up_comments(inbox)
      held = nil
      stub_request(:get, subscribed_apps).to_return do
        held = Redis::Alfred.get(key)
        raise 'a fault of our own'
      end

      expect { reconcile }.to raise_error('a fault of our own')

      expect(held).to be_present
      expect(Redis::Alfred.get(key)).to be_nil
    end
  end
end
