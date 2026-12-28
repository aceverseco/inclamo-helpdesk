# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_sign_in')
require Rails.root.join('custom/spec/support/sentry_reports')

# The way back from a platform's sign-in page (capability olx-connection), with
# OLX as the platform. Nothing here reaches OLX.
RSpec.describe 'Return from a sign-in at a marketplace', type: :request do
  include_context 'with OLX to sign in at'

  let!(:tokens) { olx_gives_tokens }
  let(:cookie) { Inclamo::Marketplaces::AuthorizationState::COOKIE }

  before { olx_account }

  # What a visit leaves in the log, SQL included, at the most talkative level.
  def logged
    lines = StringIO.new
    logger = ActiveSupport::Logger.new(lines, level: :debug)
    [Rails, ActionController::Base, ActiveRecord::Base].each { |one| allow(one).to receive(:logger).and_return(logger) }
    yield
    lines.string
  end

  it 'connects the account that signed in and goes back to the page, once' do
    state = state_of(press_button)

    come_back(state)

    expect(result).to eq('connected')
    expect(tokens).to have_been_requested.once
    connection = Inclamo::MarketplaceConnection.sole
    expect(connection).to have_attributes(account_id: account.id, platform: 'olx', external_account_id: 'ua:4501', name: 'Example Seller',
                                          status: 'connected', options: { 'country' => 'ua' },
                                          credentials: { 'access_token' => olx_access, 'refresh_token' => olx_refresh })
    expect(connection.inbox).to have_attributes(name: 'OLX · Example Seller', account_id: account.id)
    expect(connection.inbox.members).to eq([admin])
    expect(connection.attributes.values.join(' ')).not_to match(/seller@example\.com|5005550101/)

    come_back(state)
    expect(result).to eq('state_invalid')
    expect(tokens).to have_been_requested.once
    expect(Inclamo::MarketplaceConnection.count).to eq(1)
  end

  it 'leaves nothing for another page to read: no cache, no address to pass on, no cookie' do
    come_back(state_of(press_button))

    expect(response.headers).to include('Cache-Control' => 'no-store', 'Referrer-Policy' => 'no-referrer')
    expect(cookies[cookie]).to be_blank
  end

  it 'brings an account back that was disconnected' do
    come_back(state_of(press_button))
    connection = Inclamo::MarketplaceConnection.sole
    connection.disconnect!

    expect { come_back(state_of(press_button)) }.not_to change(Inbox, :count)

    expect(result).to eq('reconnected')
    expect(connection.reload).to be_connected
  end

  it 'takes only the account "Sign in again" was pressed for, and names it nowhere in the address' do
    connection = create(:inclamo_marketplace_connection, :signed_in, :with_inbox, :refused, account: account, external_account_id: 'ua:4501',
                                                                                            name: 'Example Workshop')
    before = connection.reload.attributes
    olx_account(id: 4502, name: 'Another Seller')
    come_back(state_of(press_button(connection_id: connection.id)))
    expect(result).to eq('another_account')
    expect(connection.reload.attributes).to eq(before)
    expect(Inclamo::MarketplaceConnection.count).to eq(1)

    olx_account
    come_back(state_of(press_button(connection_id: connection.id)))
    expect(result).to eq('reconnected')
    expect(connection.reload).to have_attributes(status: 'connected', name: 'Example Workshop')
  end

  it 'says that an account is connected elsewhere, not where' do
    elsewhere = create(:inclamo_marketplace_connection, :signed_in, external_account_id: 'ua:4501')

    come_back(state_of(press_button))

    expect(result).to eq('connected_elsewhere')
    expect(Inclamo::MarketplaceConnection.sole).to eq(elsewhere)
  end

  it "tells what OLX's answers lead to" do
    answers = {
      'code_refused' => -> { olx_gives_tokens(olx_answer({ error: 'invalid_grant' }, status: 400)) },
      'application_refused' => -> { olx_gives_tokens(olx_answer({ error: 'invalid_client' }, status: 401)) },
      'no_answer' => -> { olx_gives_tokens(olx_answer('<html>Request blocked</html>', status: 403)) }
    }
    answers.each do |code, answer|
      answer.call
      come_back(state_of(press_button))
      expect(result).to eq(code)
    end

    # An address OLX has shut out is not asked again for a while.
    forget_marketplace_calls
    olx_gives_tokens(olx_answer({ error: 'invalid_scope' }, status: 400))
    come_back(state_of(press_button))
    expect(result).to eq('application_refused')

    olx_gives_tokens
    olx_account(chats: olx_answer({ error: { status: 403 } }, status: 403))
    come_back(state_of(press_button))
    expect(result).to eq('application_refused')
    expect([Inclamo::MarketplaceConnection.count, account.inboxes.count]).to eq([0, 0])
  end

  describe 'what is refused before OLX is asked' do
    after do
      expect(tokens).not_to have_been_requested
      expect(Inclamo::MarketplaceConnection.count).to eq(0)
    end

    it 'a seller who did not allow the access, with an error or without a code' do
      come_back(state_of(press_button), code: nil, error: 'access_denied')
      expect(result).to eq('declined')
      come_back(state_of(press_button), code: nil)
      expect(result).to eq('declined')
      come_back(state_of(press_button), code: { a: 'b' })
      expect(result).to eq('declined')
      come_back(state_of(press_button), error: 'access_denied')
      expect(result).to eq('declined')
    end

    it 'an application OLX does not let ask for the access, which is not a seller who declined' do
      %w[invalid_scope unauthorized_client].each do |error|
        come_back(state_of(press_button), code: nil, error: error)
        expect(result).to eq('application_refused')
      end
      come_back(state_of(press_button), code: nil, error: ['invalid_scope'])
      expect(result).to eq('declined')
    end

    it 'a return in another browser, which also ends the sign-in' do
      state = state_of(press_button)
      ours = cookies[cookie]
      reset!
      # The same person: only the browser is another.
      signed_in

      come_back(state)
      expect(result).to eq('state_invalid')

      cookies[cookie] = ours
      come_back(state)
      expect(result).to eq('state_invalid')
    end

    it "a return in another administrator's browser, who has started a sign-in of his own" do
      other = create(:user, account: account, role: :administrator)
      state = state_of(press_button)
      reset!
      press_button(user: other)

      come_back(state)

      expect(result).to eq('state_invalid')
    end

    it 'a return after half an hour' do
      state = state_of(press_button)
      Redis::Alfred.with { |redis| redis.keys('INCLAMO_MARKETPLACES_STATE::*').each { |key| redis.del(key) } }

      come_back(state)

      expect(result).to eq('state_invalid')
    end

    it 'a return of somebody who is an administrator no more, or of an account that was suspended' do
      state = state_of(press_button)
      member = AccountUser.find_by(account_id: account.id, user_id: admin.id)
      member.update!(role: :agent)
      come_back(state)
      expect(result).to eq('state_invalid')

      member.update!(role: :administrator)
      state = state_of(press_button)
      account.update!(status: :suspended)
      come_back(state)
      expect(result).to eq('state_invalid')

      account.update!(status: :active)
      state = state_of(press_button)
      member.destroy!
      come_back(state)
      expect(result).to eq('state_invalid')
    end

    it 'a return in the same browser once somebody else has signed in to the helpdesk there' do
      other = create(:user, account: account, role: :administrator)
      state = state_of(press_button)
      signed_in(other.create_new_auth_token)

      come_back(state)

      expect(result).to eq('state_invalid')
    end

    it 'a return in the same browser once the administrator has signed out of the helpdesk, or was signed out' do
      state = state_of(press_button)
      cookies.delete('cw_d_session_info')
      come_back(state)
      expect(result).to eq('state_invalid')

      state = state_of(press_button)
      admin.reload.update!(tokens: {})
      come_back(state)
      expect(result).to eq('state_invalid')
    end

    it 'a return with a session that is none' do
      ['not json', '[]', '{}', { uid: admin.uid }.to_json, { 'access-token' => 1, 'client' => [] }.to_json].each do |session|
        state = state_of(press_button)
        cookies['cw_d_session_info'] = session
        come_back(state)

        expect(result).to eq('state_invalid'), session
      end
    end

    it 'a state that is not ours, whose page names no account' do
      state = state_of(press_button)
      kept = cookies[cookie]
      [state.sub(/\h{64}\z/, '0' * 64), state.sub(/\A\d+/, create(:account).id.to_s), 'state', nil, { a: 'b' }].each do |foreign|
        come_back(foreign)

        expect(response).to have_http_status(:bad_request)
        expect(response.location).to be_nil
        expect(response.body).to include('This sign-in did not start from the helpdesk')
        expect(response.body).not_to match(/#{olx_code}|#{Regexp.escape(state)}|accounts/)
      end
      # Somebody else's link does not end the sign-in that is under way.
      expect(cookies[cookie]).to eq(kept)
    end

    it 'a HEAD, which uses nothing up' do
      state = state_of(press_button)
      head '/inclamo/olx/callback', params: { code: olx_code, state: state }

      expect(response).to have_http_status(:no_content)
      expect(Inclamo::Marketplaces::AuthorizationState.take(state, cookies[cookie], platform: 'olx')).to be_valid
    end
  end

  it 'goes on when the administrator has signed in to the helpdesk anew meanwhile' do
    state = state_of(press_button)
    signed_in

    come_back(state)

    expect(result).to eq('connected')
  end

  # The dashboard writes the sign as it is, and Rack reads it as a space.
  it 'goes on for an administrator with a plus in the email' do
    olga = create(:user, account: account, role: :administrator, email: 'olga+shop@example.com')

    come_back(state_of(press_button(user: olga)))

    expect(request.headers['Cookie']).to include('olga+shop@example.com')
    expect(result).to eq('connected')
  end

  it 'goes nowhere but to our own page, whatever the address asks for' do
    come_back(state_of(press_button), redirect_uri: 'https://example.com', platform: 'prom', account_id: '0', result: 'x', host: 'example.com')

    expect(result).to eq('connected')
    expect(Inclamo::MarketplaceConnection.sole.platform).to eq('olx')
  end

  describe 'the page of a state that is not ours' do
    def language(accepted)
      come_back('state', headers: { 'Accept-Language' => accepted }.compact)
      response.body[/<html lang="(\w+)">/, 1]
    end

    it "is in the browser's language, Ukrainian or English" do
      expect(['uk-UA,uk;q=0.9,en;q=0.8', 'uk', 'ru,uk;q=0.8,en;q=0.5', 'en;q=0.3, uk;q=0.7'].map { |accepted| language(accepted) }).to all(eq('uk'))
      expect(response.body).to include('Цей вхід почали не з хелпдеску')
      expect([nil, '', 'en-US,en;q=0.9,uk;q=0.8', 'pl,de;q=0.7', ';;q=,'].map { |accepted| language(accepted) }).to all(eq('en'))
    end
  end

  describe 'the code, the state, the tokens and the secret' do
    let(:secrets) { [olx_code, olx_access, olx_refresh, olx_secret] }

    it 'are in no answer and no line of the log' do
      states = []
      written = logged do
        states << state_of(press_button)
        come_back(states.last)
        expect(result).to eq('connected')
        olx_gives_tokens(olx_answer({ error: 'invalid_grant', error_description: olx_code }, status: 400))
        states << state_of(press_button)
        come_back(states.last)
        expect(result).to eq('code_refused')
      end
      get connections, headers: admin.create_new_auth_token, as: :json

      expect(written).to include('/inclamo/olx/callback?code=[FILTERED]&state=[FILTERED]')
      expect(written).to include('INSERT INTO "inclamo_marketplace_connections"')
      expect("#{written} #{response.body}").not_to match(Regexp.union(*secrets, *states, *states.map { |state| state.split('.')[2] }))
      expect(written).not_to match(/seller@example\.com|5005550101/)
    end

    context 'when the installation reports to Sentry' do
      include_context 'with reports to Sentry'

      it 'are in no report, neither of an error nor of how long the request took' do
        state = state_of(press_button)
        browser = cookies[cookie]
        allow(Inclamo::Marketplaces::Connect).to receive(:new).and_raise('no connections today')

        expect { come_back(state, headers: { 'Referer' => "https://www.olx.ua/oauth/authorize/?client_id=200001&state=#{state}" }) }
          .to raise_error('no connections today')

        returned = reports.last(2)
        expect(returned.pluck('type')).to eq(%w[event transaction])
        expect(returned.map { |report| CGI.unescape(report['request']['query_string']) }).to all(eq('code=[FILTERED]&state=[FILTERED]'))
        expect(returned.map { |report| CGI.unescape(report['request']['headers']['Referer']) })
          .to all(eq('https://www.olx.ua/oauth/authorize/?client_id=200001&state=[FILTERED]'))
        expect(reports.to_json).not_to match(Regexp.union(*secrets, state, state.split('.')[2], browser))
      end
    end
  end
end
