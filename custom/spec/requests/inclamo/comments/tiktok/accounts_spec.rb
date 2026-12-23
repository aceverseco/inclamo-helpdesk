# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The TikTok accounts in the Comments section's list, and the administrator's
# Connect and Disconnect (capability social-comments).
RSpec.describe 'The TikTok accounts of the Comments section', type: :request do
  include TiktokCommentsStubs

  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }

  around { |example| with_tiktok_comments { example.run } }

  def call(verb, path, user: admin)
    public_send(verb, "/api/v1/accounts/#{account.id}/inclamo/comments/#{path}", headers: user.create_new_auth_token, as: :json)
    response.parsed_body
  end

  it 'offer an administrator to connect one, also before there is any' do
    expect(call(:get, 'accounts')).to include('platforms' => ['tiktok'], 'accounts' => [], 'connectable' => ['tiktok'])
    expect(call(:get, 'accounts', user: agent)).to include('connectable' => [])

    address = URI.parse(call(:post, 'tiktok/connect')['authorize_url'])
    expect(Rack::Utils.parse_query(address.query)).to include(
      'client_key' => TiktokCommentsStubs::APP_ID, 'response_type' => 'code', 'scope' => 'user.info.basic,user.info.username,video.list,comment.list,comment.list.manage',
      'redirect_uri' => 'https://helpdesk.example.com/inclamo/comments/tiktok/callback/', 'state' => a_string_starting_with("#{account.id}.#{admin.id}.")
    )
    expect(address.to_s).to start_with('https://www.tiktok.com/v2/auth/authorize?')
    expect(response.headers['Set-Cookie'].to_s).to include('inclamo_tiktok_comments_connect=', 'path=/inclamo/comments/tiktok/callback', 'httponly', 'samesite=lax')
  end

  it 'are shown without a token' do
    record = connect_tiktok(account)

    expect(call(:get, 'accounts')['accounts'].sole).to include('id' => record.id, 'platform' => 'tiktok', 'name' => 'example.store', 'receiving' => true,
                                                               'direct_inbox_id' => nil, 'inbox_id' => record.inbox_id)
    expect(response.body).not_to match(/act\.|rft\./)
  end

  it 'are disconnected: the tokens are erased, the authorization is given back, and the conversations stay' do
    record = connect_tiktok(account)
    seen = []
    stub_tiktok(:post, 'tt_user/oauth2/revoke', {}, seen: seen)

    body = call(:delete, "tiktok/accounts/#{record.id}")

    expect(body).to include('id' => record.id, 'receiving' => false, 'stopped_reason' => 'disconnected', 'inbox_id' => record.inbox_id)
    expect(tiktok_json(seen.sole)).to include('access_token' => TiktokCommentsStubs::ACCESS_TOKEN)
    expect(record.authorization.reload).to have_attributes(access_token: nil, refresh_token: nil, ended_reason: 'disconnected')
    # Comments written from now on are not made up for: a new connection is a new start.
    expect(record.reload.started_at).to be_nil
  end

  it 'are disconnected here also when TikTok does not answer' do
    record = connect_tiktok(account)
    stub_request(:post, %r{/tt_user/oauth2/revoke/}).to_timeout

    expect(call(:delete, "tiktok/accounts/#{record.id}")).to include('stopped_reason' => 'disconnected')
    expect(record.authorization.reload.access_token).to be_nil
  end

  it 'are disconnected also while the comments of TikTok are off, for the installation or for the account' do
    revoked = stub_tiktok(:post, 'tt_user/oauth2/revoke')

    [{ INCLAMO_COMMENTS_TIKTOK: 'false' }, { INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0' }].each_with_index do |off, number|
      record = connect_tiktok(account, external_id: "-000Account#{number}")
      with_modified_env(off) do
        expect(call(:delete, "tiktok/accounts/#{record.id}", user: agent)).to include('error' => 'forbidden')
        expect(call(:delete, "tiktok/accounts/#{record.id}")).to include('id' => record.id, 'receiving' => false)
      end
      expect(response).to have_http_status(:ok)
      expect(record.authorization.reload).to have_attributes(access_token: nil, refresh_token: nil, ended_reason: 'disconnected')
    end
    expect(revoked).to have_been_requested.twice
  end

  it 'have TikTok asked where its events go when they are checked again, once a minute at most' do
    record = connect_tiktok(account, subscription: 'refused', subscription_error: 'webhook_elsewhere')
    asked = stub_tiktok(:get, 'business/webhook/list', { callback_url: 'https://helpdesk.example.com/inclamo/comments/tiktok/webhook' })

    expect(call(:post, "accounts/#{record.id}/recheck")).to include('subscription' => 'subscribed', 'subscription_error' => nil)

    record.reload.update!(subscription: 'refused', subscription_error: 'webhook_elsewhere')
    call(:post, "accounts/#{record.id}/recheck")
    expect(asked).to have_been_requested.once
  end

  it 'are turned off and on like any other account' do
    record = connect_tiktok(account)
    patch "/api/v1/accounts/#{account.id}/inclamo/comments/accounts/#{record.id}", headers: admin.create_new_auth_token, params: { enabled: false }, as: :json
    expect(response.parsed_body).to include('enabled' => false, 'receiving' => false)

    patch "/api/v1/accounts/#{account.id}/inclamo/comments/accounts/#{record.id}", headers: admin.create_new_auth_token, params: { enabled: true }, as: :json
    expect(response.parsed_body).to include('enabled' => true, 'receiving' => true)
    expect(record.authorization.reload).to be_live
  end

  it "are connected and disconnected by administrators of their own account only" do
    record = connect_tiktok(account)
    of_another = connect_tiktok(create(:account), external_id: '-000AnotherAccount')

    expect(call(:post, 'tiktok/connect', user: agent)).to include('error' => 'forbidden')
    expect(call(:delete, "tiktok/accounts/#{record.id}", user: agent)).to include('error' => 'forbidden')
    call(:delete, "tiktok/accounts/#{of_another.id}")
    expect(response).to have_http_status(:not_found)
    expect(of_another.authorization.reload).to be_live
  end

  it 'are not offered without the app at TikTok or its secret' do
    %i[TIKTOK_BUSINESS_APP_ID TIKTOK_BUSINESS_APP_SECRET INCLAMO_COMMENTS_TIKTOK].each do |name|
      with_modified_env(name => '') do
        expect(call(:post, 'tiktok/connect')).to include('error' => 'comments_off')
        expect(call(:get, 'accounts')).to include('error' => 'comments_off')
      end
    end
  end

  it 'are not connected while the installation cannot seal a token' do
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

    expect(call(:post, 'tiktok/connect')).to include('error' => 'tiktok_encryption_missing')
  end
end
