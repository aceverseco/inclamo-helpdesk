# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/olx_chats')

# Signing in at OLX as a browser goes through it: the helpdesk's own session,
# the press of the button, and the way back from OLX, whose answers are stubbed.
# Every id, name, code and token is made up.
RSpec.shared_context 'with OLX to sign in at' do
  include_context 'with no marketplace calls counted'

  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:connections) { "/api/v1/accounts/#{account.id}/inclamo/marketplaces/connections" }
  let(:authorizations) { "/api/v1/accounts/#{account.id}/inclamo/marketplaces/authorizations" }
  let(:page) { "/app/accounts/#{account.id}/settings/marketplaces" }
  # Drawn, so that a report with lines of these files does not hold them by itself.
  let(:olx_secret) { "olx-secret-#{SecureRandom.hex(8)}" }
  let(:olx_code) { "olx-code-#{SecureRandom.hex(8)}" }
  let(:olx_access) { "olx-access-#{SecureRandom.hex(8)}" }
  let(:olx_refresh) { "olx-refresh-#{SecureRandom.hex(8)}" }

  around do |example|
    with_modified_env(INCLAMO_MARKETPLACES: 'olx,prom', INCLAMO_E2E: nil, FRONTEND_URL: 'https://helpdesk.example.com',
                      OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: olx_secret) { example.run }
  end

  def olx_answer(body, status: 200)
    { status: status, body: body.is_a?(String) ? body : body.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  def olx_gives_tokens(answer = nil)
    OlxChats.forget_calls
    answer ||= olx_answer({ access_token: olx_access, refresh_token: olx_refresh, expires_in: 900, token_type: 'bearer', scope: 'v2 read write' })
    stub_request(:post, 'https://www.olx.ua/api/open/oauth/token').to_return(answer)
  end

  # The account that signs in at OLX, and whether its chats can be read.
  def olx_account(id: 4501, name: 'Example Seller', chats: olx_answer({ data: [] }))
    person = { id: id, name: name, email: 'seller@example.com', phone: '+15005550101' }
    stub_request(:get, 'https://www.olx.ua/api/partner/users/me').to_return(olx_answer({ data: person }))
    stub_request(:get, 'https://www.olx.ua/api/partner/threads').with(query: { limit: '1' }).to_return(chats)
  end

  # This browser signed in to the helpdesk with `session`: the cookie as the
  # dashboard's script writes it (js-cookie), which leaves some signs unescaped,
  # a plus among them.
  def signed_in(session = admin.create_new_auth_token)
    kept = session.slice('access-token', 'token-type', 'client', 'expiry', 'uid').to_json
    escaped = ERB::Util.url_encode(kept).gsub(/%(?:2[346BF]|3[AC-F]|40|5[BDE]|60|7[BCD])/) { |sign| CGI.unescape(sign) }
    cookies.merge("cw_d_session_info=#{escaped}")
  end

  # Answers the address of OLX's page; this browser keeps the cookie. The page is
  # open there, so the person is signed in.
  def press_button(user: admin, **params)
    session = user.create_new_auth_token
    signed_in(session)
    post authorizations, params: { platform: 'olx', **params }, headers: session, as: :json
    response.parsed_body['authorize_url']
  end

  def state_of(url)
    Rack::Utils.parse_query(URI.parse(url).query)['state']
  end

  def come_back(state, code: olx_code, headers: {}, **params)
    get '/inclamo/olx/callback', params: { code: code, state: state, **params }.compact, headers: headers
  end

  # Where the browser ended: the page and the result, which is all there is.
  def result
    expect(response).to have_http_status(:found)
    place, query = response.location.delete_prefix('http://www.example.com').split('?')
    expect(place).to eq(page)
    expect(query).to match(/\Aresult=[a-z_]+\z/)
    query.delete_prefix('result=')
  end
end
