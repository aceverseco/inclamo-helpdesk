# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/website_account_notices')
require Rails.root.join('custom/spec/support/site_pages')

# The page of the AI agent of an account of a website: what it is given, and what a
# person does there. The facts themselves are in website_agent_page_spec.rb.
RSpec.describe 'Inclamo AI agent of an account of a website', type: :request do
  include_context 'with the app told of website accounts'
  include AiServiceStubs
  include SitePages

  let(:account) { account_with_site }
  let(:person) { account.administrators.first }
  let(:own) { move_of(account).portal }
  let(:month) { { 'tickets' => { 'used' => 12, 'of' => 50 }, 'voice_minutes' => { 'used' => 7, 'of' => 30 } } }

  before do
    forget
    stub_app { |id, body| confirmation(id, body['state'], move_site: 'taken', agent: { state: 'answers', until: nil }, allowance: month) }
  end

  after { forget }

  def forget
    Redis::Alfred.with { |redis| redis.scan_each(match: 'inclamo:website_agent:*') { |key| redis.del(key) } }
  end

  def ask(method, action = '', by: person, of: account, **params)
    path = "/api/v1/accounts/#{of.id}/inclamo/ai/website_agent#{action}"
    public_send(method, path, params: params.presence, headers: by.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def questions
    said.pluck(1).reject { |body| body.key?('articles') }
  end

  it 'asks the app when the page opens, and shows what the helpdesk knows also when that does not answer' do
    create(:article, account: account, portal: own, author: person)
    account
    run

    expect(ask(:get)).to include('status' => 'starting', 'allowance' => month, 'site' => 'example.com', 'move' => { 'state' => 'reading' })
    expect(response).to have_http_status(:ok)
    expect(questions.size).to eq(1)

    forget
    stub_app { Timeout::Error.new }
    expect(ask(:get)).to include('status' => nil, 'allowance' => nil, 'site' => 'example.com', 'move' => { 'state' => 'reading' },
                                 'articles' => { 'used' => 1, 'drafts' => 0, 'changed' => 0, 'left_out' => [] },
                                 'help_center' => { 'portal' => own.slug, 'locale' => 'en', 'domain' => nil, 'open' => false, 'published' => 1 })
  end

  describe 'the button that moves the site' do
    it 'makes a wish of this person, which the app is told of, and answers all the facts' do
      move_site(account, [page('/a')])
      run
      ask(:get)

      expect(ask(:post, '/move')).to include('move' => { 'state' => 'reading' }, 'status' => 'starting', 'allowance' => month)

      expect(response).to have_http_status(:ok)
      expect(move_of(account)).to have_attributes(waiting?: true, asked_by: person)
      expect(questions.size).to eq(1)
      travel(2.minutes)
      run
      expect(said.last.second['move_site']).to eq(move_of(account).asked_at.utc.iso8601)
    end

    it 'makes none while one waits, nor for an account without a site' do
      expect(ask(:post, '/move')).to include('error' => 'move_not_now')
      expect(response).to have_http_status(:conflict)

      account.inboxes.first.channel.update!(website_url: 'http://example.com')
      expect(ask(:post, '/move')).to include('error' => 'no_site')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(move_of(account).last_asked.size).to eq(1)
    end

    it 'comes to an account made without a site when its team names one' do
      none = account_with_site(website_url: nil)
      owner = none.administrators.first
      expect(ask(:get, by: owner, of: none)).to include('site' => nil, 'move' => nil)
      expect(ask(:post, '/move', by: owner, of: none)).to include('error' => 'no_site')

      none.inboxes.sole.channel.update!(website_url: 'candles.example')

      expect(ask(:get, by: owner, of: none)).to include('site' => 'candles.example', 'move' => nil)
      expect(ask(:post, '/move', by: owner, of: none)).to include('move' => { 'state' => 'reading' })
      expect(move_of(none)).to be_waiting
    end
  end

  describe 'the switch of the help center' do
    before do
      # The public pages are drawn from built assets, which a test environment does not have.
      allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" }
      host! URI.parse(ProvisioningRequests::HELPDESK_URL).host
    end

    it 'opens it to everybody and closes it again' do
      article = create(:article, account: account, portal: own, author: person)
      address = "/hc/#{own.slug}/articles/#{article.slug}"
      get address
      expect(response).to have_http_status(:not_found)

      expect(ask(:put, '/help_center', open: true)['help_center']).to include('open' => true)
      get address
      expect(response).to have_http_status(:success)

      expect(ask(:put, '/help_center', open: false)['help_center']).to include('open' => false)
      get address
      expect(response).to have_http_status(:not_found)
    end

    it 'changes nothing without a word it knows' do
      [{}, { open: 'yes' }, { open: nil }].each do |params|
        expect(ask(:put, '/help_center', **params)).to include('error' => 'invalid_help_center')
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(own.reload).to be_archived
    end
  end

  describe 'connecting the agent again' do
    before do
      create(:article, account: account, portal: own, author: person)
      run
      said.clear
    end

    it 'asks the app to, and says that it is at it' do
      connect_ai_agent(account, account.inboxes.to_a).update!(state: 'disconnected', disconnected_at: 1.minute.ago)
      expect(ask(:get)['status']).to eq('disconnected')

      expect(ask(:post, '/connect')).to include('status' => 'starting', 'allowance' => month)

      expect(questions.last).to include('connect_agent' => true)
      expect(ask(:get)['status']).to eq('starting')
    end

    it 'is refused for an agent that is not disconnected, and said when the app does not answer' do
      expect(ask(:post, '/connect')).to include('error' => 'already_connected')
      expect(response).to have_http_status(:conflict)

      connect_ai_agent(account, []).update!(state: 'disconnected', disconnected_at: 1.minute.ago)
      stub_app { Timeout::Error.new }
      expect(ask(:post, '/connect')).to include('error' => 'not_answered')
      expect(response).to have_http_status(:bad_gateway)

      notice_of(account).update!(held_until: 1.minute.from_now)
      expect(ask(:post, '/connect')).to include('error' => 'busy')
      expect(response).to have_http_status(:conflict)
    end
  end

  it 'is for administrators of an account of a website alone' do
    member = create(:user, account: account, role: :agent)
    store = create(:account)
    owner = create(:user, account: store, role: :administrator)
    move_site(account, [page('/a')])

    [[:get, '', {}], [:post, '/move', {}], [:put, '/help_center', { open: true }], [:post, '/connect', {}]].each do |method, action, params|
      expect(ask(method, action, by: member, **params)).to include('error' => 'forbidden')
      expect(response).to have_http_status(:forbidden)
      expect(ask(method, action, by: owner, of: store, **params)).to include('error' => 'no_website_account')
      expect(response).to have_http_status(:not_found)
    end
    expect([said, own.reload.archived?, move_of(account).waiting?, store.portals.count]).to eq([[], true, false, 0])
  end
end
