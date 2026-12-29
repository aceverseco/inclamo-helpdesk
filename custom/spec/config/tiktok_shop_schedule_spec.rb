# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/code_loaded_anew')

# The TikTok Shop jobs in the overlay's schedule (custom/config/overlay.rb),
# read as Sidekiq's own process asks sidekiq-cron for them.
RSpec.describe 'The TikTok Shop schedule' do # rubocop:disable RSpec/DescribeClass
  include CodeLoadedAnew

  before do
    allow(Sidekiq::Cron).to receive(:configure)
    allow(Sidekiq::Cron::Job).to receive_messages(load_from_hash!: nil, load_from_hash: nil, destroy: nil)
  end

  let(:entries) do
    asked = []
    allow(Sidekiq).to receive(:server?).and_return(true)
    allow(Sidekiq::Cron::Job).to receive(:create) { |entry| asked << entry }
    load_code_anew
    asked.select { |entry| entry[:name].start_with?('inclamo_tiktok_shop_') }
  end

  it 'holds the reconcile, token refresh and catalog jobs, each once, on the queue of the schedule' do
    expect(entries.map { |entry| entry.values_at(:name, :cron, :class) }).to contain_exactly(
      ['inclamo_tiktok_shop_reconcile_job', '*/10 * * * *', 'Inclamo::TiktokShop::ReconcileJob'],
      ['inclamo_tiktok_shop_token_refresh_job', '15 * * * *', 'Inclamo::TiktokShop::TokenRefreshJob'],
      ['inclamo_tiktok_shop_catalog_sync_job', '30 2 * * *', 'Inclamo::TiktokShop::CatalogSyncJob']
    )
    entries.each do |entry|
      expect(Sidekiq::Cron::Job.new(entry)).to be_valid
      expect(entry[:class].constantize.new.queue_name).to eq(entry[:queue])
    end
  end

  it 'gives jobs that do nothing on an installation without the TikTok Shop app' do
    with_modified_env(TIKTOK_SHOP_APP_KEY: nil) do
      [Inclamo::TiktokShop::ReconcileJob, Inclamo::TiktokShop::TokenRefreshJob, Inclamo::TiktokShop::CatalogSyncJob].each do |job|
        expect(job.perform_now).to be_nil
      end
      expect(Inclamo::TiktokShop::InboundJob.perform_now({ 'type' => 14 })).to be_nil
    end
  end
end
