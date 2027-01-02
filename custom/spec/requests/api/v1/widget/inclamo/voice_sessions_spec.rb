# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Capability website-widget-experience: the widget's request for a voice
# session, and the helpdesk's call of the AI service it makes
# (docs/ai-connector.md §1.5).
RSpec.describe 'Website widget voice sessions', type: :request do
  include AiServiceStubs

  let(:account) { create(:account) }
  let(:channel) { create(:channel_widget, account: account, website_url: 'https://www.shop.example.test', allowed_domains: '') }
  let(:inbox) { channel.inbox }
  let(:contact_inbox) { create(:contact_inbox, contact: create(:contact, account: account), inbox: inbox) }
  let(:visitor_token) { Widget::TokenService.new(payload: { source_id: contact_inbox.source_id, inbox_id: inbox.id }).generate_token }
  let(:path) { "/api/v1/widget/inclamo/voice_sessions?website_token=#{channel.website_token}" }
  let(:service_url) { "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/voice-sessions" }
  let(:session) { { server_url: 'wss://media.example.test', participant_token: 'session-token-for-specs', room: 'web-room-1' } }
  let(:rollout) { account.id.to_s }
  let!(:connection) { connect_ai_agent(account, [inbox]) }
  let(:bot_token) { AgentBot.find(connection.agent_bot_id).access_token.token }

  around { |example| with_modified_env(INCLAMO_WIDGET_VOICE_ACCOUNTS: rollout) { example.run } }

  before do
    resolve_ai_service_publicly
    Inclamo::WebsiteWidget.create!(account: account, inbox: inbox, settings: { 'voice' => true })
  end

  def ask(page_origin: 'https://shop.example.test', time_zone: 'Europe/Kyiv', token: visitor_token, address: '203.0.113.7',
          forwarded_for: nil, to: path)
    headers = { 'REMOTE_ADDR' => address }
    headers['X-Forwarded-For'] = forwarded_for if forwarded_for
    headers['X-Auth-Token'] = token if token
    post to, params: { page_origin: page_origin, time_zone: time_zone }, headers: headers, as: :json
  end

  def stub_service(status: 201, body: session, headers: {})
    stub_request(:post, service_url).to_return(status: status, body: body.is_a?(String) ? body : body.to_json,
                                               headers: AiServiceStubs::AI_JSON_HEADERS.merge(headers))
  end

  # Whether a page loaded now offers the button.
  def offered
    Inclamo::WebsiteWidget.for_public(inbox)['voice']
  end

  def voice_state
    Inclamo::AiConnection.find(connection.id).voice_columns.values
  end

  def voice_available_again
    Inclamo::AiConnection.find(connection.id).update!(voice_off: false, voice_off_until: nil, voice_off_reason: nil)
  end

  # The lines the overlay writes to the log for the request (Rails' own
  # request lines aside), to show what they do not hold.
  def logged_lines
    lines = []
    %i[info warn].each do |level|
      allow(Rails.logger).to receive(level).and_wrap_original do |original, *args, &block|
        lines << args.first if args.first.is_a?(String) && args.first.start_with?('[inclamo]')
        original.call(*args, &block)
      end
    end
    lines
  end

  it "asks the AI service with the bot's token, the inbox and the visitor, and hands the widget its session" do
    stub = stub_service
    lines = logged_lines

    ask

    expect(response).to have_http_status(:created)
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(response.parsed_body).to eq(session.stringify_keys)
    body = { contract: 1, inbox_id: inbox.id, visitor: { ip: '203.0.113.7', time_zone: 'Europe/Kyiv' } }.to_json
    expect(stub.with(headers: { 'Authorization' => "Bearer #{bot_token}", 'Content-Type' => 'application/json' }, body: body)).to have_been_requested
    expect(lines).to include("[inclamo] voice session for inbox #{inbox.id} of account #{account.id}")
    expect(lines.join("\n")).not_to include('203.0.113.7', 'Europe/Kyiv', bot_token, 'session-token-for-specs')
  end

  it "keeps the page and the time zone out of the request's Parameters line, and only those" do
    stub_service
    logged = []
    keep = lambda do |_name, _start, _finish, _id, payload|
      logged << payload[:params] if payload[:controller] == 'Api::V1::Widget::Inclamo::VoiceSessionsController'
    end

    ActiveSupport::Notifications.subscribed(keep, 'start_processing.action_controller') { ask }

    expect(response).to have_http_status(:created)
    expect(logged.sole).to include('page_origin' => '[FILTERED]', 'time_zone' => '[FILTERED]', 'website_token' => channel.website_token)
    expect(logged.sole.to_s).not_to include('Europe/Kyiv', 'shop.example.test')
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    expect(filter.filter('time_zones' => 'kept', 'origin' => 'kept')).to eq('time_zones' => 'kept', 'origin' => 'kept')
  end

  it 'leaves out a time zone that is not one, and sends nothing else of the visitor' do
    stub = stub_service

    ask(time_zone: 'Mars/Olympus')

    expect(response).to have_http_status(:created)
    expect(stub.with(body: { contract: 1, inbox_id: inbox.id, visitor: { ip: '203.0.113.7' } }.to_json)).to have_been_requested
  end

  it "takes the page of the inbox's site with or without www, and of its allowed domains" do
    stub_service
    channel.update!(allowed_domains: 'help.example.test, *.brand.example.test')

    ['https://shop.example.test', 'https://www.shop.example.test', 'https://help.example.test', 'https://eu.brand.example.test'].each do |origin|
      ask(page_origin: origin)
      expect(response).to have_http_status(:created), origin
    end
  end

  it 'refuses a page of another site with foreign_site and does not ask the AI service' do
    stub = stub_service
    lines = logged_lines

    ['https://elsewhere.example.test', 'https://shop.example.test.elsewhere.example', 'https://brand.example.test', 'null', '', nil].each do |origin|
      ask(page_origin: origin)
      expect(response).to have_http_status(:forbidden), origin.inspect
      expect(response.parsed_body).to include('error' => 'foreign_site')
    end
    expect(stub).not_to have_been_requested
    expect(lines).to include("[inclamo] voice session refused for inbox #{inbox.id} of account #{account.id}: foreign_site")
  end

  context "with a store's storefront inbox" do
    let(:shopify) { 'example-store.myshopify.com' }
    let!(:row) { Inclamo::ProvisionedAccount.create!(shop_domain: shopify, account: account, storefront_inbox: inbox) }

    def name!(address)
      row.with_lock { Inclamo::Provisioning::StorefrontAddress.name!(row, address) }
    end

    def expect_only_served(served, refused)
      stub_service
      served.each do |host|
        ask(page_origin: "https://#{host}")
        expect(response).to have_http_status(:created), host
      end
      refused.each do |host|
        ask(page_origin: "https://#{host}")
        expect(response).to have_http_status(:forbidden), host
        expect(response.parsed_body).to include('error' => 'foreign_site')
      end
    end

    before { channel.update!(website_url: "https://#{shopify}") }

    it "takes the store's own domain, with or without www, and its Shopify address, and no name like them" do
      name!('https://maple.example')

      expect_only_served(['maple.example', 'www.maple.example', shopify],
                         ['maple.example.org', 'shop-maple.example', 'maple.example.elsewhere.example', 'another-store.myshopify.com',
                          "www.#{shopify}", "#{shopify}.elsewhere.example"])
    end

    it 'takes the store with www as its main domain without it as well' do
      name!('https://www.maple.example')

      expect_only_served(['www.maple.example', 'maple.example', shopify], ['shop.maple.example'])
    end

    it "takes only the team's address once the team set its own" do
      name!('https://maple.example')
      channel.update!(website_url: 'https://workshop.example')

      expect_only_served(['workshop.example'], ['maple.example', shopify])
    end

    it 'refuses a request that names no page' do
      name!('https://maple.example')
      stub = stub_service

      [nil, '', 'null'].each do |origin|
        ask(page_origin: origin)
        expect(response.parsed_body).to include('error' => 'foreign_site'), origin.inspect
      end
      expect(stub).not_to have_been_requested
    end

    it "gives the store's Shopify address to no other website inbox of the account" do
      row.update!(storefront_inbox: create(:channel_widget, account: account, website_url: "https://#{shopify}").inbox)
      name!('https://maple.example')
      channel.update!(website_url: 'https://maple.example')

      expect_only_served(['maple.example'], [shopify])
    end
  end

  context 'without the switch, the rollout or the AI agent' do
    it 'refuses with voice_off while the switch is off' do
      stub = stub_service
      Inclamo::WebsiteWidget.find_by!(inbox: inbox).update!(settings: { 'voice' => false })

      ask

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).not_to have_been_requested
    end

    it 'refuses with voice_off when the AI agent does not answer in the inbox' do
      stub = stub_service
      AgentBotInbox.where(inbox_id: inbox.id).destroy_all

      ask

      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).not_to have_been_requested
    end

    it 'refuses with voice_off while the AI service has said that voice is off, without asking it' do
      stub = stub_service
      connection.update!(voice_off: true, voice_off_reason: 'paused')
      expect(offered).to be(false)

      ask

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).not_to have_been_requested
    end

    it 'refuses with voice_off when the account is disconnected' do
      stub = stub_service
      connection.update!(state: 'disconnected')

      ask

      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).not_to have_been_requested
    end

    context 'with a website account on an address that is nobody\'s own site' do
      around { |example| with_modified_env(FRONTEND_URL: 'https://helpdesk.example.test') { example.run } }

      before { channel.update!(website_url: 'https://helpdesk.example.test') }

      it 'refuses with voice_off, offers no button and no switch, until the team names its site' do
        stub = stub_service
        Inclamo::WebsiteAccount.create!(account: account, made_via: 'operator', language: 'en')
        expect(offered).to be(false)
        expect(Inclamo::WebsiteWidget::Voice.rollout_to?(inbox)).to be(false)

        ask(page_origin: 'https://helpdesk.example.test')

        expect(response.parsed_body).to include('error' => 'voice_off')
        expect(stub).not_to have_been_requested

        channel.update!(website_url: 'https://www.shop.example.test')
        ask
        expect(response).to have_http_status(:created)
      end

      it 'is as before for any other account' do
        stub_service
        expect(offered).to be(true)

        ask(page_origin: 'https://helpdesk.example.test')

        expect(response).to have_http_status(:created)
      end
    end

    context 'with an account the installation does not name' do
      let(:rollout) { "#{account.id + 1000}, 7" }

      it 'refuses with voice_off' do
        stub = stub_service

        ask

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body).to include('error' => 'voice_off')
        expect(stub).not_to have_been_requested
      end
    end

    context 'with every account named' do
      let(:rollout) { '*' }

      it 'gives the session' do
        stub_service

        ask

        expect(response).to have_http_status(:created)
      end
    end
  end

  it 'refuses a request without the visitor of the widget, before the AI service' do
    stub = stub_service

    ask(token: nil)

    expect(response).not_to have_http_status(:created)
    expect(stub).not_to have_been_requested
  end

  describe "the AI service's answers" do
    it 'passes a cap on with the seconds to wait' do
      stub_service(status: 429, body: { error: 'merchant_capped', retry_after: 120 })

      ask

      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body).to include('error' => 'rate_limited', 'retry_after' => 120)
      expect(response.headers['Retry-After']).to eq('120')
    end

    it 'takes the wait from the Retry-After header, or a minute' do
      stub_service(status: 429, body: { error: 'capped' }, headers: { 'Retry-After' => '30' })
      ask
      expect(response.parsed_body).to include('retry_after' => 30)

      stub_service(status: 429, body: '')
      ask
      expect(response.parsed_body).to include('retry_after' => 60)
    end

    it 'says voice is not available for each refusal, logging why without the visitor' do
      lines = logged_lines
      answers = {
        [404, {}] => 'unsupported', [405, {}] => 'unsupported', [501, {}] => 'unsupported', [401, {}] => 'unauthorized',
        [403, { error: 'inbox_not_connected' }] => 'inbox_not_connected', [409, { error: 'not_served', message: 'No plan.' }] => 'not_served',
        [409, { error: 'no_agent', message: 'No agent.' }] => 'no_agent', [422, { error: 'Not A Code!' }] => 'refused_422',
        [500, {}] => 'not_answered', [200, session] => 'not_answered',
        [201, session.merge(server_url: 'https://media.example.test')] => 'malformed', [201, session.except(:participant_token)] => 'malformed'
      }
      answers.each do |(status, body), reason|
        stub_service(status: status, body: body)
        # A 409 hides the button and refuses the next press before the AI service is asked.
        voice_available_again

        ask

        expect(response).to have_http_status(:service_unavailable), "#{status} #{body}"
        expect(response.parsed_body).to eq('error' => 'voice_unavailable', 'message' => 'Voice is not available now. The chat still works.')
        expect(lines.last).to eq("[inclamo] voice session refused for inbox #{inbox.id} of account #{account.id}: #{reason}")
      end
      expect(lines.join("\n")).not_to include('203.0.113.7', 'Europe/Kyiv', bot_token)
    end

    it 'gives up after its time limit' do
      stub_request(:post, service_url).to_timeout

      ask

      expect(response).to have_http_status(:service_unavailable)
      expect(response.parsed_body).to include('error' => 'voice_unavailable')
    end

    it 'waits 13 s at most, a second longer than the AI service waits for its voice gateway' do
      stub_service
      client = Inclamo::Ai::ServiceClient.new
      allow(Inclamo::Ai::ServiceClient).to receive(:new).and_return(client)
      allow(client).to receive(:voice_session).and_call_original

      ask

      expect(response).to have_http_status(:created)
      expect(client).to have_received(:voice_session).with(hash_including(time_limit: 13))
    end
  end

  # Capability widget-voice-availability: a 409 is about every press for now.
  describe 'a refusal for now' do
    let(:now) { Time.utc(2027, 1, 20, 12) }
    let(:next_month) { '2027-02-01T00:00:00Z' }

    before { travel_to(now) }
    after { travel_back }

    def refuse(body = {})
      stub_service(status: 409, body: { error: 'allowance_used', message: 'Not now.' }.merge(body))
    end

    # The AI service's message that lands while it is still asked for the
    # session, and only then its 409.
    def refuse_after(message)
      bot = AgentBot.find(connection.agent_bot_id)
      stub_request(:post, service_url).to_return do
        Inclamo::Ai::VoiceState.tell(account, bot, Inclamo::Ai::VoiceState.read(message.merge('contract' => 1)))
        { status: 409, body: { error: 'allowance_used', available_at: next_month }.to_json, headers: AiServiceStubs::AI_JSON_HEADERS }
      end
    end

    it 'hides the button until the moment it names, and for an hour at most' do
      { { available_at: '2027-01-20T12:10:00Z' } => 10.minutes, { available_at: '2027-01-20T14:10:00+02:00' } => 10.minutes,
        { available_at: next_month } => 1.hour, { available_at: 'tomorrow' } => 1.hour, { available_at: '2027-02-01T00:00:00' } => 1.hour,
        { available_at: nil } => 1.hour, {} => 1.hour }.each do |body, hidden_for|
        travel_to(now)
        voice_available_again
        refuse(body)

        ask

        expect(response).to have_http_status(:service_unavailable), body.inspect
        expect(response.parsed_body).to include('error' => 'voice_unavailable')
        expect(voice_state).to eq([true, now + hidden_for, 'refused']), body.inspect
        travel_to(now + hidden_for - 1.second)
        expect(offered).to be(false), body.inspect
        travel_to(now + hidden_for)
        expect(offered).to be(true), body.inspect
      end
    end

    it 'hides nothing when the moment it names has passed' do
      ['2027-01-20T12:00:00Z', '2027-01-20T11:59:59Z'].each do |moment|
        refuse(available_at: moment)

        ask

        expect(response).to have_http_status(:service_unavailable)
        expect(voice_state).to eq([false, nil, nil]), moment
      end
    end

    it 'is not a cap, an error, another refusal or no answer: those hide nothing' do
      lines = logged_lines
      answers = [[429, { error: 'capped', available_at: next_month }], [503, { error: 'voice_unavailable', available_at: next_month }], [500, {}],
                 [404, {}], [403, { error: 'inbox_not_connected' }], [401, {}], [201, {}]]
      answers.each do |status, body|
        stub_service(status: status, body: body)
        ask
        expect(response).not_to have_http_status(:created), status.to_s
        expect(voice_state).to eq([false, nil, nil]), status.to_s
      end
      stub_request(:post, service_url).to_timeout
      ask

      expect(response).to have_http_status(:service_unavailable)
      expect(voice_state).to eq([false, nil, nil])
      expect(offered).to be(true)
      expect(lines.grep(/voice of account/)).to eq([])
    end

    it 'refuses the next press, of a page opened before, with voice_off and without the AI service' do
      stub = refuse
      ask

      ask

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).to have_been_requested.once
    end

    it 'leaves the long state the AI service gave while the press was under way' do
      refuse_after('available' => false, 'until' => next_month, 'reason' => 'allowance_used')

      ask

      expect(response).to have_http_status(:service_unavailable)
      expect(voice_state).to eq([true, Time.utc(2027, 2, 1), 'allowance_used'])
      travel_to(now + 2.hours)
      expect(offered).to be(false)
      travel_to(Time.utc(2027, 2, 1))
      expect(offered).to be(true)
    end

    it 'leaves voice available when the AI service said so while the press was under way' do
      # The moment has just passed, so the press is let through.
      connection.update!(voice_off: true, voice_off_until: now - 1.second, voice_off_reason: 'allowance_used')
      refuse_after('available' => true)

      ask

      expect(response).to have_http_status(:service_unavailable)
      expect(voice_state).to eq([false, nil, nil])
      expect(offered).to be(true)
    end

    it "leaves a line with the AI service's code and the moment voice is back, and nothing about the visitor" do
      refuse(available_at: next_month)
      lines = logged_lines

      ask

      expect(lines).to eq(["[inclamo] voice of account #{account.id} is off until 2027-01-20T13:00:00Z: refused (allowance_used)",
                           "[inclamo] voice session refused for inbox #{inbox.id} of account #{account.id}: allowance_used"])
      expect(lines.join("\n")).not_to include('203.0.113.7', 'Europe/Kyiv', bot_token)
    end
  end

  # Inclamo::WebsiteWidget::VoiceLimit. As in the provisioning limits' spec:
  # Rack::Attack on, counting in memory, for an address outside the allow-list.
  describe 'the limit per address and website' do
    let(:limit) { Inclamo::WebsiteWidget::VoiceLimit }

    around do |example|
      enabled = Rack::Attack.enabled
      store = Rack::Attack.cache.store
      Rack::Attack.enabled = true
      Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rack::Attack.cache.store = store
      Rack::Attack.enabled = enabled
    end

    it 'is 6 requests in 10 minutes by default, and the operator may change the count' do
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: nil do
        expect(limit.limit).to eq(6)
      end
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: '0' do
        expect(limit.limit).to eq(6)
      end
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: '20' do
        expect(limit.limit).to eq(20)
      end
      expect(Rack::Attack.throttles.fetch(limit::NAME).period).to eq(600)
    end

    it 'answers a request over the limit as a cap, without the AI service, and counts each address and website apart' do
      stub = stub_service
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: '2' do
        2.times do
          ask
          expect(response).to have_http_status(:created)
        end

        # The same address and website, also with an extension on the path.
        [path, path.sub('voice_sessions?', 'voice_sessions.json?')].each do |same|
          ask(to: same)
          expect(response).to have_http_status(:too_many_requests)
          expect(response.parsed_body).to include('error' => 'rate_limited', 'message' => 'Too many voice calls right now. Try again later.')
          expect(response.parsed_body['retry_after']).to be_between(1, 600)
          expect(response.headers['Retry-After']).to eq(response.parsed_body['retry_after'].to_s)
        end
        expect(stub).to have_been_requested.twice
        # It is about this address: the button stays for everybody.
        expect(offered).to be(true)

        ask(address: '203.0.113.8')
        expect(response).to have_http_status(:created)
        other = create(:channel_widget, account: account)
        ask(to: "/api/v1/widget/inclamo/voice_sessions?website_token=#{other.website_token}")
        expect(response).not_to have_http_status(:too_many_requests)
      end
    end

    it 'counts by the address the AI service is given, for visitors behind one proxy too' do
      stub_service
      given = lambda do |address|
        a_request(:post, service_url).with { |request| JSON.parse(request.body).dig('visitor', 'ip') == address }
      end
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: '1' do
        ask(forwarded_for: '198.51.100.1')
        expect(response).to have_http_status(:created)
        ask(forwarded_for: '198.51.100.2')
        expect(response).to have_http_status(:created)
        expect(given.call('198.51.100.1')).to have_been_made.once
        expect(given.call('198.51.100.2')).to have_been_made.once

        ask(forwarded_for: '198.51.100.1', address: '203.0.113.8')
        expect(response).to have_http_status(:too_many_requests)
        expect(given.call('198.51.100.1')).to have_been_made.once
      end
    end

    it 'counts the /64 network of an IPv6 address, which one visitor has to themselves, and gives the AI service the whole address' do
      stub = stub_service
      with_modified_env INCLAMO_WIDGET_VOICE_SESSION_LIMIT: '2' do
        %w[2001:db8:1:1::1 2001:db8:1:1::2].each do |address|
          ask(address: address)
          expect(response).to have_http_status(:created)
          expect(a_request(:post, service_url).with { |request| JSON.parse(request.body).dig('visitor', 'ip') == address }).to have_been_made.once
        end
        ask(address: '2001:db8:1:1:ffff:ffff:ffff:ffff')
        expect(response).to have_http_status(:too_many_requests)
        expect(stub).to have_been_requested.twice

        ask(address: '2001:db8:1:2::1')
        expect(response).to have_http_status(:created)
      end
    end
  end
end
