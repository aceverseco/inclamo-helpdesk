# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The installation's switches of comments (docs/social-comments.md).
RSpec.describe Inclamo::Comments do
  include MetaCommentsStubs

  it 'is off on an installation that says nothing' do
    with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil, INCLAMO_COMMENTS_TRIAL_ACCOUNTS: nil) do
      expect(described_class.platforms).to eq([])
      expect(described_class.offered_to?(1, 'facebook')).to be(false)
      expect(described_class.permissions_for(1)).to eq([])
    end
  end

  it 'turns each platform on by its own switch' do
    with_comments_on(INCLAMO_COMMENTS_INSTAGRAM: 'false') { expect(described_class.platforms).to eq(['facebook']) }
    with_comments_on(INCLAMO_COMMENTS_FACEBOOK: 'off', INCLAMO_COMMENTS_INSTAGRAM: '1') { expect(described_class.platforms).to eq(['instagram']) }
    with_comments_on { expect(described_class.enabled?('another')).to be(false) }
  end

  # The library that takes Messenger's webhooks accepts unsigned events then.
  it "stays off without the Meta app's id or its secret" do
    with_comments_on(FB_APP_SECRET: nil) { expect(described_class.platforms).to eq([]) }
    with_comments_on(FB_APP_ID: nil) { expect(described_class.platforms).to eq([]) }
  end

  it "offers comments, and asks Meta's permissions for them, only to the accounts on the list" do
    with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '7, 12,nonsense') do
      expect(described_class.trial_accounts).to eq([7, 12])
      expect([7, 12, 13].map { |id| described_class.offered_to?(id, 'facebook') }).to eq([true, true, false])
      expect(described_class.permissions_for(7)).to eq(%w[pages_read_user_content pages_manage_engagement instagram_manage_comments
                                                          instagram_manage_engagement])
      expect(described_class.permissions_for(13)).to eq([])
    end
    with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: nil) { expect(described_class.listed?(7)).to be(false) }
    with_comments_on { expect(described_class.listed?(7)).to be(true) }
  end

  it 'asks the permissions of the platforms that are on only' do
    with_comments_on(INCLAMO_COMMENTS_INSTAGRAM: nil) do
      expect(described_class.permissions_for(7)).to eq(%w[pages_read_user_content pages_manage_engagement])
    end
  end

  it 'calls Meta itself unless the end-to-end environment names a stand-in' do
    with_comments_on(INCLAMO_META_GRAPH_URL: 'http://stand-in:4000', INCLAMO_E2E: nil) do
      expect(described_class.graph_base_url).to eq('https://graph.facebook.com')
    end
    with_comments_on(INCLAMO_META_GRAPH_URL: 'http://stand-in:4000', INCLAMO_E2E: '1') do
      expect(described_class.graph_base_url).to eq('http://stand-in:4000')
    end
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
    reasons = %w[comments_off not_implemented forbidden unsupported comment_deleted comment_hidden own_comment already_hidden not_hidden already_liked
                 not_liked private_message_sent private_message_too_late text_missing text_too_long platform_refused permission_missing page_sign_in
                 page_not_connected platform_busy platform_unreachable outcome_unknown not_receiving not_comments not_connected connection_broken
                 product_not_found]
    missing = %i[en uk].flat_map { |locale| reasons.reject { |reason| I18n.exists?("inclamo.comments.errors.#{reason}", locale) } }

    expect(missing).to eq([])
  end
end
