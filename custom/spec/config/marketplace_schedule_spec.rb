# frozen_string_literal: true

require 'rails_helper'

# The entry of custom/config/overlay.rb that has connected shops on marketplaces
# read (Inclamo::Marketplaces::Dispatch).
RSpec.describe 'The marketplace schedule' do # rubocop:disable RSpec/DescribeClass
  let(:configured) { Struct.new(:cron_poll_interval).new(30) }

  before do
    allow(Sidekiq::Cron).to receive(:configure).and_yield(configured)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  def entries
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    Rails.application.reloader.prepare!
    asked
  end

  def dispatch
    entries.select { |entry| entry[:class] == 'Inclamo::Marketplaces::DispatchJob' }
  end

  it 'hands out the lists that are due every thirty seconds' do
    expect(dispatch).to eq([{ name: 'inclamo_marketplace_dispatch_job', cron: '*/30 * * * * *',
                              class: 'Inclamo::Marketplaces::DispatchJob', queue: 'scheduled_jobs' }])
    expect(Sidekiq::Cron::Job.new(dispatch.first)).to be_valid
    expect(dispatch.first[:class].constantize.new.queue_name).to eq('scheduled_jobs')
  end

  it 'comes as often as the end-to-end tests ask, and has the schedule looked at as often' do
    with_modified_env(INCLAMO_MARKETPLACE_POLL_SECONDS: '2', INCLAMO_E2E: '1') do
      expect(dispatch.first[:cron]).to eq('*/2 * * * * *')
      expect(configured.cron_poll_interval).to eq(2)
    end
  end

  it 'takes no notice of that setting anywhere else' do
    with_modified_env(INCLAMO_MARKETPLACE_POLL_SECONDS: '2', INCLAMO_E2E: nil, INCLAMO_SLA_CHECK_SECONDS: nil) do
      expect(dispatch.first[:cron]).to eq('*/30 * * * * *')
      expect(configured.cron_poll_interval).to eq(30)
    end
  end

  it 'leaves the check of SLA targets its own interval' do
    with_modified_env(INCLAMO_MARKETPLACE_POLL_SECONDS: '2', INCLAMO_E2E: '1', INCLAMO_SLA_CHECK_SECONDS: nil) do
      expect(entries.find { |entry| entry[:class] == 'Inclamo::SlaCheckJob' }[:cron]).to eq('* * * * *')
    end
  end
end
