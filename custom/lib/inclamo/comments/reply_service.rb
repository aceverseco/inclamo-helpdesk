# frozen_string_literal: true

module Inclamo
  module Comments
    # Publishes a team member's message in a comments conversation as a public
    # reply under the comment it answers (capability social-comments). Called by
    # the send job for every outgoing message of a comments inbox
    # (Inclamo::TiktokShop::SendReplyRouting), when it is written and again on
    # Chatwoot's Retry; what is not published is marked as not sent, with the
    # reason in the account's language.
    #
    # Only what a person sent is published, a macro they ran included, and what
    # the helpdesk decided for the AI agent (Inclamo::Comments::Agent). A
    # greeting, an auto-resolve text, a survey, an automation rule's and any
    # other message without a person behind it is marked as not sent.
    #
    # The reply answers the comment it names (Mapping.answered_comment), in
    # plain text; an attachment is refused before the platform is called. One that
    # began as the AI agent's answers the comment it was written for, in the very
    # words that were decided.
    #
    # Nothing is published twice. The action's row (Inclamo::CommentAction, one
    # per message) is taken under the comment's lock before the call, so of two
    # runs at once only one publishes. When the call ends without an answer the
    # outcome is unknown, and the next try first looks under the post for the
    # reply (PublishedReply.found?).
    #
    # Nor is anything published for a conversation that was deleted meanwhile, whose
    # messages Chatwoot deletes later, or for a decision that was taken back.
    class ReplyService
      include PlatformCall


      REASON_LIMIT = 500

      def initialize(message:)
        @message = message
      end

      def perform
        return if @message.private? || !(@message.outgoing? || @message.template?)
        return if @message.content_attributes['deleted'] || called_off?

        @action = Inclamo::CommentAction.public_reply_of(@message)
        return PublishedReply.record!(@action) if @action&.done?
        return if from_platform?

        publish
      rescue NotAllowed => e
        fail_message(e)
      rescue StandardError => e
        # What went wrong after the row was taken may have come after the call.
        raise unless @taken && @action.reload.pending?

        Rails.logger.error("[inclamo comments] reply #{@message.id} stopped in the middle: #{e.class.name}")
        fail_message(not_done(@action, Error::InvalidResponse.new))
      end

      private

      def called_off?
        return true unless ::Conversation.exists?(@message.conversation_id)

        decision.present? && (decision.reload.withdrawn? || decision.rejected?)
      end

      # Written in the platform's own app and shown here as the team's.
      def from_platform?
        @message.source_id.present? || @message.content_attributes['external_echo'].present? || Mapping.comment_for(@message).present?
      end

      def publish
        text = sendable_text
        comment = @action&.comment || decision&.comment || Mapping.answered_comment(@message)
        raise NotAllowed, :nothing_to_answer unless comment

        client = client_of(comment.comment_account)
        text = comment.platform_rules.public_text(comment, text)
        refuse_if(comment.platform_rules.reply_text_refusal(text))
        @taken = take(comment, text)
        return unless @taken

        carry_out(client, comment, text) unless @taken == :done || (@taken == :unknown && published_already?(client, comment))
        PublishedReply.record!(@action)
      end

      def sendable_text
        raise NotAllowed, :automatic_message unless person_sent? || decision
        raise NotAllowed, :attachment if @message.attachments.exists?
        raise NotAllowed, :unsupported_content unless @message.text?

        # A decided text is plain already, and ends with the AI marker: rendered
        # once more it could lose it.
        text = decision ? @message.content.to_s.strip : PlainText.of(@message.content)
        text.presence || raise(NotAllowed, :text_missing)
      end

      # What the helpdesk decided for the AI agent, when this message is that.
      def decision
        return @decision if defined?(@decision)

        @decision = Agent.decision_on(@message)
      end

      def person_sent?
        @message.outgoing? && @message.sender.is_a?(::User) &&
          @message.content_attributes['automation_rule_id'].blank? && @message.additional_attributes.to_h['campaign_id'].blank?
      end

      # Takes the message's action for this run: :new, :unknown when an earlier
      # call ended without an answer, :done when another run has just published
      # it, or nil when there is nothing to do, because the message was deleted
      # or another run is at work on it.
      def take(comment, text)
        comment.with_lock do
          @message.lock!
          next if @message.content_attributes['deleted'] || called_off?

          @action = Inclamo::CommentAction.public_reply_of(@message)
          next :done if @action&.done?
          next look_again_later(Inclamo::CommentAction::AT_WORK_FOR) if at_work_elsewhere?

          unknown = @action&.unsettled?
          @open_since = @action.settled_at if unknown && @action.open_yet?
          refuse_if(comment.platform_rules.refusal(:public_reply, comment)) unless unknown

          # The AI agent is no person: its action names none.
          person = @message.sender if @message.sender.is_a?(::User)
          @action = Inclamo::CommentAction.begin!(comment: comment, kind: Inclamo::CommentAction::PUBLIC_REPLY, user: person, message: @message, content: text)
          # A row that was pending already changes nothing else in begin!.
          @action.touch
          unknown ? :unknown : :new
        end
      end

      def at_work_elsewhere?
        @action&.pending? && @action.updated_at > Inclamo::CommentAction::AT_WORK_FOR.ago
      end

      # The other run may have stopped in the middle: the message is looked at
      # again once that can be told.
      def look_again_later(wait)
        ::SendReplyJob.set(wait: wait).perform_later(@message.id)
        nil
      end

      # The reply of the lost call is under the post. When it is not, it is
      # published now, if the comment still takes a reply. Right after the lost
      # call the platform may still be publishing it: then it is looked for once
      # more, by itself, before it is published.
      def published_already?(client, comment)
        return true if PublishedReply.found?(@action, client)

        still_open! if @open_since

        reason = comment.platform_rules.refusal(:public_reply, comment.reload)
        return false unless reason

        @action.failed!(Error::Refused.new(code: reason))
        raise NotAllowed, reason
      rescue Error => e
        raise not_done(@action, e)
      end

      def still_open!
        @action.update!(outcome: 'unknown', settled_at: @open_since)
        look_again_later(Inclamo::CommentAction::OPEN_FOR)
        raise NotAllowed, :outcome_open
      end

      def carry_out(client, comment, text)
        @action.done!(external_id: client.reply(comment.platform_rules.reply_target(comment), text))
      rescue Error => e
        raise not_done(@action, e)
      end

      # --- a message that was not published ---------------------------------

      def fail_message(refused)
        ::Messages::StatusUpdateService.new(@message, 'failed', reason_of(refused).first(REASON_LIMIT)).perform
        Agent::Outcome.not_published(@message, refused.code)
      end

      # The reply's own words for the reason when it has them, else the words
      # every action of the section has, with the platform's own after them.
      def reason_of(refused)
        locale = Mapping.locale(@message.account)
        text = I18n.t("inclamo.comments.replies.send_errors.#{refused.code}", locale: locale, default: :"inclamo.comments.errors.#{refused.code}")
        return text if refused.reason.blank?

        "#{text} #{I18n.t('inclamo.comments.replies.platform_says', reason: refused.reason, locale: locale)}"
      end
    end
  end
end
