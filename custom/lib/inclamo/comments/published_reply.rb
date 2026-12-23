# frozen_string_literal: true

module Inclamo
  module Comments
    # A public reply of the helpdesk as the platform has it (capability
    # social-comments): writing down what the platform published, and looking
    # for a reply whose call was never answered.
    module PublishedReply
      # Pages of replies read when a reply is looked for. One not found within
      # them is not taken for missing.
      PAGES = 5
      # How far the platform's clock may be behind ours.
      CLOCK_SKEW = 1.minute

      module_function

      # Writes a published reply (a done public_reply action with the platform's
      # id) on its message, which is no longer failed then, and as a comment of
      # the store's own. Answers that comment. May be called again.
      def record!(action)
        own = own_comment!(action)
        message = action.message
        return own unless message

        attributes = message.content_attributes.to_h.merge(Mapping.action_message_attributes(action))
        message.update!(source_id: action.external_id, content_attributes: attributes)
        ::Messages::StatusUpdateService.new(message, 'sent').perform if message.failed?
        own
      end

      # Whether the platform has the reply of an action that has no known
      # outcome; when it does, the action is done. Raises an Error with an
      # unknown outcome when the platform could not be asked, or did not show
      # every reply: the reply must not be published again then. A comment known as
      # deleted took its replies with it, so nothing is there when the platform
      # says that it does not exist.
      def found?(action, client)
        places(action.comment).each do |place|
          return true if action.reload.done?

          reading = client.replies(place, max_pages: PAGES)
          reading.comments.each { |remote| claim(action, place, remote) }
          return true if action.reload.done?
          raise(reading.error || Error::Unavailable.new('not every reply was shown')) unless reading.complete
        rescue Error::NotFound
          raise unless action.comment.deleted_on_platform?
        end
        false
      rescue Error => e
        raise Error::Unavailable.new('the reply could not be looked for', code: e.code, subcode: e.subcode, reason: e.reason, http_status: e.http_status,
                                                                         trace_id: e.trace_id)
      end

      # Under the comment it answers, or under that one's first-level comment,
      # where a platform puts a reply to a reply.
      def places(comment)
        [comment.platform_rules.reply_target(comment), comment.external_id, comment.parent_external_id].compact_blank.uniq
      end

      # The platform may name the store's own account by another id than the one
      # we know, so a reply counts as ours by its text, its place and its time,
      # unless a commenter of the post wrote it.
      def claim(action, place, remote)
        post = action.comment.post
        return if remote.written_at && remote.written_at < action.created_at - CLOCK_SKEW
        return if remote.author_id.present? && post.threads.exists?(author_id: remote.author_id)

        Inclamo::CommentAction.claim_published!(post: post, external_id: remote.external_id, parent_external_id: remote.parent_external_id || place,
                                                text: remote.text)
      end

      # The reply as a comment of the store's own, once per platform id: an event
      # or a poll may have written it first. Nil when another store of the
      # installation holds that id.
      def own_comment!(action)
        known(action) || create_own_comment!(action)
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        known(action) || (raise unless Inclamo::Comment.known(action.comment.platform, action.external_id))
      end

      def known(action)
        own = Inclamo::Comment.known(action.comment.platform, action.external_id, within: action.account_id)
        own.update!(message: action.message) if own && own.message_id.nil? && action.message
        own
      end

      def create_own_comment!(action)
        answered = action.comment
        store = answered.comment_account
        now = Time.current
        Inclamo::Comment.create!(
          account_id: answered.account_id, post: answered.post, thread: answered.thread, message: action.message, own: true, platform: answered.platform,
          external_id: action.external_id, parent_external_id: answered.parent_external_id.presence || answered.external_id,
          author_id: store.external_id, author_name: store.name, text: action.content, written_at: now, first_read_at: now,
          from_ad: answered.from_ad, ad_id: answered.ad_id
        )
      end
      private_class_method :places, :claim, :own_comment!, :known, :create_own_comment!
    end
  end
end
