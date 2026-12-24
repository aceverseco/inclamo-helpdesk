# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_access_stubs')

# Meta's Graph API as the specs of the Comments section see it (capability
# social-comments): the installation's app and switches, a connected Page with
# its Instagram account, and Meta's answers in its own shape. Every id, name,
# text and token is made up.
#
#   include MetaCommentsStubs
#   around { |example| with_comments_on { example.run } }
module MetaCommentsStubs
  GRAPH = 'https://graph.facebook.com'
  GRAPH_VERSION = 'v25.0'
  META_APP_ID = '900000000000001'
  META_APP_SECRET = 'meta-app-secret-for-specs'
  PAGE_ID = '100000000000001'
  INSTAGRAM_ID = '17840000000000001'
  PAGE_TOKEN = 'page-token-for-specs'
  META_COMMENTS_ENV = {
    INCLAMO_META_COMMENT_ACCOUNTS: '*', FB_APP_ID: META_APP_ID, FB_APP_SECRET: META_APP_SECRET
  }.freeze

  # The installation with comments on. Chatwoot copies such settings to its
  # table and to Redis, which an example's transaction does not roll back.
  def with_comments_on(**env, &)
    forget_meta_settings
    with_modified_env(META_COMMENTS_ENV.merge(env), &)
  ensure
    forget_meta_settings
  end

  def forget_meta_settings
    InstallationConfig.where(name: %w[FB_APP_ID FB_APP_SECRET]).delete_all
    GlobalConfig.clear_cache
  end

  # A Page connected in Chatwoot, with its inbox and a token of its own.
  # Chatwoot subscribes it to direct messages as it is made.
  def connect_page(account, page_id: PAGE_ID, instagram_id: INSTAGRAM_ID, token: (page_id == PAGE_ID ? PAGE_TOKEN : "#{PAGE_TOKEN}-#{page_id}"),
                   name: 'Example Store')
    stub_chatwoot_subscription
    channel = Channel::FacebookPage.create!(account: account, page_id: page_id, instagram_id: instagram_id, page_access_token: token,
                                            user_access_token: 'user-token-for-specs')
    account.inboxes.create!(name: name, channel: channel)
  end

  # What an administrator set up for the Page and its Instagram account, now.
  def set_up_everything(inbox, **facts)
    networks = ['facebook', ('instagram' if inbox.channel.instagram_id)].compact
    networks.map { |network| set_up_comments(inbox, network: network, activated_at: Time.current, subscription_status: 'active', **facts) }
  end

  # The name an Instagram account answers of itself.
  def stub_instagram_name(name = 'example.store', instagram_id: INSTAGRAM_ID)
    stub_graph(:get, instagram_id, { username: name, id: instagram_id })
  end

  def stub_chatwoot_subscription
    stub_request(:any, %r{\Ahttps://graph\.facebook\.com/v[\d.]+/me/subscribed_apps}).to_return(status: 200, body: '{"success":true}')
  end

  # Answers `body` at a path of the Graph API; each request it answered is
  # pushed to `seen`.
  def stub_graph(method, path, body = {}, status: 200, seen: nil)
    stub_request(method, %r{\A#{Regexp.escape("#{GRAPH}/#{GRAPH_VERSION}/#{path}")}\?}).to_return do |request|
      seen&.push(request)
      { status: status, body: body.is_a?(String) ? body : body.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def graph_error(code, subcode: nil, message: 'Refused for specs', **more)
    { error: { message: message, type: 'OAuthException', code: code, error_subcode: subcode, fbtrace_id: 'trace-for-specs' }.compact.merge(more) }
  end

  def graph_query(request)
    URI.decode_www_form(request.uri.query.to_s).to_h
  end

  def graph_token(request)
    request.headers['Authorization'].to_s.delete_prefix('Bearer ')
  end

  def graph_form(request)
    URI.decode_www_form(request.body.to_s).to_h
  end

  # A comment as `/{post-id}/comments` answers it.
  def facebook_comment(id: "#{PAGE_ID}_1", text: 'How much is the lamp?', from: { id: '5000000000000001', name: 'Jamie Example' }, **more)
    { id: id, message: text, created_time: '2026-12-20T10:00:00+0000', from: from, is_hidden: false, user_likes: false }.merge(more)
  end

  # A comment as `/{media-id}/comments` answers it.
  def instagram_comment(id: '18000000000000001', text: 'Is it in stock?', from: { id: '6000000000000001', username: 'jamie.example' }, **more)
    { id: id, text: text, timestamp: '2026-12-20T10:00:00+0000', username: from[:username], from: from, hidden: false }.merge(more)
  end
end
