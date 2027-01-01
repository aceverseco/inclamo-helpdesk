# frozen_string_literal: true

require Rails.root.join('custom/spec/support/entry_requests')

# The store app's side of docs/app-website-account.md as the helpdesk's specs
# see it, and the website accounts it is told of.
module WebsiteAccountNoticeStubs
  include EntryRequests

  APP_URL = 'https://app.example.test/helpdesk'
  ACCOUNT_URL = %r{\Ahttps://app\.example\.test/helpdesk/accounts/\d+\z}
  CHAT = 'https://chat.example.test/hooks/synthetic'
  # The contract's worked example, letter for letter as in the app's own test:
  # a change of the signed text on one side fails on it.
  EXAMPLE = {
    secret: 'test-secret-not-for-production-0123456789abcdef',
    timestamp: 1_800_007_260,
    request_id: 'c2a7f0b4-3d5e-4f61-8a92-7b1c0d9e6f53',
    path: '/helpdesk/accounts/42',
    body: '{"contract":2,"helpdesk_url":"https://helpdesk.example.com","state":"active","created_at":"2027-01-15T10:00:00Z"}',
    signature: 'sha256=aa6f76eba93a132e7934f915d2d6b05e8d7c5e283a8ce5f8843cd9fcb53d47b7'
  }.freeze

  # An account that belongs to a website, with its inbox unless told.
  def website_account(website_url: 'https://site.example', **)
    account = create(:account, **)
    Inclamo::WebsiteAccount.create!(account: account, made_via: 'operator', language: 'en')
    create(:channel_widget, account: account, website_url: website_url) if website_url
    account
  end

  def account_url(account_id)
    "#{APP_URL}/accounts/#{account_id}"
  end

  # What the app answers about an account by the contract: it reads every field and
  # takes whatever it is told.
  def confirmation(account_id, state, **with)
    outcome = { 'active' => 'created', 'suspended' => 'suspended', 'erased' => 'erased' }.fetch(state)
    answer = { contract: 2, account_id: account_id, outcome: outcome }
    answer.update(state: state, plan: 'free', userLimit: 5, site_url: 'taken') unless state == 'erased'
    answer.update(articles: 'taken', move_site: 'none') if state == 'active'
    answer.merge(with)
  end

  # Every request about any account is answered by the block, which is given
  # the account's id and the request's body, or else as confirmed. An answer is
  # a body, or a status with a body and headers.
  def stub_app
    stub_request(:put, ACCOUNT_URL).to_return do |request|
      id = request.uri.path.split('/').last.to_i
      body = JSON.parse(request.body)
      said << [id, body, request.headers]
      answered(block_given? ? yield(id, body) : confirmation(id, body['state']))
    end
  end

  def answered(answer)
    raise answer if answer.is_a?(Exception)

    answer = { status: 200, body: answer } unless answer.key?(:status)
    text = answer[:body].is_a?(String) ? answer[:body] : answer[:body].to_json
    { status: answer[:status], body: text, headers: { 'Content-Type' => 'application/json' }.merge(answer[:headers] || {}) }
  end

  def refusal(status, error = nil, **headers)
    body = error ? { error: error, message: 'for a developer' } : 'Not Found'
    { status: status, body: body, headers: headers.transform_keys { |name| name.to_s.tr('_', '-') } }
  end

  # The requests the app was sent, in their order: the account, the body and
  # the headers of each.
  def said
    @said ||= []
  end

  def states_said(account = nil)
    said.select { |id, _| account.nil? || id == account.id }.map { |_, body| body['state'] }
  end

  def request_ids
    said.map { |_, _, headers| headers['X-Inclamo-Request-Id'] }
  end

  def notice_of(account)
    Inclamo::WebsiteAccountNotice.find_by(account_id: account.id)
  end

  def run
    Inclamo::WebsiteAccountNoticesJob.perform_now
  end

  # The lines posted to the operator's chat.
  def lines
    @lines ||= []
  end

  # What the hour's look and the day's lines leave in Redis.
  def forget_alarms
    Redis::Alfred.with do |redis|
      redis.scan_each(match: "#{format(Inclamo::OperatorAlarm::KEY, reason: 'website_account_notice')}:*") { |key| redis.del(key) }
      redis.scan_each(match: format(Inclamo::WebsiteAccountNotices::Alarms::POSTED, code: '*')) { |key| redis.del(key) }
      redis.del(Inclamo::WebsiteAccountNotices::Alarms::LOOKED)
    end
  end
end

# An installation whose operator set the shared secret, the app's address and
# the chat for alarms.
RSpec.shared_context 'with the app told of website accounts' do
  include WebsiteAccountNoticeStubs

  around do |example|
    with_modified_env INCLAMO_APP_PROVISIONING_SECRET: ProvisioningRequests::SECRET, INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS: nil,
                      INCLAMO_APP_URL: WebsiteAccountNoticeStubs::APP_URL, ALERT_WEBHOOK_URL: WebsiteAccountNoticeStubs::CHAT,
                      FRONTEND_URL: ProvisioningRequests::HELPDESK_URL do
      example.run
    end
  end

  before do
    # The SSRF filter resolves host names; specs have no DNS to ask.
    allow(Inclamo::Provisioning::AppRequest).to receive(:resolver).and_return(->(_host) { [IPAddr.new('93.184.216.34')] })
    allow(Kernel).to receive(:sleep)
    forget_alarms
    stub_request(:post, WebsiteAccountNoticeStubs::CHAT).to_return do |request|
      lines << JSON.parse(request.body).fetch('text')
      { status: 200 }
    end
  end

  after { forget_alarms }
end
