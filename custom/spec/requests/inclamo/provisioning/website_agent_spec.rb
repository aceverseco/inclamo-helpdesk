# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_provisioning_requests')
require Rails.root.join('custom/spec/support/site_pages')

# The three calls about the AI agent of an account of a website
# (docs/app-website-account.md, section 10, part 3): what is otherwise than at a
# store's address, which is the account and the inboxes. All the rest is the
# store's, and the agent's other specs hold it.
RSpec.describe 'App agent connection: an account of a website', type: :request do
  include_context 'with the store app and the AI service'
  include SitePages

  let(:account) { account_with_site }

  # The website inboxes the account was made with and given since.
  def chat_ids
    account.inboxes.where(channel_type: 'Channel::WebWidget').order(:id).ids
  end

  def call_agent(method, account, body: nil, **)
    id = account.is_a?(Account) ? account.id : account
    provisioning_call(method, path: "/inclamo/provisioning/accounts/#{id}/agent", body: body, **)
  end

  def connect(account, **)
    call_agent(:put, account, body: agent_body(contract: 2), **)
  end

  def answer
    response.parsed_body
  end

  def events
    Inclamo::ProvisioningEvent.order(:id).pluck(:outcome, :account_id, :shop_domain)
  end

  def registered_inbox_ids(registration)
    ids = nil
    expect(registration.with { |request| ids = JSON.parse(request.body)['inbox_ids'] }).to have_been_requested.once
    ids
  end

  def expect_refused(status, error)
    expect([response.status, answer]).to eq([Rack::Utils.status_code(status), { 'error' => error }])
  end

  it 'takes the contract\'s signed example, letter for letter, when the address of the agent is one the operator allowed' do
    example = SitePages::EXAMPLES[:agent]
    Inclamo::WebsiteAccount.create!(account: create(:account, id: 42), made_via: 'operator', language: 'en')
    registration = stub_request(:post, 'https://agent.example.com/helpdesk/connections')
                   .to_return(status: 201, headers: AiServiceStubs::AI_JSON_HEADERS,
                              body: { connection_id: 'conn-1', webhook_url: 'https://agent.example.com/helpdesk/webhooks/conn-1' }.to_json)

    travel_to(Time.utc(2027, 1, 15, 10, 4)) do
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: SitePages::EXAMPLES_SECRET,
                        INCLAMO_APP_AGENT_SERVICE_URLS: 'https://agent.example.com/helpdesk') do
        put example[:path], params: example[:body],
                            headers: { 'CONTENT_TYPE' => 'application/json', 'X-Inclamo-Timestamp' => example[:timestamp].to_s,
                                       'X-Inclamo-Request-Id' => example[:request_id], 'X-Inclamo-Signature' => example[:signature] }
      end
    end

    expect(response).to have_http_status(:created)
    expect(registration).to have_been_requested.once
  end

  it 'is connected in every website inbox without another bot, and in no other' do
    registration = stub_ai_registration
    second = create(:inbox, account: account, name: 'Second site')
    taken = create(:inbox, account: account, name: 'With another bot')
    create(:agent_bot_inbox, inbox: taken, agent_bot: create(:agent_bot, account: account))
    email = create(:inbox, :with_email, account: account)

    connect(account)

    record = connection_of(account)
    expect(response).to have_http_status(:created)
    expect(answer).to eq('contract' => 2, 'state' => 'connected', 'outcome' => 'connected', 'inbox_ids' => [chat_ids.first, second.id],
                         'phone_inbox_id' => record.phone_inbox_id, 'connected_at' => record.connected_at.utc.iso8601)
    expect(registered_inbox_ids(registration)).to eq([chat_ids.first, second.id])
    expect([taken, email].map { |inbox| inbox.reload.agent_bot&.id == record.agent_bot_id }).to eq([false, false])
    expect(record).to have_attributes(connected_via: 'app', connected_by: nil)
    expect(AgentBot.find(record.agent_bot_id).name).to eq('Automated assistant')
    expect(events).to eq([['agent_connected', account.id, nil]])
  end

  # Beside every reply, in the chat and in the helpdesk.
  it 'is named an automated assistant in the account\'s language, while the account has no store' do
    stub_ai_registration
    store = account_with_site
    account.update!(locale: 'uk')
    create(:inclamo_shopify_connection, account: store)

    [account, store].each { |owner| connect(owner) }

    names = [account, store].map { |owner| AgentBot.find(connection_of(owner).agent_bot_id).slice(:name, :description).values }
    expect(names).to eq([['Автоматичний помічник', 'Першим відповідає відвідувачам і передає розмови команді. Керування на сторінці «ШІ-агент».'],
                         ['AI agent', 'Answers shoppers first and hands conversations over to the team. Managed on the AI agent page.']])
  end

  it 'is connected in none when there is none, which is no error' do
    registration = stub_ai_registration
    account.inboxes.sole.destroy!

    connect(account)

    expect(response).to have_http_status(:created)
    expect(answer).to include('outcome' => 'connected', 'inbox_ids' => [])
    expect(registered_inbox_ids(registration)).to eq([])
  end

  it 'is answered, asked about and disconnected as a store\'s is' do
    stub_ai_registration
    removal = stub_ai_removal
    call_agent(:get, account)
    expect(answer).to include('state' => 'never_connected', 'inbox_ids' => [])

    2.times { connect(account) }
    expect(answer).to include('outcome' => 'existed', 'inbox_ids' => [chat_ids.first])
    call_agent(:get, account)
    expect(answer).to include('state' => 'connected', 'connected_via' => 'app', 'inbox_ids' => [chat_ids.first])
    2.times do
      call_agent(:delete, account)
      expect(answer).to eq('contract' => 2, 'state' => 'disconnected', 'ai_service_told' => true)
    end

    expect(removal).to have_been_requested.once
    expect(events.map(&:first)).to eq(%w[agent_status agent_connected agent_existed agent_status agent_disconnected agent_disconnected])
    expect(events.map(&:second).uniq).to eq([account.id])
  end

  it 'is no account of a store, none made by hand and none that is not there' do
    registration = stub_ai_registration
    provision
    by_hand = create(:account)
    create(:inbox, account: by_hand)

    [provisioned.account, by_hand, Account.maximum(:id) + 1].each do |other|
      connect(other)
      expect_refused(:not_found, 'no_account')
      call_agent(:get, other)
      expect_refused(:not_found, 'no_account')
      call_agent(:delete, other)
      expect_refused(:not_found, 'no_account')
    end

    expect(registration).not_to have_been_requested
    expect(Inclamo::AiConnection.count + AgentBot.count).to eq(0)
  end

  it 'is not reached at the address of a store it was tied to by nobody' do
    stub_ai_registration
    account
    connect_agent

    expect_refused(:not_found, 'no_account')
  end

  it 'is refused while it is suspended, also when that came while the request was on its way' do
    registration = stub_ai_registration
    account.update!(status: :suspended)
    connect(account)
    expect_refused(:conflict, 'account_suspended')

    account.update!(status: :active)
    allow(Inclamo::AiConnection).to receive(:active_for).and_wrap_original do |original, *args|
      Account.find(account.id).update!(status: :suspended)
      original.call(*args)
    end
    expect { connect(account) }.not_to(change { made_for_agent(account) })
    expect_refused(:conflict, 'account_suspended')
    expect(registration).not_to have_been_requested
  end

  it 'takes each call only as it was signed' do
    stub_ai_registration
    path = "/inclamo/provisioning/accounts/#{account.id}"

    connect(account, secret: 'another-secret-0123456789abcdef-0123456789abcdef')
    expect_refused(:unauthorized, 'unauthorized')
    connect(account, signed_as: ['PUT', "#{path}/site-pages"])
    expect_refused(:unauthorized, 'unauthorized')
    call_agent(:delete, account, signed_as: ['GET', "#{path}/agent"])
    expect_refused(:unauthorized, 'unauthorized')

    expect(connection_of(account)).to be_nil
  end
end
