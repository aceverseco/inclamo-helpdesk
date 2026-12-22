# frozen_string_literal: true

module Inclamo
  module Comments
    # What every part that acts on a comment does the same way (Moderation,
    # ReplyService, PrivateMessage): it acts only while the account's comments
    # are on, and a call the platform did not carry out settles the action's row
    # and is said to the person as a NotAllowed.
    module PlatformCall
      private

      # The platform's calls for the account; a NotAllowed when its comments are
      # off, or its Page or its TikTok authorization is gone.
      def client_of(comment_account)
        raise NotAllowed, comment_account.platform_rules.not_connected unless comment_account.connected?
        raise NotAllowed, :not_receiving unless comment_account.receiving?

        comment_account.client
      rescue Error => e
        raise NotAllowed.of(e)
      end

      def refuse_if(reason)
        raise NotAllowed, reason if reason
      end

      # Settles the action as refused or unknown, and answers the refusal to raise.
      def not_done(action, error)
        action.failed!(error)
        log(action, error)
        NotAllowed.of(error)
      end

      # The action's id, the error's class and Meta's own numbers; never a text,
      # a name or a token.
      def log(action, error)
        numbers = %i[code subcode trace_id].filter_map { |name| "#{name}=#{error.public_send(name)}" if error.respond_to?(name) && error.public_send(name) }
        Rails.logger.warn("[inclamo comments] #{action.kind} #{action.id} #{action.outcome}: #{[error.class.name, *numbers].join(' ')}")
      end
    end
  end
end
