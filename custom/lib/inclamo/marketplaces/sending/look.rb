# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # Reads a dialog for the sake of a reply: one request to the platform, past
      # the pace of the shop's readings.
      class Look
        def initialize(thread, adapter_class)
          @thread = thread
          @adapter = adapter_class
        end

        # For the parts of `keys`. Answers whether what was not found is not there:
        # the platform showed all there is, and nothing in it may be one of them.
        # Raises what Shop#ask does.
        def for_parts(keys)
          reading = read(since(keys))
          own.read_back!(reading.messages)
          tells_all?(reading, reading.messages, keys)
        end

        # Before a reply of the AI agent leaves. Raises NotSent when the shop has
        # answered meanwhile, or when that cannot be told: an AI agent that stops
        # too early costs less than one that speaks after a person. What is new
        # in the dialog is filed at once, so a message the buyer has just written
        # gets a turn of its own, and does not hold this reply. `keys` are parts
        # of this reply whose fate is open: they are looked for first, whatever
        # keeps the rest from being filed.
        def before_reply_of_ai(message, keys)
          reading = read([@thread.read_from, since(keys)].compact.min)
          messages = unerased(reading.messages)
          own.read_back!(messages)
          return if keys.any? && Inclamo::MarketplaceMessageKey.parts_of(message.id).none?(&:pending?)

          keys = Inclamo::MarketplaceMessageKey.uncertain.where(id: keys.map(&:id)).to_a
          raise not_read(keys) unless tells_all?(reading, messages, keys)

          filed = file(messages, reading.buyer, keys)
          refuse(:not_connected) if filed.nil?
          raise not_read(keys) if filed == :more && keys.any?

          answers = answers(messages, message)
          refuse(:answered_already) if answers.any?(&:from_shop?)
          raise not_read(keys) if answers.any?
        rescue Error::MethodOverBudget
          raise # Nobody was asked, and nothing speaks against the reply.
        rescue Error::Unauthorized, Error::Throttled => e
          raise NotSent.for(e, @adapter)
        rescue Error => e
          Rails.logger.warn("[inclamo] the dialog #{@thread.id} was not read before a reply of the AI agent: #{e.class.name}: #{e.message}")
          raise not_read(keys)
        end

        private

        def own
          OwnReplies.new(@thread, @adapter)
        end

        def tells_all?(reading, messages, keys)
          shown = !reading.short || (reading.short != true && @thread.news_among(messages) >= reading.short)
          shown && !own.hidden_among?(messages, keys)
        end

        def read(from)
          Shop.new(@thread.connection_id, @adapter, @thread.site).ask { |adapter| adapter.read(@thread, since: from) }
        end

        def since(keys)
          keys.map(&:created_at).min&.-(OwnReplies::CLOCKS)
        end

        def refuse(code)
          raise NotSent.new(code, platform: @adapter.title)
        end

        # "Was not sent" is not true of a reply that may be there.
        def not_read(keys)
          NotSent.new(keys.any? ? :unknown : :not_read, platform: @adapter.title)
        end

        # A message without a time was written after the erasure if it came in here
        # after it.
        def unerased(messages)
          erased_at = @thread.erased_at || (return messages)
          undated = @thread.message_keys.where(external_id: messages.select(&:undated).map(&:external_id))
          later = undated.where.not(created_at: ..erased_at).pluck(:external_id).to_set
          messages.select { |one| later.include?(one.external_id) || (one.written_at && one.written_at > erased_at) }
        end

        # With a record of its own: a filing that is undone leaves its changes on
        # the one it was given.
        def file(messages, buyer, keys)
          Filing.call(Inclamo::MarketplaceThread.find(@thread.id), messages: messages, buyer: buyer)
        rescue StandardError => e
          Rails.logger.warn("[inclamo] the dialog #{@thread.id} was not filed before a reply of the AI agent: #{e.class.name}")
          raise not_read(keys)
        end

        # What the AI agent's service had not seen when it wrote: messages of the
        # shop, not ours, that are not older than the question and did not come in
        # here before the reply did.
        def answers(messages, reply)
          asked_at = asked_at(messages, reply)
          answers = Authors.new(@thread.connection).told(messages).select { |one| shops?(one) && !older?(one, asked_at) }
          keys = @thread.message_keys.where(external_id: answers.map(&:external_id)).index_by(&:external_id)
          answers.select { |one| news?(keys[one.external_id], reply) }
        end

        # Also one that cannot be read: that the shop wrote is known then, and what
        # it wrote is not.
        def shops?(message)
          message.from_shop? || (message.unreadable && message.author == :shop)
        end

        # Only times the platform has given for both tell it. The place of a message
        # without one, or the moment we read it at, says nothing of that: then it
        # counts by when it came in here alone.
        def older?(message, asked_at)
          asked_at.present? && !message.undated && message.written_at.to_i < asked_at.to_i
        end

        # One that is still tried to be filed is new, however long it has been. One
        # of the past was left out when the conversation began. One that is gone has
        # no message here either, and only its key tells since when it was known.
        def news?(key, reply)
          return true if key.nil? || key.tried?
          return false if key.sent? || key.reason == 'past'

          key.chatwoot_message_id ? key.chatwoot_message_id > reply.id : key.created_at > reply.created_at
        end

        # The time of the last question before the reply, by the platform's clock
        # where it shows the question, or nil where it tells none.
        def asked_at(messages, reply)
          before = Message.unscoped.where(conversation_id: reply.conversation_id, message_type: :incoming).where(id: ...reply.id)
          question = before.order(:created_at, :id).last || (return reply.conversation.created_at)
          name = @thread.message_keys.received.where(chatwoot_message_id: question.id).pick(:external_id)
          shown = messages.find { |one| one.external_id == name } || (return question.created_at)
          shown.written_at unless shown.undated
        end
      end
    end
  end
end
