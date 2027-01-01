# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')
require Rails.root.join('custom/spec/support/marketplace_filing')

# From the schedule to the message, as the jobs do it.
RSpec.describe Inclamo::Marketplaces::PollJob do
  include_context 'with the test marketplace'
  include_context 'with messages filed'
  include ActiveJob::TestHelper

  let!(:shop) { create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test') }

  it 'reads the shops the dispatcher hands out, behind everything a person waits for' do
    test_market.dialogs.write('101:7', 'Is it in stock?')

    perform_enqueued_jobs(only: [Inclamo::Marketplaces::DispatchJob, described_class]) { Inclamo::Marketplaces::DispatchJob.perform_later }

    expect(filed(shop)).to eq(['Is it in stock?'])
    expect([described_class.new.queue_name, Inclamo::Marketplaces::DispatchJob.new.queue_name]).to eq(%w[scheduled_jobs scheduled_jobs])
  end

  it 'asks nothing for a shop that was stopped after the job was queued' do
    [->(one) { one.disconnect! }, ->(one) { one.refuse! }, ->(one) { one.account.suspended! }, ->(one) { one.inbox.destroy! }].each do |stop|
      one = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'test')
      arguments = [one.id, one.feeds.ids, Time.current]
      stop.call(one)

      described_class.perform_now(*arguments)
    end

    expect(test_market.calls).to be_empty
  end
end
