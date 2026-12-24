# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

RSpec.describe Inclamo::Meta::SubscriptionRepairJob do
  let(:account) { create(:account) }
  let(:job) { Inclamo::Meta::SubscriptionJob }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  # A setup of a Page of its own.
  def page(number, status:, checked: 1.hour.ago, **facts)
    inbox = create_page_inbox(facts.delete(:account) || account, page_id: number.to_s, instagram_id: "9#{number}")
    set_up_comments(inbox, subscription_status: status, subscription_checked_at: checked, **facts)
  end

  def repaired
    described_class.perform_now
    enqueued_jobs.select { |entry| entry['job_class'] == job.name }.map { |entry| entry['arguments'] }.flatten
  end

  it 'looks at the Pages that are not known to be right, each once, and at no other' do
    page(1, status: 'active')
    page(2, status: 'failed')
    page(3, status: 'pending')
    page(4, status: 'active', checked: 25.hours.ago)
    page(5, status: 'pending', checked: nil)
    twice = page(6, status: 'failed')
    set_up_comments(twice.inbox, network: 'instagram', subscription_status: 'failed')
    create_page_inbox(account, page_id: '7')

    expect(repaired).to match_array(%w[2 3 4 5 6])
  end

  it 'finds the Pages that still send comments nobody is offered any more, until they do not' do
    gone = create(:account)
    page(1, status: 'active', account: gone)
    page(2, status: 'failed', account: gone)
    page(3, status: 'pending', account: gone)
    page(4, status: 'pending', checked: nil, account: gone)
    page(5, status: 'active')

    offering_comments(accounts: account.id) { expect(repaired).to match_array(%w[1 2 4]) }
  end

  it 'finds all of them when the helpdesk no longer takes comments in' do
    page(1, status: 'active')
    page(2, status: 'pending')
    use_facebook_app(secret: nil)

    expect(repaired).to eq(['1'])
  end

  # The operator's way back: the account is taken out of the variable.
  it 'ends the comments of such a Page and keeps its messages' do
    setup = page(MetaStubs::PAGE_ID, status: 'active')
    subscription = stub_subscription([*MetaAccessStubs::MESSAGES, 'feed'])

    offering_comments(accounts: '') { perform_enqueued_jobs(only: job) { described_class.perform_now } }

    expect(subscription.fields).to match_array(MetaAccessStubs::MESSAGES)
    expect(setup.reload.subscription_status).to eq('pending')
    offering_comments(accounts: '') { expect { described_class.perform_now }.not_to have_enqueued_job(job) }
  end
end
