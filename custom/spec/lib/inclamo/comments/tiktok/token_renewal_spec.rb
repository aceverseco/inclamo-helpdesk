# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The sealed tokens of a TikTok account (docs/behavior/social-comments/spec.md,
# "A TikTok account's tokens are renewed, and an ended authorization stops it").
RSpec.describe Inclamo::Comments::Tiktok::TokenRenewal do
  include TiktokCommentsStubs

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let(:soon) { { access_token_expires_at: 2.hours.from_now } }
  let(:comment_account) { connect_tiktok(account, authorization: soon) }
  let(:authorization) { comment_account.authorization }
  let(:seen) { [] }

  def run
    Inclamo::Comments::Tiktok::TokenRefreshJob.perform_now
  end

  it 'keeps the tokens sealed in the table' do
    row = ActiveRecord::Base.connection.select_one("SELECT * FROM inclamo_comment_authorizations WHERE id = #{authorization.id}")

    expect(row.values.join).not_to include(TiktokCommentsStubs::ACCESS_TOKEN)
    expect(row.values.join).not_to include(TiktokCommentsStubs::REFRESH_TOKEN)
  end

  it 'renews a token that runs out within six hours and leaves the others' do
    fresh = connect_tiktok(account, external_id: '-000AnotherAccount').authorization
    authorization
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token', tiktok_grant, seen: seen)

    run

    expect(tiktok_json(seen.sole)).to eq('client_id' => TiktokCommentsStubs::APP_ID, 'client_secret' => TiktokCommentsStubs::APP_SECRET,
                                         'grant_type' => 'refresh_token', 'refresh_token' => TiktokCommentsStubs::REFRESH_TOKEN)
    expect(authorization.reload).to have_attributes(access_token: 'act.new-access-token-for-specs', refresh_token: 'rft.new-refresh-token-for-specs',
                                                    access_token_expires_at: be_within(1.minute).of(1.day.from_now), last_error: nil)
    expect(fresh.reload.access_token).to eq(TiktokCommentsStubs::ACCESS_TOKEN)
  end

  it 'stops the account when TikTok no longer takes the refresh token, erases the tokens, and starts again with a new sign-in' do
    authorization
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 40_107)

    run

    expect(authorization.reload).to have_attributes(access_token: nil, refresh_token: nil, ended_reason: 'authorization_revoked', webhook_since: nil)
    stopped = comment_account.reload
    expect(stopped).to have_attributes(stopped_reason: 'authorization_revoked', subscription: nil, stopped_at: be_within(1.minute).of(Time.current))
    expect(stopped).not_to be_receiving
    # Comments written while only a sign-in was missing open conversations afterwards.
    expect(stopped.started_at).to be_present

    grant = Inclamo::Comments::Tiktok::Token::Grant.new(access_token: 'act.a', refresh_token: 'rft.b', scopes: [], open_id: TiktokCommentsStubs::OPEN_ID)
    authorization.begin!(grant)
    expect(Inclamo::Comments::Connections.sync_record(stopped)).to be_receiving
  end

  it 'stops the account when the year of the refresh token is over, without asking TikTok' do
    authorization.update!(refresh_token_expires_at: 1.minute.ago)

    run

    expect(comment_account.reload.stopped_reason).to eq('authorization_expired')
  end

  it 'leaves the tokens of a store that removed the app alone' do
    authorization.comment_account.account.update!(status: :suspended)

    run

    expect(a_request(:post, %r{/tt_user/oauth2/refresh_token/})).not_to have_been_made
  end

  it 'ends nothing when TikTok does not answer' do
    authorization
    stub_request(:post, %r{/tt_user/oauth2/refresh_token/}).to_timeout

    run

    expect(authorization.reload).to be_live.and(have_attributes(last_error: 'refresh_failed', refresh_token: TiktokCommentsStubs::REFRESH_TOKEN))
    expect(comment_account.reload).to be_receiving
  end

  it 'ends an authorization for an answer that may be about the app itself only when the app is right' do
    authorization
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 40_131)
    stub_tiktok(:get, 'business/webhook/list', {}, code: 40_131)
    run
    expect(authorization.reload).to be_live

    stub_tiktok(:get, 'business/webhook/list', { callback_url: '' })
    run
    expect(authorization.reload).to have_attributes(live?: false, ended_reason: 'authorization_revoked')
  end

  it 'ends nothing for the answer to a wrong secret of the app, by whichever code TikTok gives it' do
    authorization
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 40_101)
    stub_tiktok(:get, 'business/webhook/list', {}, code: 40_101)

    run

    expect(authorization.reload).to be_live.and(have_attributes(refresh_token: TiktokCommentsStubs::REFRESH_TOKEN, last_error: 'refresh_failed'))
    expect(comment_account.reload).to be_receiving
  end

  it 'writes nothing into an authorization that ended while TikTok answered, and gives the new tokens back too' do
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token') do
      Inclamo::CommentAuthorization.find(authorization.id).end!('disconnected')
      tiktok_grant
    end
    stub_tiktok(:post, 'tt_user/oauth2/revoke', {}, seen: seen)

    expect(described_class.call(authorization)).to eq(:ended)

    expect(authorization.reload).to have_attributes(access_token: nil, ended_reason: 'disconnected')
    expect(tiktok_json(seen.sole)).to include('access_token' => 'act.new-access-token-for-specs')
  end

  # The owner signs in again while the renewal with the token before is on its way.
  def sign_in_meanwhile
    grant = Inclamo::Comments::Tiktok::Token::Grant.new(access_token: 'act.of-the-new-sign-in', refresh_token: 'rft.of-the-new-sign-in', scopes: [],
                                                        access_token_expires_at: 1.day.from_now, open_id: TiktokCommentsStubs::OPEN_ID)
    Inclamo::CommentAuthorization.find(authorization.id).begin!(grant)
  end

  it 'leaves a sign-in alone that was made while TikTok refused the token before it' do
    stub_request(:post, %r{/tt_user/oauth2/refresh_token/}).to_return do
      sign_in_meanwhile
      tiktok_answer(code: 40_107)
    end

    described_class.call(authorization)

    expect(authorization.reload).to be_live.and(have_attributes(access_token: 'act.of-the-new-sign-in', refresh_token: 'rft.of-the-new-sign-in'))
    expect(comment_account.reload).to be_receiving
  end

  it 'revokes nothing when a new sign-in took the place of the one it renewed' do
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token') do
      sign_in_meanwhile
      tiktok_grant
    end

    described_class.call(authorization)

    expect(authorization.reload.access_token).to eq('act.of-the-new-sign-in')
  end

  it 'lets the tokens of an account run out that the comments of TikTok are not on for' do
    authorization
    renewal = stub_tiktok(:post, 'tt_user/oauth2/refresh_token', tiktok_grant)

    with_modified_env(INCLAMO_COMMENTS_TIKTOK: 'false') { run }
    with_modified_env(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0') { run }
    expect(renewal).not_to have_been_requested

    run
    expect(renewal).to have_been_requested.once
  end

  it 'does nothing on an installation without the app' do
    authorization
    with_modified_env(TIKTOK_BUSINESS_APP_SECRET: '') { run }

    expect(authorization.reload.access_token).to eq(TiktokCommentsStubs::ACCESS_TOKEN)
  end
end
