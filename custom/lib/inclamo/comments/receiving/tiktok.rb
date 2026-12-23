# frozen_string_literal: true

module Inclamo
  module Comments
    module Receiving
      # The comments of a TikTok account (TikTok's webhook reference: event
      # "comment.update"). One event tells that a comment was written or deleted, or
      # that who sees it changed; TikTok has no edits. An event does not name its
      # author, so a comment just written is read before it is shown
      # (TiktokClient#comment).
      #
      # Events come again and in any order: one older than what was heard of the
      # comment before changes nothing (Inclamo::TiktokCommentState).
      class Tiktok
        FIELD = 'comment.update'
        # Friends of the commenter still see it, the post's audience does not.
        STATES = {
          'delete' => Inclamo::TiktokCommentState::DELETED, 'set_to_hidden' => Inclamo::TiktokCommentState::HIDDEN,
          'set_to_friends_only' => Inclamo::TiktokCommentState::FRIENDS_ONLY, 'set_to_public' => Inclamo::TiktokCommentState::PUBLIC
        }.freeze

        # The event as EventsJob takes it: { "id" => the account, "time" => ...,
        # "changes" => [{ "field" => ..., "value" => ... }] }, or nil when it is none
        # of a comment. The comment's text stays out of it: the reading that names the
        # author brings the text too.
        def self.entry_of(event)
          content = JSON.parse(event['content'].to_s)
          return unless event['event'] == FIELD && event['user_openid'].present? && content.is_a?(Hash)

          ids = content.slice('comment_id', 'video_id', 'parent_comment_id').transform_values(&:to_s)
          { 'id' => event['user_openid'].to_s, 'time' => event['create_time'],
            'changes' => [{ 'field' => FIELD, 'value' => ids.merge(content.slice('comment_action', 'timestamp')) }] }
        rescue JSON::ParserError
          nil
        end

        # Receiving::Change, or nil.
        def change(entry, change)
          value = change['value']
          return unless change['field'] == FIELD && value.is_a?(Hash)
          return unless value.values_at('comment_id', 'video_id').all? { |id| id.to_s.match?(Client::ID_FORMAT) }

          action = value['comment_action']
          return written(value) if action == 'insert'

          state = STATES[action]
          at = Comments::Tiktok.time(value['timestamp'])
          changed(entry, value, state, at) if state && at
        end

        # TikTok marks the account's own comments, and TiktokClient gives those the
        # account's id. Nil when TikTok did not say who wrote it.
        def own?(comment_account, comment)
          comment.author_id == comment_account.external_id if comment.author_id.present?
        end

        # A reply names the comment it answers.
        def answered(parent, _comment)
          parent
        end

        # The account's own posts only: comments under ads are read in another way.
        def ad_post?(_comment, _post)
          false
        end

        private

        # One the helpdesk holds already, or that was deleted since, is not read.
        def written(value)
          return if Inclamo::Comment.known(TIKTOK, value['comment_id'])
          return if Inclamo::TiktokCommentState.exists?(external_id: value['comment_id'], state: Inclamo::TiktokCommentState::DELETED)

          Change.new(kind: :written, comment: comment_of(value), post: post_of(value))
        end

        def changed(entry, value, state, at)
          account = Inclamo::CommentAccount.confirmed.find_by(platform: TIKTOK, external_id: entry['id'].to_s)
          return unless account

          heard = Inclamo::TiktokCommentState.heard!(comment_account_id: account.id, external_id: value['comment_id'], state: state, at: at)
          Comments::Tiktok::SuppressedReplies.public_again(heard) if heard.public_at && heard.suppressed_at
          return unless heard.latest?(state, at)
          return Change.new(kind: :removed, comment: comment_of(value)) if state == Inclamo::TiktokCommentState::DELETED

          Change.new(kind: :changed, comment: comment_of(value, hidden: state != Inclamo::TiktokCommentState::PUBLIC), post: post_of(value))
        end

        def comment_of(value, hidden: nil)
          Remote::Comment.new(external_id: value['comment_id'], post_external_id: value['video_id'], parent_external_id: Comments::Tiktok.id(value['parent_comment_id']),
                              hidden: hidden)
        end

        def post_of(value)
          Remote::Post.new(external_id: value['video_id'])
        end
      end
    end
  end
end
