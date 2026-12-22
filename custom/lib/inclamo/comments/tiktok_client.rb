# frozen_string_literal: true

module Inclamo
  module Comments
    # The comments under a TikTok account's own videos and photo posts, by the same
    # names as Client (Client.for_account). The calls are TikTok API for Business,
    # Accounts API: business/video/list and business/comment/{list, reply/list,
    # reply/create, hide, like, delete}.
    #
    # TikTok names a comment by its post and its id together, so the calls about one
    # comment look the post up in what the helpdesk holds; #comment takes it from the
    # caller, who has it from an event.
    #
    # TikTok gives a commenter's id with characters no id of ours has: it is kept in
    # the other alphabet of base64 (.author_id). It does not say the store's own id
    # there, but marks its comments, which then carry the account's.
    class TiktokClient
      POSTS_PER_PAGE = 20
      COMMENTS_PER_PAGE = 30
      POST_FIELDS = %w[item_id media_type thumbnail_url share_url caption create_time].freeze
      # TikTok sorts the first 500 comments of a post; those beyond come by likes, and
      # may come twice.
      IN_ORDER = 500
      # How many comments of one post have the rest of their replies asked for in one
      # reading: TikTok sends three along with each.
      REPLY_LISTS = 20
      # A reading of all posts waits for TikTok's limits no longer than this: less
      # than PollAccountJob holds its lock.
      READING_TIME = 8.minutes
      # A person's action waits for its turn this long.
      ACTION_TIME = 3.seconds

      BASE64 = %r{\A[A-Za-z0-9+/]{1,126}={0,2}\z}

      class << self
        # reading: true for the poll, which waits for TikTok's limits and leaves room
        # for others under them.
        def for_account(comment_account, reading: false, **)
          raise Tiktok::NotConnected, 'this installation has no app at TikTok' unless Tiktok.configured?
          raise Tiktok::NotConnected, 'nobody authorized the app for the TikTok account' unless comment_account.authorization&.live?

          new(account_id: comment_account.external_id, access: Tiktok::Access.new(comment_account.authorization), reading: reading, **)
        end

        def author_id(identifier)
          value = identifier.to_s
          return if value.blank?

          value.match?(BASE64) ? value.tr('+/', '-_').delete('=') : Digest::SHA256.hexdigest(value)
        end
      end

      def initialize(account_id:, access:, reading: false, time_limit: Tiktok::Api::TIME_LIMIT)
        @account_id = account_id
        @access = access
        @reading = reading
        @until_time = Time.current + READING_TIME if reading
        @time_limit = time_limit
      end

      # Never prints the token.
      def inspect
        "#<#{self.class.name} account_id=#{@account_id.inspect}>"
      end

      # --- reading ----------------------------------------------------------

      # The account's public posts, newest first. TikTok may answer a page with fewer
      # than it was asked for and go on, so an empty one is not the end.
      def posts(after: nil, limit: POSTS_PER_PAGE)
        loop do
          data = get('business/video/list', fields: POST_FIELDS, cursor: after, max_count: limit)
          page = Remote::Page.new(items: list_of(data, 'videos').map { |post| remote_post(post) }, after: following(data, after))
          return page if page.items.any? || page.after.nil?

          after = page.after
        end
      end

      def post(external_id)
        id = segment(external_id)
        found = list_of(get('business/video/list', fields: POST_FIELDS, filters: { video_ids: [id] }), 'videos').find { |post| post['item_id'].to_s == id }
        found ? remote_post(found) : raise(Error::NotFound, 'TikTok has no such post')
      end

      # Every comment under the post, the hidden ones and the replies too, newest
      # first. The reading is complete only when TikTok showed the end of every list.
      def comments(post_external_id, max_pages: Client::MAX_PAGES)
        post_id = segment(post_external_id)
        found = {}
        longer = []
        complete, error = pages(max_pages) do |cursor|
          get('business/comment/list', video_id: post_id, include_replies: true, sort_field: 'create_time', sort_order: 'desc', cursor: cursor,
                                       max_count: COMMENTS_PER_PAGE).tap do |data|
            list_of(data, 'comments').each { |comment| longer << comment if take(comment, post_id, found) }
          end
        end
        complete &&= found.size <= IN_ORDER
        if error.nil?
          all, error = read_longer(longer, post_id, found)
          complete &&= all
        end
        Remote::Reading.new(comments: found.values, complete: complete, error: error)
      end

      # post_id: the post's id when the helpdesk does not hold the comment.
      def comment(external_id, post_id: nil)
        id = segment(external_id)
        post = post_id ? segment(post_id) : post_of(id)
        found = list_of(get('business/comment/list', video_id: post, comment_ids: [id], max_count: COMMENTS_PER_PAGE), 'comments')
                .find { |comment| comment['comment_id'].to_s == id }
        # TikTok's list may be behind its event, so this does not say that it is gone.
        found ? remote_comment(found, post) : raise(Error::InvalidResponse, 'TikTok does not list the comment')
      end

      # The replies under a first-level comment. Every reply of ours stands under one
      # (Platform::Tiktok#reply_target), so under another reply there are none.
      def replies(comment_external_id, max_pages: Client::MAX_PAGES)
        id = segment(comment_external_id)
        return Remote::Reading.new(comments: [], complete: true) if Inclamo::Comment.known(TIKTOK, id)&.parent_external_id.present?

        replies_under(id, post_of(id), max_pages)
      end

      # --- actions ----------------------------------------------------------

      def reply(comment_external_id, text)
        id = segment(comment_external_id)
        data = post_call('business/comment/reply/create', video_id: post_of(id), comment_id: id, text: text)
        data['comment_id'].presence&.to_s || raise(Error::InvalidResponse, 'TikTok answered without an id')
      end

      def hide(external_id)
        change('business/comment/hide', external_id, 'HIDE', in_post: true)
      end

      def show(external_id)
        change('business/comment/hide', external_id, 'UNHIDE', in_post: true)
      end

      def like(external_id)
        change('business/comment/like', external_id, 'LIKE')
      end

      def unlike(external_id)
        change('business/comment/like', external_id, 'UNLIKE')
      end

      # TikTok deletes the account's own comments only.
      def delete(external_id)
        change('business/comment/delete', external_id)
      end

      private

      def change(path, external_id, action = nil, in_post: false)
        id = segment(external_id)
        post_call(path, comment_id: id, video_id: (post_of(id) if in_post), action: action)
        true
      end

      # --- comments -----------------------------------------------------------

      # Keeps the comment and the replies that came with it. Whether it has more.
      def take(comment, post_id, found)
        id = comment['comment_id'].to_s
        return false if found.key?(id)

        found[id] = remote_comment(comment, post_id)
        replies = Array(comment['reply_list'])
        replies.each { |reply| found[reply['comment_id'].to_s] ||= remote_comment(reply, post_id, parent: id) }
        comment['replies'].to_i > replies.size
      end

      # The rest of the replies: whether all of them were read, and what cut them.
      # TikTok does not list the replies to a hidden comment.
      def read_longer(comments, post_id, found)
        listed, hidden = comments.partition { |comment| comment['status'] != 'HIDDEN' }
        listed.first(REPLY_LISTS).each do |comment|
          reading = replies_under(comment['comment_id'].to_s, post_id, Client::MAX_PAGES)
          reading.comments.each { |reply| found[reply.external_id] = reply }
          return [false, reading.error] unless reading.complete
        rescue Error::Refused
          # Deleted since the list was made, for one.
          return [false, nil]
        rescue Error => e
          return [false, e]
        end
        [hidden.empty? && listed.size <= REPLY_LISTS, nil]
      end

      def replies_under(comment_id, post_id, max_pages)
        found = []
        complete, error = pages(max_pages) do |cursor|
          get('business/comment/reply/list', video_id: post_id, comment_id: comment_id, sort_field: 'create_time', sort_order: 'desc', cursor: cursor,
                                             max_count: COMMENTS_PER_PAGE).tap do |data|
            found.concat(list_of(data, 'comments').map { |reply| remote_comment(reply, post_id, parent: comment_id) })
          end
        end
        Remote::Reading.new(comments: found.uniq(&:external_id), complete: complete, error: error)
      end

      # The post of a comment the helpdesk holds.
      def post_of(comment_external_id)
        Inclamo::Comment.known(TIKTOK, comment_external_id)&.post&.external_id || raise(Error::NotFound, 'the helpdesk does not know the post of this comment')
      end

      # `owner` says whether the account itself wrote it; without it nobody knows.
      def remote_comment(comment, post_id, parent: nil)
        author = { true => @account_id, false => self.class.author_id(comment['unique_identifier']) }[comment['owner']]
        Remote::Comment.new(
          external_id: comment['comment_id'].to_s, parent_external_id: Tiktok.id(comment['parent_comment_id']) || parent, post_external_id: post_id,
          author_id: author, author_name: comment['display_name'].presence || comment['username'].presence, text: comment['text'].presence,
          attachment_type: ('photo' if comment['image_url'].present?), written_at: Tiktok.time(comment['create_time']),
          hidden: { 'HIDDEN' => true, 'PUBLIC' => false }[comment['status']], liked: comment['liked']
        )
      end

      # TikTok's count of the comments is up to two days old, so it is left out: a
      # post without any by that count may have the first ones now.
      def remote_post(post)
        Remote::Post.new(external_id: post['item_id'].to_s, caption: post['caption'].presence, media_type: post['media_type'],
                         permalink: post['share_url'].presence, preview_url: post['thumbnail_url'].presence, posted_at: Tiktok.time(post['create_time']))
      end

      # --- calls --------------------------------------------------------------

      # Reads a list to its end or to `max_pages`: whether the end was reached, and
      # what cut it. The first page's failure is the caller's.
      def pages(max_pages)
        cursor = nil
        max_pages.times do |number|
          cursor = following(yield(cursor), cursor)
          return [true, nil] if cursor.nil?
        rescue Error => e
          raise if number.zero?

          return [false, e]
        end
        [false, nil]
      end

      # The cursor of the next page. One that does not move would be read for ever.
      def following(data, asked)
        return unless data['has_more'] == true

        cursor = data['cursor'].presence&.to_s
        raise Error::InvalidResponse, 'TikTok gave no next page' if cursor.nil? || cursor == asked.to_s

        cursor
      end

      # A list that is left out is an empty one only where TikTok says that nothing
      # follows: a comment missing from a complete reading counts as deleted.
      def list_of(data, name)
        items = data[name]
        items = [] if items.nil? && data['has_more'] == false
        raise Error::InvalidResponse, 'TikTok answered without a list' unless items.is_a?(Array)

        items.select { |item| item.is_a?(Hash) }
      end

      def get(path, **query)
        call(path) { |token| Tiktok::Api.get(path, query: { business_id: @account_id, **query }, access_token: token, time_limit: @time_limit) }
      end

      def post_call(path, **json)
        call(path) { |token| Tiktok::Api.post(path, json: { business_id: @account_id, **json }, access_token: token, time_limit: @time_limit) }
      end

      def call(path)
        @access.with_token do |token|
          Tiktok::Quota.take(path, account_id: @account_id, until_time: @until_time || (Time.current + ACTION_TIME), reading: @reading)
          yield token
        rescue Error::Throttled => e
          Tiktok::Quota.pause!(path) if e.code || e.http_status
          raise
        end
      end

      def segment(id)
        value = id.to_s
        raise ArgumentError, 'invalid TikTok id' unless value.match?(Client::ID_FORMAT)

        value
      end
    end
  end
end
