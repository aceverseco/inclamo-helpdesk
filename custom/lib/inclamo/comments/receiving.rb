# frozen_string_literal: true

module Inclamo
  module Comments
    # How a comment under a connected account's post gets into the helpdesk, and
    # stays as it is on the platform (capability social-comments). Two ways lead
    # here and end in the same place, so a comment is held once whichever brings
    # it first:
    #
    # - Webhook takes the events of one account out of Meta's webhook, for
    #   EventsJob;
    # - Poll reads the posts active in the last 30 days, for PollAccountJob: what
    #   no event brought, edits, hides and deletions among them.
    #
    # Receive writes a comment the helpdesk does not hold yet, Follow changes one
    # it holds, Posts keeps the post, Display its message in the conversation.
    # What differs between the platforms, their events and how the connected
    # account's own comments are recognised, is in Facebook, Instagram and Tiktok.
    module Receiving
      LOG_PREFIX = '[inclamo comments]'

      # One event of a webhook in the words of all platforms: a comment was
      # :written, :changed (edited, hidden or shown again) or :removed. `comment`
      # and `post` are Remote's, with what the event says and nil for the rest.
      Change = Struct.new(:kind, :comment, :post, keyword_init: true)

      def self.for(platform)
        case platform.to_s
        when FACEBOOK then Facebook.new
        when INSTAGRAM then Instagram.new
        when TIKTOK then Tiktok.new
        else raise ArgumentError, "unknown platform #{platform.inspect}"
        end
      end

      # How long the deletion of a comment the helpdesk does not hold is
      # remembered: longer than EventsJob tries an event again.
      REMOVED_FOR = 2.hours

      def self.removed!(platform, external_id)
        ::Redis::Alfred.setex(removed_key(platform, external_id), 1, REMOVED_FOR)
      end

      def self.removed?(platform, external_id)
        ::Redis::Alfred.get(removed_key(platform, external_id)).present?
      end

      def self.removed_key(platform, external_id)
        "inclamo:comments:removed:#{platform}:#{external_id}"
      end
      private_class_method :removed_key

      # Never a comment's text or its author: ids, results and classes of errors.
      def self.log(level, text)
        Rails.logger.public_send(level, "#{LOG_PREFIX} #{text}")
      end
    end
  end
end
