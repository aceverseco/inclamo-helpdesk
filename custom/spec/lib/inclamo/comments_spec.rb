# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The installation's switches of comments (docs/social-comments.md).
RSpec.describe Inclamo::Comments do
  include MetaCommentsStubs

  it 'is off on an installation that says nothing' do
    with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: nil) do
      expect(described_class.platforms).to eq([])
      expect(described_class.offered_to?(1, 'facebook')).to be(false)
    end
  end

  # The library that takes Messenger's webhooks accepts unsigned events then.
  it "stays off without the Meta app's id or its secret" do
    with_comments_on(FB_APP_SECRET: nil) { expect(described_class.platforms).to eq([]) }
    with_comments_on(FB_APP_ID: nil) { expect(described_class.platforms).to eq([]) }
    with_comments_on { expect([described_class.platforms, described_class.enabled?('another')]).to eq([%w[facebook instagram], false]) }
  end

  it 'offers the comments of Facebook and Instagram to the accounts that may set them up' do
    with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: '7, 12,nonsense') do
      expect(described_class.accounts_of('facebook')).to eq([7, 12])
      expect([7, 12, 13].map { |id| described_class.offered_to?(id, 'facebook') }).to eq([true, true, false])
      expect([7, 13].map { |id| described_class.platforms_for(id) }).to eq([%w[facebook instagram], []])
    end
    with_comments_on { expect(described_class.accounts_of('instagram')).to eq(:all) }
  end

  it "has TikTok beside them with a switch and a list of its own" do
    tiktok = { INCLAMO_COMMENTS_TIKTOK: '1', INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '13', TIKTOK_BUSINESS_APP_ID: 'app', TIKTOK_BUSINESS_APP_SECRET: 'secret' }

    with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: '7', **tiktok) do
      expect(described_class.platforms).to eq(%w[facebook instagram tiktok])
      expect([7, 13, 14].map { |id| described_class.platforms_for(id) }).to eq([%w[facebook instagram], %w[tiktok], []])
    end
    with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: nil, **tiktok) { expect(described_class.platforms).to eq(%w[tiktok]) }
    with_comments_on(**tiktok, INCLAMO_COMMENTS_TIKTOK: 'off') { expect(described_class.platforms).to eq(%w[facebook instagram]) }
  end

  it 'tells a failed call to the platform to the person who asked' do
    told = lambda do |error|
      refused = described_class::NotAllowed.of(error)
      [refused.code, refused.reason, refused.http_status]
    end
    errors = described_class::Error

    expect(told.call(errors::Timeout.new)).to eq(['outcome_unknown', nil, :bad_gateway])
    expect(told.call(errors::InvalidResponse.new)).to eq(['outcome_unknown', nil, :bad_gateway])
    expect(told.call(errors::Unreachable.new).first).to eq('platform_unreachable')
    expect(told.call(errors::Refused.new(code: 100, reason: 'Not yours'))).to eq(['platform_refused', 'Not yours', :unprocessable_entity])
    expect([errors::PermissionMissing, errors::Unauthorized, errors::Throttled, errors::NotConfigured, errors::NotFound].map { |one| told.call(one.new).first })
      .to eq(%w[permission_missing page_sign_in platform_busy page_not_connected platform_refused])
  end

  it 'has words in English and Ukrainian for every reason an action is refused' do
    reasons = %w[comments_off forbidden unsupported comment_deleted comment_hidden own_comment already_hidden not_hidden already_liked
                 not_liked private_message_sent private_message_too_late text_missing text_too_long platform_refused permission_missing page_sign_in
                 page_not_connected platform_busy platform_unreachable outcome_unknown not_receiving not_comments not_connected connection_broken
                 product_not_found]
    missing = %i[en uk].flat_map { |locale| reasons.reject { |reason| I18n.exists?("inclamo.comments.errors.#{reason}", locale) } }

    expect(missing).to eq([])
  end
end
