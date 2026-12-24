# frozen_string_literal: true

module Inclamo
  module Meta
    # Webhooks::InstagramController, once it has checked the signature: takes the
    # comments out of a delivery. Chatwoot's job takes every change in it for
    # Meta's test of private messages and fails on a comment, and with it on the
    # private messages that came along. Prepended in custom/config/overlay.rb.
    module InstagramCommentHook
      def events
        entries = params.to_unsafe_hash['entry']
        return super unless params['object'].to_s.casecmp?('instagram') && entries.is_a?(Array)

        rest = CommentEvents.without_comments(entries)
        return super if rest == entries
        # As with Facebook's (FacebookCommentHook).
        return head :service_unavailable unless take_comments(entries) || CommentEvents.private_messages?(rest)
        return render json: :ok if rest.empty?

        params['entry'] = rest
        super
      end

      private

      def take_comments(entries)
        CommentEvents.take('instagram', entries)
        true
      rescue StandardError => e
        Rails.logger.error("Inclamo: notices of comments from Instagram were not taken. #{e.class}")
        false
      end
    end
  end
end
