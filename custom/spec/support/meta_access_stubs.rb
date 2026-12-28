# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_stubs')

# What Meta lets a Page's token do, what a Facebook login gives and what a Page
# sends to an app, as the specs of access to comments see them. The answers
# have Meta's shape; every id, name and token is made up.
module MetaAccessStubs
  APP_ID = '900000000000001'
  APP_SECRET = 'app-secret-for-specs'
  LOGIN = 'login-token-for-specs'
  USER_TOKEN = 'long-user-token-for-specs'
  NEW_TOKEN = 'new-page-token-for-specs'
  # What every connection of a Page asks for.
  MESSAGING_PERMISSIONS = %w[pages_manage_metadata business_management pages_messaging pages_show_list pages_read_engagement instagram_basic
                             instagram_manage_messages].freeze
  COMMENT_PERMISSIONS = %w[pages_read_user_content pages_manage_engagement instagram_manage_comments].freeze
  ALL_PERMISSIONS = [*MESSAGING_PERMISSIONS, *COMMENT_PERMISSIONS].freeze
  MESSAGES = %w[messages message_deliveries message_echoes message_reads standby messaging_handovers messaging_postbacks].freeze

  # A Page's subscription to the installation's app, kept as Meta may keep it:
  # a POST replaces the whole list. `fields` is nil when the app is not there.
  Subscription = Struct.new(:fields, :writes, :reads, keyword_init: true) do
    def answer
      apps = JSON.parse(Rails.root.join('custom/spec/fixtures/meta/subscribed_apps.json').read)['data']
      others, ours = apps.partition { |app| app['id'] != APP_ID }
      { data: fields ? [*others, { **ours.first, subscribed_fields: fields }] : others }.to_json
    end

    def write(body)
      writes << URI.decode_www_form(body).to_h.fetch('subscribed_fields').split(',')
      self.fields = writes.last
    end
  end

  def use_facebook_app(id: APP_ID, secret: APP_SECRET)
    allow(GlobalConfigService).to receive(:load).and_call_original
    allow(GlobalConfigService).to receive(:load).with('FB_APP_ID', anything).and_return(id)
    allow(GlobalConfigService).to receive(:load).with('FB_APP_SECRET', anything).and_return(secret)
  end

  # The helpdesk takes comments in only with a Facebook app (use_facebook_app).
  # `ai`: the accounts whose comments the AI may answer.
  def offering_comments(accounts: '*', ai: '*', &)
    with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: accounts.to_s, INCLAMO_META_COMMENT_AI_ACCOUNTS: ai.to_s, INCLAMO_META_GRAPH_URL: nil, &)
  end

  # `targets`: { permission => ids } of the permissions given for these only.
  def token_answer(scopes: ALL_PERMISSIONS, targets: {}, **facts)
    data = meta_fixture('page_token')['data']
    granular = scopes.map { |scope| { scope: scope, target_ids: targets[scope] }.compact }
    { data: data.merge('scopes' => scopes, 'granular_scopes' => granular, **facts.stringify_keys) }
  end

  # What Meta says of the token; `answer` as it is, or of these permissions.
  def stub_grants(token = MetaStubs::PAGE_TOKEN, answer: nil, status: 200, **)
    stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: { input_token: token })
                                                         .to_return(status: status, body: (answer || token_answer(**)).to_json)
  end

  def meta_error(code, subcode: nil)
    { error: { message: "Refused for specs with #{MetaStubs::PAGE_TOKEN}", type: 'OAuthException', code: code, error_subcode: subcode,
               fbtrace_id: 'TRACE' }.compact }
  end

  def grants_calls(token = MetaStubs::PAGE_TOKEN)
    a_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: { input_token: token })
  end

  # Meta's place for a Page's subscription. Answers it, to be looked at and changed.
  def stub_subscription(fields = MESSAGES, page_id: MetaStubs::PAGE_ID)
    subscription = Subscription.new(fields: fields&.dup, writes: [], reads: 0)
    stub_request(:get, subscribed_apps(page_id)).to_return do
      subscription.reads += 1
      { status: 200, body: subscription.answer }
    end
    stub_request(:post, subscribed_apps(page_id)).to_return do |request|
      subscription.write(request.body)
      { status: 200, body: '{"success":true}' }
    end
    subscription
  end

  def subscribed_apps(page_id = MetaStubs::PAGE_ID)
    %r{\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{page_id}/subscribed_apps")}(?:\?|\z)}
  end

  # A Facebook login that is taken and gives the Pages of the fixture, with
  # these permissions for the example Page.
  def stub_login(pages: meta_fixture('login_pages'), **)
    stub_meta('oauth/access_token', meta_fixture('login_token'))
    stub_meta('me/accounts', pages)
    stub_grants(NEW_TOKEN, **)
  end

  def set_up_comments(inbox, network: 'facebook', source_id: nil, **facts)
    source_id ||= network == 'facebook' ? inbox.channel.page_id : inbox.channel.instagram_id
    modes = Inclamo::Meta::Comments.modes('product_question' => 'draft', 'link_request' => 'draft')
    Inclamo::MetaCommentSource.create!(account: inbox.account, inbox: inbox, network: network, source_id: source_id, modes: modes,
                                       activated_at: Time.utc(2026, 12, 1, 9), **facts)
  end

  # Everything written to the log meanwhile, down to the debug level.
  def everything_logged
    log = StringIO.new
    capture = ActiveSupport::Logger.new(log, level: :debug)
    loggers = [Rails, ActionController::Base, ActionController::API, ActiveRecord::Base, ActiveJob::Base]
    originals = loggers.map(&:logger)
    loggers.each { |owner| owner.logger = capture }
    yield
    log.string
  ensure
    loggers.zip(originals).each { |owner, original| owner.logger = original }
  end
end

RSpec.configure { |config| config.include MetaAccessStubs }
