# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

# Chatwoot writes a Page's subscription when a Page is connected and when an
# inbox is deleted, whoever else has the same Page.
RSpec.describe Inclamo::Meta::ConnectedPage do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:job) { Inclamo::Meta::SubscriptionJob }
  let!(:inbox) { create_page_inbox(account) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    allow(Facebook::Messenger::Subscriptions).to receive(:unsubscribe).and_return(true)
  end

  def unsubscribed
    have_received(:unsubscribe)
  end

  def calls_with(token)
    a_request(:get, subscribed_apps).with(headers: { 'Authorization' => "Bearer #{token}" })
  end

  describe 'connecting a Page' do
    it "leaves Chatwoot's own subscription and has the comments of the other account put back after it" do
      set_up_comments(inbox)

      expect { create_page_inbox(other_account, token: 'other-token-for-specs') }.to have_enqueued_job(job).with(MetaStubs::PAGE_ID).once

      expect(Facebook::Messenger::Subscriptions).to have_received(:subscribe)
        .with(access_token: 'other-token-for-specs', subscribed_fields: Inclamo::Meta::PageSubscription::PRIVATE_MESSAGES)
    end

    it 'has nothing done when nobody set comments up' do
      expect { create_page_inbox(other_account) }.not_to have_enqueued_job(job)
    end

    # As the job finds it: Chatwoot has just written its seven fields.
    it 'loses the comments of the other account only until the job has run' do
      setup = set_up_comments(inbox, subscription_status: 'active')
      page = stub_subscription

      perform_enqueued_jobs(only: job) { create_page_inbox(other_account) }

      expect(page.fields).to match_array([*MetaAccessStubs::MESSAGES, 'feed'])
      expect(setup.reload.subscription_status).to eq('active')
    end
  end

  describe 'deleting an inbox' do
    it 'takes the app off the Page with the last one' do
      set_up_comments(inbox)

      expect { inbox.destroy! }.not_to have_enqueued_job(job)

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.with(access_token: MetaStubs::PAGE_TOKEN).once
      expect(Inclamo::MetaCommentSource.count).to eq(0)
    end

    it "leaves another account's inbox its messages, and takes off the comments only the deleted one wanted" do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      set_up_comments(inbox)
      page = stub_subscription([*MetaAccessStubs::MESSAGES, 'feed'])

      perform_enqueued_jobs(only: job) { inbox.destroy! }

      expect(Facebook::Messenger::Subscriptions).not_to unsubscribed
      expect(page.fields).to match_array(MetaAccessStubs::MESSAGES)
      expect(a_request(:post, subscribed_apps).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })).to have_been_made.once
    end

    it "keeps the comments of the other account's" do
      setup = set_up_comments(create_page_inbox(other_account), subscription_status: 'active')
      set_up_comments(inbox)
      page = stub_subscription([*MetaAccessStubs::MESSAGES, 'feed'])

      perform_enqueued_jobs(only: job) { inbox.destroy! }

      expect(page.writes).to eq([])
      expect(setup.reload.subscription_status).to eq('active')
    end

    # Chatwoot stores whatever id of a Page and whatever token it is given.
    it 'takes the app off when Meta does not let the other account have the Page' do
      other = create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_grants('other-token-for-specs', profile_id: '100000000000002')

      # The last is no code Meta's refusal of a token is known by.
      [[401, 190], [403, 200], [400, 100], [400, 104]].each do |status, code|
        stub_request(:get, subscribed_apps).to_return(status: status, body: meta_error(code).to_json)

        expect { inbox.channel.unsubscribe }.not_to have_enqueued_job(job)
      end

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.with(access_token: MetaStubs::PAGE_TOKEN).exactly(4).times
      expect(calls_with('other-token-for-specs')).to have_been_made.times(4)
      expect(calls_with(MetaStubs::PAGE_TOKEN)).not_to have_been_made
      expect(other.channel).not_to be_reauthorization_required
    end

    it 'takes the app off when Meta refuses a token and does not say whose it is, as it does with that of another app' do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_request(:get, subscribed_apps).to_return(status: 403, body: meta_error(210).to_json)
      stub_grants('other-token-for-specs', answer: meta_error(100), status: 400)

      expect { inbox.channel.unsubscribe }.not_to have_enqueued_job(job)

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.once
    end

    it "leaves the app to the Page's own token that may not manage its subscription" do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_request(:get, subscribed_apps).to_return(status: 403, body: meta_error(200).to_json)
      stub_grants('other-token-for-specs', scopes: ['pages_messaging'])

      expect { inbox.channel.unsubscribe }.to have_enqueued_job(job)

      expect(Facebook::Messenger::Subscriptions).not_to unsubscribed
    end

    it 'is not stopped by a token that cannot be sent, and does not take it for one that has the Page' do
      create_page_inbox(other_account, token: "two\nlines")
      create_page_inbox(create(:account), token: '')

      inbox.destroy!

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.with(access_token: MetaStubs::PAGE_TOKEN).once
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'is not stopped by a fault of our own either' do
      allow(Inclamo::Meta::PageSubscription).to receive(:held?).and_raise('a fault with other-token-for-specs in it')

      log = everything_logged { inbox.destroy! }

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.once
      expect(log).to include('it is not known who else has Page')
      expect(log).not_to include('other-token-for-specs')
    end

    it 'leaves the app where it is while Meta does not say whose the Page is' do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_grants('other-token-for-specs', answer: meta_error(2), status: 500)

      [[500, 2], [400, 4]].each do |status, code|
        stub_request(:get, subscribed_apps).to_return(status: status, body: meta_error(code).to_json)
        expect { inbox.channel.unsubscribe }.to have_enqueued_job(job).with(MetaStubs::PAGE_ID)
      end
      stub_request(:get, subscribed_apps).to_timeout
      expect { inbox.channel.unsubscribe }.to have_enqueued_job(job).with(MetaStubs::PAGE_ID)

      expect(Facebook::Messenger::Subscriptions).not_to unsubscribed
    end

    # A limit of calls may be one person's own, whom nobody stops from staying at it.
    it "takes the app off when only the calls of a stranger's token are too many" do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_request(:get, subscribed_apps).to_return(status: 400, body: meta_error(17).to_json)
      stub_grants('other-token-for-specs', type: 'USER')

      expect { inbox.channel.unsubscribe }.not_to have_enqueued_job(job)

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.once
    end

    it 'takes off the comments with the token that goes when the one that stays may not' do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      set_up_comments(inbox)
      page = stub_subscription([*MetaAccessStubs::MESSAGES, 'feed'])
      stub_request(:get, subscribed_apps).with(headers: { 'Authorization' => 'Bearer other-token-for-specs' })
                                         .to_return(status: 403, body: meta_error(200).to_json)
      stub_grants('other-token-for-specs', scopes: ['pages_messaging'])

      perform_enqueued_jobs(only: job) { inbox.destroy! }

      expect(page.fields).to match_array(MetaAccessStubs::MESSAGES)
      expect(Facebook::Messenger::Subscriptions).not_to unsubscribed
    end

    it 'is enough for one of the others to have the Page' do
      create_page_inbox(create(:account), token: 'dead-token-for-specs')
      create_page_inbox(other_account, token: 'other-token-for-specs')
      stub_subscription
      stub_request(:get, subscribed_apps).with(headers: { 'Authorization' => 'Bearer dead-token-for-specs' })
                                         .to_return(status: 401, body: meta_error(190).to_json)

      inbox.destroy!

      expect(Facebook::Messenger::Subscriptions).not_to unsubscribed
    end

    # No setup is left to record it with, and the hourly job goes by those.
    it 'takes off the comments nobody wants also when Meta does not answer at first' do
      create_page_inbox(other_account, token: 'other-token-for-specs')
      set_up_comments(inbox)
      page = stub_subscription([*MetaAccessStubs::MESSAGES, 'feed'])
      answers = [page.answer, nil, nil]
      stub_request(:get, subscribed_apps).to_return do
        answers.any? ? { status: answers.first ? 200 : 500, body: answers.shift || meta_error(2).to_json } : { status: 200, body: page.answer }
      end

      perform_enqueued_jobs(only: job) { inbox.destroy! }

      expect(page.fields).to match_array(MetaAccessStubs::MESSAGES)
    end

    it 'asks for the job only once the inbox is gone for good' do
      stub_subscription
      create_page_inbox(other_account)

      expect do
        ActiveRecord::Base.transaction(requires_new: true) do
          inbox.destroy!
          expect(job).not_to have_been_enqueued
          raise ActiveRecord::Rollback
        end
      end.not_to have_enqueued_job(job)
      expect { Inbox.find(inbox.id).destroy! }.to have_enqueued_job(job).with(MetaStubs::PAGE_ID)
    end

    it 'does not take another Page for the same' do
      create_page_inbox(account, page_id: '100000000000002')

      inbox.destroy!

      expect(Facebook::Messenger::Subscriptions).to unsubscribed.once
    end
  end

  describe 'a new access' do
    it 'has the subscription looked at, also for Instagram alone' do
      inbox.channel.update!(instagram_id: MetaStubs::INSTAGRAM_ID)
      set_up_comments(inbox, network: 'instagram')

      expect { inbox.channel.reauthorized! }.to have_enqueued_job(job).with(MetaStubs::PAGE_ID)
    end

    # The app went with the other account's inbox while this access was dead.
    it 'brings the private messages back when the app is no longer on the Page' do
      page = stub_subscription(nil)

      perform_enqueued_jobs(only: job) { inbox.channel.reauthorized! }

      expect(page.fields).to match_array(MetaAccessStubs::MESSAGES)
    end

    it 'writes nothing when the Page is in order' do
      page = stub_subscription

      perform_enqueued_jobs(only: job) { inbox.channel.reauthorized! }

      expect(page).to have_attributes(writes: [], reads: 1)
    end

    it "still ends Chatwoot's warning" do
      inbox.channel.prompt_reauthorization!

      expect { inbox.channel.reauthorized! }.to change { inbox.channel.reauthorization_required? }.to(false)
    end
  end
end
