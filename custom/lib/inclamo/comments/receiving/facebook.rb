# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The comments of a Page's `feed` (Meta's Page webhook reference: item
      # "comment" with its verb, comment_id, parent_id, post_id, from, message,
      # and `post` with the post's own state).
      class Facebook
        KINDS = {
          'add' => :written, 'edit' => :changed, 'edited' => :changed, 'hide' => :changed, 'unhide' => :changed,
          'remove' => :removed, 'delete' => :removed
        }.freeze
        HIDDEN = { 'hide' => true, 'unhide' => false }.freeze

        # Receiving::Change, or nil for a verb that changes nothing here.
        def change(_entry, change)
          value = change['value']
          kind = KINDS[value['verb']]
          Change.new(kind: kind, comment: comment_of(value), post: post_of(value)) if kind
        end

        # Whether the Page itself wrote the comment; nil when Meta does not say
        # who did.
        def own?(comment_account, comment)
          comment.author_id == comment_account.external_id if comment.author_id.present?
        end

        # The comment that one of the Page's own answers.
        def answered(parent, _comment)
          parent
        end

        # An ad that was never published as a post.
        def ad_post?(_comment, post)
          post&.published == false
        end

        private

        # The parent of a first-level comment is the post. `created_time` is the
        # comment's own only when it is written.
        def comment_of(value)
          from = value['from'].to_h
          Remote::Comment.new(
            external_id: value['comment_id'].to_s, post_external_id: value['post_id'].to_s,
            parent_external_id: (value['parent_id'].to_s.presence unless value['parent_id'].to_s == value['post_id'].to_s),
            author_id: from['id'].to_s.presence, author_name: from['name'].presence, text: value['message'].presence,
            attachment_type: %w[photo video].find { |type| value[type].present? },
            written_at: (Remote.time(value['created_time']) if value['verb'] == 'add'), hidden: HIDDEN[value['verb']],
            ad_id: value['ad_id'].to_s.presence
          )
        end

        def post_of(value)
          post = value['post'].to_h
          Remote::Post.new(external_id: value['post_id'].to_s, media_type: post['status_type'], permalink: post['permalink_url'],
                           published: post['is_published'])
        end
      end
    end
  end
end
