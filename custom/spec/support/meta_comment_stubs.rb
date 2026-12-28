# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_access_stubs')

# Comments under the posts of the example Page and of its Instagram account, in
# Meta's shape as it was seen on 24 December 2026, and Meta's notices of them.
# Every id, name and text is made up. The setups of `set_up_comments` begin on
# 1 December 2026 at 9:00.
module MetaCommentStubs
  POST = '1001'
  MEDIA = '17900000000000001'
  WRITTEN_AT = Time.utc(2026, 12, 2, 10)
  # Meta's id and the name of shoppers and of the store, as `from` has them.
  ALICE = %w[5001 Alice].freeze
  BOB = %w[5002 Bob].freeze
  STORE = [MetaStubs::PAGE_ID, 'Example Boots'].freeze
  INSTAGRAM_ALICE = %w[6001 alice.a].freeze
  INSTAGRAM_BOB = %w[6002 bob_b].freeze
  INSTAGRAM_STORE = [MetaStubs::INSTAGRAM_ID, 'example.boots'].freeze

  # --- what the helpdesk makes of Meta's answers ---

  # A Page's post is named by its short id, as in the id of its comments.
  def comment_publication(setup, id = nil, **facts)
    id ||= setup.network == 'facebook' ? POST : MEDIA
    id = "#{setup.source_id}_#{id}" if setup.network == 'facebook' && id.exclude?('_')
    source = Inclamo::Meta::Source.new(network: setup.network, external_id: setup.source_id, inbox: setup.inbox)
    Inclamo::Meta::Publication.new(source: source, id: id, listed_id: id, type: 'post', caption: 'Winter boots are back',
                                   account_name: setup.network == 'facebook' ? STORE.last : INSTAGRAM_STORE.last,
                                   permalink: 'https://www.facebook.com/example/posts/1', preview_url: 'https://scontent.example.com/boots.jpg',
                                   published_at: Time.utc(2026, 11, 20, 10), **facts)
  end

  # `by`: one of the people above, nil when Meta does not say who.
  def remote_comment(id, by: ALICE, text: 'How much?', at: WRITTEN_AT, **facts)
    Inclamo::Meta::RemoteComment.new(external_id: id, author_id: by&.first, author_name: by&.last, text: text, written_at: at,
                                     hidden: false, named: [], **facts)
  end

  # Takes them in under one publication, as a refresh does.
  def take_comments(setup, *comments, publication: comment_publication(setup))
    Inclamo::Meta::CommentIntake.new(setup).take(publication, comments)
  end

  def stored_comment(setup, id)
    setup.comments.find_by(external_id: id)
  end

  # --- Meta's answers ---

  def meta_time(time)
    time.utc.strftime('%Y-%m-%dT%H:%M:%S+0000')
  end

  # `under`: another such comment. `tags`: the people the text names, their ids
  # with what it calls them.
  def facebook_comment(id, by: ALICE, text: 'How much?', at: WRITTEN_AT, under: nil, hidden: false, attachment: nil, tags: {})
    {
      id: id, message: text, from: meta_person(by, :name), created_time: meta_time(at), is_hidden: hidden,
      parent: under&.slice(:id, :from), attachment: attachment && { type: attachment },
      permalink_url: "https://www.facebook.com/example/posts/1?comment_id=#{id.split('_').last}",
      message_tags: tags.map { |tag, name| { id: tag, name: name, type: 'user', offset: text.index(name), length: name.length } }.presence
    }.compact
  end

  # `replies`: more such comments, which Instagram lists under this one.
  def instagram_comment(id, by: INSTAGRAM_ALICE, text: 'How much?', at: WRITTEN_AT, under: nil, hidden: false, replies: [], more_replies: nil)
    listed = replies.map { |reply| reply.merge(parent_id: id) }
    {
      id: id, text: text, username: by&.last, from: meta_person(by, :username), timestamp: meta_time(at), hidden: hidden,
      parent_id: under, replies: ({ data: listed, paging: meta_paging(more_replies) } if replies.any?)
    }.compact
  end

  def meta_person(person, name)
    person && [[:id, person.first], [name, person.last]].to_h
  end

  # `more`: the cursor of the comments that are not here.
  def facebook_post(id = POST, comments: [], more: nil, at: Time.utc(2026, 11, 20, 10), **facts)
    {
      id: "#{MetaStubs::PAGE_ID}_#{id}", message: "Post #{id}", created_time: meta_time(at),
      permalink_url: "https://www.facebook.com/#{MetaStubs::PAGE_ID}/posts/#{id}", full_picture: "https://scontent.example.com/#{id}.jpg",
      comments: ({ data: comments, paging: meta_paging(more) } if comments.any?), **facts
    }.compact
  end

  def instagram_media(id = MEDIA, comments: [], more: nil, at: Time.utc(2026, 11, 20, 10), **facts)
    {
      id: id, caption: "Media #{id}", media_type: 'IMAGE', media_product_type: 'FEED', media_url: "https://scontent.example.com/#{id}.jpg",
      permalink: "https://www.instagram.com/p/#{id}/", timestamp: meta_time(at), username: INSTAGRAM_STORE.last,
      comments: ({ data: comments, paging: meta_paging(more) } if comments.any?), **facts
    }.compact
  end

  # The lists a refresh of a Page reads.
  def stub_facebook_posts(*posts, reels: [])
    stub_meta("#{MetaStubs::PAGE_ID}/published_posts", { data: posts, paging: meta_paging(nil) })
    stub_meta("#{MetaStubs::PAGE_ID}/video_reels", { data: reels, paging: meta_paging(nil) })
  end

  def stub_instagram_media(*media)
    stub_meta("#{MetaStubs::INSTAGRAM_ID}/media", { data: media, paging: meta_paging(nil) })
  end

  # What is asked of a comment or publication that is deleted.
  def stub_gone(id)
    stub_meta_error(id, 100, subcode: 33)
  end

  def reads_of(path)
    a_request(:get, %r{\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{path}")}\?})
  end

  # --- Meta's notices ---

  # One of a Page's `feed`; `facts` change or add to its value.
  def facebook_change(comment_id = '1001_1', verb: 'add', post: POST, **facts)
    { field: 'feed', value: { item: 'comment', verb: verb, comment_id: comment_id, post_id: "#{MetaStubs::PAGE_ID}_#{post}",
                              message: 'How much?', from: { id: ALICE.first, name: ALICE.last }, **facts } }
  end

  def instagram_change(comment_id = '18000000000000001', field: 'comments', **facts)
    { field: field, value: { id: comment_id, text: 'How much?', from: { id: INSTAGRAM_ALICE.first, username: INSTAGRAM_ALICE.last },
                             media: { id: MEDIA, media_product_type: 'FEED' }, **facts } }
  end

  # The entry of a notice, with a private message in it when there is a `message`.
  def meta_entry(id, *changes, at: WRITTEN_AT, message: nil)
    private_message = message && [{ sender: { id: '5000000000000001' }, recipient: { id: id }, timestamp: at.to_i * 1000,
                                    message: { mid: "m_#{message}", text: message } }]
    { id: id, time: at.to_i, changes: changes.presence, messaging: private_message }.compact
  end

  def deliver_to_page(*entries, secret: MetaAccessStubs::APP_SECRET)
    body = { object: 'page', entry: entries }.to_json
    post '/bot', params: body, headers: { 'CONTENT_TYPE' => 'application/json',
                                          'HTTP_X_HUB_SIGNATURE' => "sha1=#{OpenSSL::HMAC.hexdigest('SHA1', secret, body)}" }
  end

  def deliver_to_instagram(*entries, secret: MetaAccessStubs::APP_SECRET)
    body = { object: 'instagram', entry: entries }.to_json
    post '/webhooks/instagram', params: body, headers: { 'CONTENT_TYPE' => 'application/json',
                                                         'X-Hub-Signature-256' => "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, body)}" }
  end
end

RSpec.configure { |config| config.include MetaCommentStubs }
