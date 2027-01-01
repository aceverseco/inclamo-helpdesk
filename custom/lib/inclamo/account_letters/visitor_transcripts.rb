# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # Prepended to the widget's ConversationsController (custom/config/overlay.rb):
    # anybody who opens a chat can have its transcript sent to the address they
    # enter. Where the account has a number of letters, a visitor is given one
    # transcript of a conversation in an hour, and all visitors together a tenth
    # of the day's letters; and it goes to an address their network has (OneNetwork).
    # Over it Chatwoot's answer of too many is given, which the widget has words
    # for.
    module VisitorTranscripts
      ASKED = 'INCLAMO_VISITOR_TRANSCRIPT::%<conversation_id>d'
      PARTS = 10
      # Chatwoot's Rack::Attack rule of how many one visitor may ask for in an hour.
      RULE = 'api/v1/widget/conversations/transcript'

      # Called once per process (custom/config/overlay.rb): on a hosted
      # installation the rule, as it is, counts a visitor by VisitorNetwork.
      def self.install
        rule = Rack::Attack.throttles[RULE]
        return unless rule

        Rack::Attack.throttle(RULE, limit: rule.limit, period: rule.period) do |request|
          address = rule.block.call(request)
          address && Provisioning.enabled? ? VisitorNetwork.of(request) : address
        end
      end

      def transcript
        inclamo_transcript? ? super : head(:too_many_requests)
      end

      private

      def inclamo_transcript?
        limit = AccountLetters.limit(conversation.account) if conversation&.contact&.email.present?
        return true unless limit
        return false unless ::Redis::Alfred.set(format(ASKED, conversation_id: conversation.id), 1, nx: true, ex: 1.hour.to_i)

        conversation.account.inclamo_letter_left? && inclamo_visitors_part?(limit / PARTS)
      end

      def inclamo_visitors_part?(number)
        account_id = conversation.account_id
        Kinds.today(account_id)['for_visitors'] < number && OneNetwork.take(conversation, OneNetwork.of(request)) &&
          Kinds.count(account_id, 'for_visitors', 1) <= number
      end
    end
  end
end
