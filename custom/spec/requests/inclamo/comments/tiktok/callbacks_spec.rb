# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# Connecting a TikTok account for its comments (docs/behavior/social-comments/
# spec.md, "A TikTok account is connected by its owner"): an administrator
# presses Connect, the owner authorizes the app on TikTok's page, and TikTok
# sends the browser back with the code and the state.
RSpec.describe "The return from TikTok's authorization page", type: :request do
  include TiktokCommentsStubs
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:section) { "/app/accounts/#{account.id}/comments" }
  let(:seen) { [] }
  let(:record) { Inclamo::CommentAccount.find_by(platform: 'tiktok', external_id: TiktokCommentsStubs::OPEN_ID) }

  around { |example| with_tiktok_comments { example.run } }

  before do
    stub_tiktok(:post, 'tt_user/oauth2/token', tiktok_grant, seen: seen)
    stub_tiktok(:get, 'business/get', { username: 'example.store', display_name: 'Example Store' })
  end

  # The state of the authorization address; the session keeps the cookie.
  def press_connect(user = admin, of: account)
    post "/api/v1/accounts/#{of.id}/inclamo/comments/tiktok/connect", headers: user.create_new_auth_token, as: :json
    Rack::Utils.parse_query(URI.parse(response.parsed_body['authorize_url']).query)['state']
  end

  def come_back(**params)
    get '/inclamo/comments/tiktok/callback/', params: params
    return response.status unless response.redirect?

    location = URI.parse(response.location)
    [location.path, Rack::Utils.parse_query(location.query)['tiktok']]
  end

  it "makes the account with an inbox of its own for the administrators, and goes back to the section" do
    create(:user, account: account, role: :agent)
    state = press_connect

    expect(come_back(code: 'code-for-specs', state: state)).to eq([section, 'connected'])

    expect(tiktok_json(seen.sole)).to eq('client_id' => TiktokCommentsStubs::APP_ID, 'client_secret' => TiktokCommentsStubs::APP_SECRET,
                                         'grant_type' => 'authorization_code', 'auth_code' => 'code-for-specs',
                                         'redirect_uri' => 'https://helpdesk.example.com/inclamo/comments/tiktok/callback/')
    expect(record).to have_attributes(account: account, name: 'example.store', receiving?: true, started_at: be_within(1.minute).of(Time.current))
    expect(record.inbox.members).to eq([admin])
    expect(record.inbox.channel.additional_attributes).to include('inclamo_channel' => 'tiktok_comment')
    expect(record.authorization).to have_attributes(live?: true, scopes: Inclamo::Comments::Tiktok::SCOPES, access_token: 'act.new-access-token-for-specs')
    expect(Inclamo::Comments::Tiktok::WebhookJob).to have_been_enqueued
    expect(response.headers).to include('Cache-Control' => 'no-store', 'Referrer-Policy' => 'no-referrer')
  end

  it 'takes a state once, and only from the browser that pressed Connect' do
    state = press_connect
    come_back(code: 'code-for-specs', state: state)
    expect(come_back(code: 'code-for-specs', state: state)).to eq([section, 'expired'])

    other = press_connect
    cookies.delete('inclamo_tiktok_comments_connect')
    expect(come_back(code: 'code-for-specs', state: other)).to eq([section, 'expired'])
    expect(seen.size).to eq(1)
  end

  it 'sends a state it did not make nowhere, and uses nothing up for a link checker' do
    expect(come_back(code: 'code-for-specs', state: 'x')).to eq(400)
    expect(response.body).to include('Open the helpdesk')

    state = press_connect
    head '/inclamo/comments/tiktok/callback/', params: { code: 'code-for-specs', state: state }
    expect(come_back(code: 'code-for-specs', state: state)).to eq([section, 'connected'])
  end

  it 'makes nothing when the owner declines, or leaves out a permission the section needs' do
    expect(come_back(error: 'access_denied', state: press_connect)).to eq([section, 'denied'])

    stub_tiktok(:post, 'tt_user/oauth2/token', tiktok_grant(scope: 'user.info.basic,video.list,comment.list'))
    expect(come_back(code: 'code-for-specs', state: press_connect)).to eq([section, 'permissions_missing'])
    expect(record).to be_nil
  end

  it 'tells a code TikTok refuses from TikTok being away' do
    stub_tiktok(:post, 'tt_user/oauth2/token', {}, code: 40_110)
    expect(come_back(code: 'code-for-specs', state: press_connect)).to eq([section, 'authorization_failed'])

    stub_request(:post, %r{/tt_user/oauth2/token/}).to_timeout
    expect(come_back(code: 'code-for-specs', state: press_connect)).to eq([section, 'tiktok_unavailable'])
  end

  it 'refuses somebody who is no administrator any more' do
    state = press_connect
    account.account_users.find_by(user_id: admin.id).update!(role: :agent)

    expect(come_back(code: 'code-for-specs', state: state)).to eq([section, 'forbidden'])
    expect(seen).to be_empty
  end

  it 'keeps a TikTok account with the first store that connected it' do
    first = connect_tiktok(create(:account))

    expect(come_back(code: 'code-for-specs', state: press_connect)).to eq([section, 'connected_elsewhere'])

    expect(record).to eq(first)
    expect(record.authorization.access_token).to eq(TiktokCommentsStubs::ACCESS_TOKEN)
    expect(account.inboxes).to be_empty
  end

  it 'goes on in the same inbox when the store connects it again' do
    before = connect_tiktok(account)
    before.authorization.end!('authorization_revoked')
    inbox = before.reload.inbox

    expect(come_back(code: 'code-for-specs', state: press_connect)).to eq([section, 'connected'])

    expect(record).to have_attributes(id: before.id, inbox: inbox, receiving?: true, stopped_reason: nil)
  end

  it 'is not there without the app at TikTok, or while its comments are off' do
    [{ TIKTOK_BUSINESS_APP_ID: '' }, { INCLAMO_COMMENTS_TIKTOK: 'false' }].each do |off|
      with_modified_env(off) { expect(come_back(code: 'code-for-specs', state: 'x')).to eq(404) }
    end
  end
end
