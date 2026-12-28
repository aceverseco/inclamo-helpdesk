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

  def ask(page_origin: 'https://shop.example.test', time_zone: 'Europe/Kyiv', token: visitor_token)
    headers = { 'REMOTE_ADDR' => '203.0.113.7' }
    headers['X-Auth-Token'] = token if token
    post path, params: { page_origin: page_origin, time_zone: time_zone }, headers: headers, as: :json
  end

  def stub_service(status: 201, body: session, headers: {})
    stub_request(:post, service_url).to_return(status: status, body: body.is_a?(String) ? body : body.to_json,
                                               headers: AiServiceStubs::AI_JSON_HEADERS.merge(headers))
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

    it 'refuses with voice_off when the account is disconnected' do
      stub = stub_service
      connection.update!(state: 'disconnected')

      ask

      expect(response.parsed_body).to include('error' => 'voice_off')
      expect(stub).not_to have_been_requested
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
  end
end
