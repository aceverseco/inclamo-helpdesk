# frozen_string_literal: true

module Inclamo
  module Comments
    # The comments of a Facebook Page (Client). The methods below follow Meta's
    # reference pages: Page published_posts, Page Post,
    # Object comments, Comment, Object likes, and the Messenger platform's
    # Private Replies.
    class FacebookClient < Client
      # `is_hidden` and `from` are answered to a token of the Page.
      COMMENT_FIELDS = 'id,message,created_time,from{id,name},parent{id},is_hidden,user_likes,attachment{type}'
      POST_FIELDS = 'id,message,story,created_time,updated_time,permalink_url,full_picture,status_type,is_published'
      # At most 100 posts and comments a page; comments are asked for in smaller ones.
      POSTS_PER_PAGE = 50
      COMMENTS_PER_PAGE = 50

      # --- reading ----------------------------------------------------------

      def posts(after: nil, limit: POSTS_PER_PAGE)
        page_of(get("#{page_id}/published_posts", fields: POST_FIELDS, limit: limit, after: after)) { |post| remote_post(post) }
      end

      # Any post of the Page by id, one an ad was made of too.
      def post(external_id)
        remote_post(get(segment(external_id), fields: POST_FIELDS))
      end

      # Every comment under the post, the replies too, newest first.
      def comments(post_external_id, max_pages: MAX_PAGES)
        path = "#{segment(post_external_id)}/comments"
        read_all(max_pages) do |after|
          page_of(get(path, fields: COMMENT_FIELDS, filter: 'stream', order: 'reverse_chronological', limit: COMMENTS_PER_PAGE, after: after)) do |comment|
            remote_comment(comment, post_external_id)
          end
        end
      end

      def comment(external_id, **)
        remote_comment(get(segment(external_id), fields: COMMENT_FIELDS), nil)
      end

      # The replies under a comment: where a published reply is looked for.
      def replies(comment_external_id, max_pages: MAX_PAGES)
        path = "#{segment(comment_external_id)}/comments"
        read_all(max_pages) do |after|
          page_of(get(path, fields: COMMENT_FIELDS, order: 'reverse_chronological', limit: COMMENTS_PER_PAGE, after: after)) do |comment|
            remote_comment(comment, nil, parent: comment_external_id)
          end
        end
      end

      # --- actions ----------------------------------------------------------

      def reply(comment_external_id, text)
        created_id(write(:post, "#{segment(comment_external_id)}/comments", form: { message: text }))
      end

      def hide(external_id)
        succeeded(write(:post, segment(external_id), form: { is_hidden: true }))
      end

      def show(external_id)
        succeeded(write(:post, segment(external_id), form: { is_hidden: false }))
      end

      def like(external_id)
        succeeded(write(:post, "#{segment(external_id)}/likes"))
      end

      def unlike(external_id)
        succeeded(write(:delete, "#{segment(external_id)}/likes"))
      end

      def delete(external_id)
        succeeded(write(:delete, segment(external_id)))
      end

      private

      def remote_post(post)
        Remote::Post.new(external_id: post['id'].to_s, caption: post['message'].presence || post['story'].presence, media_type: post['status_type'],
                         permalink: post['permalink_url'], preview_url: post['full_picture'], posted_at: Remote.time(post['created_time']),
                         updated_at: Remote.time(post['updated_time']), published: post['is_published'])
      end

      def remote_comment(comment, post_external_id, parent: nil)
        from = comment['from'].to_h
        Remote::Comment.new(external_id: comment['id'].to_s, parent_external_id: comment.dig('parent', 'id')&.to_s || parent,
                            post_external_id: post_external_id, author_id: from['id']&.to_s, author_name: from['name'].presence,
                            text: comment['message'].presence, attachment_type: comment.dig('attachment', 'type'),
                            written_at: Remote.time(comment['created_time']), hidden: comment['is_hidden'], liked: comment['user_likes'])
      end
    end
  end
end
