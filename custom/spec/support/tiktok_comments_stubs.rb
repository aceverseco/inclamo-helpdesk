# frozen_string_literal: true

# TikTok API for Business as the specs of the Comments section see it
# (capability social-comments): the installation's app and switch, a store's
# connected TikTok account, and TikTok's answers and events in its own shape.
# Every id, name, text and token is made up.
#
#   include TiktokCommentsStubs
#   around { |example| with_tiktok_comments { example.run } }
module TiktokCommentsStubs
  API = 'https://business-api.tiktok.com/open_api/v1.3'
  APP_ID = '7000000000000000999'
  APP_SECRET = 'tiktok-business-secret-for-specs'
  OPEN_ID = '-000AbCdEfGhIjKlMnOpQrStUvWxYz0123456789'
  ACCESS_TOKEN = 'act.tiktok-access-token-for-specs'
  REFRESH_TOKEN = 'rft.tiktok-refresh-token-for-specs'
  VIDEO_ID = '7300000000000000001'
  # A commenter as TikTok names one, with characters no id of the helpdesk has.
  COMMENTER = '+ABc1D2/E0fGhijklMNOrD34vDW'
  COMMENTER_ID = '-ABc1D2_E0fGhijklMNOrD34vDW'
  HELPDESK = 'https://helpdesk.example.com'
  TIKTOK_COMMENTS_ENV = {
    INCLAMO_COMMENTS_TIKTOK: 'true', INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '*', TIKTOK_BUSINESS_APP_ID: APP_ID, TIKTOK_BUSINESS_APP_SECRET: APP_SECRET,
    FRONTEND_URL: HELPDESK
  }.freeze

  # The installation with comments of TikTok on.
  def with_tiktok_comments(**env, &)
    with_real_redis { with_modified_env(TIKTOK_COMMENTS_ENV.merge(env), &) }
  end

  def forget_tiktok
    kept = %w[INCLAMO_TIKTOK_COMMENTS* inclamo:comments:poll:* inclamo:comments:removed:*]
    Redis::Alfred.with { |redis| kept.flat_map { |keys| redis.keys(keys) }.each { |key| redis.del(key) } }
  end

  # The calls counted so far, and the pauses.
  def forget_quota
    Redis::Alfred.with { |redis| redis.keys('INCLAMO_TIKTOK_COMMENTS_QUOTA*').each { |key| redis.del(key) } }
  end

  # The Redis of the environment in place of the in-memory one of Chatwoot's specs,
  # which runs no scripts (Quota) and is another one in each thread. It is not
  # rolled back with an example, so what is of TikTok starts and ends empty.
  def with_real_redis
    in_memory = $alfred # rubocop:disable Style/GlobalVars
    real = ConnectionPool.new(size: 5, timeout: 1) { Redis::Namespace.new('specs', redis: Redis.new(Redis::Config.app), warning: true) }
    $alfred = real # rubocop:disable Style/GlobalVars
    forget_tiktok
    yield
  ensure
    forget_tiktok
    $alfred = in_memory # rubocop:disable Style/GlobalVars
    real.shutdown(&:close)
  end

  # A store's TikTok account with a live authorization; its comments have an inbox
  # unless it says otherwise.
  def connect_tiktok(account, external_id: OPEN_ID, inbox: true, authorization: {}, **attributes)
    record = Inclamo::CommentAccount.create!(account: account, platform: 'tiktok', external_id: external_id, name: 'example.store',
                                             started_at: 2.days.ago, confirmed_at: 2.days.ago, **attributes)
    record.create_authorization!(access_token: ACCESS_TOKEN, access_token_expires_at: 20.hours.from_now, refresh_token: REFRESH_TOKEN,
                                 refresh_token_expires_at: 300.days.from_now, scopes: Inclamo::Comments::Tiktok::SCOPES,
                                 webhook_since: 2.days.ago, **authorization)
    Inclamo::Comments::Mapping.create_inbox!(record) if inbox
    record
  end

  # Answers `data` at a path of the API; each request it answered is pushed to
  # `seen`. A block gives the data by the request.
  def stub_tiktok(method, path, data = {}, seen: nil, **error)
    stub_request(method, %r{\A#{Regexp.escape("#{API}/#{path}/")}(\?|\z)}).to_return do |request|
      seen&.push(request)
      answer = block_given? ? yield(request) : data
      tiktok_answer(answer, **error)
    end
  end

  def tiktok_answer(data = {}, code: 0, message: 'OK', status: 200)
    { status: status, body: { code: code, message: message, request_id: 'request-for-specs', data: data }.to_json,
      headers: { 'Content-Type' => 'application/json' } }
  end

  def tiktok_query(request)
    URI.decode_www_form(request.uri.query.to_s).to_h
  end

  def tiktok_json(request)
    JSON.parse(request.body)
  end

  # The answer to a sign-in or a renewal.
  def tiktok_grant(**more)
    { access_token: 'act.new-access-token-for-specs', expires_in: 86_400, refresh_token: 'rft.new-refresh-token-for-specs', refresh_token_expires_in: 31_536_000,
      open_id: OPEN_ID, scope: Inclamo::Comments::Tiktok::SCOPES.join(','), token_type: 'Bearer' }.merge(more)
  end

  # A post as business/video/list answers it.
  def tiktok_video(id: VIDEO_ID, at: 3.hours.ago, **more)
    { item_id: id, media_type: 'VIDEO', caption: 'Our new lamp', share_url: "https://www.tiktok.com/@example.store/video/#{id}",
      thumbnail_url: 'https://p16.example.com/lamp.jpg', create_time: at.to_i.to_s }.merge(more)
  end

  # A comment as business/comment/list answers it.
  def tiktok_comment(id: '7310000000000000001', text: 'How much is the lamp?', at: 5.minutes.ago, **more)
    { comment_id: id, video_id: VIDEO_ID, unique_identifier: COMMENTER, username: 'jamie.example', display_name: 'Jamie Example', create_time: at.to_i.to_s,
      text: text, likes: 0, replies: 0, owner: false, liked: false, pinned: false, status: 'PUBLIC' }.merge(more)
  end

  def tiktok_list(name, *items, has_more: false, cursor: items.size)
    { name => items, has_more: has_more, cursor: cursor }
  end

  # An event of the webhook.
  def tiktok_event(action, comment_id: '7310000000000000001', at: 1.minute.ago, open_id: OPEN_ID, parent: nil, **more)
    { client_key: APP_ID, event: 'comment.update', create_time: at.to_i, user_openid: open_id,
      content: { comment_id: comment_id.to_i, video_id: VIDEO_ID.to_i, parent_comment_id: parent&.to_i, comment_type: parent ? 'reply' : 'comment',
                 comment_action: action, timestamp: (at.to_f * 1000).to_i, unique_identifier: COMMENTER, text: 'How much is the lamp?' }.compact.merge(more).to_json }
  end

  # Hands an event to the inbound service, as the webhook's job does.
  def deliver_tiktok(action, **)
    entry = Inclamo::Comments::Receiving::Tiktok.entry_of(JSON.parse(tiktok_event(action, **).to_json))
    Inclamo::Comments::Receiving::Webhook.new('tiktok', entry).call
  end

  # One reading of the account's posts, as the schedule starts it.
  def read_tiktok(comment_account)
    Inclamo::Comments::PollAccountJob.perform_now(comment_account.id)
  end

  def signed_tiktok(body, at: Time.current, secret: APP_SECRET)
    "t=#{at.to_i},s=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{at.to_i}.#{body}")}"
  end
end
