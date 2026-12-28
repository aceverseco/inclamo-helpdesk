# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_sign_in')

# Starting to connect an account that signs in at its platform (capability
# olx-connection), with OLX as the platform.
RSpec.describe 'Marketplace authorizations', type: :request do
  include_context 'with OLX to sign in at'

  let(:cookie) { Inclamo::Marketplaces::AuthorizationState::COOKIE }

  def refusal(**)
    press_button(**)
    [response.status, response.parsed_body['error'], response.parsed_body['message']]
  end

  # Ours alone: the answer sets other cookies too, with attributes of their own.
  def given_cookie
    Array(response.headers['Set-Cookie']).flat_map { |line| line.split("\n") }.find { |line| line.start_with?("#{cookie}=") }
  end

  it "answers the address of OLX's page, and gives this browser a cookie only the return gets" do
    url = press_button(country: 'ua')

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.keys).to eq(['authorize_url'])
    expect(url).to start_with('https://www.olx.ua/oauth/authorize/?client_id=200001&response_type=code&scope=')
    expect(Rack::Utils.parse_query(URI.parse(url).query)).to include('redirect_uri' => 'https://helpdesk.example.com/inclamo/olx/callback')
    expect(given_cookie).to match(/; path=#{Regexp.escape('/inclamo/olx/callback')};/i).and match(/; httponly/i).and match(/; samesite=lax/i)
    expect("#{response.body} #{given_cookie}").not_to include(olx_secret)
    expect(a_request(:any, /olx/)).not_to have_been_made
  end

  it 'gives a cookie for https alone where the helpdesk is on it' do
    press_button
    expect(given_cookie).not_to match(/; secure/i)

    https!
    press_button
    expect(given_cookie).to match(/; secure/i)
  end

  it 'needs no country while there is one' do
    expect(press_button).to be_present
    expect(press_button(country: nil)).to be_present
  end

  it 'refuses a country without an application before anybody is sent to OLX' do
    expect(refusal(country: 'pl')).to eq([422, 'country_not_offered', 'OLX of this country is not offered here.'])
    expect(response.parsed_body).not_to have_key('authorize_url')
    expect(given_cookie).to be_nil
  end

  it 'refuses a platform that is not offered, has no application or asks for a key' do
    not_offered = [422, 'platform_not_offered']

    with_modified_env(INCLAMO_MARKETPLACES: 'prom') { expect(refusal.first(2)).to eq(not_offered) }
    with_modified_env(OLX_UA_CLIENT_SECRET: nil) { expect(refusal.first(2)).to eq(not_offered) }
    ['prom', 'no-such-market', nil].each { |platform| expect(refusal(platform: platform).first(2)).to eq(not_offered) }
  end

  it 'refuses an installation that cannot keep the access encrypted' do
    allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

    expect(refusal.first(2)).to eq([422, 'encryption_missing'])
  end

  it 'words a refusal in the language of the account' do
    account.update!(locale: 'uk')

    expect(refusal(country: 'pl').last).to eq('OLX цієї країни тут недоступний.')
  end

  it 'signs a connection of the account in again, whatever its status, and finds no other' do
    ours = create(:inclamo_marketplace_connection, :signed_in, :with_inbox, account: account)
    foreign = create(:inclamo_marketplace_connection, :signed_in)
    keyed = create(:inclamo_marketplace_connection, account: account)

    [-> {}, -> { ours.refuse! }, -> { ours.disconnect! }].each do |change|
      change.call
      expect(press_button(connection_id: ours.id)).to be_present
    end
    [foreign.id, keyed.id, 0, 'x', { a: 1 }].each do |id|
      press_button(connection_id: id)
      expect(response).to have_http_status(:not_found), id.inspect
    end
  end

  it 'is for administrators of an account in use' do
    agent = create(:user, account: account, role: :agent)
    expect(refusal(user: agent)).to eq([403, 'forbidden', 'Only an administrator can see and change the connected marketplace shops.'])
    press_button(user: create(:user, account: create(:account), role: :administrator))
    expect(response).to have_http_status(:unauthorized)
    post authorizations, params: { platform: 'olx' }, as: :json
    expect(response).to have_http_status(:unauthorized)

    account.update!(status: :suspended)
    press_button
    expect(response).to have_http_status(:unauthorized)
    expect(given_cookie).to be_nil
  end

  describe 'the list of connections' do
    def ask(method, path = '', **params)
      public_send(method, "#{connections}#{path}", params: params.presence, headers: admin.create_new_auth_token, as: :json)
      response.parsed_body
    end

    it 'names OLX with its countries and without a form, and the country of each connection' do
      olx = create(:inclamo_marketplace_connection, :signed_in, :with_inbox, account: account)
      create(:inclamo_marketplace_connection, account: account)

      body = ask(:get)

      expect(body['platforms'].first).to eq('key' => 'olx', 'title' => 'OLX', 'offered' => true, 'counterpart' => 'buyer', 'oauth' => true,
                                            'credential_fields' => [], 'countries' => [{ 'code' => 'ua', 'title' => 'OLX.ua' }])
      expect(body['platforms'].second).not_to have_key('countries')
      expect(body['connections'].pluck('platform', 'country', 'credential_expires_on')).to eq([['olx', 'ua', nil], ['prom', nil, nil]])
      expect(body.to_json).not_to match(/#{olx.credentials.values.join('|')}|#{olx.credential_digest}|#{olx_secret}|200001/)
    end

    it 'has no country to offer where the application is gone, for the connections that are left' do
      create(:inclamo_marketplace_connection, :signed_in, account: account)

      with_modified_env(OLX_UA_CLIENT_ID: nil) do
        expect(ask(:get)['platforms'].first).to include('key' => 'olx', 'offered' => false, 'countries' => [])
      end
    end

    it 'takes no key for OLX, for a new account or one that is connected' do
      record = create(:inclamo_marketplace_connection, :signed_in, account: account)
      key = { credentials: { token: 'x', access_token: 'y' } }

      [[:post, '', { platform: 'olx', name: 'Example Seller', **key }], [:put, "/#{record.id}/credentials", key]].each do |method, path, params|
        expect(ask(method, path, **params)).to eq('error' => 'authorization_needed',
                                                  'message' => 'OLX is connected by signing in there, not with a key.')
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(Inclamo::MarketplaceConnection.sole.credentials).to eq(record.credentials)
      expect(a_request(:any, /olx/)).not_to have_been_made
    end
  end
end
