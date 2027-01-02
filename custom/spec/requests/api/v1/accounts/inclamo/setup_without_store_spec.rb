# frozen_string_literal: true

require 'rails_helper'

# Setup of an account made for a website, which has no store (capability
# account-without-store). Setup of every other account is in setup_spec.rb.
RSpec.describe 'Helpdesk setup without a store', type: :request do
  let(:made) do
    Inclamo::Provisioning::WebsiteAccountForProvedEmail
      .new(email: 'owner@example.test', website_url: 'https://example.com', language: 'en', made_via: 'operator').call
  end
  let(:account) { made.account }
  let(:inbox) { account.inboxes.sole }
  let(:path) { "/api/v1/accounts/#{account.id}/inclamo/setup" }
  let(:headers) { made.user.create_new_auth_token }

  def overview
    get path, headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def complete(**said)
    post "#{path}/complete", params: said, headers: headers, as: :json
    response.parsed_body
  end

  it 'needs a channel only, and gives the website chat the account was made with' do
    expect(overview).to include(
      'without_store' => true, 'checks' => { 'channels' => true }, 'ready' => true, 'complete' => false, 'store' => nil,
      'channels' => [{ 'id' => inbox.id, 'name' => inbox.name }], 'ai_connected' => false,
      'website' => { 'inbox_id' => inbox.id, 'address' => 'https://example.com', 'website_token' => inbox.channel.website_token }
    )
    expect(Inclamo::SetupState.count).to eq(0)
  end

  it 'is finished with that channel, and stays finished' do
    complete

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('complete' => true, 'checks' => { 'channels' => true })
    expect(overview['complete']).to be(true)
  end

  it 'gives the oldest website inbox, with its address of now, and the next one when it is deleted' do
    first = inbox
    second = create(:channel_widget, account: account, website_url: 'https://shop.example.com').inbox
    first.channel.update!(website_url: 'https://www.example.com')
    expect(overview['website']).to include('inbox_id' => first.id, 'address' => 'https://www.example.com')

    first.destroy!

    expect(overview['website'])
      .to eq('inbox_id' => second.id, 'address' => 'https://shop.example.com', 'website_token' => second.channel.website_token)
  end

  it 'gives no address for an account without a site, and the site once the team names one' do
    with_modified_env(FRONTEND_URL: 'https://helpdesk.example.test') do
      ['https://helpdesk.example.test', 'https://instagram.com/candles'].each do |address|
        inbox.channel.update!(website_url: address)
        expect(overview['website']).to eq('inbox_id' => inbox.id, 'address' => nil, 'website_token' => inbox.channel.website_token)
      end

      inbox.channel.update!(website_url: 'https://candles.example')
      expect(overview['website']).to include('address' => 'https://candles.example')
    end
  end

  it 'gives the address in the letters people write it with' do
    inbox.channel.update!(website_url: 'https://xn--80aairftm.xn--j1amh')
    expect(overview['website']).to include('address' => 'https://магазин.укр')
  end

  it 'gives no website inbox when the only one is deleted, and another channel is enough' do
    inbox.destroy!
    expect(overview).to include('website' => nil, 'checks' => { 'channels' => false }, 'ready' => false)

    create(:channel_api, account: account)

    expect(overview).to include('website' => nil, 'checks' => { 'channels' => true }, 'ready' => true)
    expect(complete['complete']).to be(true)
  end

  it 'cannot be finished without a channel by a request sent straight to the server' do
    inbox.destroy!

    expect(complete(channels: true, store: true, without_store: true)).to include('error' => 'setup_incomplete', 'complete' => false)
    expect(response).to have_http_status(:conflict)
    expect(Inclamo::SetupState.count).to eq(0)
  end

  it 'does not take the AI\'s phone inbox for a channel' do
    inbox.destroy!
    phone = create(:channel_api, account: account).inbox
    create(:inclamo_ai_connection, account: account, phone_inbox: phone)

    expect(overview).to include('checks' => { 'channels' => false }, 'channels' => [], 'ai_connected' => true)
    complete
    expect(response).to have_http_status(:conflict)
  end

  it 'needs all four things once the account has a store, although it was finished before' do
    expect(complete['complete']).to be(true)
    connection = create(:inclamo_shopify_connection, account: account)

    expect(overview).to include(
      'without_store' => false, 'website' => nil, 'ready' => false, 'complete' => false,
      'checks' => { 'store' => true, 'channels' => true, 'staff' => false, 'ai' => false }
    )
    complete
    expect(response).to have_http_status(:conflict)

    connection.update!(status: 'broken')
    expect(overview).to include('without_store' => false, 'checks' => include('store' => false))
  end

  it 'is complete with a store once everything is there' do
    create(:inclamo_shopify_connection, account: account)
    %w[staff ai].each do |step|
      patch path, params: { step: step, digest: overview['review_digests'][step] }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
    end

    expect(complete).to include('complete' => true, 'without_store' => false)
  end

  it 'refuses an agent' do
    agent = create(:user, account: account, role: :agent)

    get path, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:forbidden)
    post "#{path}/complete", headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it 'says of every other account that it is not one, and gives it no website inbox' do
    other = create(:account)
    create(:inbox, account: other)
    admin = create(:user, account: other, role: :administrator)

    get "/api/v1/accounts/#{other.id}/inclamo/setup", headers: admin.create_new_auth_token, as: :json

    expect(response.parsed_body).to include(
      'without_store' => false, 'website' => nil, 'checks' => { 'store' => false, 'channels' => true, 'staff' => false, 'ai' => false }
    )
  end
end
