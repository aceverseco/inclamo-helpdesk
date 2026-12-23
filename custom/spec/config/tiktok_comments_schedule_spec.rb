# frozen_string_literal: true

require 'rails_helper'

# The jobs of the comments under TikTok videos in the overlay's schedule
# (custom/config/overlay.rb), read as Sidekiq's own process asks sidekiq-cron
# for them.
RSpec.describe 'The schedule of the comments under TikTok videos' do # rubocop:disable RSpec/DescribeClass
  before do
    allow(Sidekiq::Cron).to receive(:configure)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  let(:entries) do
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    Rails.application.reloader.prepare!
    asked.select { |entry| entry[:name].start_with?('inclamo_tiktok_comments_') }
  end

  it 'holds the renewal of tokens, the address of the events and the check of replies, each once, on the queue of the schedule' do
    expect(entries.map { |entry| entry.values_at(:name, :cron, :class) }).to contain_exactly(
      ['inclamo_tiktok_comments_token_job', '*/30 * * * *', 'Inclamo::Comments::Tiktok::TokenRefreshJob'],
      ['inclamo_tiktok_comments_webhook_job', '20 * * * *', 'Inclamo::Comments::Tiktok::WebhookJob'],
      ['inclamo_tiktok_comments_replies_job', '4-59/5 * * * *', 'Inclamo::Comments::Tiktok::SuppressedRepliesJob']
    )
    entries.each do |entry|
      expect(Sidekiq::Cron::Job.new(entry)).to be_valid
      expect(entry[:class].constantize.new.queue_name).to eq(entry[:queue])
    end
  end

  it 'gives jobs that ask TikTok nothing on an installation without its app' do
    entries.each { |entry| expect { entry[:class].constantize.perform_now }.not_to raise_error }
  end
end
