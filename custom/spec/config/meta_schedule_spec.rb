# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/code_loaded_anew')

# What the overlay's schedule (custom/config/overlay.rb) does for the comments
# of Pages, read as Sidekiq's own process asks for it.
RSpec.describe 'The schedule of the comments of Pages' do # rubocop:disable RSpec/DescribeClass
  include CodeLoadedAnew

  before do
    allow(Sidekiq::Cron).to receive(:configure)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  it 'reads new comments every two minutes, looks after the AI\'s work every minute, repairs subscriptions hourly and clears notices daily' do
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    load_code_anew

    entries = asked.select { |one| one[:name].start_with?('inclamo_meta_') }
    expect(entries).to contain_exactly(
      { name: 'inclamo_meta_subscription_repair_job', cron: '25 * * * *', class: 'Inclamo::Meta::SubscriptionRepairJob', queue: 'scheduled_jobs' },
      { name: 'inclamo_meta_comment_refresh_job', cron: '*/2 * * * *', class: 'Inclamo::Meta::CommentRefreshAllJob', queue: 'scheduled_jobs' },
      { name: 'inclamo_meta_comment_event_cleanup_job', cron: '50 3 * * *', class: 'Inclamo::Meta::CommentEventCleanupJob',
        queue: 'scheduled_jobs' },
      { name: 'inclamo_meta_comment_turns_job', cron: '* * * * *', class: 'Inclamo::Meta::CommentTurnsJob', queue: 'scheduled_jobs' }
    )
    entries.each do |entry|
      expect(Sidekiq::Cron::Job.new(entry)).to be_valid
      expect(entry[:class].constantize.new.queue_name).to eq(entry[:queue])
    end
  end
end
