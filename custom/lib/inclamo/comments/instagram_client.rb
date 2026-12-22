# frozen_string_literal: true

module Inclamo
  module Comments
    # The comments of an Instagram professional account linked to a Page
    # (Client), called with that Page's token on graph.facebook.com. The
    # methods below follow Meta's reference pages: IG User media, IG Media
    # comments, IG Comment, IG Comment replies, IG User likes, and the
    # Instagram messaging platform's Private Replies.
    class InstagramClient < Client
      REPLY_FIELDS = 'id,text,timestamp,username,from{id,username},hidden,parent_id'
      COMMENT_FIELDS = "#{REPLY_FIELDS},replies.limit(50){#{REPLY_FIELDS}}".freeze
      MEDIA_FIELDS = 'id,caption,media_type,media_product_type,media_url,thumbnail_url,permalink,timestamp,comments_count'
      # Meta answers at most 50 comments a page.
      POSTS_PER_PAGE = 50
      COMMENTS_PER_PAGE = 50

      # --- reading ----------------------------------------------------------

      # The account's own name, or nil: what its inbox is called (Connections), and
      # how its comments are told from everybody else's (Receiving::Instagram#own?).
      def username
        get(account_id, fields: 'username')['username'].presence
      end

      def posts(after: nil, limit: POSTS_PER_PAGE)
        page_of(get("#{account_id}/media", fields: MEDIA_FIELDS, limit: limit, after: after)) { |media| remote_post(media) }
      end

      # Any media of the account by id, one an ad was made of too.
      def post(external_id)
        remote_post(get(segment(external_id), fields: MEDIA_FIELDS))
      end

      # Every comment under the media with its replies, newest first. A comment
      # with more replies than one page holds is read further on its own.
      def comments(post_external_id, max_pages: MAX_PAGES)
        cut = nil
        reading = read_all(max_pages) do |after|
          answer = get("#{segment(post_external_id)}/comments", fields: COMMENT_FIELDS, limit: COMMENTS_PER_PAGE, after: after)
          page = page_of(answer) { |comment| comment }
          items = page.items.flat_map do |comment|
            under = replies_of(comment, max_pages)
            cut ||= under unless under.complete
            [remote_comment(comment, post_external_id), *under.comments.each { |reply| reply.post_external_id = post_external_id }]
          end
          Remote::Page.new(items: items, after: page.after)
        end
        return reading unless cut

        Remote::Reading.new(comments: reading.comments, complete: false, error: reading.error || cut.error)
      end

      def comment(external_id, **)
        remote_comment(get(segment(external_id), fields: REPLY_FIELDS), nil)
      end

      # The replies under a first-level comment: where a published reply is looked for.
      def replies(comment_external_id, max_pages: MAX_PAGES, after: nil)
        path = "#{segment(comment_external_id)}/replies"
        read_all(max_pages) do |cursor|
          page_of(get(path, fields: REPLY_FIELDS, limit: COMMENTS_PER_PAGE, after: cursor || after)) do |reply|
            remote_comment(reply, nil, parent: comment_external_id)
          end
        end
      end

      # --- actions ----------------------------------------------------------

      # Only under a first-level comment (Platform#reply_target).
      def reply(comment_external_id, text)
        created_id(write(:post, "#{segment(comment_external_id)}/replies", form: { message: text }))
      end

      # Text only, a link in it: Instagram has no button for a private reply.
      # Sent by the Page the account is linked to.
      def private_message(comment_external_id, text:, button: nil)
        raise ArgumentError, 'Instagram takes no button in a private message' if button

        sent = write(:post, "#{page_id}/messages", json: { recipient: { comment_id: segment(comment_external_id) }, message: { text: text } })
        Remote::PrivateMessage.new(message_id: sent['message_id'].presence, recipient_id: sent['recipient_id'].presence)
      end

      def hide(external_id)
        succeeded(write(:post, segment(external_id), query: { hide: true }))
      end

      def show(external_id)
        succeeded(write(:post, segment(external_id), query: { hide: false }))
      end

      def like(external_id)
        succeeded(write(:post, "#{account_id}/likes", query: { comment_id: segment(external_id) }))
      end

      def unlike(external_id)
        succeeded(write(:delete, "#{account_id}/likes", query: { comment_id: segment(external_id) }))
      end

      def delete(external_id)
        succeeded(write(:delete, segment(external_id)))
      end

      private

      # The replies that came with a comment, and the rest when there are more.
      def replies_of(comment, max_pages)
        listed = comment['replies']
        return Remote::Reading.new(comments: [], complete: true) unless listed.is_a?(Hash)

        page = page_of(listed) { |reply| remote_comment(reply, nil, parent: comment['id'].to_s) }
        return Remote::Reading.new(comments: page.items, complete: true) unless page.after

        rest = replies(comment['id'], max_pages: max_pages, after: page.after)
        Remote::Reading.new(comments: page.items + rest.comments, complete: rest.complete, error: rest.error)
      rescue Error => e
        Remote::Reading.new(comments: page&.items.to_a, complete: false, error: e)
      end

      def remote_post(media)
        Remote::Post.new(external_id: media['id'].to_s, caption: media['caption'].presence, media_type: media['media_product_type'] || media['media_type'],
                         permalink: media['permalink'], preview_url: media['thumbnail_url'].presence || media['media_url'],
                         posted_at: Remote.time(media['timestamp']), comments_count: media['comments_count'])
      end

      # `from` names the author with an id; `username` alone comes without one.
      def remote_comment(comment, post_external_id, parent: nil)
        from = comment['from'].to_h
        Remote::Comment.new(external_id: comment['id'].to_s, parent_external_id: comment['parent_id'].presence&.to_s || parent,
                            post_external_id: post_external_id, author_id: from['id']&.to_s,
                            author_name: from['username'].presence || comment['username'].presence, text: comment['text'].presence,
                            written_at: Remote.time(comment['timestamp']), hidden: comment['hidden'])
      end
    end
  end
end
