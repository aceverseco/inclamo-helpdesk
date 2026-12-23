# frozen_string_literal: true

module Inclamo
  module Comments
    # What a platform can do with a comment, and its limits (capability
    # social-comments). The one place that knows: the screen shows the actions
    # it answers, and each action asks it again before the platform is called.
    #
    #   rules = Inclamo::Comments::Platform.for('instagram')
    #   rules.offers?(:like)            # whether the platform has the action
    #   rules.refusal(:hide, comment)   # why not now, or nil
    #
    # A reason is a key of inclamo.comments.errors. A platform with other
    # actions or limits is another subclass.
    class Platform
      ACTIONS = %i[public_reply private_message hide show like unlike delete].freeze
      # Meta takes one private message per comment, within 7 days of it.
      PRIVATE_MESSAGE_WINDOW = 7.days

      def self.for(platform)
        case platform.to_s
        when FACEBOOK then Facebook.new
        when INSTAGRAM then Instagram.new
        when TIKTOK then Tiktok.new
        else raise ArgumentError, "unknown platform #{platform.inspect}"
        end
      end

      # The conversation attribute that tells which comments a conversation
      # holds (custom_attributes.inclamo_channel).
      def channel
        "#{name}_comment"
      end

      def offers?(action)
        ACTIONS.include?(action.to_sym)
      end

      # Why the action cannot be done to the comment now, or nil. The platform
      # may still refuse for a reason of its own.
      def refusal(action, comment, now: Time.current)
        action = action.to_sym
        return :unsupported unless offers?(action)
        return :comment_deleted if comment.deleted_on_platform?
        return (:own_comment unless action == :delete) if comment.own?

        case action
        when :public_reply then reply_refusal(comment)
        when :private_message then private_message_refusal(comment, now)
        when :hide then :already_hidden if comment.hidden?
        when :show then :not_hidden unless comment.hidden?
        when :like then :already_liked if comment.liked?
        when :unlike then :not_liked unless comment.liked?
        end
      end

      # Why nothing can be done on the platform for an account it is no longer
      # connected for.
      def not_connected
        :page_not_connected
      end

      # Why a public reply with this text cannot be published, or nil.
      def reply_text_refusal(_text)
        nil
      end

      # The most a public reply holds, counted as #reply_text_length does; nil
      # where the platform does not say it.
      def reply_text_limit
        nil
      end

      def reply_text_length(text)
        text.length
      end

      def reply_text_unit
        'characters'
      end

      # The platform's id of the comment a public reply is posted under.
      def reply_target(comment)
        comment.external_id
      end

      # The comments the published reply may be found under: that one, the answered
      # one, and the one above it, where a platform puts a reply to a reply.
      def reply_places(comment)
        [reply_target(comment), comment.external_id, comment.parent_external_id].compact_blank.uniq
      end

      # Whether the comment stands under a hidden one, where nobody sees a reply.
      def under_hidden?(_comment)
        false
      end

      # What a public reply to the comment says there.
      def public_text(_comment, text)
        text
      end

      # How long after a comment the platform takes a private message.
      def private_message_window
        PRIVATE_MESSAGE_WINDOW
      end

      # Why a private message with this text cannot be sent, or nil.
      def private_text_refusal(text)
        return :text_missing if text.blank?

        :text_too_long if private_text_length(text) > private_text_limit
      end

      private

      def reply_refusal(_comment)
        nil
      end

      def private_message_refusal(comment, now)
        return :private_message_sent if comment.private_message_state.present? && comment.private_message_state != 'refused'

        :private_message_too_late if comment.written_at.nil? || comment.written_at < now - private_message_window
      end
    end
  end
end
