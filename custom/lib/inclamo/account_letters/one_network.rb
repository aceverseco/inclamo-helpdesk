# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # The letters one visitor can cause in a day (UTC) in an account that has a
    # number of them: answers from the chat that go by e-mail and transcripts,
    # whatever addresses they entered. They count for the visitor's network
    # (VisitorNetwork), which has a tenth of the account's number, one at least,
    # and leaves the rest to other visitors.
    #
    # An answer goes after the visitor's request is over, so a digest of the
    # network that wrote last in a conversation is kept for a week, in Redis.
    module OneNetwork
      PARTS = 10
      WROTE = 'INCLAMO_VISITOR_NETWORK::%<conversation_id>d'
      COUNTED = 'INCLAMO_NETWORK_LETTERS::%<account_id>d::%<network>s::%<day>s'

      # Prepended to the widget's controllers of conversations and of messages
      # (custom/config/overlay.rb).
      module Writes
        def create
          super
          return unless AccountLetters.limit(conversation.account)

          ::Redis::Alfred.set(format(WROTE, conversation_id: conversation.id), OneNetwork.digest(request), ex: 1.week.to_i)
        end
      end

      module_function

      def of(conversation)
        ::Redis::Alfred.get(format(WROTE, conversation_id: conversation.id))
      end

      def digest(request)
        key = Rails.application.key_generator.generate_key('inclamo/account-letters/network', 32)
        OpenSSL::HMAC.hexdigest('SHA256', key, VisitorNetwork.of(request))
      end

      # Whether one more letter of the network may go, which counts then. One of
      # no known network may.
      def take(account, network)
        return true if network.nil? || count(account, network, 1) <= [AccountLetters.limit(account) / PARTS, 1].max

        give_back(account, network)
        Rails.logger.info("[inclamo] a letter of account #{account.id} is not sent: one network's visitors have had their number for today")
        false
      end

      def give_back(account, network)
        count(account, network, -1) if network
      end

      def count(account, network, number)
        key = format(COUNTED, account_id: account.id, network: network, day: Time.zone.today)
        ::Redis::Alfred.with { |redis| redis.incrby(key, number).tap { redis.expire(key, 1.day.to_i) } }
      end
      private_class_method :count
    end
  end
end
