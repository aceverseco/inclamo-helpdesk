# frozen_string_literal: true

require 'rails_helper'

# The jobs of the Comments section in the overlay's schedule
# (custom/config/overlay.rb), read as Sidekiq's own process asks sidekiq-cron
# for them.
RSpec.describe 'The schedule of the Comments section' do # rubocop:disable RSpec/DescribeClass
  before do
    allow(Sidekiq::Cron).to receive(:configure)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  let(:entries) do
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    Rails.application.reloader.prepare!
    asked.select { |entry| entry[:name].start_with?('inclamo_comments_') }
  end

  it "holds the check of the connected accounts, the reading of comments and the end of the agent's turns, each once, on the queue of the schedule" do
    expect(entries.map { |entry| entry.values_at(:name, :cron, :class) }).to contain_exactly(
      ['inclamo_comments_connections_job', '*/5 * * * *', 'Inclamo::Comments::SyncConnectionsJob'],
      ['inclamo_comments_poll_job', '2-59/5 * * * *', 'Inclamo::Comments::PollJob'],
      ['inclamo_comments_agent_job', '* * * * *', 'Inclamo::Comments::Agent::SettleJob']
    )
    entries.each do |entry|
      expect(Sidekiq::Cron::Job.new(entry)).to be_valid
      expect(entry[:class].constantize.new.queue_name).to eq(entry[:queue])
    end
  end

  it 'gives jobs that do nothing while comments are off' do
    with_modified_env(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil) do
      expect { [Inclamo::Comments::SyncConnectionsJob, Inclamo::Comments::PollJob, Inclamo::Comments::Agent::SettleJob].each(&:perform_now) }.not_to have_enqueued_job
    end
  end
end
