# frozen_string_literal: true

require 'rails_helper'

# The repair of the Pages' subscriptions in the overlay's schedule
# (custom/config/overlay.rb), read as Sidekiq's own process asks for it.
RSpec.describe 'The schedule of the comments of Pages' do # rubocop:disable RSpec/DescribeClass
  before do
    allow(Sidekiq::Cron).to receive(:configure)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  it 'holds one repair an hour, on the queue of the schedule' do
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    Rails.application.reloader.prepare!

    entry = asked.select { |one| one[:name].start_with?('inclamo_meta_') }.sole
    expect(entry).to eq(name: 'inclamo_meta_subscription_repair_job', cron: '25 * * * *', class: 'Inclamo::Meta::SubscriptionRepairJob',
                        queue: 'scheduled_jobs')
    expect(Sidekiq::Cron::Job.new(entry)).to be_valid
    expect(entry[:class].constantize.new.queue_name).to eq(entry[:queue])
  end
end
