# frozen_string_literal: true

module Inclamo
  module AccountLetters
    # The addresses that the letters one visitor causes go to in a day (UTC), in an
    # account that has a number of letters: answers from the chat that go by e-mail
    # and transcripts. Somebody who writes to strangers in our name needs many
    # addresses, and a customer who goes on by e-mail has one, however long they
    # write. So a visitor's network (VisitorNetwork) has as many as a tenth of the
    # account's number, one at least, and leaves the rest to other visitors.
    #
    # An answer goes after the visitor's request is over, so a digest of the
    # network that wrote last in a conversation is kept for a week, in Redis, and
    # digests of the addresses for a day.
    module OneNetwork
      PARTS = 10
      WROTE = 'INCLAMO_VISITOR_NETWORK::%<conversation_id>d'
      ADDRESSES = 'INCLAMO_NETWORK_ADDRESSES::%<account_id>d::%<network>s::%<day>s'

      # Prepended to the widget's controllers of conversations and of messages
      # (custom/config/overlay.rb).
      module Writes
        def create
          super
          return unless AccountLetters.limit(conversation.account)

          ::Redis::Alfred.set(format(WROTE, conversation_id: conversation.id), OneNetwork.of(request), ex: 1.week.to_i)
        end
      end

      module_function

      def of(request)
        digest(VisitorNetwork.of(request))
      end

      def wrote_last_in(conversation)
        ::Redis::Alfred.get(format(WROTE, conversation_id: conversation.id))
      end

      # Whether a letter to the visitor of the conversation may go, whose address is
      # one of the network's then. One of no known network may.
      def take(conversation, network = wrote_last_in(conversation))
        return true unless network

        account = conversation.account
        key = format(ADDRESSES, account_id: account.id, network: network, day: Time.zone.today)
        address = digest(conversation.contact.email.to_s.downcase)
        # Nothing is answered when another address was counted at the same moment.
        taken = add(key, address, [AccountLetters.limit(account) / PARTS, 1].max) while taken.nil?
        Rails.logger.info("[inclamo] a letter of account #{account.id} is not sent: one network's visitors have had theirs for today") unless taken
        taken
      end

      def add(key, address, most)
        ::Redis::Alfred.with do |redis|
          redis.watch(key) do
            # In this order: an address that took the last place since the first answer is found by the second.
            unless redis.scard(key) < most || redis.sismember(key, address)
              redis.unwatch
              next false
            end

            redis.multi do |transaction|
              transaction.sadd(key, address)
              transaction.expire(key, 1.day.to_i)
            end && true
          end
        end
      end

      def digest(text)
        key = Rails.application.key_generator.generate_key('inclamo/account-letters/network', 32)
        OpenSSL::HMAC.hexdigest('SHA256', key, text)
      end
      private_class_method :add, :digest
    end
  end
end
